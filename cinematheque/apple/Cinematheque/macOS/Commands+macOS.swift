#if os(macOS)
import SwiftUI

// The library window's menu commands (Lists, View, Find), the actions they
// reach the focused window by, and search's field.

extension FocusedValues {
    /// Focuses the library window's search, as Edit › Find does.
    @Entry var find: WindowAction?
    /// The library window's shelf and its order, as View › Sort By sets it.
    @Entry var shelfOrder: (shelf: Shelf, order: Binding<ShelfOrder>)?
    /// Whether the Series shelf is shown, for View › Group by Series.
    @Entry var showsSeries: Bool?
    /// Makes a list in the library window, as File › New List does.
    @Entry var newList: WindowAction?
    /// The list the library window shows, for the File menu's list items.
    @Entry var shownList: WindowAction?
    /// What the window in front asks, for the menu bar's commands that
    /// ask first.
    @Entry var requests: WindowRequests?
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
    @FocusedValue(\.requests) private var requests
    @Environment(Library.self) private var library

    var body: some View {
        Group {
            Button("Rename List") { shown?() }
            if let list = shown?.list, list.isShared {
                Button("Stop Sharing List") { library.stopSharingList(list.id) }
            } else {
                Button("Share List…") { requests?.sharingList = shown?.list }
            }
            Button("Delete List…") { requests?.deletingList = shown?.list }
        }
        .disabled(shown?.list?.isMine != true)
        .help(shown?.list?.unchangeable ?? "")
    }
}

/// File › New List (⇧⌘N, as Notes' New Folder), as the ⊕ at the sidebar's
/// Lists heading, Lists shown if collapsed.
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

