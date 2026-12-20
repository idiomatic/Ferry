#if os(tvOS)
import SwiftUI

/// The home page, and one navigation stack of pages pushed from it: each
/// section's, and titles' pages (a movie's, or a season's; a series' tile,
/// a page of its seasons first). Back retraces them to the home page, and
/// from it leaves the app.
struct Browser: View {
    /// The shelves' buttons on the home page, in order, then Search's and
    /// Settings'.
    static let shelves: [Shelf] = [.movies, .series, .lists, .watched]

    /// A page pushed from the home page that isn't a shelf.
    enum Page: String, Hashable {
        case search, settings
    }

    @Environment(Library.self) private var library
    @State private var path = NavigationPath()
    /// A link's title to open (the Top Shelf's), once the library has it;
    /// then the title itself, its page over the app.
    @State private var link: URL?
    @State private var opened: Opened?
    /// What a tile's Play/Pause plays, over the whole stack, from where it
    /// was pressed, with no page between.
    @State private var playing: PlayRequest?

    /// A title opened by a link, and whether to play it at once (the Top
    /// Shelf's Play/Pause, rather than its select); each opening its own,
    /// as one of the title shown already, taken for the same, played
    /// nothing.
    struct Opened: Identifiable {
        let tile: Tile
        let opening: Opening
        let id = UUID()
    }

    var body: some View {
        NavigationStack(path: $path) {
            HomeView()
                .navigationDestination(for: Shelf.self) { ShelfPage(shelf: $0) }
                .navigationDestination(for: Page.self) { page in
                    switch page {
                    case .search: SearchView()
                    case .settings: SettingsView()
                    }
                }
                .navigationDestination(for: Tile.self) { tile in
                    TitlePage(tile: tile, detail: library.keptDetail(tile.key))
                }
                .navigationDestination(for: SeriesSeasons.self) { SeasonsView(key: $0.key, detail: library.keptDetail($0.key)) }
                .navigationDestination(for: WantedPageID.self) { WantedPage(key: $0.key) }
        }
        .environment(\.playNow, PlayNow { playing = $0 })
        .modifier(PlaysFullScreen(request: $playing))
        .overlay(alignment: .bottomTrailing) { Activity() }
        .task { Perf.span("warmUp") { TVPlayer.warmUp() } }
        .onOpenURL { link = $0 }
        .task(id: "\(link?.absoluteString ?? "") \(library.tiles.count)") {
            guard let url = link, let tile = TopShelfPublisher.tile(url, in: library) else { return }
            link = nil
            // At once, not sliding in over the app, which showed for the
            // moment it took.
            var now = Transaction()
            now.disablesAnimations = true
            withTransaction(now) { opened = Opened(tile: tile, opening: TopShelfPublisher.opening(url)) }
        }
        // Presented over the app, as tvOS gives a screen it presents focus
        // (its page's first, Play or Resume): pushed on Home within the tab
        // view the app had, as the app came to the front, focus stayed in
        // the tab bar, now and then. Back closes it, to where the app was.
        .fullScreenCover(item: $opened) { opened in
            TitlePage(tile: opened.tile, detail: library.keptDetail(opened.tile.key), opening: opened.opening)
                // A page of its own each time, not the one shown kept, its
                // state too, as a cover shown already is.
                .id(opened.id)
                // Its own ground, under its backdrop, as the app's own is
                // behind it now.
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background { Rectangle().fill(.background).ignoresSafeArea() }
        }
        // What Home shows, for the Top Shelf, once changes settle.
        .task(id: library.revision) {
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { await TopShelfPublisher.publish(library) }
        }
        #if DEBUG
        // A shelf's page or another (`CINEMATHEQUE_TAB`), then, once the title has
        // arrived (a first launch's sync brings it), a season's page, or a
        // series' seasons (`CINEMATHEQUE_SELECT`).
        .onAppear {
            guard path.isEmpty, let tab = Launch.tab else { return }
            if let shelf = Shelf(rawValue: tab) { path.append(shelf) } else if let page = Page(rawValue: tab) { path.append(page) }
        }
        .task(id: library.tiles.isEmpty) {
            guard !selected, let id = Launch.selection else { return }
            if let tile = library.tiles.first(where: { $0.id == id }) {
                selected = true
                path.append(tile)
            } else if let key = Launch.selectedTitle, library.tiles.contains(where: { $0.key == key }) {
                selected = true
                path.append(SeriesSeasons(key: key))
            }
        }
        #endif
    }

