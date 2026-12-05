// The Mac's player, a window of its own beside the library's, as Music's
// MiniPlayer is: at its top the cover, the book and the chapter, the
// book's gauge, the chapter's slider, and the controls, speed, sleep,
// chapters, the transcript, and AirPlay; below, the transcript, shown or
// hidden, the window growing to read in as it shows. A panel that doesn't
// activate the app, so a click on it acts without taking focus from the
// library or another app; but for its cover, bringing the app forward with
// the book in the library, and its title bar, with the player key.

#if os(macOS)
import AppKit
import AVKit
import FerryKit
import SwiftUI

/// The player's window: its panel, made as it's first shown, its size in
/// each state (the transcript hidden or shown) kept across launches, and
/// whether it floats.
@MainActor
final class PlayerWindow: NSObject, NSWindowDelegate {
    /// View › Keep Player on Top, kept across launches.
    static let onTopKey = "playerOnTop"
    /// Where each state's frame is kept.
    private static let frameKeys = (compact: "playerFrame", transcript: "playerFrameTranscript")
    /// The transcript's first size, and the top's first width. Its least
    /// size is its content's, as the hosting view sets it.
    private static let firstTranscript = NSSize(width: 560, height: 720)
    private static let firstWidth: CGFloat = 440

    private weak var model: Model?
    private var panel: NSPanel?
    /// The top's height, as its view reports it: the whole window's while
    /// the transcript's hidden.
    private var top: CGFloat = 0
    /// Whether the transcript shows.
    private var transcript = false
    /// Set while the window's frame is set here, so it isn't kept as the
    /// person's.
    private var arranging = false
    private var titles = ("Not Playing", "")

    init(model: Model) {
        self.model = model
    }

    var isVisible: Bool { panel?.isVisible == true }

    /// Brings it forward, without making it key or activating the app: in
    /// front of other apps' windows though the app isn't active (as at a
    /// launch the system didn't activate: a login item's, `open -g`'s, or
    /// the executable run), where `orderFront` would leave it behind them,
    /// unseen until the app's activated.
    func show() {
        (panel ?? make()).orderFrontRegardless()
    }

    /// Floats it over other apps' windows, or not.
    func keepOnTop(_ on: Bool) {
        panel?.isFloatingPanel = on
    }

    /// Its title, the book's, and subtitle, the chapter's: kept, as its
    /// view tells them as it's first laid out, before the panel's made.
    func titled(_ title: String, _ subtitle: String) {
        titles = (title, subtitle)
        guard let panel else { return }
        if panel.title != title { panel.title = title }
        if panel.subtitle != subtitle { panel.subtitle = subtitle }
    }

    /// The transcript shown or hidden: the size kept for the state left,
    /// the other's taken up, the window's top edge where it was.
    func transcriptShown(_ shown: Bool) {
        guard shown != transcript else { return }
        keep()
        transcript = shown
        restore()
    }

    /// The top's height, as laid out: the window's least height, and its
    /// whole while the transcript's hidden.
    func topChanged(_ height: CGFloat) {
        let height = height.rounded(.up)
        guard height > 0, abs(height - top) >= 1 else { return }
        top = height
        fit()
    }

