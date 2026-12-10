#if os(macOS)
import FerryKit
import SwiftUI

// The library window: the sidebar beside the grid, the toolbar, and the
// inspector (see CoverGrid+macOS.swift, Commands+macOS.swift).

struct Browser: View {
    /// The shelves in the sidebar.
    static let shelves: [Shelf] = [.inProgress, .movies, .series, .watched, .downloaded]

    @Environment(Library.self) private var library
    /// The shelf shown last, again at launch; at first, In Progress.
    @AppStorage("shelf") private var lastShelf: Shelf = .inProgress
    @State private var shelf: Shelf?
    /// The list whose name is being edited in the sidebar, if any.
    @State private var renaming: String?
    @AppStorage("orders") private var orders = ShelfOrders()
    @AppStorage("groupsSeries") private var groupsSeries = true
    @State private var search = ""
    /// The search field, which Find (⌘F) gives the keys.
    @State private var searchFocus = SearchFocus()
    /// Watched's titles to forget, once confirmed.
    @State private var forgetting = false
    /// This window's, for its Find action.
    @State private var window = UUID()
    @State private var selection: Tile.ID?
    @State private var inspecting = true
    /// The inspector's width as the person last left it (see `Inspecting`).
    @AppStorage("inspectorWidth") private var inspectorWidth: Double = 360
    /// Whether the sidebar shows.
    @State private var columns: NavigationSplitViewVisibility = .all
    /// Each shelf's scroll position, to return to.
    @State private var positions = ScrollMemory()
    @Environment(\.controlActiveState) private var activeState
    @Environment(\.openWindow) private var openWindow

    /// What plays in the library's window, filling it.
    @State private var playing: PlayRequest?
    /// The window it's in, to bring to the front.
    @State private var libraryWindow: NSWindow?

    /// The grid of the shelf shown, sized and laid out in its column, with
    /// the status bar over its foot.
    private func grid(_ shown: [Tile]) -> some View {
        // A scroll view per shelf: one left scrolled past the end of a
        // shorter shelf shows nothing until scrolled.
        CoverGrid(tiles: shown, selection: $selection, shelf: shelf ?? .inProgress, search: search, order: orders[shelf ?? .inProgress], positions: positions, groupsSeries: groupsSeries)
            // Anew as grouping changes too, opening the series selected,
            // and keeping its place by its topmost title.
            .id("\(shelf?.rawValue ?? "") \(groupsSeries)")
            .navigationTitle(shelf?.name(in: library) ?? "Cinematheque")
            // Search over the grid it filters, the covers scrolling
            // beneath it, as controls go by what they affect.
            .safeAreaInset(edge: .top, spacing: 0) {
                SearchField(text: $search, focus: searchFocus)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(.bar)
            }
            // What the window's least width leaves it beside the
            // sidebar and the inspector, its toolbar's room.
            .navigationSplitViewColumnWidth(min: 480, ideal: 640)
            // The hidden inspector's divider, at the window's edge, takes
            // drags 3 to 15 points in (measured), so the scroll bar keeps
            // clear of it, lest dragging it open the inspector.
            .contentMargins(.trailing, inspecting ? 0 : 16, for: .scrollIndicators)
            // To the window's edge, faded out before the widest scroll
            // bar's column, so the grid's scroll bar, shown always or
            // while scrolling, runs the window's height through it;
            // pointing near the bottom brings it back once faded.
            .statusBar(.library(library, counts: counts, state: activeState))
    }

    /// What the menu bar's commands act on, from the window focused.
    private func publishing(_ content: some View) -> some View {
        content
            .focusedSceneValue(\.find, WindowAction(window: window) { searchFocus() })
            .focusedSceneValue(\.newList, WindowAction(window: window) { newList() })
            .focusedSceneValue(\.shownList, shownList)
            .focusedSceneValue(\.shelfOrder, (shelf ?? .inProgress, $orders[shelf ?? .inProgress]))
            .focusedSceneValue(\.inspecting, $inspecting)
            .focusedSceneValue(\.showsSeries, shelf == .series)
    }

