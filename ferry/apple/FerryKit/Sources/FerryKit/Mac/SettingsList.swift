#if os(macOS)
import AppKit
import SwiftUI

// The Mac's Settings' lists, drawn as System Settings' Login Items draws
// its table: a `ListBox` of `selectableRow`s in a `SelectableList`, its
// `ListHeading` and `ListFooter` on bands.

/// A `ListBox`'s rows, as System Settings' Login Items' are: one selected
/// at a time, highlighted inset within it as `NSTableView`
/// highlights (accent while the list has focus in the key window, gray
/// otherwise); a click selects, arrow keys move, Delete removes. Its rows
/// are `selectableRow`s.
public struct SelectableList<ID: Hashable & Sendable, Rows: View>: View {
    @Binding var selection: ID?
    /// The rows' IDs in order, for the arrow keys.
    let order: [ID]
    let delete: (ID) -> Void
    /// What Return does to the selected row, as a double click does (a
    /// device's renaming, a source's sheet).
    var open: ((ID) -> Void)?
    let rows: Rows
    @FocusState private var focused: Bool
    @Environment(\.appearsActive) private var active

    public init(selection: Binding<ID?>, order: [ID], delete: @escaping (ID) -> Void, open: ((ID) -> Void)? = nil, @ViewBuilder rows: () -> Rows) {
        _selection = selection
        self.order = order
        self.delete = delete
        self.open = open
        self.rows = rows()
    }

    public var body: some View {
        VStack(spacing: 0) { rows }
            .environment(\.listSelection, ListSelection(
                selected: selection.map(AnyHashable.init),
                emphasized: focused && active,
                select: { id in
                    selection = id.base as? ID
                    focused = true
                }))
            .focusable()
            .focused($focused)
            .focusEffectDisabled()
            .onMoveCommand { direction in
                guard !order.isEmpty else { return }
                let at = selection.flatMap { order.firstIndex(of: $0) }
                switch direction {
                case .up: selection = order[max((at ?? order.count) - 1, 0)]
                case .down: selection = order[min((at ?? -1) + 1, order.count - 1)]
                default: break
                }
            }
            .onDeleteCommand { if let selection { delete(selection) } }
            .onKeyPress(.return) {
                guard let selection, let open else { return .ignored }
                open(selection)
                return .handled
            }
            .onExitCommand { selection = nil }
            // A selection whose row left (removed) is none.
            .onChange(of: order) { _, order in
                if let selection, !order.contains(selection) { self.selection = nil }
            }
    }
}

/// What a `SelectableList` tells its rows.
struct ListSelection {
    var selected: AnyHashable?
    var emphasized = false
    var select: (AnyHashable) -> Void = { _ in }
}

extension EnvironmentValues {
    @Entry var listSelection = ListSelection()
}

extension View {
    /// A row of a `SelectableList`, by its ID: a click selects it, a double
    /// click (if `open`) opens it, and selected, it's highlighted.
    public func selectableRow(_ id: some Hashable, open: (() -> Void)? = nil) -> some View {
        modifier(SelectableRow(id: AnyHashable(id), open: open))
    }

    /// A `ListBox` row's symbol in one width, whatever its own (a laptop's
    /// is wider than a phone's), so the rows' names line up, as an iOS list
    /// lines them up and a Mac form doesn't; at the column's start, where
    /// the heading's words and the foot's first symbol begin.
    public func listSymbol() -> some View {
        frame(width: 24, alignment: .leading)
    }
}

/// A `ListBox` row's `Label` (`.labelStyle(.listRow)`): its symbol centered
/// on its words, whatever their lines (a name, and its detail under it),
/// as Login Items centers its rows' icons, where `Label` aligns it with
/// their first line. Laid out as `Label` lays it out, its symbol's place
/// kept but drawn over it, so the words and the row's height stay where
/// they were (a form's `Label` pads its row, and spaces its words from
/// its symbol, unlike an `HStack`).
public struct ListRowLabelStyle: LabelStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        Label {
            configuration.title
        } icon: {
            configuration.icon.hidden()
        }
        .labelStyle(.automatic)
        .overlay(alignment: .leading) {
            configuration.icon.accessibilityHidden(true)
        }
    }
}

extension LabelStyle where Self == ListRowLabelStyle {
    public static var listRow: ListRowLabelStyle { ListRowLabelStyle() }
}

