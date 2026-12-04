// The sidebar: the shelves, then Lists (this person's, then others' shared
// and collaborative ones). A list is made by Lists' plus, named in place in
// a row below them; its own ones' menu renames it in place, sets who sees
// and changes it, and deletes it, confirmed by an alert; every list's
// downloads it all or deletes its downloads (ListDownloads.swift);
// Downloaded's makes a list of what's downloaded.

import SwiftUI

/// What the sidebar shows: a shelf, or a list by its ID.
enum SidebarItem: Hashable {
    case shelf(Shelf)
    case list(String)
}

struct Sidebar: View {
    @Environment(Model.self) private var model
    @Binding var selection: SidebarItem?
    /// The list being named, or renamed (its ID; `""` a new one), in place.
    @State private var naming: String?
    @State private var name = ""
    @FocusState private var typing: Bool
    /// The list whose deleting is being confirmed, by an alert.
    @State private var deleting: UserList?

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
            if let sharing = model.sharing, sharing.hasLibrary {
                Section {
                    ForEach(sharing.lists) { row($0, sharing) }
                    if naming == "" { nameField(sharing) }
                } header: {
                    HStack {
                        Text("Lists")
                        Spacer()
                        Button { begin(naming: "", as: "") } label: { Image(systemName: "plus") }
                            .buttonStyle(.borderless)
                            .help("New list")
                            .accessibilityLabel("New List")
                    }
                }
            }
        }
        .confirming($deleting, title: { "Delete “\($0.name)”?" },
                    message: { "It goes for good, on every device\($0.mode == .private ? "" : ", and from everyone it's shared with"). Its books stay in the library." },
                    action: "Delete") { list in
            if selection == .list(list.id) { selection = .shelf(.books) }
            model.sharing?.removeList(list.id)
        }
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

    /// A list's name typed in place: Return makes or renames it; leaving
    /// the field empty, or Escape, leaves it as it was.
    private func nameField(_ sharing: Sharing) -> some View {
        TextField("List name", text: $name, prompt: Text("New List"))
            .focused($typing)
            .onSubmit { commit(sharing) }
            .onChange(of: typing) { _, now in if !now { commit(sharing) } }
            .onExitCommand { naming = nil }
            .onAppear { typing = true }
    }

    private func begin(naming id: String, as current: String) {
        name = current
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

#if os(iOS)
private extension View {
    /// Escape, which an iPhone has no key for.
    func onExitCommand(perform: @escaping () -> Void) -> some View { self }
}
#endif