    #if DEBUG
    @State private var selected = false
    #endif
}

/// A series' seasons, as a page: what a series' tile opens.
struct SeriesSeasons: Hashable {
    let key: String
}

/// A placeholder's page, by its key on its lists.
struct WantedPageID: Hashable {
    let key: String
}

/// A shelf's page: every list's row, a list's grid, or its covers in a
/// grid (a series' each, opening its seasons).
private struct ShelfPage: View {
    let shelf: Shelf

    var body: some View {
        switch shelf {
        case .lists: ListsView()
        case .list(let id): ListPage(id: id)
        default: ShelfGrid(shelf: shelf) { EmptyView() }
        }
    }
}

/// A shelf's covers in a grid in its order, under its name, with its Sort
/// menu at the heading's end (its row a focus section, so moving up from
/// any cover reaches it), and what follows them.
private struct ShelfGrid<Footer: View>: View {
    let shelf: Shelf
    @ViewBuilder var footer: Footer
    @Environment(Library.self) private var library
    @AppStorage("orders") private var orders = ShelfOrders()

    var body: some View {
        let tiles = shelf.tiles(in: library, order: orders[shelf])
        // Its name as the grid's first line, aligned with the covers and
        // scrolling away with them: a navigation title stayed at the top,
        // inset from them.
        PosterGrid(tiles: shelf == .series ? library.perTitle(tiles) : tiles, empty: shelf.empty, series: shelf == .series) {
            HStack(spacing: 30) {
                Text(shelf.name(in: library)).font(.title3.weight(.semibold))
                Spacer()
                SortMenu(shelf: shelf)
            }
            .focusSection()
            .padding(.top, 40)
        } footer: {
            footer
        }
    }
}

/// The home page: the sections' buttons, then rows of what to watch: in
/// progress (movies partway, seasons begun), then each list.
private struct HomeView: View {
    @Environment(Library.self) private var library
    /// Where focus starts: Continue Watching's first, as Apple's TV app
    /// opens on Up Next's, else the first section's button.
    @FocusState private var focus: HomeFocus?
    /// Whether the start's settled: the rows read with focus untouched, or
    /// the person moved it first; never again after, so coming back to Home
    /// leaves focus where tvOS kept it.
    @State private var settled = false
    @State private var sizes = RowSizes()

    var body: some View { Perf.span("HomeView.body") { content } }

    @ViewBuilder
    private var content: some View {
        let rows = library.homeRows
        ScrollView {
            // Every row made, each as many covers as `RowSizes` says, not lazily:
            // a lazy stack's placeholders for rows not yet made took focus
            // on quick moves down, as a row's did across.
            VStack(alignment: .leading, spacing: 50) {
                Sections(focus: $focus)
                if rows.isEmpty {
                    OrGettingLibrary { ContentUnavailableView("Nothing in Progress", systemImage: "play.rectangle", description: Text(Shelf.home.empty)) }
                        .frame(maxWidth: .infinity)
                }
                let ids = rows.map(\.id)
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    Row(title: row.title, tiles: row.tiles, shelf: row.list.map { .list($0.id) } ?? .inProgress, shared: row.list?.isShared ?? false, focus: row.list == nil ? $focus : nil, made: sizes.made(row.id, at: index)) {
                        sizes.enter(row.id, of: ids)
                    } shown: {
                        sizes.shown(row.id)
                    } settled: {
                        sizes.settle(ids)
                    }
                }
            }
            .padding(.vertical, 40)
        }
        .onScrollPhaseChange { _, phase in
            if phase == .idle { sizes.settle(rows.map(\.id)) }
        }
        .scrollClipDisabled()
        // Moved by the person first: theirs to keep.
        .onChange(of: focus) { old, new in
            if old == .firstSection, new != .continueWatching { settled = true }
        }
        // Set on appearing, or as the rows are read, off the main thread;
        // not by `defaultFocus`, which alone left it on the first button,
        // and after Back took the next move to Continue Watching's first.
        .onAppear { start(rows) }
        .onChange(of: library.tiles.isEmpty) { start(rows) }
    }

    /// Focus where it starts (`HomeFocus.start`), once the rows are read,
    /// unless the person has moved it.
    private func start(_ rows: [Library.HomeRow]) {
        guard !settled, !library.tiles.isEmpty else { return }
        settled = true
        let start = HomeFocus.start(rows)
        if focus != start { focus = start }
    }
}

