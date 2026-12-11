#if os(macOS)
import AVKit
import SwiftUI

/// Where Play plays: in the library's window, filling it, or with ⌘ held,
/// in a window of its own.
struct PlayAction {
    let inWindow: (PlayRequest) -> Void
    let newWindow: (PlayRequest) -> Void

    @MainActor func callAsFunction(_ request: PlayRequest) {
        // A copy Apple's player can't play, to VLC, if it's installed.
        if VLC.handOff(request) { return }
        if NSEvent.modifierFlags.contains(.command) { newWindow(request) } else { inWindow(request) }
    }
}

extension EnvironmentValues {
    @Entry var play = PlayAction(inWindow: { _ in }, newWindow: { _ in })
}

/// The library window's toolbar while it plays, from the black on entering
/// to the black on leaving: Back, and what's playing as the window's title
/// (so the Window menu, Mission Control, and VoiceOver name it), in place of
/// the library's items, as Finder's back button and title sit.
@Observable final class PlayingBar {
    var shown = false
    /// What's playing: a movie's name, or a series' with the episode (its
    /// code and name) after it, as `Playback.name` joins them.
    var title = ""
    /// Whether the pointer rests on Back, which keeps the bar showing.
    var onBack = false
    @ObservationIgnored var back: () -> Void = {}
}

/// The library's toolbar item while it plays: a chevron alone, in the
/// system's glass, as Finder's back button.
struct PlayingBack: ToolbarContent {
    let bar: PlayingBar

    var body: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Button("Back to the Library", systemImage: "chevron.backward") { bar.back() }
                .help("Back to the library (Escape)")
                .onHover { bar.onBack = $0 }
        }
    }
}

/// Playing in the library's window, filling it, over the browser (which
/// keeps its place): Back, or Escape, or the end of the last it plays on
/// to, returns to it.
struct WindowPlayer: View {
    let request: PlayRequest
    let bar: PlayingBar
    let close: () -> Void
    @Environment(Library.self) private var library
    /// The window's toolbar shows, as the player's own controls do, while
    /// the pointer moves over the picture, and for 3 seconds after, or while
    /// it rests on Back.
    @State private var showsBar = false
    @State private var lastMove = Date.distantPast
    @State private var curtain = Curtain()
    @State private var chrome = PlayerChrome.Phase.dimming

    var body: some View {
        @Bindable var bar = bar
        FadingIn(curtain: curtain, onBlack: {
            guard chrome == .dimming else { return }
            chrome = .playing
            bar.shown = true
        }) {
            Player(request: request, library: library, title: $bar.title, finished: leave, curtain: curtain, moved: {
                lastMove = .now
                showsBar = true
            }, escaped: leave)
        }
            .ignoresSafeArea()
            .task(id: lastMove) {
                try? await Task.sleep(for: .seconds(3))
                if !Task.isCancelled, !bar.onBack { showsBar = false }
            }
            .onChange(of: bar.onBack) { if !bar.onBack { lastMove = .now } }
            // Behind the toolbar, to read over any picture.
            .overlay(alignment: .top) {
                LinearGradient(colors: [.black.opacity(0.55), .clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: 72)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                    .opacity(showsBar && chrome == .playing ? 1 : 0)
                    .animation(.easeInOut(duration: PlayerChrome.controls), value: showsBar && chrome == .playing)
            }
            .background(PlayerChrome(phase: chrome, shows: showsBar))
            .onAppear {
                bar.title = request.first.title
                bar.back = leave
            }
            // Its black fading away, to the library.
            .opacity(chrome == .returning ? 0 : 1)
    }

    /// Leaves playback, its picture fading to black as its sound falls,
    /// then, the library's toolbar and title back, its black to the
    /// library.
    private func leave() {
        showsBar = false
        curtain.lower {
            bar.shown = false
            bar.onBack = false
            withAnimation(.easeOut(duration: Platform.fade)) { chrome = .returning } completion: { close() }
        }
    }
}

/// Fades its window's title bar (its buttons and toolbar) as a whole: out
/// with the black before playing, with the player's controls while it
/// plays, and back with the black's going, so the toolbar's items change
/// only unseen and the library never shifts in sight (the toolbar stays,
/// so nothing beneath it moves). While it plays, the title bar is dark, as
/// a player's is, so its title reads over the picture in light appearance
/// too (SwiftUI's toolbar color scheme reaches Back but not the title).
private struct PlayerChrome: NSViewRepresentable {
    enum Phase {
        /// The title bar fading out as the black fades in.
        case dimming
        /// Black or playing: the title bar the player's, shown with its
        /// controls.
        case playing
        /// Black: the library's toolbar back, the title bar fading in as
        /// the black fades out.
        case returning
    }

