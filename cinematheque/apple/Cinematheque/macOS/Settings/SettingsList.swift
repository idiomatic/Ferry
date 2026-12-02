#if os(macOS)
import AppKit
import SwiftUI

/// A list in a grouped form's section, as System Settings' Login Items
/// and Xcode's Custom Paths are: its rows inside the section's rounded box,
/// one selected at a time, highlighted inset within it as `NSTableView`
/// highlights (accent while the list has focus in the key window, gray
/// otherwise); a click selects, arrow keys move, Delete removes. Its rows
/// are `selectableRow`s; the section's last row is a `ListFooter`.
struct SelectableList<ID: Hashable & Sendable, Rows: View>: View {
    @Binding var selection: ID?
    /// The rows' IDs in order, for the arrow keys.
    let order: [ID]
    let delete: (ID) -> Void
    /// What Return does to the selected row, as a double click does (a
    /// device's renaming, a source's sheet).
    var open: ((ID) -> Void)? = nil
    @ViewBuilder let rows: Rows
    @FocusState private var focused: Bool
    @Environment(\.appearsActive) private var active

    var body: some View {
        // Inset as the form insets its rows, the highlight in line with
        // the hairline over the foot.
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
    func selectableRow(_ id: some Hashable, open: (() -> Void)? = nil) -> some View {
        modifier(SelectableRow(id: AnyHashable(id), open: open))
    }
}

private struct SelectableRow: ViewModifier {
    let id: AnyHashable
    let open: (() -> Void)?
    @Environment(\.listSelection) private var list

    func body(content: Content) -> some View {
        let selected = list.selected == id
        content
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            // White on the accent, as a table's selected row; its secondary
            // words, lighter, by the style's levels, which `.secondary` in a
            // row reads.
            .modifier(Emphasized(on: selected && list.emphasized))
            .environment(\.backgroundProminence, selected && list.emphasized ? .increased : .standard)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: 5)
                        .fill(Color(nsColor: list.emphasized ? .selectedContentBackgroundColor : .unemphasizedSelectedContentBackgroundColor))
                }
            }
            .contentShape(Rectangle())
            .simultaneousGesture(TapGesture().onEnded { list.select(id) })
            .simultaneousGesture(TapGesture(count: 2).onEnded { open?() })
    }
}

/// White text, by level (primary, secondary, tertiary), on a selected
/// row's accent; else the system's.
private struct Emphasized: ViewModifier {
    let on: Bool

    func body(content: Content) -> some View {
        if on {
            content.foregroundStyle(.white, .white.opacity(0.8), .white.opacity(0.6))
        } else {
            content
        }
    }
}

/// A list's column headings, its first row, as System Settings' Login
/// Items has them: the leading column's, and the trailing one's at the
/// row's end, `inset` in from it, over what its rows show there. Inset as
/// a `selectableRow` is, so each lines up with its column.
struct ListHeading: View {
    let leading: String
    let trailing: String
    var inset: CGFloat = 0

    var body: some View {
        HStack {
            Text(leading)
            Spacer()
            Text(trailing).padding(.trailing, inset)
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 6)
    }
}

/// A list's foot, the last row of its section, under a hairline, as System
/// Settings' and Xcode's lists have: small symbol buttons at its start (add
/// and −), and what it says of the list at its end.
struct ListFooter<Buttons: View, Trailing: View>: View {
    @ViewBuilder let buttons: Buttons
    @ViewBuilder let trailing: Trailing

    var body: some View {
        // Inset as a row is, so its first symbol sits in the rows' symbol
        // column and what it says ends where their content does.
        HStack(spacing: 4) {
            buttons
                .buttonStyle(.borderless)
                .labelStyle(.iconOnly)
            Spacer(minLength: 8)
            trailing
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 6)
    }
}

extension ListFooter where Trailing == EmptyView {
    init(@ViewBuilder buttons: () -> Buttons) {
        self.init(buttons: buttons, trailing: { EmptyView() })
    }
}

/// A `ListFooter`'s button: a symbol, as wide as the others, its words
/// for VoiceOver and its help saying what it does or why it can't.
struct FooterButton: View {
    let title: String
    let systemImage: String
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            // A row's symbol's width (`rowSymbol`), so the first lines up
            // with the rows' symbols.
            Label(title, systemImage: systemImage).frame(width: 24, height: 22)
        }
        .help(help)
    }
}
#endif