/// What on Home focus starts on.
private enum HomeFocus: Hashable {
    case firstSection, continueWatching

    /// Continue Watching's first, if that row is there (it's first, the
    /// only one of no list); else the first section's button, Movies.
    static func start(_ rows: [Library.HomeRow]) -> HomeFocus {
        if let first = rows.first, first.list == nil { return .continueWatching }
        return .firstSection
    }
}

/// The sections' buttons, in a row at the top of the home page: names,
/// but Search's and Settings' symbols, as their tabs had.
private struct Sections: View {
    let focus: FocusState<HomeFocus?>.Binding

    var body: some View {
        HStack(spacing: 30) {
            NavigationLink(Browser.shelves[0].title, value: Browser.shelves[0])
                .focused(focus, equals: .firstSection)
            ForEach(Browser.shelves.dropFirst()) { NavigationLink($0.title, value: $0) }
            NavigationLink(value: Browser.Page.search) { Image(systemName: "magnifyingglass").accessibilityLabel("Search") }
            NavigationLink(value: Browser.Page.settings) { Image(systemName: "gearshape").accessibilityLabel("Settings") }
        }
        // Its whole width, so moving up from a row reaches it from any
        // cover.
        .frame(maxWidth: .infinity, alignment: .leading)
        .focusSection()
    }
}

/// Each list, a row apiece, by name, with New List; a list's own Rename
/// and Delete on its page, which its See All opens.
private struct ListsView: View {
    @Environment(Library.self) private var library
    @Environment(WindowRequests.self) private var requests
    @State private var sizes = RowSizes()

    var body: some View {
        ScrollView {
            // Every row made, as Home's are.
            VStack(alignment: .leading, spacing: 50) {
                Text(Shelf.lists.title).font(.title3.weight(.semibold))
                if library.lists.isEmpty {
                    ContentUnavailableView("No Lists", systemImage: "star", description: Text("Make a list to keep titles in, as a watchlist or favorites."))
                        .frame(maxWidth: .infinity)
                }
                let ids = library.lists.map(\.id)
                ForEach(Array(library.lists.enumerated()), id: \.element.id) { index, list in
                    let tiles = Shelf.list(list.id).tiles(in: library)
                    // Ending in See All, as Home's rows do: its page
                    // renames, shares, or deletes it.
                    Row(title: list.shownName, tiles: tiles, shelf: .list(list.id), shared: list.isShared, made: sizes.made(list.id, at: index)) {
                        sizes.enter(list.id, of: ids)
                    } shown: {
                        sizes.shown(list.id)
                    } settled: {
                        sizes.settle(ids)
                    }
                }
                // Rare, so last.
                Button("New List", systemImage: "plus") { requests.listPrompt = .init(kind: .create(adding: [])) }
            }
            .padding(.vertical, 40)
        }
        .onScrollPhaseChange { _, phase in
            if phase == .idle { sizes.settle(library.lists.map(\.id)) }
        }
    }
}