/// The grid's search: AppKit's search field, floating at the grid's top,
/// over the content it searches (SwiftUI's `searchable` puts it at the
/// window's trailing end, over the inspector while it's shown). Escape
/// clears it, as AppKit's does.
struct SearchField: NSViewRepresentable {
    @Binding var text: String
    /// Where Find reaches the field, to give it the keys.
    let focus: SearchFocus

    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.placeholderString = "Search"
        field.sendsSearchStringImmediately = true
        // Recent searches, as Return records them, kept across launches.
        field.recentsAutosaveName = "LibrarySearch"
        field.maximumRecents = 10
        field.searchMenuTemplate = context.coordinator.menu()
        field.delegate = context.coordinator
        context.coordinator.field = field
        focus.field = field
        return field
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
        context.coordinator.text = $text
        if field.stringValue != text { field.stringValue = text }
    }

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    /// The magnifier's menu: terms to add, as Mail's and Finder's offer
    /// theirs, then recent searches.
    static let terms: [[(title: String, term: String)]] = [
        [("Missing Cover", "missing:cover"), ("Missing Description", "missing:description"), ("Missing Release Date", "missing:released"), ("Missing Director", "missing:director"), ("Missing Details", "missing:details")],
        [("Has Subtitles", "has:subtitles"), ("Has Cover", "has:cover"), ("Unread Files", "is:unread")],
        [("Year…", "year:")],
    ]

    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var text: Binding<String>
        weak var field: NSSearchField?

        init(text: Binding<String>) { self.text = text }

        func controlTextDidChange(_ note: Notification) {
            guard let field = note.object as? NSSearchField else { return }
            text.wrappedValue = field.stringValue
        }

        func menu() -> NSMenu {
            let menu = NSMenu(title: "Search")
            menu.addItem(.sectionHeader(title: "Find Titles"))
            for (i, group) in SearchField.terms.enumerated() {
                if i > 0 { menu.addItem(.separator()) }
                for (title, term) in group {
                    let item = NSMenuItem(title: title, action: #selector(add(_:)), keyEquivalent: "")
                    item.target = self
                    item.representedObject = term
                    menu.addItem(item)
                }
            }
            menu.addItem(.separator())
            let recents = [
                (NSSearchField.recentsTitleMenuItemTag, "Recent Searches"),
                (NSSearchField.noRecentsMenuItemTag, "No Recent Searches"),
                (NSSearchField.recentsMenuItemTag, ""),
                (NSSearchField.clearRecentsMenuItemTag, "Clear Recent Searches"),
            ]
            for (tag, title) in recents {
                if tag == NSSearchField.clearRecentsMenuItemTag { menu.addItem(.separator()) }
                let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                item.tag = tag
                menu.addItem(item)
            }
            return menu
        }

        /// Adds a menu item's term to the search, once, after what's typed,
        /// the field keeping the keys with its insertion point at the end.
        @objc func add(_ item: NSMenuItem) {
            guard let term = item.representedObject as? String else { return }
            var words = text.wrappedValue.split(separator: " ").map(String.init)
            if !words.contains(where: { $0.caseInsensitiveCompare(term) == .orderedSame }) { words.append(term) }
            text.wrappedValue = words.joined(separator: " ")
            guard let field else { return }
            field.stringValue = text.wrappedValue
            field.window?.makeFirstResponder(field)
            field.currentEditor()?.selectedRange = NSRange(location: (field.stringValue as NSString).length, length: 0)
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

/// A library window's places, for Back and Forward, as a browser's: each
/// a shelf and its search, with the title selected there. A step is a
/// shelf chosen or a detail searched for (`SearchLink`); a search typed
/// and a selection change the step shown rather than add one, so Back
/// returns to them as they were left. At most `most` steps.
struct History {
    struct Step: Equatable {
        var shelf: Shelf
        var search: String
        var selection: Tile.ID?

        /// "“Tom Hanks” in Movies", or the shelf's name alone.
        @MainActor func name(in library: Library) -> String {
            search.isEmpty ? shelf.name(in: library) : "“\(search)” in \(shelf.name(in: library))"
        }
    }

    static let most = 50
    private(set) var steps: [Step] = []
    private var at = -1

    var current: Step? { steps.indices.contains(at) ? steps[at] : nil }
    var previous: Step? { steps.indices.contains(at - 1) ? steps[at - 1] : nil }
    var next: Step? { steps.indices.contains(at + 1) ? steps[at + 1] : nil }

    /// Goes to `step`, dropping those ahead.
    mutating func push(_ step: Step) {
        guard step != current else { return }
        steps = Array(steps.prefix(at + 1).suffix(Self.most - 1)) + [step]
        at = steps.count - 1
    }

    /// Changes the step shown.
    mutating func update(_ change: (inout Step) -> Void) {
        if current != nil { change(&steps[at]) }
    }

    mutating func back() -> Step? {
        guard let previous else { return nil }
        at -= 1
        return previous
    }

    mutating func forward() -> Step? {
        guard let next else { return nil }
        at += 1
        return next
    }
}

/// Back and Forward, for the View menu and the toolbar, each dimmed with
/// nowhere to go: compared by window and what they go to, as closures
/// can't be.
struct HistoryActions: Equatable {
    let window: UUID
    let back: String?
    let forward: String?
    let goBack: () -> Void
    let goForward: () -> Void

    static func == (a: HistoryActions, b: HistoryActions) -> Bool { (a.window, a.back, a.forward) == (b.window, b.back, b.forward) }
}

extension FocusedValues {
    /// The library window's Back and Forward.
    @Entry var history: HistoryActions?
}

/// View › Back (⌘[) and Forward (⌘]), as Finder's Go menu and Safari's
/// History have them.
struct HistoryCommands: View {
    @FocusedValue(\.history) private var history

    var body: some View {
        Button("Back") { history?.goBack() }
            .keyboardShortcut("[")
            .disabled(history?.back == nil)
        Button("Forward") { history?.goForward() }
            .keyboardShortcut("]")
            .disabled(history?.forward == nil)
    }
}

/// Back and Forward in the toolbar, Finder's ‹ › joined in one capsule,
/// each's help where it goes, or that there's nowhere.
struct HistoryButtons: View {
    let history: HistoryActions

    var body: some View {
        ControlGroup {
            Button("Back", systemImage: "chevron.backward", action: history.goBack)
                .help(history.back.map { "Back to \($0)" } ?? "Nothing to go back to")
                .disabled(history.back == nil)
            Button("Forward", systemImage: "chevron.forward", action: history.goForward)
                .help(history.forward.map { "Forward to \($0)" } ?? "Nothing to go forward to")
                .disabled(history.forward == nil)
        }
        .controlGroupStyle(.navigation)
    }
}
#endif