    /// How long the bar takes to show or fade with the controls.
    static let controls = 0.25

    let phase: Phase
    let shows: Bool

    @MainActor
    final class Coordinator {
        weak var window: NSWindow?
        var applied: (phase: Phase, shows: Bool)?

        /// The title bar's container, holding its background, the toolbar,
        /// and the window's buttons; in full screen, the window of its own
        /// they're in, over the menu bar's place.
        var titlebar: NSView? { window?.standardWindowButton(.closeButton)?.superview?.superview }

        func fade(to alpha: CGFloat, over duration: Double, _ timing: CAMediaTimingFunctionName) {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = duration
                context.timingFunction = CAMediaTimingFunction(name: timing)
                titlebar?.animator().alphaValue = alpha
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {
        let coordinator = context.coordinator
        DispatchQueue.main.async {
            guard let window = view.window else { return }
            coordinator.window = window
            let was = coordinator.applied
            guard was?.phase != phase || was?.shows != shows else { return }
            coordinator.applied = (phase, shows)
            switch phase {
            case .dimming:
                coordinator.fade(to: 0, over: Platform.fade, .easeInEaseOut)
            case .playing:
                if was?.phase != .playing { coordinator.titlebar?.appearance = NSAppearance(named: .darkAqua) }
                coordinator.fade(to: shows ? 1 : 0, over: Self.controls, .easeInEaseOut)
            case .returning:
                guard was?.phase != .returning else { return }
                coordinator.titlebar?.appearance = nil
                // From 0 once it's drawn so, not from where it was.
                coordinator.titlebar?.alphaValue = 0
                DispatchQueue.main.async { coordinator.fade(to: 1, over: Platform.fade, .easeOut) }
            }
        }
    }

    /// The window as it was, however playback ends (its window closed
    /// too).
    static func dismantleNSView(_ view: NSView, coordinator: Coordinator) {
        coordinator.titlebar?.appearance = nil
        coordinator.titlebar?.alphaValue = 1
    }
}

/// Plays copies straight from their sources, in AppKit's player view,
/// one after another, keeping each item's progress.
struct PlayerView: View {
    let request: PlayRequest
    @Environment(Library.self) private var library
    @State private var title = ""
    @State private var curtain = Curtain()

    var body: some View {
        FadingIn(fadesToBlack: false, curtain: curtain) {
            Player(request: request, library: library, title: $title, curtain: curtain)
        }
            .frame(minWidth: 640, minHeight: 360)
            .navigationTitle(title.isEmpty ? (request.first.url.deletingPathExtension().lastPathComponent.removingPercentEncoding ?? "Player") : title)
            .onAppear { title = request.first.title }
    }
}

/// AppKit's player view, taking the keyboard as it appears: Space plays or
/// pauses, F toggles full screen, M mutes, C toggles captions, the left
/// and right arrows skip back and forward 10 seconds, and Escape leaves, if
/// it's in the library's window. It tells of the pointer's moving over it
/// itself, since SwiftUI's hover tracking over it keeps its own controls
/// from showing.
private final class KeyedPlayerView: AVPlayerView {
    var moved: (() -> Void)?
    var escaped: (() -> Void)?
    private var tracking: NSTrackingArea?