/// One list, whole, as a shelf's grid; renaming and deleting it last, as
/// rare.
private struct ListPage: View {
    let id: String
    @Environment(Library.self) private var library
    @Environment(WindowRequests.self) private var requests
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let list = library.lists.first { $0.id == id }
        ShelfGrid(shelf: .list(id)) {
            // Another member's is theirs to change.
            if let list, list.isMine {
                HStack(spacing: 30) {
                    Button("Rename…") { requests.listPrompt = .init(kind: .rename(list)) }
                    ListActions(list: list)
                }
                .labelStyle(.titleOnly)
            }
        }
        // Deleted (here, or by another device), back to Lists, as the page
        // has nothing left to focus; on coming back to it too, from a
        // title opened here, as it may not go back while covered.
        .onChange(of: list == nil) { _, gone in
            if gone { dismiss() }
        }
        .onAppear {
            if list == nil { dismiss() }
        }
    }
}

/// How many of each of a page's rows' covers are made (`Row.made`): the
/// first rows' `Row.first`, the rest's one, a real cover, so Home shows as
/// soon however many lists; `Row.first` once a row's on screen or beside
/// focus's, as scrolling stops, so nothing's made during a move; and
/// `Row.most` once focus enters it, at once. Observed only as `made`
/// changes, so nothing else redraws the page.
@Observable private final class RowSizes {
    /// The rows made `Row.first` from the start.
    static let first = 3
    private(set) var made: [String: Int] = [:]
    /// Those to make `Row.first` once scrolling stops.
    @ObservationIgnored private var due: Set<String> = []

    func made(_ id: String, at index: Int) -> Int {
        made[id] ?? (index < Self.first ? Row.first : 1)
    }

    func enter(_ id: String, of rows: [String]) {
        if made[id] != Row.most { made[id] = Row.most }
        guard let at = rows.firstIndex(of: id) else { return }
        due.formUnion(rows[max(at - 1, 0)...min(at + 1, rows.count - 1)])
    }

    func shown(_ id: String) { due.insert(id) }

    func settle(_ rows: [String]) {
        for (index, id) in rows.enumerated() where due.contains(id) && made(id, at: index) < Row.first {
            made[id] = Row.first
        }
        due.removeAll()
    }
}

private struct Row: View {
    let title: String
    let tiles: [Tile]
    /// The whole shelf, whose page See All opens: a list's, or Watching's
    /// for Continue Watching.
    let shelf: Shelf
    /// A shared list's, its heading marked with people.
    var shared = false
    /// Continue Watching's, its first cover where Home's focus starts.
    var focus: FocusState<HomeFocus?>.Binding? = nil
    /// A row shows its first this many, then See All (a list's always), so
    /// See All stays near at hand however long the shelf; all made once
    /// focus enters the row, not by a lazy stack, whose placeholders for
    /// covers not yet made took focus as it moved quickly, each playing a
    /// sound (a narrow one the high tick), then focus jumped to the cover.
    static let most = 20
    /// Made once the row's on screen or beside focus's: the screen's width
    /// and a little past it.
    static let first = 7
    /// How many covers are made (`RowSizes`): one, `first`, or `most`;
    /// each cover's the row's height, so the row's height holds as it grows.
    let made: Int
    /// Tells the page focus entered the row.
    let entered: () -> Void
    /// Tells the page the row came on screen.
    let shown: () -> Void
    /// Tells the page the row's scrolling stopped.
    let settled: () -> Void
    @FocusState private var focused: Bool

    private var isList: Bool {
        if case .list = shelf { true } else { false }
    }

