// The Mac's player, a window of its own beside the library's, as Music's
// MiniPlayer is: its title the book's, the transcript, speed, sleep, and
// AirPlay in its title bar; at its top the cover, as tall as what's beside
// it: the book's gauge, the chapter (its menu) and the book's time left,
// the chapter's slider, and the controls and the chapter's time left;
// below, the transcript, shown or
// hidden, the window growing to read in as it shows. An ordinary window: a
// click on it makes it key and the app active, as on any window, and acts
// at once (its first click not spent bringing it forward); the menus then
// act on it.

#if os(macOS)
import AppKit
import AVKit
import FerryKit
import SwiftUI

/// The player's window: AppKit's, made as it's first shown, its size in
/// each state (the transcript hidden or shown) kept across launches, and
/// whether it floats.
@MainActor
final class PlayerWindow: NSObject, NSWindowDelegate {
    /// View › Keep Player on Top, kept across launches.
    static let onTopKey = "playerOnTop"
    /// Whether the transcript's status bar shows, kept across launches.
    static let statusBarKey = "playerShowsStatusBar"
    /// Where each state's frame is kept.
    private static let frameKeys = (compact: "playerFrame", transcript: "playerFrameTranscript")
    /// The transcript's first size, and the top's first width. Its least
    /// size is its content's, as the hosting view sets it.
    private static let firstTranscript = NSSize(width: 560, height: 720)
    private static let firstWidth: CGFloat = 440

    private weak var model: Model?
    private var window: NSWindow?
    /// The top's height, as its view reports it, and the title bar's, as
    /// the content's under it: the whole window's while the transcript's
    /// hidden.
    private var top: CGFloat = 0
    /// Whether the transcript shows.
    private var transcript = false
    /// Set while the window's frame is set here, so it isn't kept as the
    /// person's.
    private var arranging = false
    private var title = "Not Playing"
    /// The title bar's height, and where its window buttons end: the
    /// title row's, which lies under it, level with the buttons.
    private(set) var titleBar = (height: CGFloat(52), buttonsStart: CGFloat(20), buttonsEnd: CGFloat(76), buttonsMid: CGFloat(26))

    init(model: Model) {
        self.model = model
    }

    var isVisible: Bool { window?.isVisible == true }

    /// Brings it forward, key, as a window's shown; the app's left active
    /// or not as it is (at a launch the system didn't activate, a login
    /// item's or `open -g`'s, it's in front of the app's windows, behind
    /// other apps', until the app's activated).
    func show() {
        (window ?? make()).makeKeyAndOrderFront(nil)
    }

    /// Floats it over other apps' windows, or not.
    func keepOnTop(_ on: Bool) {
        window?.level = on ? .floating : .normal
    }

    /// Its title, the book's, in its title bar (the chapter in the
    /// window, as its menu): kept, as its view tells it as it's first laid
    /// out, before the window's made.
    func titled(_ title: String) {
        self.title = title
        guard let window else { return }
        if window.title != title { window.title = title }
    }

    /// The transcript shown or hidden: the size kept for the state left,
    /// the other's taken up, the window's top edge where it was.
    func transcriptShown(_ shown: Bool) {
        guard shown != transcript else { return }
        keep()
        transcript = shown
        restore()
    }