    private func make() -> NSPanel {
        let panel = PlayerPanel(contentRect: NSRect(x: 0, y: 0, width: Self.firstWidth, height: 160),
                                styleMask: [.titled, .closable, .miniaturizable, .resizable, .nonactivatingPanel],
                                backing: .buffered, defer: true)
        // Key only for what needs it (selecting the transcript's text), so
        // a click on a control leaves focus where it was.
        panel.becomesKeyOnlyIfNeeded = true
        // Shown while the app's in the background, as a player is.
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.tabbingMode = .disallowed
        panel.isFloatingPanel = UserDefaults.standard.bool(forKey: Self.onTopKey)
        panel.delegate = self
        // Fitted to its least as it changes, once the hosting view's done
        // setting it.
        panel.leastChanged = { [weak self] in DispatchQueue.main.async { self?.fit() } }
        if let model {
            let host = PlayerHostingView(rootView: AnyView(PlayerView(window: self).environment(model)))
            // Its least size the content's, at its narrowest (the titles
            // truncated, the bars and the transcript's text narrowed, the
            // controls' rows at their own widths) and shortest (the top's
            // height, and the transcript's least beneath it while it
            // shows), so the window can't be made smaller than what it
            // shows, nor restored so; its size otherwise set here.
            host.sizingOptions = [.minSize]
            panel.contentView = host
            transcript = model.showingTranscript
        }
        if let kept = UserDefaults.standard.string(forKey: frameKey).map(NSRectFromString), kept.width > 0 {
            panel.setFrame(kept, display: false)
        } else {
            panel.setContentSize(transcript ? Self.firstTranscript : NSSize(width: Self.firstWidth, height: max(top, 160)))
            panel.center()
        }
        self.panel = panel
        titled(titles.0, titles.1)
        fit()
        return panel
    }

    private var frameKey: String { transcript ? Self.frameKeys.transcript : Self.frameKeys.compact }

    /// Its size within the state's least and most, as it is.
    private func fit() {
        guard let panel, top > 0 else { return }
        limit(panel)
        resize(panel, to: panel.contentRect(forFrameRect: panel.frame).size)
    }

    /// The height kept for the state it's in taken up (the first time, the
    /// transcript's first height), its width kept as it is, so showing or
    /// hiding the transcript only grows or shrinks it downward, the player
    /// above it unmoved; within its least and most.
    private func restore() {
        guard let panel, top > 0 else { return }
        limit(panel)
        let current = panel.contentRect(forFrameRect: panel.frame).size
        let kept = UserDefaults.standard.string(forKey: frameKey).map(NSRectFromString).map { panel.contentRect(forFrameRect: $0).size }
        let height = kept.flatMap { $0.height > 0 ? $0.height : nil } ?? (transcript ? Self.firstTranscript.height : current.height)
        resize(panel, to: NSSize(width: current.width, height: height))
    }

    /// Its most size for the state it's in: the transcript hidden, the
    /// top's height alone. Its least is the content's (`sizingOptions`).
    private func limit(_ panel: NSPanel) {
        let most = CGFloat.greatestFiniteMagnitude
        panel.contentMaxSize = NSSize(width: most, height: transcript ? most : top)
    }

    /// Its content made `size`, within its least and most, its top edge
    /// kept, unless that puts it past the screen's foot, where it's moved
    /// up, the whole on its screen; kept as the state's.
    private func resize(_ panel: NSPanel, to size: NSSize) {
        var size = size
        if !transcript { size.height = top }
        size.width = max(size.width, panel.contentMinSize.width)
        size.height = max(size.height, panel.contentMinSize.height)
        let frame = panel.frameRect(forContentRect: NSRect(origin: .zero, size: size))
        let old = panel.frame
        guard abs(frame.width - old.width) >= 1 || abs(frame.height - old.height) >= 1 else { return }
        var new = NSRect(x: old.minX, y: old.maxY - frame.height, width: frame.width, height: frame.height)
        if let visible = (panel.screen ?? NSScreen.main)?.visibleFrame {
            new.size.width = min(new.width, visible.width)
            new.size.height = min(new.height, visible.height)
            new.origin.x = min(max(new.minX, visible.minX), visible.maxX - new.width)
            new.origin.y = min(max(new.minY, visible.minY), visible.maxY - new.height)
        }
        arranging = true
        panel.setFrame(new, display: true)
        arranging = false
        keep()
    }

    /// Keeps its frame as the state's it's in.
    private func keep() {
        guard let panel, top > 0 else { return }
        UserDefaults.standard.set(NSStringFromRect(panel.frame), forKey: frameKey)
    }

