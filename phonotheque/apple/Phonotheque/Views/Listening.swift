// The player's parts for listening, by the chapter, which each player lays
// out: the controls' buttons, the chapter playing (or why not), the book's
// gauge (its place in the book, a segment a chapter, split by gaps, a click
// going to a chapter's start), the chapter's slider, the chapter's and the
// book's time left at the speed playing, and the speed, sleep, and chapters
// menus, and the transcript's button.

import SwiftUI

/// The controls, each a coarse, safe move.
enum Control {
    case previousChapter, back, playPause, ahead, nextChapter

    /// Its symbol, as `player` is.
    @MainActor func symbol(_ player: Player) -> String {
        switch self {
        case .previousChapter: "backward.end"
        case .back: "gobackward.15"
        case .playPause: player.playing ? "pause.fill" : "play.fill"
        case .ahead: "goforward.30"
        case .nextChapter: "forward.end"
        }
    }

    /// Its name, its tooltip and VoiceOver's label.
    @MainActor func name(_ player: Player) -> String {
        switch self {
        case .previousChapter: "Previous Chapter"
        case .back: "Back 15 Seconds"
        case .playPause: player.playing ? "Pause" : "Play"
        case .ahead: "Ahead 30 Seconds"
        case .nextChapter: "Next Chapter"
        }
    }

    @MainActor func act(_ player: Player) {
        switch self {
        case .previousChapter: player.previousChapter()
        case .back: player.skip(-15)
        case .playPause: player.toggle()
        case .ahead: player.skip(30)
        case .nextChapter: player.nextChapter()
        }
    }
}

/// A control's button, its symbol styled by `label` (sized as its player
/// lays it out), named.
struct ControlButton<Label: View>: View {
    let control: Control
    let player: Player
    let label: (Image) -> Label

    init(_ control: Control, _ player: Player, @ViewBuilder label: @escaping (Image) -> Label) {
        self.control = control
        self.player = player
        self.label = label
    }

    var body: some View {
        Button { control.act(player) } label: { label(Image(systemName: control.symbol(player))) }
            .help(control.name(player))
            .accessibilityLabel(control.name(player))
    }
}

extension ControlButton where Label == Image {
    init(_ control: Control, _ player: Player) {
        self.init(control, player) { $0 }
    }
}

/// The chapter playing, or in its place why it isn't playing as asked (no
/// copy answering) and what to do, its whole in the help, with a warning,
/// in one line, so nothing moves: the warning's symbol in its own colors
/// (yellow, its mark black), as the system's, the words in the primary
/// color, as orange text falls short of 4.5:1 on a light background.
struct ChapterOrTrouble: View {
    let player: Player

    var body: some View {
        if let trouble = player.trouble {
            Text("\(Image(systemName: "exclamationmark.triangle.fill")) \(trouble)")
                .font(.caption).foregroundStyle(.primary).lineLimit(1)
                .symbolRenderingMode(.multicolor)
        } else {
            Text(player.chapter?.title ?? " ").font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
    }
}

/// The transcript's button: opening it, or closing it; off, saying why,
/// for a book without one where it can't be made.
struct TranscriptButton: View {
    @Environment(Model.self) private var model

    var body: some View {
        // Music's Lyrics and Podcasts' Transcript: a quote bubble, filled and
        // in the accent color while it shows, as a toggle shows it's on.
        Button { model.toggleTranscript() } label: {
            Image(systemName: model.showingTranscript ? "quote.bubble.fill" : "quote.bubble")
                .foregroundStyle(model.showingTranscript ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
        }
        .disabled(!model.hasTranscript)
        .help(model.transcriptUnavailable ?? "Transcript")
        .accessibilityLabel("Transcript")
    }
}

extension View {
    /// The transcript's text fading out over its view's top and bottom
    /// 32 points, as Music's lyrics do, so lines go rather than being cut;
    /// on the Mac, not its scroller, at the trailing edge, which stays whole.
    func transcriptFade() -> some View {
        mask {
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                        .frame(height: TranscriptFade.height)
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                        .frame(height: TranscriptFade.height)
                }
                #if os(macOS)
                Color.black.frame(width: NSScroller.scrollerWidth(for: .regular, scrollerStyle: NSScroller.preferredScrollerStyle))
                #endif
            }
        }
    }
}

/// The transcript's fade's height, at its top and its bottom.
enum TranscriptFade {
    static let height: CGFloat = 32
}

