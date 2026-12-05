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
/// each in secondary text, and `marks` at the title's trailing edge.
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
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.title.bold())
                ForEach(Array(lines.filter { !$0.isEmpty }.enumerated()), id: \.offset) { _, line in
                    Text(line).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            HStack(spacing: 10) { marks }
                #if !os(tvOS)
                .buttonStyle(.borderless)
                #endif
                .foregroundStyle(.secondary)
                .labelStyle(.iconOnly)
                .fixedSize()
        }
    }
}

extension PageHeading where Marks == EmptyView {
    public init(_ title: String, lines: [String]) {
        self.init(title, lines: lines) { EmptyView() }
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
    /// wide as its column allows, at most `PageCover.height` tall,
    /// centered, rounded and shadowed.
    public func pageCover(aspect: CGFloat) -> some View {
        Color.clear
            .aspectRatio(aspect, contentMode: .fit)
            .overlay { self }
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .shadow(color: .black.opacity(0.2), radius: 6, y: 3)
            .frame(maxHeight: PageCover.height)
            .frame(maxWidth: .infinity)
    }
}

public enum PageCover {
    /// The tallest a page's cover is, leaving room for what's below it.
    public static let height: CGFloat = 340
}

/// An item's length, in hours and minutes ("11h 15m", "44m"), not a
/// clock's time; under a minute, its seconds ("40s"); in the person's
/// locale's narrow units.
public enum ItemLength {
    public static func string(ms: Int64) -> String? {
        guard ms > 0 else { return nil }
        let units: Set<Duration.UnitsFormatStyle.Unit> = ms < 60_000 ? [.seconds] : [.hours, .minutes]
        return Duration.milliseconds(ms).formatted(.units(allowed: units, width: .narrow))
    }
}