    /// Zoomed (the title bar double-clicked, or the green button's Zoom):
    /// the transcript shown, to the screen, as a window zooms; hidden, to
    /// the screen's width alone, its height the top's, its top edge kept,
    /// as there's nothing beneath the top to show.
    func windowWillUseStandardFrame(_ window: NSWindow, defaultFrame: NSRect) -> NSRect {
        guard !transcript, top > 0 else { return defaultFrame }
        let height = window.frameRect(forContentRect: NSRect(x: 0, y: 0, width: 1, height: top)).height
        let y = max(window.frame.maxY - height, defaultFrame.minY)
        return NSRect(x: defaultFrame.minX, y: min(y, defaultFrame.maxY - height), width: defaultFrame.width, height: height)
    }

    /// Resized by the person, or tiled: Window › Fill, or a half of the
    /// screen, which, unlike zooming and dragging its edges, heeds neither
    /// its least nor its most, so it's fitted back within them (the
    /// transcript hidden, to the top's height, its top edge kept).
    func windowDidResize(_ notification: Notification) {
        guard !arranging else { return }
        fit()
        keep()
    }

    func windowDidMove(_ notification: Notification) { if !arranging { keep() } }
}

/// The player's panel, telling as its least size changes: the hosting view
/// sets it once SwiftUI's laid the content out again, after the window's
/// been resized for the new state (the transcript hidden, its least still
/// the transcript's), and grows the window to it but never shrinks it.
///
/// A click on its title bar (pressed and let go there, the window not
/// moved: not a drag, nor on its close or minimize button) activates the
/// app with it key, so the menu bar is the app's; a drag only moves it, and
/// a double click is the system's (zoom or minimize), as the panel's own
/// clicks take no focus.
private final class PlayerPanel: NSPanel {
    var leastChanged: (() -> Void)?
    /// Where the window was as its title bar was pressed, until let go.
    private var pressed: NSPoint?

    override var contentMinSize: NSSize {
        didSet { if contentMinSize != oldValue { leastChanged?() } }
    }

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            pressed = event.clickCount == 1 && inTitleBar(event) ? frame.origin : nil
            super.sendEvent(event)
            // The title bar's tracking may take the release itself, the
            // press returning only once it's let go.
            if NSEvent.pressedMouseButtons & 1 == 0 { released() }
        case .leftMouseUp:
            super.sendEvent(event)
            released()
        default:
            super.sendEvent(event)
        }
    }

    /// Esc doesn't close it, as it would a panel that's key (as it is once
    /// its title bar's clicked, or its text selected): it's a player, not a
    /// dialog.
    override func cancelOperation(_ sender: Any?) {}

    /// The press let go: a click if the window's where it was.
    private func released() {
        guard let origin = pressed else { return }
        pressed = nil
        guard frame.origin == origin else { return }
        NSApp.activate()
        makeKeyAndOrderFront(nil)
    }

    /// Whether the event's in the title bar, above the content, and not on
    /// a control there (its close, minimize, and zoom buttons).
    private func inTitleBar(_ event: NSEvent) -> Bool {
        guard event.locationInWindow.y >= contentLayoutRect.maxY else { return false }
        return !(contentView?.superview?.hitTest(event.locationInWindow) is NSControl)
    }
}

/// The player's content: a click acts on its first, the window not made
/// key for it.
private final class PlayerHostingView: NSHostingView<AnyView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var needsPanelToBecomeKey: Bool { false }
}

/// What the player's window shows: the player at its top, the transcript
/// below while it shows; with nothing loaded, saying so, and opening the
/// library.
private struct PlayerView: View {
    @Environment(Model.self) private var model
    let window: PlayerWindow
    /// The transcript's column's width, kept on this device.
    @AppStorage("transcriptColumn") private var transcriptColumn = TranscriptColumn.standard
    @AppStorage(TranscriptText.showsConfidenceKey) private var showsConfidence = true
    /// Where the transcript's text is, as its view says.
    @State private var columnEdges: TranscriptColumnEdges?
    @State private var cover: PlatformImage?
    /// The cover's side, about the height of the titles, bars, and
    /// controls beside it.
    private static let cover: CGFloat = 96
    /// The transcript's least height.
    private static let transcriptHeight: CGFloat = 200