/// Time as a person waits it: "6 h 12 m", "8 m", "40 s".
func remaining(_ ms: Int64) -> String {
    let s = max(0, ms) / 1000
    if s >= 3600 { return "\(s / 3600) h \(s % 3600 / 60) m" }
    if s >= 60 { return "\(s / 60) m" }
    return "\(s) s"
}

/// Time left, `ms` at the speed playing, as a clock counting down
/// ("−8:41").
private func timeLeft(_ ms: Int64, at speed: Float) -> String {
    "−\(clock(Int64(Double(ms) / Double(max(speed, 0.1)))))"
}

/// The book's gauge: a line its player's width, filled to the place, a
/// 1-point gap at each chapter's start, each chapter's segment at least 2
/// points (none where too many chapters for that), the gaps' width taken
/// out before the chapters share the rest (GaugeLayout); hovering
/// naming the chapter under the pointer and its start, just above it; a
/// click going to that chapter's start, never mid-chapter.
struct BookGauge: View {
    let player: Player
    let playable: Playable
    /// The line's thickness: the chapter slider's track's beside it, unless
    /// given (the iPhone's mini player's 2, with no slider beside it); its hit
    /// area taller, for the pointer.
    var thickness: CGFloat = Self.track
    @State private var hover: (x: CGFloat, chapter: Int)?
    /// The hover's label's width, as it's laid out.
    @State private var labelWidth: CGFloat = 0
    /// Its height, its hit area's.
    static let height: CGFloat = 9

    #if os(macOS)
    /// The small slider's track's thickness, as AppKit gives it (4 points on
    /// macOS 27).
    static let track: CGFloat = {
        let slider = NSSlider()
        slider.controlSize = .small
        return (slider.cell as? NSSliderCell)?.barRect(flipped: true).height ?? 4
    }()
    /// The slider's track's unfilled part's color.
    static let unfilled = Color(nsColor: .quaternaryLabelColor)
    #else
    /// The slider's track's thickness, as UIKit gives it (6 points on iOS 26).
    static let track: CGFloat = UISlider().trackRect(forBounds: CGRect(x: 0, y: 0, width: 100, height: 34)).height
    /// The slider's track's unfilled part's color, black or white at 10%, as
    /// measured on iOS 26 (no system color is).
    static let unfilled = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? .white.withAlphaComponent(0.1) : .black.withAlphaComponent(0.1) })
    #endif

    /// Where the hover's label, `label` wide, is centered for the pointer
    /// at `pointer` on a gauge `width` wide: on the pointer in the middle,
    /// sliding across it toward either end, its left edge at the pointer at
    /// the left end and its right at the right, so it follows the pointer
    /// all the way and never runs past the gauge.
    static func labelCenter(pointer: CGFloat, label: CGFloat, width: CGFloat) -> CGFloat {
        guard width > 0 else { return pointer }
        let x = min(max(pointer, 0), width)
        return x + label / 2 * (1 - 2 * x / width)
    }

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let total = Double(max(1, playable.durationMs))
            let layout = GaugeLayout(width: width, durationMs: playable.durationMs, starts: playable.chapters.map(\.startMs))
            ZStack(alignment: .topLeading) {
                Canvas { context, size in
                    let y = (size.height - thickness) / 2
                    let line = CGRect(x: 0, y: y, width: size.width, height: thickness)
                    // Its ends round, as the slider's track's.
                    context.clip(to: Path(roundedRect: line, cornerRadius: thickness / 2))
                    context.fill(Path(line), with: .color(Self.unfilled))
                    context.fill(Path(CGRect(x: 0, y: y, width: layout.x(player.positionMs), height: thickness)), with: .color(.accentColor))
                    // The gaps cut out of the line and its fill.
                    context.blendMode = .destinationOut
                    for g in layout.gaps {
                        context.fill(Path(CGRect(x: g, y: y - 1, width: GaugeLayout.gap, height: thickness + 2)), with: .color(.black))
                    }
                }
                if let hover, let c = playable.chapters[safe: hover.chapter] {
                    Text("\(c.title) · \(clock(c.startMs))")
                        .font(.caption).lineLimit(1)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        // Opaque, as a tooltip, over the text beneath it.
                        .background(.background, in: RoundedRectangle(cornerRadius: 4))
                        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(.separator))
                        .shadow(color: .black.opacity(0.2), radius: 3, y: 1)
                        .fixedSize()
                        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { labelWidth = $0 }
                        // Above the pointer, over the Mac player's title row (its
                        // capsule drawn beneath it), following it to either end.
                        .position(x: Self.labelCenter(pointer: hover.x, label: labelWidth, width: width), y: -12)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                if case .active(let p) = phase {
                    hover = (p.x, layout.chapter(at: p.x))
                } else {
                    hover = nil
                }
            }
            .onTapGesture { p in
                player.play(chapter: layout.chapter(at: p.x))
            }
            .accessibilityElement()
            .accessibilityLabel("Book")
            .accessibilityValue("\(Int(Double(player.positionMs) / total * 100)) percent")
        }
        .frame(height: Self.height)
    }

}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