    /// The row's name, a shared list's marked with people.
    @ViewBuilder
    private var heading: some View {
        if shared {
            Label(title, systemImage: UserList.sharedSymbol)
        } else {
            Text(title)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            // Text, not a control, as the TV app's shelves' titles are, so
            // moving down goes cover to cover, each step alike; a list's
            // count grey.
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                heading
                if isList { Text(tiles.count, format: .number).foregroundStyle(.secondary) }
            }
            .font(.title3)
            // A carousel, not a grid: every cover one height, each its own
            // width, as its shape has it.
            // Every cover's name keeps a second line if any whole row's
            // cover has one, so the row's height holds as it grows.
            let twoLines = tiles.prefix(Self.most).contains { $0.isWanted || $0.seasonName != nil }
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 40) {
                    ForEach(tiles.prefix(made)) { tile in
                        if let focus, tile.id == tiles.first?.id {
                            Poster(tile: tile, inRow: true, twoLines: twoLines).focused(focus, equals: .continueWatching)
                        } else {
                            Poster(tile: tile, inRow: true, twoLines: twoLines)
                        }
                    }
                    // Once whole, so it doesn't move along as the row grows.
                    if (made == Self.most || tiles.count <= made) && (isList || tiles.count > Self.most) {
                        SeeAll(shelf: shelf, title: title, count: tiles.count)
                    }
                }
                .padding(.vertical, 30)
                .focused($focused)
                .onChange(of: focused) { if focused { entered() } }
            }
            .onScrollPhaseChange { _, phase in
                if phase == .idle { settled() }
            }
            .scrollClipDisabled()
            // The whole row's width takes focus moving into it, so moving
            // down goes to the first row's nearest cover, not to one further
            // down that's more nearly beneath the button.
            .focusSection()
        }
        .onScrollVisibilityChange(threshold: 0.1) { if $0 { shown() } }
    }
}

/// A row's last tile, opening the whole shelf, as the TV app's shelves end
/// in See All: a lockup as a cover is, borderless and lifting, so moving
/// along the row is alike to its end.
private struct SeeAll: View {
    let shelf: Shelf
    let title: String
    let count: Int

    var body: some View {
        NavigationLink(value: shelf) {
            RoundedRectangle(cornerRadius: 12)
                .fill(.quaternary)
                .overlay { Text("See All").font(.headline).foregroundStyle(.secondary) }
                .frame(width: Poster.rowHeight * 2 / 3, height: Poster.rowHeight)
                .hoverEffect(.highlight)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("See All, \(title), \(count) titles")
    }
}

/// Covers in a grid, six to a row, between a heading and what follows
/// them, scrolling with them.
struct PosterGrid<Heading: View, Footer: View>: View {
    let tiles: [Tile]
    var empty = Shelf.movies.empty
    /// Whether a series' tiles stand for the whole series (opening its
    /// seasons), not a season.
    var series = false
    @ViewBuilder var heading: Heading
    @ViewBuilder var footer: Footer

    var body: some View {
        ScrollView {
            heading
                .frame(maxWidth: .infinity, alignment: .leading)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 48, alignment: .top), count: 6), spacing: 60) {
                ForEach(tiles) { Poster(tile: $0, series: series) }
            }
            .padding(.vertical, 40)
            footer
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, 40)
        }
        .nothingHere(tiles, empty)
    }
}

/// Out of the way of its cover, which lifts and grows as it's focused: what's
/// under it (its name) moves down with it.
private struct ClearsLift: ViewModifier {
    @Environment(\.isFocused) private var focused

    func body(content: Content) -> some View {
        content
            .offset(y: focused ? 24 : 0)
            .animation(.easeOut(duration: 0.2), value: focused)
    }
}

/// A poster's name, and a season's under it, moving out of the way of its
/// cover as the cover lifts: the borderless style moves a title only for
/// an `Image`, and a cover is a view of images, placeholders, and marks.
private struct PosterName: View {
    let name: String
    var season: String? = nil
    /// At the name's line's end, so the name and they span the cover.
    var marks: TileMarks? = nil
    /// Whether it keeps the season's line when there's none, as its
    /// neighbors in a row have one.
    var twoLines = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(name)
                Spacer(minLength: 0)
                marks?.fixedSize()
            }
            if let season {
                Text(season).foregroundStyle(.secondary)
            } else if twoLines {
                Text(verbatim: " ").accessibilityHidden(true)
            }
        }
        .font(.caption)
        .lineLimit(1)
        .modifier(ClearsLift())
    }
}

