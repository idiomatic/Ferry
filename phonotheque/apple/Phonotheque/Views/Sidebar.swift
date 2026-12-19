// The sidebar: the shelves, then Lists (this person's, then others' shared
// and collaborative ones; on the Mac collapsible, as Music's Playlists). A
// list is made by Lists' ⊕ (the Mac's shown as the pointer nears, as
// Photos'; the Mac's File › New List too), named in place in a row below
// them; its own ones' menu renames it in place, sets who sees
// and changes it, and deletes it, confirmed by an alert; every list's
// downloads it all or deletes its downloads (ListDownloads.swift);
// Downloaded's makes a list of what's downloaded.

import FerryKit
import SwiftUI

/// What the sidebar shows: a shelf, a list by its ID, or the iPad's
/// Search.
enum SidebarItem: Hashable {
    case shelf(Shelf)
    case list(String)
    case search
}

struct Sidebar: View {
    @Environment(Model.self) private var model
    @Binding var selection: SidebarItem?
    /// What has the window's keys, the sidebar's `.sidebar` (the Mac's).
    var pane: FocusState<Pane?>.Binding
    #if os(iOS)
    var layout: LibraryLayout
    #endif
    /// The list being named, or renamed (its ID; `""` a new one), in place.
    @State private var naming: String?
    @State private var name = ""
    /// Each naming's own, so its field is new, with focus of its own.
    @State private var namings = 0
    /// The list whose deleting is being confirmed, by an alert.
    @State private var deleting: UserList?
    #if os(macOS)
    /// Whether Lists are shown, kept across launches.
    @AppStorage("listsExpanded") private var listsExpanded = true
    #endif

    var body: some View {
        List(selection: $selection) {
            Section {
                ForEach(Shelf.allCases) { s in
                    Label(s.rawValue, systemImage: s.symbol).tag(SidebarItem.shelf(s))
                        .contextMenu {
                            if s == .downloaded { DownloadsListItem { selection = .list($0) } }
                        }
                }
            }
            #if os(iOS)
            switch layout {
            case .columns:
                // The iPad's Search, as Music's sidebar has it; a library on
                // its way is said in the books' column, beside it.
                Label("Search", systemImage: "magnifyingglass").tag(SidebarItem.search)
            case .stacked:
                // A library just joined, on its way, said on Home, as its
                // shelves are rows there, not seen until one's opened.
                if model.books.isEmpty, let first = model.sharing?.firstSync, first.waiting {
                    Section { GettingLibraryRow(first, app: "Phonotheque", bringing: model.sharing?.status?.carryPending ?? false) }
                }
            }
            #endif
            if let sharing = model.sharing, sharing.hasLibrary {
                #if os(macOS)
                Section(isExpanded: $listsExpanded.animation()) {
                    lists(sharing)
                } header: {
                    SidebarHeader("Lists", add: "New List", action: newList)
                }
                #else
                Section {
                    lists(sharing)
                } header: {
                    HStack {
                        Text("Lists")
                        Spacer()
                        Button("New List", systemImage: "plus.circle", action: newList)
                            .labelStyle(.iconOnly)
                            .buttonStyle(.borderless)
                    }
                }
                #endif
            }
        }
        #if os(macOS)
        .focused(pane, equals: .sidebar)
        // File › New List, the library's window opened for it.
        .onChange(of: model.newListAsked, initial: true) { _, asked in
            guard asked else { return }
            model.newListAsked = false
            if model.sharing?.hasLibrary == true { newList() }
        }
        #endif
        .confirming($deleting, title: { "Delete “\($0.name)”?" },
                    message: { "It goes for good, on every device\($0.mode == .private ? "" : ", and from everyone it's shared with"). Its books stay in the library." },
                    action: "Delete") { list in
            if selection == .list(list.id) { selection = .shelf(.books) }
            model.sharing?.removeList(list.id)
        }
    }

    @ViewBuilder
    private func lists(_ sharing: Sharing) -> some View {
        ForEach(sharing.lists) { row($0, sharing) }
        if naming == "" { nameField(sharing) }
    }

    /// A new list, named in a row at Lists' end, Lists shown for it.
    private func newList() {
        #if os(macOS)
        listsExpanded = true
        #endif
        begin(naming: "", as: "")
    }

    @ViewBuilder
    private func row(_ list: UserList, _ sharing: Sharing) -> some View {
        if naming == list.id {
            nameField(sharing)
        } else {
            Label(list.shown, systemImage: Self.symbol(list.mode))
                .tag(SidebarItem.list(list.id))
                .contextMenu {
                    if list.mine {
                        Button("Rename") { begin(naming: list.id, as: list.name) }
                        Picker("Shared", selection: Binding(get: { list.mode }, set: { sharing.setListMode(list.id, $0) })) {
                            Label("Only You", systemImage: Self.symbol(.private)).tag(UserList.Mode.private)
                            Label("Everyone Sees It", systemImage: Self.symbol(.shared)).tag(UserList.Mode.shared)
                            Label("Everyone Changes It", systemImage: Self.symbol(.collaborative)).tag(UserList.Mode.collaborative)
                        }
                        Divider()
                        Button("Delete List…", role: .destructive) { deleting = list }
                        if ListDownloads(list, model).acts { Divider() }
                    }
                    ListDownloadsItems(list: list)
                }
        }
    }

    private func nameField(_ sharing: Sharing) -> some View {
        NameField(name: $name, done: { commit(sharing) }, cancel: { naming = nil })
            .id(namings)
    }

    private func begin(naming id: String, as current: String) {
        name = current
        namings += 1
        naming = id
    }

    private func commit(_ sharing: Sharing) {
        guard let id = naming else { return }
        naming = nil
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if id.isEmpty {
            if let made = sharing.createList(trimmed) { selection = .list(made) }
        } else if trimmed != sharing.lists.first(where: { $0.id == id })?.name {
            sharing.renameList(id, trimmed)
        }
    }

    /// A list's symbol, by who sees and changes it.
    static func symbol(_ mode: UserList.Mode) -> String {
        switch mode {
        case .private: "list.bullet"
        case .shared: "person.2"
        case .collaborative: "person.2.badge.gearshape"
        }
    }
}

/// A list's name typed in place: Return makes or renames it; leaving the
/// field, once it's had the keys, too (not as the sidebar takes them back
/// from the click that asked); leaving it empty, or Escape, leaves it as it
/// was.
private struct NameField: View {
    @Binding var name: String
    let done: () -> Void
    let cancel: () -> Void
    @FocusState private var typing: Bool
    @State private var began = false

    var body: some View {
        TextField("List name", text: $name, prompt: Text("New List"))
            .focused($typing)
            .onSubmit(done)
            .onChange(of: typing) { _, now in
                if now { began = true } else if began { done() }
            }
            .onExitCommand(perform: cancel)
            // Once it's in the sidebar.
            .onAppear { Task { typing = true } }
    }
}

#if os(iOS)
private extension View {
    /// Escape, which an iPhone has no key for.
    func onExitCommand(perform: @escaping () -> Void) -> some View { self }
}
#endif