/// The chapter playing's slider: its span alone, so a point is seconds, not
/// minutes; moved, `scrubbing` holds where it's dragged to until it's let
/// go, so times shown with it follow it. Its help says how far into the
/// chapter it is.
struct ChapterScrubber: View {
    let player: Player
    let playable: Playable
    @Binding var scrubbing: Double?

    var body: some View {
        let span = player.chapterSpan ?? (0, playable.durationMs)
        let at = scrubbing.map { Int64($0) } ?? player.positionMs
        Slider(value: Binding(
            get: { scrubbing ?? Double(min(max(player.positionMs, span.start), span.end)) },
            set: { scrubbing = $0 }
        ), in: Double(span.start)...Double(max(span.start + 1, span.end))) { editing in
            if !editing, let s = scrubbing {
                player.seek(to: Int64(s))
                scrubbing = nil
            }
        }
        .controlSize(.small)
        .help("\(clock(at - span.start)) into the chapter, of \(clock(span.end - span.start))")
        .accessibilityLabel("Chapter")
    }
}

/// The chapter's time left, at the speed playing ("−8:41"), where the
/// slider's dragged to while it is.
struct ChapterTimeLeft: View {
    let player: Player
    let playable: Playable
    var scrubbing: Double?

    var body: some View {
        let span = player.chapterSpan ?? (0, playable.durationMs)
        let at = scrubbing.map { Int64($0) } ?? player.positionMs
        Text(timeLeft(span.end - at, at: player.speed))
            .font(.caption).monospacedDigit().foregroundStyle(.secondary)
            .help("Left in the chapter; \(clock(at - span.start)) into it")
            .accessibilityLabel("Left in the chapter")
    }
}

/// The iPhone's chapter slider: the slider, the full width, its time in
/// the chapter and left beneath it.
struct ChapterSlider: View {
    let player: Player
    let playable: Playable
    @State private var scrubbing: Double?

    var body: some View {
        let span = player.chapterSpan ?? (0, playable.durationMs)
        let at = scrubbing.map { Int64($0) } ?? player.positionMs
        VStack(spacing: 1) {
            ChapterScrubber(player: player, playable: playable, scrubbing: $scrubbing)
            HStack {
                Text(clock(at - span.start))
                Spacer()
                Text(timeLeft(span.end - at, at: player.speed)).help("Left in the chapter")
            }
            .font(.caption2).monospacedDigit().foregroundStyle(.secondary)
        }
    }
}

/// The book's time left, at the speed playing, as the chapter's is
/// written ("−12:53:07"); its help how far into the book it is.
struct BookTimeLeft: View {
    let player: Player
    let playable: Playable

    var body: some View {
        Text(timeLeft(playable.durationMs - player.positionMs, at: player.speed))
            .font(.caption).monospacedDigit().foregroundStyle(.secondary)
            .help("Left in the book; \(clock(player.positionMs)) into it, of \(clock(playable.durationMs))")
            .accessibilityLabel("Left in the book")
    }
}

/// The speed, as a menu of those offered.
struct SpeedMenu: View {
    let player: Player

    var body: some View {
        @Bindable var player = player
        Menu {
            Picker("Speed", selection: $player.speed) {
                ForEach([Float(0.8), 1, 1.25, 1.5, 1.75, 2, 2.5, 3], id: \.self) { Text("\($0, specifier: "%g")×").tag($0) }
            }
        } label: {
            Text("\(player.speed, specifier: "%g")×").monospacedDigit()
        }
        .fixedSize()
        .help("Speed")
    }
}