/// A cover that opens its title (a movie's page, a season's, or a series'
/// seasons), with this person's progress, and its name below: tvOS's
/// lockup (a borderless button), the cover lifting as it's focused and its
/// name moving out of its way.
struct Poster: View {
    let tile: Tile
    /// Whether a series' tile stands for the whole series, not a season.
    var series = false
    /// Whether it's among its series' seasons, named only as the season.
    var amongSeasons = false
    /// Whether it's in a row (a carousel), at the row's height.
    var inRow = false
    /// Whether its name keeps a second line, as others in its row have one.
    var twoLines = false
    @Environment(Library.self) private var library
    @Environment(\.playNow) private var playNow

    /// A row's covers' height: a 2:3 cover's, as wide as a grid's.
    static let rowHeight: CGFloat = 360

    /// A series' seasons, unless it has only one, which it opens itself.
    private var opensSeasons: Bool {
        series && tile.isSeries && library.tiles.contains { $0.key == tile.key && $0.season != tile.season }
    }

    /// The cover itself, whole, which lifts: a movie's filling the
    /// box; a series' (a season's) in its own shape, square or 4:3, as is
    /// every cover in a row.
    private var cover: some View {
        Group {
            if tile.isSeries || inRow {
                CoverImage(cover: tile.cover, aspect: tile.aspect, title: tile.name, shaped: true)
            } else {
                CoverImage(cover: tile.cover, aspect: tile.aspect, title: tile.name)
                    .aspectRatio(2.0 / 3.0, contentMode: .fit)
            }
        }
            // Its copies are all on drives that aren't there, or it's a
            // placeholder, not in the library yet.
            .opacity(tile.unavailable || tile.isWanted ? 0.4 : 1)
            .overlay(alignment: .bottom) { CoverProgress(tile: tile) }
            .clipShape(.rect(cornerRadius: 12))
            // The cover, not its name, is what lifts.
            .hoverEffect(.highlight)
    }

    /// The lockup, its name as wide as its box: in a grid, a movie's 2:3
    /// box, so names line up along a row, a series' cover at its foot,
    /// whole, in its own shape, rather than cropped to fill it; among a
    /// series' seasons, a square, a season's cover fit whole at its center;
    /// in a row, the cover alone, at the row's height.
    private var lockup: some View {
        UnderCover(spacing: 14) {
            if inRow {
                cover.frame(height: Self.rowHeight)
            } else if amongSeasons {
                Color.clear
                    .aspectRatio(1, contentMode: .fit)
                    .overlay { cover }
            } else {
                Color.clear
                    .aspectRatio(2.0 / 3.0, contentMode: .fit)
                    .overlay(alignment: .bottom) { cover }
            }
            if tile.isWanted {
                PosterName(name: tile.name, season: "Not in library", marks: marks)
            } else if amongSeasons {
                PosterName(name: tile.seasonName ?? tile.name, marks: marks)
            } else {
                PosterName(name: tile.name, season: series ? nil : tile.seasonName, marks: marks, twoLines: twoLines)
            }
        }
    }

    /// Its marks, at its name's line's end; a series' tile on a list if any
    /// season is.
    private var marks: TileMarks {
        TileMarks(listed: series ? library.isAnySeasonListed(tile) : library.isListed(tile), watched: tile.watched)
    }