    override var acceptsFirstResponder: Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        moved?()
    }

    /// Its window's keys, taken before its views do: AppKit's player view
    /// handles some (the arrows, a frame at a time) in a view of its own.
    private var keys: Any?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let keys { NSEvent.removeMonitor(keys) }
        keys = nil
        guard window != nil else { return }
        keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.window, self.handle(event) else { return event }
            return nil
        }
        // After SwiftUI settles its own focus (e.g., the grid's).
        DispatchQueue.main.async { [weak self] in
            guard let self, let window = self.window else { return }
            window.makeFirstResponder(self)
        }
    }

    /// Handles a key the player takes, returning whether it did.
    private func handle(_ event: NSEvent) -> Bool {
        guard let player, event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return false }
        switch event.specialKey {
        case .leftArrow?:
            skip(player, by: -10)
            return true
        case .rightArrow?:
            skip(player, by: 10)
            return true
        default: break
        }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case " ": if player.rate == 0 { player.play() } else { player.pause() }
        case "f": window?.toggleFullScreen(nil)
        case "m": player.isMuted.toggle()
        case "c": toggleCaptions(player)
        case "\u{1b}" where escaped != nil: escaped?()
        default: return false
        }
        return true
    }

    /// Turns captions on, in the languages preferred (the items it plays
    /// on to too), or off; beeps if the item has none.
    private func toggleCaptions(_ player: AVPlayer) {
        guard let item = player.currentItem else { return }
        Task { @MainActor in
            guard let group = try? await item.asset.loadMediaSelectionGroup(for: .legible), !group.options.isEmpty else {
                NSSound.beep()
                return
            }
            let on = item.currentMediaSelection.selectedMediaOption(in: group) == nil
            if on {
                let preferred = AVMediaSelectionGroup.mediaSelectionOptions(from: group.options, filteredAndSortedAccordingToPreferredLanguages: Locale.preferredLanguages)
                item.select(preferred.first ?? group.options.first, in: group)
                player.setMediaSelectionCriteria(AVPlayerMediaSelectionCriteria(preferredLanguages: Locale.preferredLanguages, preferredMediaCharacteristics: [.legible]), forMediaCharacteristic: .legible)
            } else {
                item.select(nil, in: group)
                player.setMediaSelectionCriteria(nil, forMediaCharacteristic: .legible)
            }
        }
    }

    /// Skips `seconds` back or forward, within the item.
    private func skip(_ player: AVPlayer, by seconds: Double) {
        let now = player.currentTime().seconds
        let duration = player.currentItem?.duration.seconds ?? .infinity
        let to = min(max(0, now + seconds), duration.isFinite ? duration : .infinity)
        player.seek(to: CMTime(seconds: to, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }
}

private struct Player: NSViewRepresentable {
    let request: PlayRequest
    let library: Library
    @Binding var title: String
    var finished: (() -> Void)? = nil
    /// Raised once it plays, warmed up.
    let curtain: Curtain
    var moved: (() -> Void)? = nil
    var escaped: (() -> Void)? = nil

    @MainActor
    final class Coordinator {
        var session: PlaybackSession?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> AVPlayerView {
        let view = KeyedPlayerView()
        view.moved = moved
        view.escaped = escaped
        view.controlsStyle = .floating
        view.showsFullScreenToggleButton = true
        view.allowsPictureInPicturePlayback = true
        let session = PlaybackSession(request: request, library: library)
        let title = $title
        session.onItem = { title.wrappedValue = $0.title }
        session.onFinished = finished
        session.onGaveUp = finished
        view.player = session.player
        curtain.session = session
        let curtain = curtain
        // Raised even if it couldn't load, so AVKit says why, not a black window.
        Task { _ = await session.begin(); curtain.raise() }
        context.coordinator.session = session
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {}

    // Closing the window stops it where it is.
    static func dismantleNSView(_ view: AVPlayerView, coordinator: Coordinator) {
        coordinator.session?.close()
    }
}
#endif