/// The sleep timer: minutes, or the chapter's end; Off. Its symbol filled,
/// and its time left, while it's set.
struct SleepMenu: View {
    let player: Player

    var body: some View {
        Menu {
            ForEach([5, 10, 15, 30, 45, 60], id: \.self) { m in
                Toggle("\(m) Minutes", isOn: Binding(
                    get: { if case .at(_, let minutes)? = player.sleep { minutes == m } else { false } },
                    set: { on in player.sleep(on ? .at(Date().addingTimeInterval(Double(m) * 60), minutes: m) : nil) }))
            }
            Toggle("End of Chapter", isOn: Binding(
                get: { player.sleep == .chapterEnd },
                set: { player.sleep($0 ? .chapterEnd : nil) }))
            Divider()
            Button("Off") { player.sleep(nil) }.disabled(player.sleep == nil)
        } label: {
            if let left = player.sleepLeftMs {
                Label(remaining(left), systemImage: "moon.zzz.fill").labelStyle(.titleAndIcon).monospacedDigit()
            } else {
                Label("Sleep", systemImage: "moon.zzz").labelStyle(.iconOnly)
            }
        }
        .fixedSize()
        .help(player.sleep == nil ? "Sleep timer" : "Sleep timer: \(remaining(player.sleepLeftMs ?? 0)) left")
    }
}

/// The book's chapters, the one playing checked; choosing one goes to its
/// start. Titled, its label the chapter playing's name, in the font and
/// style around it (the iPhone's full player's, over its slider; the Mac's
/// player's, over its own); else a symbol.
struct ChaptersMenu: View {
    let player: Player
    let playable: Playable
    var titled = false

