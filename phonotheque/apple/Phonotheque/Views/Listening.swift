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
    /// The line's thickness: 3 points on the Mac's player, 2 on the iPhone's mini
    /// player; its hit area taller, for the pointer.
    var thickness: CGFloat = 3
    @State private var hover: (x: CGFloat, chapter: Int)?

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let total = Double(max(1, playable.durationMs))
            let layout = GaugeLayout(width: width, durationMs: playable.durationMs, starts: playable.chapters.map(\.startMs))
            ZStack(alignment: .topLeading) {
                Canvas { context, size in
                    let y = (size.height - thickness) / 2
                    let line = CGRect(x: 0, y: y, width: size.width, height: thickness)
                    context.fill(Path(line), with: .color(.secondary.opacity(0.25)))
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
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 4))
                        .fixedSize()
                        // Above the pointer, kept within the gauge's width.
                        .position(x: min(max(hover.x, 110), max(110, width - 110)), y: -12)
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
        .frame(height: 9)
    }

}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

/// The chapter playing's slider: its span alone, so a point is seconds, not
/// minutes; its time in it and left (at the speed playing) beside it, in
/// one line (the Mac's player window), or beneath it (the
/// iPhone's full player).
struct ChapterSlider: View {
    let player: Player
    let playable: Playable
    /// Its times beside it, not beneath.
    var inline = false
    @State private var scrubbing: Double?

    var body: some View {
        let span = player.chapterSpan ?? (0, playable.durationMs)
        let at = scrubbing.map { Int64($0) } ?? player.positionMs
        let elapsed = Text(clock(at - span.start))
        let left = Text(timeLeft(span.end - at, at: player.speed))
        let slider = Slider(value: Binding(
            get: { scrubbing ?? Double(min(max(player.positionMs, span.start), span.end)) },
            set: { scrubbing = $0 }
        ), in: Double(span.start)...Double(max(span.start + 1, span.end))) { editing in
            if !editing, let s = scrubbing {
                player.seek(to: Int64(s))
                scrubbing = nil
            }
        }
        .controlSize(.small)
        .accessibilityLabel("Chapter")
        if inline {
            TimeGutters {
                elapsed.help("Into the chapter")
            } bar: {
                slider
            } left: {
                left.help("Left in the chapter")
            }
        } else {
            VStack(spacing: 1) {
                slider
                HStack {
                    elapsed
                    Spacer()
                    left.help("Left in the chapter")
                }
                .font(.caption2).monospacedDigit().foregroundStyle(.secondary)
            }
        }
    }
}

/// The gutters' widths, room for "12:53:07" and "−12:53:07" in the
/// caption's monospaced digits, and the space either side of the bar.
enum TimeGutter {
    static let elapsedWidth: CGFloat = 46
    static let leftWidth: CGFloat = 54
    static let spacing: CGFloat = 8
    /// Where the bar begins: titles above it, there, line up with it.
    static let barInset = elapsedWidth + spacing
    /// Where the bar ends, from the right.
    static let barTrailing = leftWidth + spacing
}

/// A bar with its times beside it, in gutters of fixed widths, so bars
/// laid out alike (the Mac's player's book gauge and chapter slider) line
/// up exactly, whatever their times say: the time into it, right-aligned,
/// to its left; the time left, left-aligned, to its right.
struct TimeGutters<Elapsed: View, Bar: View, Left: View>: View {
    @ViewBuilder let elapsed: Elapsed
    @ViewBuilder let bar: Bar
    @ViewBuilder let left: Left

    var body: some View {
        HStack(spacing: TimeGutter.spacing) {
            elapsed.frame(width: TimeGutter.elapsedWidth, alignment: .trailing)
            bar
            left.frame(width: TimeGutter.leftWidth, alignment: .leading)
        }
        .font(.caption).monospacedDigit().foregroundStyle(.secondary)
        .lineLimit(1)
    }
}

/// The book's time left, at the speed playing, as the chapter's is
/// written ("−12:53:07").
struct BookTimeLeft: View {
    let player: Player
    let playable: Playable

    var body: some View {
        Text(timeLeft(playable.durationMs - player.positionMs, at: player.speed))
            .font(.caption).monospacedDigit().foregroundStyle(.secondary)
            .help("Left in the book")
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
/// start. Titled, its label the chapter playing's name (the transcript's
/// header); else a symbol (the player's).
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
                Text(player.chapter?.title ?? playable.book.name).font(.headline).lineLimit(1)
            } else {
                Label("Chapters", systemImage: "list.bullet").labelStyle(.iconOnly)
            }
        }
        .menuStyle(.borderlessButton)
        .fixedSize(horizontal: !titled, vertical: true)
        .help(titled ? (player.chapter?.title ?? "") : "Chapters")
        .disabled(playable.chapters.count < 2)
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
    @State private var dragging = false

    /// Each margin, of the column `column` wide centered in `width`: what
    /// it leaves, `margin` at least. The text view's (TranscriptView.swift)
    /// and the edges' alike, so an edge is drawn where the text is as it's
    /// dragged, not once the text view's said so after.
    static func side(in width: CGFloat, column: Double) -> CGFloat {
        max(CGFloat(margin), (width - CGFloat(column)) / 2).rounded()
    }

    var body: some View {
        if let edges {
            GeometryReader { geo in
                // Where the text is at the width being set, as the text view
                // lays it out: its margin, then its line padding.
                let margin = Self.side(in: edges.width, column: width)
                let left = margin + edges.padding, right = edges.width - margin - edges.padding
                let center = (left + right) / 2
                let most = max(Self.least, Double(edges.width) - 2 * Self.margin)
                let lit = hovering || dragging
                ForEach([-1.0, 1.0], id: \.self) { side in
                    let line = side < 0 ? left - Self.outside : right + Self.outside
                    ZStack(alignment: side < 0 ? .trailing : .leading) {
                        Rectangle()
                            .fill(Color(nsColor: .separatorColor))
                            .frame(width: 1)
                        Capsule()
                            .fill(Color(nsColor: .tertiaryLabelColor))
                            .frame(width: 4, height: 36)
                            .frame(width: Self.grab)
                    }
                    .frame(width: Self.grab, alignment: side < 0 ? .trailing : .leading)
                    .opacity(lit ? 1 : 0)
                    .animation(.easeOut(duration: 0.15), value: lit)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .onHover { inside in
                        hovering = inside
                        if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
                    }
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
                    .position(x: line + side * Self.grab / 2, y: geo.size.height / 2)
                    .help("Drag to set the column's width; double-click for the standard")
                    .accessibilityLabel("Column width")
                }
            }
            .coordinateSpace(name: "column")
        }
    }
}
#endif