public struct SelectableRow: ViewModifier {
    /// Where a row's content starts and ends, in from the box's edges: its
    /// highlight's inset, then its padding, as Login Items' rows.
    public static let inset: CGFloat = 10
    let id: AnyHashable
    let open: (() -> Void)?
    @Environment(\.listSelection) private var list

    public func body(content: Content) -> some View {
        let selected = list.selected == id
        content
            .padding(.horizontal, 5)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            // White on the accent, as a table's selected row, every column's
            // words alike (as Finder's list draws them): its own, and, by
            // the prominence, those in `.listSecondary` and `.listTertiary`.
            .modifier(Emphasized(on: selected && list.emphasized))
            .environment(\.backgroundProminence, selected && list.emphasized ? .increased : .standard)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: 5)
                        .fill(Color(nsColor: list.emphasized ? .selectedContentBackgroundColor : .unemphasizedSelectedContentBackgroundColor))
                }
            }
            .padding(.horizontal, Self.inset - 5)
            .contentShape(Rectangle())
            .simultaneousGesture(TapGesture().onEnded { list.select(id) })
            .simultaneousGesture(TapGesture(count: 2).onEnded { open?() })
    }
}

/// White text on a selected row's accent, as `NSTableView` draws a
/// selected row's text; else the system's.
private struct Emphasized: ViewModifier {
    let on: Bool

    func body(content: Content) -> some View {
        if on {
            content.foregroundStyle(.white)
        } else {
            content
        }
    }
}

/// A row's quieter words and symbols (`.listSecondary`, `.listTertiary`):
/// the system's level, but white on a selected row's accent (an increased
/// background prominence), as `NSTableView` draws them. The system's own
/// `.secondary` there is the row's white at a lower opacity, which the
/// accent shows through as light blue, whatever levels the row sets.
public struct ListText: ShapeStyle {
    let level: HierarchicalShapeStyle

    public func resolve(in environment: EnvironmentValues) -> some ShapeStyle {
        environment.backgroundProminence == .increased ? AnyShapeStyle(Color.white) : AnyShapeStyle(level)
    }
}

extension ShapeStyle where Self == ListText {
    public static var listSecondary: ListText { ListText(level: .secondary) }
    public static var listTertiary: ListText { ListText(level: .tertiary) }
}

/// A list in its own grouped form section, drawn as System Settings'
/// Login Items draws its table: the column headings on a band, the rows
/// below (at least `minRowsHeight` tall, so the box doesn't jump as rows
/// come and go), and a bar of symbols on a band at its foot, each band
/// edge to edge under or over a hairline. Its section's only row.
public struct ListBox<Rows: View, Footer: View>: View {
    let heading: ListHeading
    let rows: Rows
    /// Its `ListFooter`.
    let footer: Footer

    public init(heading: ListHeading, @ViewBuilder rows: () -> Rows, @ViewBuilder footer: () -> Footer) {
        self.heading = heading
        self.rows = rows()
        self.footer = footer()
    }

    /// Login Items' table's, measured: its blank space under few rows.
    public static var minRowsHeight: CGFloat { 68 }

    /// The heading's and foot's bands, a shade over the box, as Login
    /// Items' (measured: #F2 on its #F8 in light mode).
    static var band: Color { .primary.opacity(0.04) }

    public var body: some View {
        VStack(spacing: 0) {
            heading
                .frame(height: 27)
                .frame(maxWidth: .infinity)
                .background(Self.band)
            Hairline()
            rows
                .padding(.vertical, 1)
                .frame(maxWidth: .infinity, minHeight: Self.minRowsHeight, alignment: .top)
            Hairline()
            footer
                .frame(height: 23)
                .frame(maxWidth: .infinity)
                .background(Self.band)
        }
        // To the section's edges and its rounded corners: macOS's grouped
        // form insets its rows by 10 points, ignoring `listRowInsets`.
        .clipShape(.rect(cornerRadius: Self.formInset, style: .continuous))
        .padding(-Self.formInset)
    }

    /// A grouped form's row's inset on every side, and its section's corner
    /// radius, as measured on macOS 27.
    private static var formInset: CGFloat { 10 }
}