    var body: some View {
        Menu {
            Picker("Chapters", selection: Binding(
                get: { player.chapterIndex ?? 0 },
                set: { player.play(chapter: $0) })) {
                ForEach(playable.chapters.indices, id: \.self) { i in
                    Text(playable.chapters[i].title).tag(i)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            if titled {
                HStack(spacing: 3) {
                    Text(player.chapter?.title ?? playable.book.name).lineLimit(1)
                    #if os(macOS)
                    // Its chevron, as a plain button's menu shows none.
                    Image(systemName: "chevron.down").imageScale(.small).fontWeight(.semibold)
                    #endif
                }
            } else {
                Label("Chapters", systemImage: "list.bullet").labelStyle(.iconOnly)
            }
        }
        .chaptersMenuStyle(titled: titled)
        .fixedSize(horizontal: !titled, vertical: true)
        .help(titled ? (player.chapter?.title ?? "") : "Chapters")
        .disabled(playable.chapters.count < 2)
    }
}

private extension View {
    /// A titled chapters menu's label drawn as SwiftUI's, in the font and
    /// style around it, on the Mac, whose borderless menu draws its label
    /// in its own font; else borderless.
    @ViewBuilder func chaptersMenuStyle(titled: Bool) -> some View {
        #if os(macOS)
        if titled {
            menuStyle(.button).buttonStyle(.plain)
        } else {
            menuStyle(.borderlessButton)
        }
        #else
        menuStyle(.borderlessButton)
        #endif
    }
}

/// Where the transcript's text is in its view: its text's left and right,
/// the width it's centered in (the view's less its scroller), and the
/// container's line padding between a column's edge and its text.
struct TranscriptColumnEdges: Equatable {
    let left: CGFloat
    let right: CGFloat
    let width: CGFloat
    let padding: CGFloat
}

#if os(macOS)
/// The transcript's column's edges, dragged to set its width (a
/// double-click restoring the standard): between 360 points and what
/// leaves the least margins, centered, so dragging either moves both. Each
/// is 20 points wide to grab, out in the margin, its hairline 4 points
/// outside the text, drawn where the text view says its text is; hovering
/// or dragging either shows both, a hairline and a grip.
struct TranscriptColumn: View {
    @Binding var width: Double
    let edges: TranscriptColumnEdges?
    static let standard: Double = 640
    static let least: Double = 360
    /// The least margin either side: 16 points to the text, less the text
    /// view's 5-point line padding, so the text lines up with the player's
    /// own 16-point edges (its cover's left, its times' right). An edge's
    /// grab area lies outside the text, so at the least it runs past the
    /// window's edge, never over the text.
    static let margin: Double = 11
    /// How wide an edge is to grab, and how far its hairline is from the
    /// text.
    static let grab: CGFloat = 20
    static let outside: CGFloat = 4
    @State private var hovering = false
    /// Whether an edge is being dragged: the player's, which tells the
    /// text view beneath, so the cursor stays across till it's let go.
    @Binding var dragging: Bool

    /// Each margin, of the column `column` wide centered in `width`: what
    /// it leaves, `margin` at least. The text view's (TranscriptView.swift)
    /// and the edges' alike, so an edge is drawn where the text is as it's
    /// dragged, not once the text view's said so after.
    static func side(in width: CGFloat, column: Double) -> CGFloat {
        max(CGFloat(margin), (width - CGFloat(column)) / 2).rounded()
    }

    /// How wide an edge is to grab, its margin `side` wide and the text
    /// `padding` inside it: from the view's edge to the hairline, `grab` at
    /// most, so it narrows with the window, never past the view's edge nor
    /// over the scroller; and, the margins at their least (the text as wide
    /// as the view allows), none, the edges not grabbed.
    static func grabWidth(side: CGFloat, padding: CGFloat) -> CGFloat {
        side <= CGFloat(margin) ? 0 : min(grab, max(0, side + padding - outside))
    }

    /// The margin at which an edge's grab area is whole, running from the
    /// view's edge to its hairline: the least a drag leaves.
    static func wholeGrab(padding: CGFloat) -> CGFloat {
        max(CGFloat(margin) + 1, grab + outside - padding)
    }

    /// Where each edge is grabbed, across: wholly in the margin, beside
    /// the text, its hairline `outside` from it; none at the least
    /// margins. The edges' and the text view's cursor alike.
    static func grips(_ edges: TranscriptColumnEdges) -> [ClosedRange<CGFloat>] {
        let wide = grabWidth(side: edges.left - edges.padding, padding: edges.padding)
        guard wide > 0 else { return [] }
        return [(edges.left - outside - wide)...(edges.left - outside), (edges.right + outside)...(edges.right + outside + wide)]
    }

    var body: some View {
        if let edges {
            GeometryReader { geo in
                // Where the text is at the width being set, as the text view
                // lays it out: its margin, then its line padding.
                let margin = Self.side(in: edges.width, column: width)
                let left = margin + edges.padding, right = edges.width - margin - edges.padding
                let center = (left + right) / 2
                let wide = Self.grabWidth(side: margin, padding: edges.padding)
                // Dragged no wider than leaves each edge its whole grab
                // area, from the view's edge to its hairline, so an edge
                // never shrinks away under the pointer.
                let most = max(Self.least, Double(edges.width - 2 * Self.wholeGrab(padding: edges.padding)))
                let lit = hovering || dragging
                // None at the least margins: the text as wide as it goes.
                if wide > 0 { ForEach([-1.0, 1.0], id: \.self) { side in
                    let line = side < 0 ? left - Self.outside : right + Self.outside
                    ZStack(alignment: side < 0 ? .trailing : .leading) {
                        Rectangle()
                            .fill(Color(nsColor: .separatorColor))
                            .frame(width: 1)
                        Capsule()
                            .fill(Color(nsColor: .tertiaryLabelColor))
                            .frame(width: min(4, wide), height: 36)
                            .frame(width: wide)
                    }
                    .frame(width: wide, alignment: side < 0 ? .trailing : .leading)
                    .opacity(lit ? 1 : 0)
                    .animation(.easeOut(duration: 0.15), value: lit)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    // The cursor's the text view's, beneath, which sets it over
                    // the whole transcript (TranscriptView.swift).
                    .onHover { hovering = $0 }
                    .gesture(DragGesture(coordinateSpace: .named("column"))
                        .onChanged { g in
                            dragging = true
                            // Centered: the text's half-width is the edge's
                            // distance from the middle, less the hairline's
                            // offset; the column, that and its padding.
                            let half = abs(g.location.x - center) - Self.outside
                            width = min(max(Double(2 * (half + edges.padding)), Self.least), most)
                        }
                        .onEnded { _ in dragging = false })
                    .onTapGesture(count: 2) { width = Self.standard }
                    // Wholly in the margin, its hairline at its inner side.
                    .position(x: line + side * wide / 2, y: geo.size.height / 2)
                    .help("Drag to set the column's width; double-click for the standard")
                    .accessibilityLabel("Column width")
                } }
            }
            .coordinateSpace(name: "column")
        }
    }
}
#endif