    var body: some View {
        // Typed, as destinations are found by the value's type.
        Group {
            if tile.isWanted {
                // A placeholder: its own page, showing it.
                NavigationLink(value: WantedPageID(key: tile.id)) { lockup }
            } else if opensSeasons {
                NavigationLink(value: SeriesSeasons(key: tile.key)) { lockup }
            } else {
                NavigationLink(value: tile) { lockup }
            }
        }
        .buttonStyle(.borderless)
        // Play/Pause plays it at once, as Apple's apps' tiles do: what its
        // page's Play plays, a series' the season to watch.
        .onPlayPauseCommand {
            if let request = playRequest() { playNow(request) }
        }
        // Pressed and held.
        .contextMenu { TileMenu(tile: tile, series: series && tile.isSeries) }
    }

    /// What its page's Play plays: a movie's or a season's next item; for a
    /// series' tile, the season to watch's (the first not watched through).
    private func playRequest() -> PlayRequest? {
        guard !tile.isWanted, let detail = library.detail(tile.key) else { return nil }
        let season = opensSeasons ? Library.nextSeason(library.seasons(of: tile.key))?.season : tile.season
        return Playback.next(in: detail, season: season)
    }

}

/// Plays a request over the whole navigation stack, as a tile's
/// Play/Pause does: a type, as the environment can't compare a closure, so
/// a closure kept there redrew whatever read it on every update.
struct PlayNow {
    let play: (PlayRequest) -> Void

    func callAsFunction(_ request: PlayRequest) { play(request) }
}

extension EnvironmentValues {
    @Entry var playNow = PlayNow { _ in }
}

private struct SearchView: View {
    @Environment(Library.self) private var library
    @State private var text = ""

    var body: some View {
        PosterGrid(tiles: library.search(text), empty: text.isEmpty ? "Search by title, cast, crew, genre, or network." : "No titles match “\(text)”.", series: true) {} footer: {}
            .searchable(text: $text)
    }
}

/// A series' seasons, as a page under its name: Start Over and Play or
/// Resume for the season to watch, named, Play focused first, and the
/// whole series' watched mark; then its seasons in square cells (specials
/// last), each opening its page.
struct SeasonsView: View {
    let key: String
    @Environment(Library.self) private var library
    @State private var detail: TitleDetail?
    @State private var playing: PlayRequest?
    @FocusState private var playFocused: Bool

    /// With its details if they're kept, so Play is there to focus first;
    /// else read off the main thread, Play focused as they come.
    init(key: String, detail: TitleDetail?) {
        self.key = key
        _detail = State(initialValue: detail)
    }

    var body: some View {
        let seasons = library.seasons(of: key)
        ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                Text(seasons.first?.name ?? "")
                    .font(.title3.weight(.semibold))
                if let detail, let series = library.perTitle(seasons).first {
                    HStack(spacing: 30) {
                        SeriesPlayButtons(detail: detail, seasons: seasons, playFocus: $playFocused) { playing = $0 }
                        // The whole series': a status that pressing toggles,
                        // as a season's is.
                        WatchedToggle(watched: series.watched) { library.markSeriesWatched(series, !series.watched) }
                            .labelStyle(.iconOnly)
                    }
                    .focusSection()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 40)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 48, alignment: .top), count: 6), spacing: 60) {
                ForEach(seasons) { Poster(tile: $0, amongSeasons: true) }
            }
            .padding(.vertical, 40)
        }
        .modifier(FocusesPlayFirst(focus: $playFocused, ready: detail != nil))
        .task(id: library.detailsRevision) {
            let read = await library.loadDetail(key)
            if !Task.isCancelled, read != detail { detail = read }
        }
        .modifier(PlaysFullScreen(request: $playing))
    }
}

/// What a refresh is doing, in a corner; or briefly, what an action this
/// person took came to, if it failed (`Library.said`). Nothing that stays
/// wrong shows here, on every screen: a source's is its row's in Settings,
/// sharing's in Sharing's explanation.
private struct Activity: View {
    @Environment(Library.self) private var library

    var body: some View {
        if let activity = library.activity {
            HStack(spacing: 16) {
                ProgressView()
                Text(activity + "…")
            }
            .font(.caption)
            .padding(24)
        } else if let said = library.said {
            Label(said, systemImage: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(24)
        }
    }
}
#endif