/// A band's edge, as a table's header's and its button bar's.
private struct Hairline: View {
    /// Login Items' (measured: #EA on #F8 in light mode).
    static var color: Color { .primary.opacity(0.09) }

    var body: some View {
        Rectangle().fill(Self.color).frame(height: 1)
    }
}

/// A `ListBox`'s rows' place when there are none ("No Sources"), in the
/// middle of its blank space.
public struct ListEmpty: View {
    let text: String
    /// How to add one, under it, if there's a way the list itself offers.
    var detail: String?

    public init(text: String, detail: String? = nil) {
        self.text = text
        self.detail = detail
    }

    public var body: some View {
        VStack(spacing: 2) {
            Text(text)
            if let detail { Text(detail).font(.callout) }
        }
        .multilineTextAlignment(.center)
        .foregroundStyle(.secondary)
        .padding(.horizontal, SelectableRow.inset)
        .frame(maxWidth: .infinity, minHeight: ListBox<EmptyView, EmptyView>.minRowsHeight)
    }
}

/// A list's column headings, on its `ListBox`'s band, in a table header's
/// text: the leading column's, over the rows' symbols, and the trailing
/// one's at the row's end, `inset` in from it, over what its rows show
/// there.
public struct ListHeading: View {
    let leading: String
    let trailing: String
    var inset: CGFloat

    public init(leading: String, trailing: String, inset: CGFloat = 0) {
        self.leading = leading
        self.trailing = trailing
        self.inset = inset
    }

    public var body: some View {
        HStack {
            Text(leading)
            Spacer()
            Text(trailing).padding(.trailing, inset)
        }
        .font(.subheadline)
        .foregroundStyle(Color(nsColor: .headerTextColor))
        // On the rows' edges, left and right, as the foot is.
        .padding(.horizontal, SelectableRow.inset)
    }
}

/// A list's foot, on its `ListBox`'s band, as `NSTableView`'s button bar in
/// System Settings, but on the rows' edges (as Login Items' isn't): small
/// symbols from where the rows' symbols begin (add and −, a
/// `FooterSeparator` between groups), and what it says of the list ending
/// where their content does.
public struct ListFooter<Buttons: View, Trailing: View>: View {
    let buttons: Buttons
    let trailing: Trailing

    public init(@ViewBuilder buttons: () -> Buttons, @ViewBuilder trailing: () -> Trailing) {
        self.buttons = buttons()
        self.trailing = trailing()
    }

    public var body: some View {
        // Its symbols an even gap apart, whatever their widths (a folder's
        // is wider than −), the first where the rows' symbols begin.
        HStack(spacing: 10) {
            buttons
                .buttonStyle(.borderless)
                .labelStyle(.iconOnly)
            Spacer(minLength: 8)
            trailing
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, SelectableRow.inset)
    }
}

extension ListFooter where Trailing == EmptyView {
    public init(@ViewBuilder buttons: () -> Buttons) {
        self.init(buttons: buttons, trailing: { EmptyView() })
    }
}

/// A `ListFooter`'s button: a small symbol in a bar's segment, its words
/// for VoiceOver and its help saying what it does or why it can't.
public struct FooterButton: View {
    let title: String
    let systemImage: String
    let help: String
    let action: () -> Void

    public init(title: String, systemImage: String, help: String, action: @escaping () -> Void) {
        self.title = title
        self.systemImage = systemImage
        self.help = help
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            // A glyph drawn to the bar's segment, as `NSTableView`'s
            // button bar's.
            Label(title, systemImage: systemImage)
                .font(.system(size: 11))
                // As wide as its glyph, so the bar spaces them evenly.
                .frame(height: 23)
                .contentShape(Rectangle())
        }
        .foregroundStyle(.secondary)
        .help(help)
    }
}

/// The line between a `ListFooter`'s groups of buttons.
public struct FooterSeparator: View {
    public init() {}

    public var body: some View {
        Rectangle().fill(Hairline.color).frame(width: 1, height: 16)
    }
}

/// Removing a row's member, device, or address: a symbol, explained by its
/// help.
public struct RemoveButton: View {
    let help: String
    let action: () -> Void

    public init(help: String, action: @escaping () -> Void) {
        self.help = help
        self.action = action
    }

    public var body: some View {
        Button("Remove", systemImage: "minus.circle", role: .destructive, action: action)
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .help(help)
    }
}
#endif
