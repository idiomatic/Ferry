import SwiftUI
#if os(macOS)
import AppKit
#endif

// An item's page (the Mac's inspector, a book's page), alike in every app:
// its cover centered, its name in Title bold with what names it further in
// secondary lines beneath, and its marks (the lists star, the finished
// circle, the app's download) at the name's trailing edge, quieter than
// Play.

/// An item's page's heading: `title`, then `lines` (a year; "by …"),
/// each in secondary text and each `OneLine`, and `marks` at the title's
/// trailing edge, whole.
public struct PageHeading<Marks: View>: View {
    let title: String
    let lines: [String]
    let marks: Marks

    public init(_ title: String, lines: [String], @ViewBuilder marks: () -> Marks) {
        self.title = title
        self.lines = lines
        self.marks = marks()
    }

    public var body: some View {
        // The marks beside the title alone, so the lines below it take
        // the page's whole width: beside it while it fits whole on one
        // line; else on a line of their own below it, the title the whole
        // width, wrapped by words to three lines and only then cut, as a
        // name is what the page is (a narrow inspector cut even a one-word
        // name to its first letters beside them).
        VStack(alignment: .leading, spacing: 2) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(title).font(.title.bold()).fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 0)
                    markRow
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.title.bold())
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                        #if os(macOS)
                        .help(title)
                        #endif
                    markRow
                }
            }
            ForEach(Array(lines.filter { !$0.isEmpty }.enumerated()), id: \.offset) { _, line in
                OneLine(line).foregroundStyle(.secondary)
            }
        }
    }
}

extension PageHeading {
    /// The marks in a row, as symbols.
    private var markRow: some View {
        HStack(spacing: 10) { marks }
            #if !os(tvOS)
            .buttonStyle(.borderless)
            #endif
            .foregroundStyle(.secondary)
            .labelStyle(.iconOnly)
            .fixedSize()
    }
}

extension PageHeading where Marks == EmptyView {
    public init(_ title: String, lines: [String]) {
        self.init(title, lines: lines) { EmptyView() }
    }
}

/// A page's line of text (a name, a details line) on the Mac: on one
/// line, cut short with "…" where its column is too narrow, its whole as
/// help only then, as help says only what can't be seen; so a narrow
/// inspector shortens its lines rather than wrapping them, and nothing
/// below moves as it's resized. Elsewhere, where there's no pointer to
/// show help, it wraps, whole. Its font and style are its caller's.
public struct OneLine: View {
    let text: Text
    let whole: String

    public init(_ string: String) {
        self.init(Text(string), whole: string)
    }

    /// `text`, styled in parts, whose words are `whole`.
    public init(_ text: Text, whole: String) {
        self.text = text
        self.whole = whole
    }

    public var body: some View {
        #if os(macOS)
        ViewThatFits(in: .horizontal) {
            text.fixedSize(horizontal: true, vertical: false)
            text.lineLimit(1).help(whole)
        }
        #else
        text
        #endif
    }
}

/// An item's lists, as a menu: its star yellow and filled while it's on
/// any (`on`, their names, its help), hollow otherwise; named
/// Lists whatever it's on, so nothing beside it moves. `items`, the app's
/// own menu of its lists.
public struct ListsStar<Items: View>: View {
    let on: [String]
    let items: Items

    public init(on: [String], @ViewBuilder items: () -> Items) {
        self.on = on
        self.items = items()
    }

    public var body: some View {
        Menu {
            items
        } label: {
            Label {
                Text("Lists")
            } icon: {
                if on.isEmpty {
                    Image(systemName: "star")
                } else {
                    #if os(macOS)
                    // Colored in the image itself, as a menu's label on
                    // macOS is drawn as a template, ignoring its style.
                    Image(nsImage: NSImage(systemSymbolName: "star.fill", accessibilityDescription: nil)!
                        .withSymbolConfiguration(.init(paletteColors: [.systemYellow]))!)
                    #else
                    Image(systemName: "star.fill").foregroundStyle(.yellow)
                    #endif
                }
            }
        }
        .help(on.isEmpty ? "Add to a list" : "On " + on.joined(separator: ", "))
    }
}

/// What finishing an item is called ("Watched", "Unwatched").
public struct FinishedWords: Sendable {
    public var finished: String
    public var unfinished: String

    public init(finished: String, unfinished: String) {
        self.finished = finished
        self.unfinished = unfinished
    }
}

/// A status that pressing toggles: whether an item's finished, a green
/// check (the finished mark) once it is, a hollow circle before.
public struct FinishedToggle: View {
    let finished: Bool
    let words: FinishedWords
    let toggle: () -> Void