    /// A shelf's own action over the grid; and the
    /// inspector's toggle at the window's far right while it's hidden,
    /// where its own is while it's shown, as Xcode's.
    @ToolbarContentBuilder
    private func gridToolbar(_ shown: [Tile]) -> some ToolbarContent {
        if shelf == .downloaded {
            ToolbarItem(placement: .primaryAction) {
                Button("Show in Finder", systemImage: "folder") {
                    NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: library.downloadsDir)
                }
                .help("Show in Finder")
            }
        }
        if shelf == .watched {
            ToolbarItem(placement: .primaryAction) {
                Button("Forget Watched…", systemImage: "eraser") { forgetting = true }
                    .help(shown.isEmpty ? "Nothing watched to forget" : "Forget watched titles")
                    .disabled(shown.isEmpty)
            }
        }
        if !inspecting {
            ToolbarItem(placement: .primaryAction) { inspectorToggle }
        }
    }

    var body: some View {
        ZStack {
            browser
            if let playing {
                // Its black fading away, to the library.
                WindowPlayer(request: playing) { withAnimation(.easeOut(duration: Platform.fade)) { self.playing = nil } }
                    .id(playing)
                    .transition(.opacity)
            }
        }
        .environment(\.play, PlayAction(inWindow: { playing = $0 }, newWindow: { openWindow(value: $0) }))
        .onAppear {
            // One the sidebar has no longer (another build's, or a list
            // deleted) gives way.
            if shelf == nil { shelf = shown(lastShelf) ? lastShelf : .inProgress }
        }
        .onChange(of: shelf) { if let shelf { lastShelf = shelf } }
        .onChange(of: library.lists) { if let shelf, !shown(shelf) { self.shelf = .inProgress } }
    }

    private var browser: some View {
        // The shelf's tiles, filtered and ordered once a redraw, not for
        // each that asks.
        let shown = shown
        return NavigationSplitView(columnVisibility: $columns) {
            List(selection: $shelf) {
                ForEach(Self.shelves) { shelf in
                    Label(shelf.title, systemImage: shelf.symbol)
                        .contextMenu {
                            if shelf == .downloaded { listDownloadsButton }
                        }
                }
                Section {
                    ForEach(library.lists) { list in
                        ListRow(list: list, renaming: $renaming)
                            .tag(Shelf.list(list.id))
                            .contextMenu {
                                // Anyone's, to this Mac.
                                ListDownloadActions(list: list)
                                // Another member's is theirs to change.
                                if list.isMine {
                                    if ListDownloadActions.acts(list, library) { Divider() }
                                    Button("Rename") { renaming = list.id }
                                    ListActions(list: list)
                                }
                            }
                    }
                } header: {
                    // Always shown, where Mail and Photos show theirs as
                    // the pointer nears; named in place, as Notes' New
                    // Folder is.
                    HStack {
                        Text("Lists")
                        Spacer()
                        Button("New List", systemImage: "plus.circle", action: newList)
                            .labelStyle(.iconOnly)
                            .buttonStyle(.borderless)
                            .help("New list")
                    }
                }
            }
            // Bounded, as is the grid below: dragged wider without, it took
            // the grid down to nothing, its own rows sliding out of sight.
            .navigationSplitViewColumnWidth(min: 160, ideal: 180, max: 320)
        } detail: {
            // In parts, each type-checked alone: as one chain of two dozen
            // modifiers, it was the slowest expression to compile.
            publishing(grid(shown))
                // A tile's Lists › New List…, made here, named in place.
                .onChange(of: library.listPrompt?.id) {
                    guard let prompt = library.listPrompt, case .create(let keys) = prompt.kind else { return }
                    library.listPrompt = nil
                    newList(adding: keys)
                }
                .toolbar { gridToolbar(shown) }
                // Hard to undo: every watched mark, on all this person's
                // devices.
                .confirmationDialog("Forget the titles you've watched?", isPresented: $forgetting) {
                    Button("Forget", role: .destructive) { library.forgetWatched() }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("Their watched marks are forgotten on all your devices. What you're partway through stays.")
                }
                // A list's Delete Downloads, some of them only copies.
                .confirmationDialog(
                    "Delete the downloads of “\(library.deletingListDownloads?.shownName ?? "")”?",
                    isPresented: Binding(get: { library.deletingListDownloads != nil }, set: { if !$0 { library.deletingListDownloads = nil } }),
                    presenting: library.deletingListDownloads
                ) { list in
                    Button("Delete", role: .destructive) { library.downloading(library.downloadKeys(list)).forEach(library.removeDownload) }
                    Button("Cancel", role: .cancel) {}
                } message: { list in
                    let only = library.downloading(library.downloadKeys(list)).reduce(0) { $0 + library.onlyCopies($1) }
                    Text(only == 1
                        ? "This Mac holds the only copy of one of them: no source has another, so once it's deleted, it's gone from the library, on every device."
                        : "This Mac holds the only copies of \(only) of them: no source has others, so once they're deleted, they're gone from the library, on every device.")
                }
        }
        // Outside the split view, as Apple's own example has it: full
        // height, its toggle at the start of its section of the toolbar,
        // following its divider (an inspector inside the detail column left
        // the toggle astride the divider, whose drag area reaches up into
        // the toolbar and took its clicks). The toggle is the app's, one in
        // each section, only one shown: the system's own came and went
        // between launches. Attached always, so showing and hiding it makes
        // nothing anew.
        .modifier(Inspecting(shown: $inspecting, width: $inspectorWidth) {
            Group {
                if let tile = library.tiles.first(where: { $0.id == selection }) {
                    InspectorView(tile: tile)
                        .id(tile.id)
                } else if let key = selection, let wanted = library.wanted(key) {
                    // A placeholder, not in the library yet.
                    WantedInspectorView(wanted: wanted)
                        .id(key)
                } else if let key = selection, let series = library.perTitle(library.tiles.filter { $0.key == key }).first {
                    // A series, selected by its key on the Series shelf.
                    SeriesInspectorView(series: series) { selection = $0 }
                        .id(key)
                } else {
                    ContentUnavailableView("Choose a Title", systemImage: "film")
                }
            }
            // At the end of its section, the window's far right, where the
            // grid's is while it's hidden.
            .toolbar {
                if inspecting {
                    // Before macOS 26, at its section's start.
                    if #available(macOS 26, *) { ToolbarSpacer(.flexible) }
                    ToolbarItem(placement: .primaryAction) { inspectorToggle }
                }
            }
        })
        // A download's row in Settings › Downloads opened: its tile, on
        // Downloaded, in front.
        .onChange(of: library.revealing) { _, id in
            guard let id else { return }
            library.revealing = nil
            shelf = .downloaded
            selection = id
            inspecting = true
            libraryWindow?.makeKeyAndOrderFront(nil)
        }
        .background(WindowReader(window: $libraryWindow))
        #if DEBUG
        .onAppear {
            if let id = Launch.selection {
                selection = id
                // On the shelf it's on, whatever was shown last.
                shelf = id.contains("#") ? .series : .movies
            }
        }
        #endif
    }

    /// The list shown, with what the File menu does to it (dimmed if it's
    /// another member's).
    private var shownList: WindowAction? {
        guard case .list(let id) = shelf, let list = library.lists.first(where: { $0.id == id }) else { return nil }
        return WindowAction(window: window, list: list) { renaming = id }
    }

    /// Makes a list, "New List" (numbered if that's taken), shows it, and
    /// edits its name in place.
    private func newList() {
        guard let id = makeList() else { return }
        shelf = .list(id)
        renaming = id
    }

    /// Makes a list with `keys` on it (as a tile's Lists › New List… asks)
    /// and edits its name in place in the sidebar, the shelf shown staying,
    /// rather than asking its name in an alert.
    private func newList(adding keys: [String]) {
        guard let id = makeList(holding: keys) else { return }
        renaming = id
    }

    /// A new list, "New List" (numbered if that's taken), with `keys` on
    /// it; its ID, nil if it waits for the writer.
    private func makeList(holding keys: [String] = []) -> String? {
        let names = Set(library.myLists.map(\.name))
        let name = (1...).lazy.map { $0 == 1 ? "New List" : "New List \($0)" }.first { !names.contains($0) }!
        return library.createList(named: name, holding: keys)
    }

    /// Downloaded's: a list of what this Mac keeps ("Downloads on
    /// firefly"), made or brought up to date, then shown, so it can be
    /// downloaded again should the app be deleted; only with something
    /// downloaded.
    @ViewBuilder private var listDownloadsButton: some View {
        if !library.downloadedTiles.isEmpty {
            let exists = library.myLists.contains { $0.name == library.downloadsListName }
            Button(exists ? "Update “\(library.downloadsListName)”" : "New List from Downloads", systemImage: "list.star") {
                if let id = library.listDownloads() { shelf = .list(id) }
            }
        }
    }

    /// Whether the sidebar has a shelf: its own, or a list there is.
    private func shown(_ shelf: Shelf) -> Bool {
        if case .list(let id) = shelf { return library.lists.contains { $0.id == id } }
        return Self.shelves.contains(shelf)
    }

    /// The inspector's toggle, one of two, as only one shows at a time;
    /// unanimated, as the inspector's is made as it slides in, and its
    /// symbol slid in from the toolbar's corner.
    private var inspectorToggle: some View {
        Button(inspecting ? "Hide Inspector" : "Show Inspector", systemImage: "sidebar.trailing") { inspecting.toggle() }
            .help(inspecting ? "Hide the inspector" : "Show the inspector")
            .transaction { $0.animation = nil }
    }

    private var shown: [Tile] { (shelf ?? .inProgress).tiles(in: library, search: search, order: orders[shelf ?? .inProgress]) }

    private var counts: String { (shelf ?? .inProgress).counts(in: library, search: search) }
}