    var body: some View {
        VStack(spacing: 0) {
            top
                .fixedSize(horizontal: false, vertical: true)
                // Its height the window's least (and whole while the
                // transcript's hidden): it lies in one-line rows, so its
                // height doesn't follow the window's.
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { window.topChanged($0) }
            if model.showingTranscript, model.player?.playable != nil {
                Divider()
                transcript
                    .frame(minHeight: Self.transcriptHeight)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onChange(of: titles, initial: true) { _, t in window.titled(t[0], t[1]) }
    }

    /// The window's title and subtitle: the book and the chapter.
    private var titles: [String] {
        guard let player = model.player, let p = player.playable else { return ["Not Playing", ""] }
        return [p.book.name, player.chapter?.title ?? ""]
    }

    @ViewBuilder private var top: some View {
        if let player = model.player, let p = player.playable {
            VStack(alignment: .leading, spacing: 10) {
                // The cover, then the bars' gutter for the times into them.
                HStack(alignment: .top, spacing: 6) {
                    // The book selected in the library, brought forward
                    // with the app, its page shown.
                    Button { model.showPlaying() } label: {
                        CoverView(image: cover, name: p.book.name)
                            .frame(width: Self.cover, height: Self.cover)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Show in Library")
                    .accessibilityLabel("Show in Library")
                    VStack(spacing: 8) {
                        // Each bar under its title, the titles lined up
                        // with the bars, the times in gutters beside them.
                        VStack(alignment: .leading, spacing: 2) {
                            // Its page, in the library, brought forward.
                            Button { model.showPlaying() } label: {
                                Text(p.book.name).font(.headline).lineLimit(1)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help("\(p.book.name): show its page in the library")
                            .padding(.leading, TimeGutter.barInset)
                            TimeGutters {
                                Text(clock(player.positionMs)).help("Into the book")
                            } bar: {
                                BookGauge(player: player, playable: p)
                            } left: {
                                BookTimeLeft(player: player, playable: p)
                            }
                            ChapterOrTrouble(player: player)
                                .help(player.trouble ?? player.chapter?.title ?? "")
                                .padding(.leading, TimeGutter.barInset)
                                .padding(.top, 6)
                            ChapterSlider(player: player, playable: p, inline: true)
                        }
                        // The controls, centered under the bars: centered
                        // in the column less the gutters' difference at its
                        // right, so they may reach into the gutters as the
                        // window narrows: their least width theirs and 8
                        // points, not theirs and both gutters'.
                        HStack(spacing: 18) {
                            ControlButton(.previousChapter, player)
                            ControlButton(.back, player)
                            ControlButton(.playPause, player) { $0.font(.title2).frame(width: 26) }
                            ControlButton(.ahead, player)
                            ControlButton(.nextChapter, player)
                                .disabled(player.chapterIndex.map { $0 + 1 >= p.chapters.count } ?? true)
                        }
                        .font(.title3)
                        .fixedSize()
                        .frame(maxWidth: .infinity)
                        .padding(.trailing, TimeGutter.barTrailing - TimeGutter.barInset)
                    }
                }
                // The rest in a row of their own, from the cover's left to
                // the window's margin.
                HStack(spacing: 12) {
                    SpeedMenu(player: player)
                    SleepMenu(player: player)
                    Spacer(minLength: 8)
                    ChaptersMenu(player: player, playable: p)
                    TranscriptButton()
                    RoutePicker(player: player)
                        .frame(width: 22, height: 22)
                        .help("AirPlay")
                        .accessibilityLabel("AirPlay")
                }
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 10)
            .task(id: "\(p.book.key) \(model.covers?.art(p.book.key) ?? "")") { cover = await model.covers?.image(p.book.key) }
        } else {
            VStack(spacing: 8) {
                if model.opening {
                    ProgressView("Opening Library…")
                } else {
                    Label("Not Playing", systemImage: "headphones")
                        .font(.headline)
                    Text("Choose a book in your library to listen to it.")
                        .font(.callout).foregroundStyle(.secondary)
                    Button("Open Library") { model.openLibrary() }
                }
            }
            // Wrapping, as the window narrows, rather than widening it.
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(24)
        }
    }

    /// The playing book's transcript: its text, in a column whose width is
    /// the person's, and its status in FerryKit's status bar over its foot.
    @ViewBuilder private var transcript: some View {
        if let t = model.transcript, let text = t.text, let player = model.player, t.key == player.playable?.book.key {
            TranscriptView(text: text, player: player, columnWidth: transcriptColumn, showsConfidence: showsConfidence) { columnEdges = $0 }
                .id(t.key)
                .waitingForWords(t.waiting, status: t.status, progress: t.progress)
                .overlay { TranscriptColumn(width: $transcriptColumn, edges: columnEdges) }
                .statusBar(Self.statusLine(t))
                .frame(maxHeight: .infinity)
        } else {
            ProgressView("Opening the Transcript…").frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

extension PlayerView {
    /// What the transcript's status bar says: what went wrong; else how far
    /// it's made, a track's progress beside it holding the bar shown while
    /// one's transcribed; nothing while the spinner says it, as words are
    /// awaited.
    static func statusLine(_ t: OpenTranscript) -> StatusLine {
        guard !t.waiting, !t.status.isEmpty else { return StatusLine() }
        switch t.saying {
        case .trouble: return StatusLine(problem: t.status)
        case .progress: return StatusLine(rest: t.status, activity: t.progress.map { StatusActivity("", progress: $0) })
        }
    }
}

/// AirPlay's route picker, for the player's output.
private struct RoutePicker: NSViewRepresentable {
    let player: Player

    func makeNSView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView()
        v.player = player.output
        v.isRoutePickerButtonBordered = false
        return v
    }

    func updateNSView(_ view: AVRoutePickerView, context: Context) {}
}

/// View › Keep Player on Top: the player's window floating over other
/// apps' windows, checked while it does; off by default, kept.
struct KeepPlayerOnTopCommand: View {
    let model: Model
    @AppStorage(PlayerWindow.onTopKey) private var onTop = false

    var body: some View {
        Toggle("Keep Player on Top", isOn: Binding(get: { onTop }, set: {
            onTop = $0
            model.playerWindow?.keepOnTop($0)
        }))
    }
}

/// Window › Player (⌘1), bringing the player's window forward.
struct PlayerWindowItem: View {
    let model: Model

    var body: some View {
        Button("Player") { model.playerWindow?.show() }
            .keyboardShortcut("1")
    }
}

/// Window › Library (⌘2), opening the library's window or bringing it
/// forward (SwiftUI's `Window` scene adds no item of its own here).
struct LibraryWindowItem: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button(LibraryWindow.title) { openWindow(id: LibraryWindow.id) }
            .keyboardShortcut("2")
    }
}

/// The library's window, opened or brought forward from outside a scene's
/// views (the player's panel, the app's delegate, the model) by choosing
/// Window › Library, as only a scene's views can ask SwiftUI to open one.
@MainActor
enum LibraryWindow {
    static let id = "library"
    static let title = "Library"

    static func open() {
        NSApp.activate()
        guard let item = NSApp.mainMenu?.items.lazy.compactMap(\.submenu).flatMap(\.items).first(where: { $0.title == title && $0.keyEquivalent == "2" }),
              let menu = item.menu else { return }
        menu.performActionForItem(at: menu.index(of: item))
    }
}
#endif