    public init(finished: Bool, words: FinishedWords, toggle: @escaping () -> Void) {
        self.finished = finished
        self.words = words
        self.toggle = toggle
    }

    public var body: some View {
        Button(action: toggle) {
            Label {
                Text(finished ? words.finished : words.unfinished)
            } icon: {
                Image(systemName: finished ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(finished ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary))
            }
        }
        .help("Mark as \((finished ? words.unfinished : words.finished).lowercased())")
    }
}

extension View {
    /// An item's cover on its page, of `aspect` (width over height): as
    /// wide as its page allows (`pageCoverWidth(inset:)`), at most
    /// `PageCover.height` tall, centered, rounded and shadowed.
    public func pageCover(aspect: CGFloat) -> some View {
        modifier(PageCoverFrame(aspect: aspect))
    }

    /// On a page's scroll view: its covers sized from the scroll view's own
    /// width, less `inset` (its content's padding, both sides together)
    /// and a scroller's width, whether one shows or not. Sized from the
    /// column the scroller leaves instead, a cover would shrink as the
    /// scroller appears, the content shorten until nothing scrolls, the
    /// scroller hide, and the cover grow again, flipping with each redraw.
    public func pageCoverWidth(inset: CGFloat) -> some View {
        modifier(PageCoverWidth(inset: inset))
    }
}

public enum PageCover {
    /// The tallest a page's cover is, leaving room for what's below it.
    public static let height: CGFloat = 340

    /// What a page leaves for a vertical scroller, shown or not: a
    /// regular legacy scroller's width on the Mac (overlay scrollers take
    /// none, but the person may choose Always); none elsewhere. AppKit's
    /// own, so read on the main actor, as views are drawn.
    @MainActor public static var scroller: CGFloat {
        #if os(macOS)
        NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy)
        #else
        0
        #endif
    }

    /// A cover's size, of `aspect`, in `width`: as wide as it, at most
    /// `height` tall.
    public static func size(aspect: CGFloat, width: CGFloat) -> CGSize {
        let h = max(0, min(height, width / aspect))
        return CGSize(width: h * aspect, height: h)
    }
}

private struct PageCoverWidthKey: EnvironmentKey {
    static let defaultValue: CGFloat? = nil
}

extension EnvironmentValues {
    /// The width a page's cover may take, set by `pageCoverWidth(inset:)`;
    /// nil, unset, its column's.
    var pageCoverWidth: CGFloat? {
        get { self[PageCoverWidthKey.self] }
        set { self[PageCoverWidthKey.self] = newValue }
    }
}

private struct PageCoverWidth: ViewModifier {
    let inset: CGFloat
    @State private var width: CGFloat?

    func body(content: Content) -> some View {
        content
            .environment(\.pageCoverWidth, width.map { $0 - inset - PageCover.scroller })
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }
}

private struct PageCoverFrame: ViewModifier {
    let aspect: CGFloat
    @Environment(\.pageCoverWidth) private var available

    func body(content: Content) -> some View {
        let cover = Color.clear
            .aspectRatio(aspect, contentMode: .fit)
            .overlay { content }
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .shadow(color: .black.opacity(0.2), radius: 6, y: 3)
        if let available {
            let size = PageCover.size(aspect: aspect, width: available)
            // Its least width none, so a cover sized from its page's width
            // never holds the page at it (a square one kept its inspector
            // from narrowing).
            cover
                .frame(width: size.width, height: size.height)
                .frame(minWidth: 0, maxWidth: .infinity)
        } else {
            cover
                .frame(maxHeight: PageCover.height)
                .frame(maxWidth: .infinity)
        }
    }
}

/// An item's length, in hours and minutes ("11h 15m", "44m"), not a
/// clock's time; under a minute, its seconds ("40s"); each truncated, so
/// 59,999 ms is "59s" and 3,599,999 ms "59m", never "60s" or "60m"; in
/// `locale`'s narrow units, the person's own by default.
public enum ItemLength {
    public static func string(ms: Int64, locale: Locale = .current) -> String? {
        guard ms > 0 else { return nil }
        let style = { (units: Set<Duration.UnitsFormatStyle.Unit>) in
            Duration.UnitsFormatStyle(allowedUnits: units, width: .narrow).locale(locale)
        }
        if ms < 60_000 { return Duration.seconds(ms / 1_000).formatted(style([.seconds])) }
        return Duration.seconds(ms / 60_000 * 60).formatted(style([.hours, .minutes]))
    }
}