/// Each shelf's topmost title in view, to return to: a movie's tile or a
/// series' seasons, by title key (not an offset, which a change in the
/// grid's width would move); and a search's, and the series whose band was
/// closed, so the grid made anew (as the shelf or grouping changes) is as
/// it was. Not observed, so scrolling doesn't redraw the view that holds it.
final class ScrollMemory {
    var tops: [Shelf: String] = [:]
    var searched: [Shelf: (search: String, top: String)] = [:]
    var closed: [Shelf: String] = [:]

    /// The topmost title to return to on `shelf`, as `search` shows it.
    func top(_ shelf: Shelf, search: String) -> String? {
        if search.isEmpty { return tops[shelf] }
        guard let s = searched[shelf], s.search == search else { return nil }
        return s.top
    }

    func note(_ top: String?, _ shelf: Shelf, search: String) {
        if search.isEmpty { tops[shelf] = top } else { searched[shelf] = top.map { (search, $0) } }
    }
}

/// A list in the sidebar: its name, or, while it's being renamed, a field
/// in its place, as Finder renames: Return keeps the name typed, Escape the
/// one it had, and clicking elsewhere keeps what's typed.
private struct ListRow: View {
    let list: UserList
    @Binding var renaming: String?
    @Environment(Library.self) private var library
    @State private var name = ""
    @FocusState private var focused: Bool
    /// Whether the field has had the keys, before which losing them (to
    /// the sidebar, as a new list's selected) doesn't end it.
    @State private var began = false