    /// The title row double-clicked, as the title bar's would be: as the
    /// person's Desktop & Dock setting says (zoom, unless minimize or
    /// nothing).
    func titleBarDoubleClicked() {
        guard let window else { return }
        switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick").flatMap(DoubleClick.init(rawValue:)) {
        case .minimize: window.miniaturize(nil)
        case .none?: break
        case .maximize, .fill, nil: window.performZoom(nil)
        }
    }

    /// What double-clicking a title bar does, as the global domain's
    /// `AppleActionOnDoubleClick` says.
    private enum DoubleClick: String {
        case maximize = "Maximize"
        case fill = "Fill"
        case minimize = "Minimize"
        case none = "None"
    }

    /// The window buttons, hidden while the pointer's away.
    private static let buttons: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]

    /// How long the window buttons and the title row take to appear or go.
    static let revealSeconds = 0.5

    /// The window buttons shown, fading in, while the pointer's over the
    /// window, else hidden, as Music's MiniPlayer's are, key or not.
    func showWindowButtons(_ shown: Bool) {
        guard let window else { return }
        let buttons = Self.buttons.compactMap { window.standardWindowButton($0) }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Self.revealSeconds
            for button in buttons { button.animator().alphaValue = shown ? 1 : 0 }
        }
    }

    /// The top's height, as laid out: the window's least height, and its
    /// whole while the transcript's hidden.
    func topChanged(_ height: CGFloat) {
        let height = height.rounded(.up)
        guard height > 0, abs(height - top) >= 1 else { return }
        top = height
        fit()
    }

    private func make() -> NSWindow {
        let window = LeastTellingWindow(contentRect: NSRect(x: 0, y: 0, width: Self.firstWidth, height: 160),
                                        styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                        backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        // Its content under its title bar, which shows only its buttons: the
        // title row its view's (the book's title, cut short as it narrows,
        // and the transcript, speed, sleep, and AirPlay), as Music's
        // MiniPlayer has its buttons there; not toolbar items, which AppKit
        // put in the toolbar's overflow menu (») with room to spare, as it
        // keeps a title whole and room besides.
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        // An empty toolbar, so the bar's a toolbar's height, its buttons
        // inset and centered in it, as Music's MiniPlayer's are; nothing in
        // it to overflow.
        window.toolbar = NSToolbar(identifier: "player")
        window.toolbarStyle = .unified
        window.titlebarSeparatorStyle = .none
        window.layoutIfNeeded()
        // Where the buttons lie, from the window's top left.
        let frames = [NSWindow.ButtonType.closeButton, .zoomButton].map { window.standardWindowButton($0).map { $0.convert($0.bounds, to: nil) } }
        let barHeight = window.frame.height - window.contentLayoutRect.height
        titleBar = (barHeight,
                    frames[0]?.minX ?? 20,
                    frames[1]?.maxX ?? 76,
                    frames[1].map { window.frame.height - $0.midY } ?? barHeight / 2)
        // Hidden until the pointer's over it.
        for type in Self.buttons {
            window.standardWindowButton(type)?.alphaValue = 0
        }
        window.tabbingMode = .disallowed
        // No full screen, as Music's MiniPlayer has none: the green button
        // zooms (windowWillUseStandardFrame).
        window.collectionBehavior = [.fullScreenNone]
        // Window › Player stands for it, as Library for the library's,
        // which isn't listed either.
        window.isExcludedFromWindowsMenu = true
        window.level = UserDefaults.standard.bool(forKey: Self.onTopKey) ? .floating : .normal
        window.delegate = self
        // Fitted to its least as it changes, once the hosting view's done
        // setting it.
        window.leastChanged = { [weak self] in DispatchQueue.main.async { self?.fit() } }
        if let model {
            let host = PlayerHostingView(rootView: AnyView(PlayerView(window: self).environment(model)))
            // Its least size the content's, at its narrowest (the titles
            // truncated, the bars and the transcript's text narrowed, the
            // controls' rows at their own widths) and shortest (the top's
            // height, and the transcript's least beneath it while it
            // shows), so the window can't be made smaller than what it
            // shows, nor restored so; its size otherwise set here.
            host.sizingOptions = [.minSize]
            window.contentView = host
            transcript = model.showingTranscript
        }
        if let kept = UserDefaults.standard.string(forKey: frameKey).map(NSRectFromString), kept.width > 0 {
            window.setFrame(kept, display: false)
        } else {
            window.setContentSize(transcript ? Self.firstTranscript : NSSize(width: Self.firstWidth, height: max(top, 160)))
            window.center()
        }
        self.window = window
        titled(title)
        fit()
        return window
    }

    private var frameKey: String { transcript ? Self.frameKeys.transcript : Self.frameKeys.compact }

    /// Its size within the state's least and most, as it is.
    private func fit() {
        guard let window, top > 0 else { return }
        limit(window)
        resize(window, to: window.contentRect(forFrameRect: window.frame).size)
    }

    /// The height kept for the state it's in taken up (the first time, the
    /// transcript's first height), its width kept as it is, so showing or
    /// hiding the transcript only grows or shrinks it downward, the player
    /// above it unmoved; within its least and most.
    private func restore() {
        guard let window, top > 0 else { return }
        limit(window)
        let current = window.contentRect(forFrameRect: window.frame).size
        let kept = UserDefaults.standard.string(forKey: frameKey).map(NSRectFromString).map { window.contentRect(forFrameRect: $0).size }
        let height = kept.flatMap { $0.height > 0 ? $0.height : nil } ?? (transcript ? Self.firstTranscript.height : current.height)
        resize(window, to: NSSize(width: current.width, height: height))
    }

    /// Its most size for the state it's in: the transcript hidden, the
    /// top's height alone. Its least is the content's (`sizingOptions`).
    private func limit(_ window: NSWindow) {
        let most = CGFloat.greatestFiniteMagnitude
        window.contentMaxSize = NSSize(width: most, height: transcript ? most : top)
    }

    /// Its content made `size`, within its least and most, its top edge
    /// kept, unless that puts it past the screen's foot, where it's moved
    /// up, the whole on its screen; kept as the state's.
    private func resize(_ window: NSWindow, to size: NSSize) {
        var size = size
        if !transcript { size.height = top }
        size.width = max(size.width, window.contentMinSize.width)
        size.height = max(size.height, window.contentMinSize.height)
        let frame = window.frameRect(forContentRect: NSRect(origin: .zero, size: size))
        let old = window.frame
        guard abs(frame.width - old.width) >= 1 || abs(frame.height - old.height) >= 1 else { return }
        var new = NSRect(x: old.minX, y: old.maxY - frame.height, width: frame.width, height: frame.height)
        if let visible = (window.screen ?? NSScreen.main)?.visibleFrame {
            new.size.width = min(new.width, visible.width)
            new.size.height = min(new.height, visible.height)
            new.origin.x = min(max(new.minX, visible.minX), visible.maxX - new.width)
            new.origin.y = min(max(new.minY, visible.minY), visible.maxY - new.height)
        }
        arranging = true
        window.setFrame(new, display: true)
        arranging = false
        keep()
    }

    /// Keeps its frame as the state's it's in.
    private func keep() {
        guard let window, top > 0 else { return }
        UserDefaults.standard.set(NSStringFromRect(window.frame), forKey: frameKey)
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

    /// Key or not, for View › Show Status Bar, which acts on its bar while
    /// it's key (`PlayerStatusBarCommand`).
    func windowDidBecomeKey(_ notification: Notification) { model?.playerKey = true }
    func windowDidResignKey(_ notification: Notification) { model?.playerKey = false }
}

/// The player's window, telling as its least size changes: the hosting view
/// sets it once SwiftUI's laid the content out again, after the window's
/// been resized for the new state (the transcript hidden, its least still
/// the transcript's), and grows the window to it but never shrinks it.
private final class LeastTellingWindow: NSWindow {
    var leastChanged: (() -> Void)?

    override var contentMinSize: NSSize {
        didSet { if contentMinSize != oldValue { leastChanged?() } }
    }
}

/// The player's content: a click acts on its first, as a player's controls
/// do, while it brings the window forward.
private final class PlayerHostingView: NSHostingView<AnyView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// What the player's window shows: the player at its top, the transcript
/// below while it shows; with nothing loaded, saying so, and opening the
/// library.
private struct PlayerView: View {
    @Environment(Model.self) private var model
    let window: PlayerWindow
    /// The transcript's column's width, kept on this device.
    @AppStorage("transcriptColumn") private var transcriptColumn = TranscriptColumn.standard
    @AppStorage(TranscriptText.showsConfidenceKey) private var showsConfidence = TranscriptText.showsConfidenceByDefault
    /// Where the transcript's text is, as its view says.
    @State private var columnEdges: TranscriptColumnEdges?
    /// Whether the transcript's column's edge is being dragged.
    @State private var resizingColumn = false
    @State private var cover: PlatformImage?
    /// Whether the pointer's over the window: the window buttons and the
    /// title row's capsule shown, its title hidden, as Music's MiniPlayer
    /// shows its own only then, key or not.
    @State private var hovering = false
    /// Where the chapter's slider is dragged to, while it is.
    @State private var scrubbing: Double?
    /// The chapter's slider's height, as it's laid out.
    @State private var sliderHeight: CGFloat = 0
    /// Whether the transcript's status bar shows, as View › Show Status
    /// Bar sets it while this window's key, kept across launches.
    @AppStorage(PlayerWindow.statusBarKey) private var statusBarShown = StatusBar.shownAtFirst
    /// The transcript's least height, its status bar's included, so
    /// showing or hiding the bar never changes the window's least size.
    private static let transcriptHeight: CGFloat = 200

    var body: some View {
        VStack(spacing: 0) {
            top
                .fixedSize(horizontal: false, vertical: true)
                // Its height and the title bar's the window's least (and
                // whole while the transcript's hidden): it lies in one-line
                // rows, so its height doesn't follow the window's.
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { window.topChanged($0 + window.titleBar.height) }
                // The title row in the title bar above it, level with its
                // buttons, the content beneath it where SwiftUI puts it;
                // drawn behind the content, so the gauge's hover label shows
                // over its capsule (it overlaps nothing else, so its clicks
                // and drags still reach it).
                .background(alignment: .top) {
                    TitleRow(window: window, revealed: hovering).offset(y: -window.titleBar.height)
                }
            if model.showingTranscript, model.player?.playable != nil {
                Divider()
                transcript
                    .frame(minHeight: Self.transcriptHeight)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onChange(of: windowTitle, initial: true) { _, t in window.titled(t) }
        // Not withAnimation: an animated update the window's resized in
        // has the hosting view animate the window's size too, against
        // the resize, until AppKit gives up (an Update Constraints
        // exception); the title row animates its own change instead.
        .onHover { over in
            hovering = over
            window.showWindowButtons(over)
        }
    }

    /// The window's title: the book.
    private var windowTitle: String {
        model.player?.playable?.book.name ?? "Not Playing"
    }

    @ViewBuilder private var top: some View {
        if let player = model.player, let p = player.playable {
            VStack(alignment: .leading, spacing: 10) {
                CoverBeside(spacing: 12) {
                    // The book selected in the library, brought forward
                    // with the app, its page shown.
                    Button { model.showPlaying() } label: {
                        CoverView(image: cover, name: p.book.name)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Show in Library")
                    .accessibilityLabel("Show in Library")
                    VStack(alignment: .leading, spacing: 4) {
                        // Each bar with its time left beneath its end: the
                        // book's beside the chapter's menu (or why it isn't
                        // playing), heading the chapter's slider; the
                        // chapter's beside the controls.
                        BookGauge(player: player, playable: p)
                            // Its hover's label drawn over the lines below.
                            .zIndex(1)
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Group {
                                if player.trouble != nil {
                                    ChapterOrTrouble(player: player)
                                        .help(player.trouble ?? "")
                                } else {
                                    ChaptersMenu(player: player, playable: p, titled: true)
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            BookTimeLeft(player: player, playable: p)
                                .fixedSize()
                        }
                        ChapterScrubber(player: player, playable: p, scrubbing: $scrubbing)
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { sliderHeight = $0 }
                            .padding(.top, 4)
                        // The controls from the bars' start, making room
                        // for the chapter's time left at their end, at
                        // their top, so it's as far below the slider as the
                        // book's is below the gauge.
                        HStack(alignment: .top, spacing: 8) {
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
                            Spacer(minLength: 0)
                            ChapterTimeLeft(player: player, playable: p, scrubbing: scrubbing)
                                .fixedSize()
                                // Raised by the slider's height over the
                                // gauge's, halved, as each bar's middle is
                                // its line's.
                                .padding(.top, -max(0, sliderHeight - BookGauge.height) / 2)
                        }
                    }
                }
            }
            .buttonStyle(.borderless)
            // The cover as far from the window's side and bottom as the
            // title is from its side, 8 below the title row.
            .padding([.horizontal, .bottom], 16)
            // Right below the title row (the window buttons' row, twice
            // their middle, so they and the capsule are centered in it), not
            // below the toolbar's bar, which reaches lower.
            .padding(.top, -(window.titleBar.height - 2 * window.titleBar.buttonsMid))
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
    /// the person's, and its status in FerryKit's status bar below it while
    /// View › Show Status Bar has it shown (an empty strip with nothing to
    /// say), the text's fade ending above it.
    @ViewBuilder private var transcript: some View {
        if let t = model.transcript, let text = t.text, let player = model.player, t.key == player.playable?.book.key {
            TranscriptView(text: text, player: player, columnWidth: transcriptColumn, showsConfidence: showsConfidence, onColumn: { columnEdges = $0 }, resizingColumn: resizingColumn)
                .transcriptFade()
                .id(t.key)
                .waitingForWords(t.waiting, status: t.status, progress: t.progress)
                .overlay { TranscriptColumn(width: $transcriptColumn, edges: columnEdges, dragging: $resizingColumn) }
                .statusBar(Self.statusLine(t), shown: statusBarShown)
                .frame(maxHeight: .infinity)
        } else {
            ProgressView("Opening the Transcript…").frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

extension PlayerView {
    /// What the transcript's status bar says: what went wrong; else how far
    /// it's made, a track's progress beside it while one's transcribed;
    /// nothing while the spinner says it, as words are awaited.
    static func statusLine(_ t: OpenTranscript) -> StatusLine {
        guard !t.waiting, !t.status.isEmpty else { return StatusLine() }
        switch t.saying {
        case .trouble: return StatusLine(problem: t.status)
        case .progress: return StatusLine(rest: t.status, activity: t.progress.map { StatusActivity("", progress: $0) })
        }
    }
}

/// The title row, under the transparent title bar, level with its window
/// buttons, as Music's MiniPlayer's: while the pointer's away, the book's
/// title and its authors beneath as a caption, from the window's margin
/// (each cut short as the window narrows, their whole in their help); while it's over the window, key or not, the
/// window buttons and the transcript, speed, sleep, and AirPlay as one
/// capsule (the system's glass where there is one), as Music's lyrics,
/// queue, AirPlay, and volume, the title gone; nothing with nothing
/// loaded. Dragged, it moves the window; double-clicked, it acts as a title
/// bar does.
private struct TitleRow: View {
    @Environment(Model.self) private var model
    let window: PlayerWindow
    /// Whether the pointer's over the window, showing the buttons.
    let revealed: Bool
    /// The capsule's height, as Music's MiniPlayer's.
    static let capsule: CGFloat = 34

    /// The capsule's margin from the window's top and right edges, its
    /// middle the window buttons'.
    private var margin: CGFloat { max(4, window.titleBar.buttonsMid - Self.capsule / 2) }

    var body: some View {
        ZStack {
            if let player = model.player, let p = player.playable {
                // The title and its authors beneath as a caption, as
                // Music's song and artist, from the window's margin, while
                // the window buttons are hidden.
                VStack(alignment: .leading, spacing: 0) {
                    // The system's title-bar font, as a window's title.
                    Text(p.book.name).font(Font(NSFont.titleBarFont(ofSize: 0))).lineLimit(1)
                    if !p.book.authors.isEmpty {
                        Text(p.book.authors).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .help(p.book.authors.isEmpty ? p.book.name : "\(p.book.name), by \(p.book.authors)")
                .frame(maxWidth: .infinity, alignment: .leading)
                // From where the window buttons begin, centered on them.
                .padding(.leading, window.titleBar.buttonsStart)
                .padding(.trailing, margin)
                .frame(height: 2 * window.titleBar.buttonsMid)
                .frame(maxHeight: .infinity, alignment: .top)
                .opacity(revealed ? 0 : 1)
                HStack(spacing: 0) {
                    Spacer(minLength: 0)
                    HStack(spacing: 14) {
                        TranscriptButton()
                        SpeedMenu(player: player)
                        SleepMenu(player: player)
                        RoutePicker(player: player)
                            .frame(width: 22, height: 22)
                            .help("AirPlay")
                            .accessibilityLabel("AirPlay")
                    }
                    .buttonStyle(.borderless)
                    .menuStyle(.borderlessButton)
                    .padding(.horizontal, 12)
                    .frame(height: Self.capsule)
                    .capsuleBackground()
                    .fixedSize()
                }
                // Beside the window buttons, its least width the window's
                // in either state; centered on them, as far from the
                // window's right edge as from its top.
                .padding(.leading, window.titleBar.buttonsEnd + 14)
                .padding(.trailing, margin)
                .padding(.top, margin)
                .frame(maxHeight: .infinity, alignment: .top)
                .opacity(revealed ? 1 : 0)
                .allowsHitTesting(revealed)
            }
        }
        .animation(.easeInOut(duration: PlayerWindow.revealSeconds), value: revealed)
        .frame(maxWidth: .infinity)
        // The window buttons' row (twice their middle), not the toolbar's
        // whole bar, which reaches over the gauge below and would take its
        // clicks to drag the window.
        .frame(height: 2 * window.titleBar.buttonsMid)
        .contentShape(Rectangle())
        .gesture(WindowDragGesture())
        .onTapGesture(count: 2) { window.titleBarDoubleClicked() }
    }
}

private extension View {
    /// The system's glass in a capsule (macOS 26), else a material.
    @ViewBuilder func capsuleBackground() -> some View {
        if #available(macOS 26, *) {
            glassEffect(.regular, in: .capsule)
        } else {
            background(.regularMaterial, in: Capsule())
        }
    }
}

/// The player's cover beside its column (the titles, bars, and controls):
/// the cover square, as tall as the column, so it reaches from the title's
/// top to the row's foot; narrowed, as the window is, to `least` at the
/// least, centered beside the column, the column keeping its own least width, so the window narrows
/// as far as the column and the least cover allow.
private struct CoverBeside: Layout {
    var spacing: CGFloat

    /// The cover's side: the column's height, whatever the width.
    private func side(_ column: LayoutSubview) -> CGFloat {
        column.sizeThatFits(.unspecified).height
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard subviews.count == 2 else { return .zero }
        let column = subviews[1]
        let s = side(column)
        // Never narrower than the cover and the column's least, as the
        // window's least size is found by proposing none.
        let columnWidth = proposal.width.map { $0.isFinite ? max(0, $0 - s - spacing) : $0 }
        let c = column.sizeThatFits(ProposedViewSize(width: columnWidth, height: nil))
        let width = s + spacing + c.width
        return CGSize(width: proposal.width.flatMap { $0.isFinite ? max($0, width) : nil } ?? width,
                      height: max(s, c.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 2 else { return }
        let (cover, column) = (subviews[0], subviews[1])
        let s = side(column)
        cover.place(at: bounds.origin, proposal: ProposedViewSize(width: s, height: s))
        column.place(at: CGPoint(x: bounds.minX + s + spacing, y: bounds.minY),
                     proposal: ProposedViewSize(width: max(0, bounds.width - s - spacing), height: nil))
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

/// View › Show Status Bar or Hide Status Bar (⌘/), FerryKit's, acting on
/// the player's transcript's status bar while its window's key (an AppKit
/// window, so told here, its focused values not reaching the menu bar),
/// disabled while no transcript shows; else on the library's.
struct PlayerStatusBarCommand: View {
    let model: Model
    @AppStorage(PlayerWindow.statusBarKey) private var shown = StatusBar.shownAtFirst

    var body: some View {
        StatusBarCommand(appKitWindow: model.playerKey ? StatusBarToggle(shown: $shown, unavailable: model.showingTranscript && model.player?.playable != nil ? nil : "Shown with the transcript") : nil)
    }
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
/// views (the player's window, the app's delegate, the model) by choosing
/// Window › Library, as only a scene's views can ask SwiftUI to open one.
@MainActor
enum LibraryWindow {
    static let id = "library"
    static let title = "Library"

    static func open() {
        // Once the event that asked is done: asked by a click on the
        // player's cover, the player, key, would otherwise stay in front.
        DispatchQueue.main.async(execute: choose)
    }

    private static func choose() {
        NSApp.activate()
        guard let item = NSApp.mainMenu?.items.lazy.compactMap(\.submenu).flatMap(\.items).first(where: { $0.title == title && $0.keyEquivalent == "2" }),
              let menu = item.menu else { return }
        menu.performActionForItem(at: menu.index(of: item))
    }
}
#endif
