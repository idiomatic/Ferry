#if os(macOS)
import SwiftUI

// The library window's menu commands (Lists, View, Find), the actions they
// reach the focused window by, and search's field.

extension FocusedValues {
    /// Focuses the library window's search, as Edit › Find does.
    @Entry var find: WindowAction?
    /// The library window's shelf and its order, as View › Sort By sets it.
    @Entry var shelfOrder: (shelf: Shelf, order: Binding<ShelfOrder>)?
    /// Whether the library window's inspector is shown, as View › Show
    /// Inspector sets it.
    @Entry var inspecting: Binding<Bool>?
    /// Whether the Series shelf is shown, for View › Group by Series.
    @Entry var showsSeries: Bool?
    /// Makes a list in the library window, as File › New List does.
    @Entry var newList: WindowAction?
    /// The list the library window shows, for the File menu's list items.
    @Entry var shownList: WindowAction?
}

/// A window's action, for a menu command: compared by the window it's for
/// (and the list it's of, if any), as a closure can't be, so views
/// depending on it aren't redrawn on every update. The list shown has the
/// File menu's list items, as its sidebar row's context menu does, so none
/// of it is only in a context menu; its action renames it.
struct WindowAction: Equatable {
    let window: UUID
    var list: UserList? = nil
    let perform: () -> Void

    func callAsFunction() { perform() }

    static func == (a: WindowAction, b: WindowAction) -> Bool { a.window == b.window && a.list == b.list }
}

/// File's items for the list shown: Rename List, Share
/// List… or Stop Sharing List, and Delete List…; dimmed with none shown,
/// or another member's, saying why.
struct ListCommands: View {
    @FocusedValue(\.shownList) private var shown
    @Environment(Library.self) private var library

    var body: some View {
        Group {
            Button("Rename List") { shown?() }
            if let list = shown?.list, list.isShared {
                Button("Stop Sharing List") { library.stopSharingList(list.id) }
            } else {
                Button("Share List…") { library.sharingList = shown?.list }
            }
            Button("Delete List…") { library.deletingList = shown?.list }
        }
        .disabled(shown?.list?.isMine != true)
        .help(shown?.list?.unchangeable ?? "")
    }
}

/// File › New List (⇧⌘N, as Notes' New Folder), as the ⊕ at the sidebar's
/// Lists heading.
struct NewListCommand: View {
    @FocusedValue(\.newList) private var newList

    var body: some View {
        Button("New List") { newList?() }
            .keyboardShortcut("n", modifiers: [.command, .shift])
            .disabled(newList == nil)
    }
}

/// View › Group by Series: the Series shelf's tile per series, opening in
/// place, or every season under its series' name; a checkmark item, as
/// Finder's Use Groups.
struct GroupCommand: View {
    @FocusedValue(\.showsSeries) private var showsSeries
    @AppStorage("groupsSeries") private var groupsSeries = true

    var body: some View {
        // Its state even while dimmed, on another shelf.
        Toggle("Group by Series", isOn: $groupsSeries)
            .disabled(showsSeries != true)
    }
}

/// View › Show Inspector or Hide Inspector (⌃⌘I, as the system's).
struct InspectorCommand: View {
    @FocusedValue(\.inspecting) private var inspecting

    var body: some View {
        Button(inspecting?.wrappedValue == true ? "Hide Inspector" : "Show Inspector") { inspecting?.wrappedValue.toggle() }
            .keyboardShortcut("i", modifiers: [.control, .command])
            .disabled(inspecting == nil)
    }
}

/// View › Sort By: the shown shelf's order (Title, Release Date, Date
/// Added, Date Modified, Date Watched), then its direction, as Finder's.
struct SortCommand: View {
    @FocusedValue(\.shelfOrder) private var sorting

    var body: some View {
        Menu("Sort By") {
            if let sorting { SortPickers(shelf: sorting.shelf, order: sorting.order) }
        }
        .disabled(sorting == nil)
    }
}

/// The grid's search: AppKit's search field, in a toolbar item of the
/// grid's own, so it stays over the content it searches whether the
/// inspector's open or not (SwiftUI's `searchable` puts it at the window's
/// trailing end, over the inspector while it's shown). Escape clears it, as
/// AppKit's does.
struct SearchField: NSViewRepresentable {
    @Binding var text: String
    /// Where Find reaches the field, to give it the keys.
    let focus: SearchFocus

    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.placeholderString = "Search"
        field.sendsSearchStringImmediately = true
        field.delegate = context.coordinator
        focus.field = field
        return field
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
        context.coordinator.text = $text
        if field.stringValue != text { field.stringValue = text }
    }

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var text: Binding<String>

        init(text: Binding<String>) { self.text = text }

        func controlTextDidChange(_ note: Notification) {
            guard let field = note.object as? NSSearchField else { return }
            text.wrappedValue = field.stringValue
        }
    }
}

/// The search field, for Find to give the keys; not observed.
final class SearchFocus {
    weak var field: NSSearchField?

    func callAsFunction() {
        guard let field else { return }
        field.window?.makeFirstResponder(field)
    }
}

/// Edit › Find (⌘F), focusing the library window's search, as the covers
/// have the keys at launch.
struct FindCommand: View {
    @FocusedValue(\.find) private var find

    var body: some View {
        Button("Find") { find?() }
            .keyboardShortcut("f")
            .disabled(find == nil)
    }
}

/// The library as a grid of covers: movies, and series by season, filtered
/// by shelf and search, beside an inspector for the one selected.
#endif