    var body: some View {
        if renaming == list.id {
            Label {
                TextField("Name", text: $name)
                    .focused($focused)
                    .onSubmit(keep)
                    .onExitCommand { renaming = nil }
                    .onAppear {
                        name = list.name
                        began = false
                        // After the sidebar's taken its selection.
                        Task { focused = true }
                    }
                    .onChange(of: focused) {
                        if focused { began = true } else if began { keep() }
                    }
            } icon: {
                Image(systemName: symbol)
            }
        } else {
            Label(list.shownName, systemImage: symbol)
        }
    }

    /// A shared list's, this person's or another's, is of people.
    private var symbol: String { list.isShared ? UserList.sharedSymbol : Shelf.list(list.id).symbol }

    /// The name typed, unless it's blank or the same, once.
    private func keep() {
        guard renaming == list.id else { return }
        renaming = nil
        let typed = name.trimmingCharacters(in: .whitespaces)
        if !typed.isEmpty, typed != list.name { library.renameList(list.id, to: typed) }
    }
}

/// The inspector, attached always, sliding in and out as it's shown and
/// hidden: `presented` follows `shown` in an animation of its own, so the
/// toolbar's toggles swap at once.
private struct Inspecting<Inspector: View>: ViewModifier {
    @Binding var shown: Bool
    /// Its width, as the person last left it, given back as its ideal, so
    /// it's kept across launches.
    @Binding var width: Double
    @ViewBuilder let inspector: () -> Inspector
    @State private var presented: Bool

    init(shown: Binding<Bool>, width: Binding<Double>, @ViewBuilder inspector: @escaping () -> Inspector) {
        _shown = shown
        _width = width
        self.inspector = inspector
        _presented = State(initialValue: shown.wrappedValue)
    }

    func body(content: Content) -> some View {
        // Its width set here: set on the content's own views, SwiftUI
        // ignored it, opening it at its default width.
        content.inspector(isPresented: $presented) {
            inspector()
                // Measured filling the column, as what's in it may be
                // narrower (Choose a Title is at most 400 points).
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .onGeometryChange(for: Double.self) { $0.size.width } action: { new in
                    let rounded = new.rounded() // A write a point, not a frame.
                    if rounded >= 300, rounded <= 520, rounded != width { width = rounded }
                }
                .inspectorColumnWidth(min: 300, ideal: width, max: 520)
        }
        .onChange(of: shown) { _, show in
            withAnimation { presented = show }
        }
        // Closed or opened by the person: its divider dragged, or, hidden,
        // the pointer near the window's edge (AGENTS.md's Limit).
        .onChange(of: presented) { _, open in
            if open != shown { shown = open }
        }
    }
}

/// A list's movies and seasons, downloaded to this Mac, or their downloads
/// deleted (and those coming canceled), each only with something to do, as
/// a context menu hides what it can't do.
struct ListDownloadActions: View {
    let list: UserList
    @Environment(Library.self) private var library

    /// Whether either has something to do.
    static func acts(_ list: UserList, _ library: Library) -> Bool {
        let keys = library.downloadKeys(list)
        return !keys.allSatisfy(library.isWanted) || !library.downloading(keys).isEmpty
    }

    var body: some View {
        let keys = library.downloadKeys(list)
        if !keys.allSatisfy(library.isWanted) {
            Button("Download All", systemImage: "arrow.down.circle") { library.downloadAll(keys) }
        }
        if !library.downloading(keys).isEmpty {
            Button("Delete Downloads", systemImage: "trash") { library.deleteDownloads(of: list) }
        }
    }
}
/// The window a view is in, once it's in one.
private struct WindowReader: NSViewRepresentable {
    @Binding var window: NSWindow?

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {
        DispatchQueue.main.async {
            if window !== view.window { window = view.window }
        }
    }
}
#endif
