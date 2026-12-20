import FerryKit
import SwiftUI

/// How a title and its items read, and what to play of them, the same on
/// every platform; each platform lays them out its own way.
extension TitleDetail {
    /// "Action · 2013 · HBO · 1h 49m": genre, year, network, and, for a
    /// movie (`season` nil), its runtime.
    func facts(season: Int?) -> String {
        factList(season: season).map(\.text).joined(separator: " · ")
    }

    /// The facts apart, each with what a search finds titles by it with
    /// (genre, network, and year, `year:1979`: the Mac's links); a
    /// season's year its own release's (`released:s01`), if known.
    func factList(season: Int?) -> [(text: String, search: String?)] {
        let runtime = season == nil ? items.first?.runtime : nil
        let released = fields[season.map { $0 > 0 ? String(format: "released:s%02d", $0) : "released" } ?? "released"] ?? fields["released"]
        let year = released.map { String($0.prefix(4)) } ?? self.year.map(String.init)
        return [(fields["genre"], fields["genre"]), (year, year.map { "year:\($0)" }), (fields["network"], fields["network"]), (runtime, nil)]
            .compactMap { fact in fact.0.map { ($0, fact.1) } }
    }

    /// A movie's description, or a season's (its series').
    var summary: String? { fields["description"] ?? items.first?.fields["description"] }

    /// Its content rating, as its files say it ("PG-13", "TV-MA").
    var rating: String? { fields["rating"] }

    /// A movie's credits, as its file gives them: its artist (unless it's
    /// its directors), directors, cast, screenwriters, and producers, those
    /// it names (`Credit.of`).
    var credits: [Credit] { Credit.of(fields) }

    /// A movie's audio and subtitle tracks, as rows like its credits'
    /// (`Track.rows`).
    var tracks: [Credit] { Track.rows(fields) }
}

/// A content rating, as the TV app shows one among a title's facts: its
/// text in a small bordered box, said as "Rated PG-13".
struct RatingBadge: View {
    let rating: String

    init(_ rating: String) { self.rating = rating }

    var body: some View {
        Text(rating)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
            .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(.secondary, lineWidth: 1))
            .fixedSize()
            .accessibilityLabel("Rated \(rating)")
            .help("Rated \(rating)")
    }
}

extension TitleDetail {

    /// `chosen`, if any of `items` has it, else the best this device plays
    /// (`QualityChoice.best`).
    func quality(for items: [Item], chosen: String?) -> String? {
        guard let chosen, items.contains(where: { $0.qualities.contains { $0.label == chosen } }) else { return QualityChoice.best(items) }
        return chosen
    }
}

extension TitleDetail {
    /// What a movie's Download downloads, as the version Play plays: an
    /// item alone, if it's a whole file; a version of parts alone, all its
    /// parts. With its key, and its name among the movie's versions.
    var downloadTarget: (key: String, items: [Item], name: String)? {
        guard let item = items.first(where: \.next) ?? items.first else { return nil }
        if let part = item.key.range(of: "/p/") {
            let version = String(item.key[..<part.lowerBound])
            if !items.contains(where: { $0.key == version }) {
                return ("\(key)/\(version)", items.filter { $0.key.hasPrefix(version + "/p/") }, item.version ?? item.label)
            }
        }
        return ("\(key)/\(item.key)", [item], item.label)
    }
}

extension TitleDetail.Item {
    /// Its runtime, e.g., "44m" or "1h 49m".
    var runtime: String? { fields["duration"].flatMap(Int.init).flatMap(Runtime.format) }

    /// Begun but not finished.
    var inProgress: Bool { !watched && position > 0 }
}

extension [TitleDetail.Item] {
    /// The longest runtime among them, for each row to keep its width, so
    /// the marks before it line up down a list (`RuntimeText`).
    var widestRuntime: String? { compactMap(\.runtime).max { $0.count < $1.count } }
}

/// An item's runtime at its row's end, as wide as its list's widest
/// (`widest`), right-aligned, so the marks before it line up whatever each
/// runtime's width.
struct RuntimeText: View {
    let runtime: String?
    let widest: String?

    var body: some View {
        ZStack(alignment: .trailing) {
            if let widest { Text(widest).hidden() }
            if let runtime { Text(runtime) }
        }
        .monospacedDigit()
    }
}

enum Runtime {
    /// "44m", "1h 49m", or under a minute, "40s" (FerryKit's `ItemLength`).
    static func format(_ ms: Int) -> String? { ItemLength.string(ms: Int64(ms)) }
}

extension Playback {
    /// What Play plays: a movie's item, or a season's episode in progress,
    /// else its next unwatched (its first, if all are watched).
    static func nextItem(_ detail: TitleDetail, season: Int?) -> TitleDetail.Item? {
        let items = items(detail, season: season)
        return items.isEmpty ? nil : items[nextIndex(items)]
    }

    /// Start Over, beside Resume (on the Apple TV): the symbol of a button
    /// that plays what Resume would, from its beginning (to the start, not
    /// rewinding).
    static let startOverSymbol = "backward.end.fill"

    /// "Play", "Resume", "Play Episode 3", "Resume Special", "Play March 12"
    /// (the episode's label, as the core gives it), or `season` in its
    /// place ("Resume Season 2", a series' Play).
    static func playLabel(_ next: TitleDetail.Item?, season: String? = nil) -> String {
        guard let next else { return "Play" }
        let verb = next.inProgress ? "Resume" : "Play"
        if let name = season ?? (next.episode != nil ? next.label : nil) { return "\(verb) \(name)" }
        return verb
    }

    /// Whether Apple's players play a copy, by its format: MP4, M4V, or
    /// MOV, not MKV or ISO.
    static func playsNatively(_ url: URL) -> Bool {
        ["mp4", "m4v", "mov"].contains(url.pathExtension.lowercased())
    }

    /// Play's label, saying so if it opens VLC (its first copy one Apple's
    /// players can't play, and VLC installed), which starts at the
    /// beginning, as where it stops isn't seen.
    @MainActor static func playLabel(_ next: TitleDetail.Item?, in detail: TitleDetail, quality: String?, season: String? = nil) -> String {
        guard let next, let first = copies(next, quality: quality, in: detail).copies.first.flatMap({ URL(string: $0.url) }),
              !playsNatively(first), VLC.installed else { return playLabel(next, season: season) }
        return next.episode != nil ? "Play \(season ?? next.label) in VLC" : "Play in VLC"
    }
}

/// Which quality a player plays, as the core ranks it (`cq_play_rank`, as
/// Same as Playing downloads): one there, then one in a format it plays
/// (MP4, MOV, or M4V; not MKV or ISO), at the most its display shows
/// (`DownloadSettings.playingLines`), else the least above that; the first
/// of equals.
enum QualityChoice {
    static func best(_ items: [TitleDetail.Item]) -> String? {
        let lines = DownloadSettings.playingLines(displayHeight: Double(Platform.displayHeight))
        return items.lazy.flatMap(\.qualities).max { $0.playRank(lines: lines) < $1.playRank(lines: lines) }?.label
    }

    /// The items' qualities for a picker, by label: highest resolution
    /// first, those of unknown resolution last, then by short name.
    static func labels(_ items: [TitleDetail.Item]) -> [String] {
        var seen: [String: TitleDetail.Quality] = [:]
        for q in items.lazy.flatMap(\.qualities) where seen[q.label] == nil { seen[q.label] = q }
        return seen.values.sorted {
            ($0.height ?? 0, $1.short) > ($1.height ?? 0, $0.short)
        }.map(\.label)
    }

    /// A quality's name for a picker, by its label.
    static func name(_ label: String, in items: [TitleDetail.Item]) -> String {
        items.lazy.flatMap(\.qualities).first { $0.label == label }?.name ?? label
    }

    /// Each quality's short name for a picker, as the core names it (see
    /// views.zig); the full name is the picker's help.
    static func shortNames(_ labels: [String], in items: [TitleDetail.Item]) -> [String: String] {
        var out: [String: String] = [:]
        for q in items.lazy.flatMap(\.qualities) where labels.contains(q.label) && out[q.label] == nil { out[q.label] = q.short }
        return out
    }
}

/// The lists and watched marks of a movie or a season, for the platform
/// to lay out and style.
struct Marks: View {
    let detail: TitleDetail
    let items: [TitleDetail.Item]
    /// The season they're of, which goes on a list on its own.
    var season: Int? = nil
    @Environment(Library.self) private var library

    var body: some View {
        let watched = !items.isEmpty && items.allSatisfy(\.watched)
        ListsMenu(key: Library.listKey(detail.key, season: season))
        WatchedToggle(watched: watched) {
            let keys = Library.itemKeys(items, of: detail)
            if watched { library.markUnwatched(keys) } else { library.markWatched(keys) }
        }
    }
}

/// Watched, as every player marks it, on tiles and items' rows alike, at
/// the end of a name's line: green, not the accent color, which is white
/// on tvOS.
struct WatchedMark: View {
    var body: some View {
        Image(systemName: "checkmark.circle.fill")
            .foregroundStyle(.green)
            .accessibilityLabel("Watched")
            .help("Watched")
    }
}

/// A status that pressing toggles: whether a title (or a whole series) is
/// watched, its check the watched mark's.
struct WatchedToggle: View {
    let watched: Bool
    let toggle: () -> Void

    var body: some View {
        FinishedToggle(finished: watched, words: .init(finished: "Watched", unfinished: "Unwatched"), toggle: toggle)
    }
}

extension View {
    /// Says so over a shelf without `tiles`: `empty` says why, or what to
    /// do; with a `search`, that nothing matches it (the system's).
    func nothingHere(_ tiles: [Tile], _ empty: String, search: String = "") -> some View {
        overlay {
            if tiles.isEmpty {
                if search.isEmpty {
                    OrGettingLibrary { ContentUnavailableView("Nothing Here", systemImage: "film.stack", description: Text(empty)) }
                } else {
                    ContentUnavailableView.search(text: search)
                }
            }
        }
    }
}

/// What an empty shelf says, `otherwise`; but while a library just joined
/// has no titles and has reached none of its devices (`FirstSync`), that
/// it's getting the library (FerryKit's `GettingLibrary`), not that it's
/// empty.
struct OrGettingLibrary<Otherwise: View>: View {
    @ViewBuilder let otherwise: Otherwise
    @Environment(Library.self) private var library

    var body: some View {
        if library.tiles.isEmpty, library.firstSync.waiting {
            GettingLibrary(library.firstSync, app: "Cinematheque", bringing: library.status?.carryPending ?? false)
        } else {
            otherwise
        }
    }
}

/// Mark as Watched, unless it is, and Mark as Unwatched, once begun
/// (forgetting where it stopped, too), each by `mark`, for a tile's menu.
struct WatchedItems: View {
    let tile: Tile
    let mark: (Bool) -> Void

    var body: some View {
        if !tile.watched { Button("Mark as Watched", systemImage: "checkmark.circle") { mark(true) } }
        if tile.started { Button("Mark as Unwatched", systemImage: "circle") { mark(false) } }
    }
}

/// A tile's context menu, on every platform: Add to List, its lists
/// (`ListToggles`), as only a movie or a season goes on lists, so a
/// series' tile (`series`) has them only for its one season, as Music's
/// Add to a Playlist; Remove from `list`, the list it's shown in, if this
/// person's (another's shared list is only theirs to change, as this app
/// reads no collaborative lists); and its watched marks, a series' tile's
/// the whole series'. A placeholder's is empty, as there's nothing to it
/// but its tile.
struct TileMenu: View {
    let tile: Tile
    var series = false
    var list: UserList? = nil
    @Environment(Library.self) private var library

    var body: some View {
        #if DEBUG
        // Temporary trace (the Mac's submenu closing): to be removed.
        let _ = Library.trace("TileMenu \(tile.id) watched=\(tile.watched) started=\(tile.started) seasons=\(series ? library.seasons(of: tile.key).count : 0)")
        #endif
        if !tile.isWanted {
            let seasons = series ? library.seasons(of: tile.key) : []
            if let own = series ? (seasons.count == 1 ? seasons[0] : nil) : tile {
                Menu("Add to List", systemImage: "star") { ListToggles(key: own.id) }
                if let list, list.isMine {
                    Button("Remove from \(list.name)", systemImage: "star.slash") { library.removeFromList(own.id, list.id) }
                }
            }
            WatchedItems(tile: tile) { series ? library.markSeriesWatched(tile, $0) : library.markWatched(tile, $0) }
        }
    }
}

/// A list's own actions but renaming: Share… or Stop Sharing, and Delete
/// List….
struct ListActions: View {
    let list: UserList
    @Environment(Library.self) private var library
    @Environment(WindowRequests.self) private var requests

    var body: some View {
        if list.isShared {
            Button("Stop Sharing", systemImage: "person.2.slash") { library.stopSharingList(list.id) }
        } else {
            Button("Share…", systemImage: "person.2") { requests.sharingList = list }
        }
        // In a menu, apart from the rest; on the Apple TV, a row of buttons.
        #if !os(tvOS)
        Divider()
        #endif
        Button("Delete List…", systemImage: "trash", role: .destructive) { requests.deletingList = list }
    }
}

/// Start Over (partway) before Play or Resume, as a player's timeline
/// starts at its leading edge: on the Mac and iPhone, Start Over by its
/// symbol (named as help), Play filling the row, on the Mac its symbol
/// alone (its words as help) where its words don't fit; `playFocus`, if
/// given, follows Play's focus. `named`, a season's name, names what Play
/// plays, as a series' does.
struct PlayButtons: View {
    let detail: TitleDetail
    let season: Int?
    let quality: String?
    var named: String? = nil
    var playFocus: FocusState<Bool>.Binding? = nil
    let play: (PlayRequest) -> Void

    var body: some View {
        let next = Playback.nextItem(detail, season: season)
        if next?.inProgress == true {
            Button("Start Over", systemImage: Playback.startOverSymbol) {
                if let request = Playback.next(in: detail, season: season, quality: quality)?.fromBeginning { play(request) }
            }
            #if !os(tvOS)
            .labelStyle(.iconOnly)
            .buttonStyle(.bordered)
            .help("Start Over")
            #endif
        }
        let button = Button {
            if let request = Playback.next(in: detail, season: season, quality: quality) { play(request) }
        } label: {
            let title = Playback.playLabel(next, in: detail, quality: quality, season: named)
            #if os(macOS)
            ViewThatFits(in: .horizontal) {
                Label(title, systemImage: "play.fill")
                Label(title, systemImage: "play.fill").labelStyle(.iconOnly).help(title)
            }
            .frame(maxWidth: .infinity)
            #elseif os(iOS)
            Label(title, systemImage: "play.fill")
                .frame(maxWidth: .infinity)
            #else
            Label(title, systemImage: "play.fill")
            #endif
        }
        #if !os(tvOS)
        .buttonStyle(.borderedProminent)
        #endif
        .disabled(next == nil)
        if let playFocus { button.focused(playFocus) } else { button }
    }
}

/// A series' Start Over and Play or Resume, for the season to watch (the
/// first not watched through), named ("Resume Season 2"), as Play alone
/// says nothing of which: on every platform's series page or inspector.
struct SeriesPlayButtons: View {
    let detail: TitleDetail
    let seasons: [Tile]
    var playFocus: FocusState<Bool>.Binding? = nil
    let play: (PlayRequest) -> Void

    var body: some View {
        let up = Library.nextSeason(seasons)
        PlayButtons(detail: detail, season: up?.season, quality: nil, named: up?.seasonName, playFocus: playFocus, play: play)
    }
}

/// An item's row on the Apple TV and the iPhone, where the whole row plays
/// it, as the Mac's inspector and the web client lay theirs out: its name,
/// then on its first line's baseline (not centered on the bar under a begun
/// one), on the iPhone its download mark (`ItemDownloadMark`), the watched
/// mark, and its runtime at the line's end; partway, a thin bar under it.
struct ItemLine: View {
    let item: TitleDetail.Item
    var name: String? = nil
    /// Its list's widest runtime, the width its own keeps.
    var widest: String? = nil
    #if os(iOS)
    /// Its key, `title/item`, for its download mark.
    let key: String
    #endif

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Label {
                VStack(alignment: .leading) {
                    Text(name ?? item.name)
                    if item.inProgress, item.duration > 0 {
                        ProgressView(value: Double(item.position), total: Double(item.duration))
                    }
                }
            } icon: {
                Image(systemName: "play.circle")
            }
            Spacer()
            #if os(iOS)
            ItemDownloadMark(key: key)
            #endif
            if item.watched { WatchedMark() }
            RuntimeText(runtime: item.runtime, widest: widest).foregroundStyle(.secondary)
        }
    }
}

/// A cover over what's under it (its name), each as wide as
/// the cover and no wider, so a long name is cut short or wraps rather
/// than widening its tile, whose cover takes the width its shape gives it,
/// and the gaps along a row.
struct UnderCover: Layout {
    var spacing: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let first = subviews.first else { return .zero }
        let cover = first.sizeThatFits(proposal)
        let below = subviews.dropFirst().map { $0.sizeThatFits(ProposedViewSize(width: cover.width, height: nil)).height }
        return CGSize(width: cover.width, height: below.reduce(cover.height) { $0 + spacing + $1 })
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let first = subviews.first else { return }
        let cover = first.sizeThatFits(proposal)
        first.place(at: bounds.origin, proposal: ProposedViewSize(cover))
        var y = bounds.minY + cover.height
        for subview in subviews.dropFirst() {
            let width = ProposedViewSize(width: cover.width, height: nil)
            y += spacing
            subview.place(at: CGPoint(x: bounds.minX, y: y), proposal: width)
            y += subview.sizeThatFits(width).height
        }
    }
}

/// A tile's marks, at its name line's end, under its cover, on every
/// platform, so the cover shows whole: downloaded (the Mac's own), on a
/// list, and watched.
struct TileMarks: View {
    let listed: Bool
    let watched: Bool
    var downloaded = false

    var body: some View {
        HStack(spacing: 3) {
            if downloaded { DownloadedMark() }
            if listed { ListedMark() }
            if watched { WatchedMark() }
        }
    }
}

/// Downloaded to this device (the Mac's), as tiles and rows mark it: a
/// blue arrow.
struct DownloadedMark: View {
    var body: some View {
        Image(systemName: "arrow.down.circle.fill")
            .foregroundStyle(.blue)
            .accessibilityLabel("Downloaded")
            .help("Downloaded")
    }
}

/// On a list, as every player marks it, on tiles, rows, and the Lists
/// menu alike: a yellow star.
struct ListedMark: View {
    var body: some View {
        Image(systemName: "star.fill")
            .foregroundStyle(.yellow)
            .accessibilityLabel("On a list")
            .help("On a list")
    }
}

/// How far through a tile is, as a thin bar along its cover's foot, white
/// on a translucent track, as the web client draws it, so the art shows
/// through rather than being covered; nothing when it's not begun, or
/// watched. Drawn, not the system's ProgressView, whose track can't be made
/// translucent.
struct CoverProgress: View {
    let tile: Tile

    #if os(tvOS)
    private static let height: CGFloat = 6
    private static let inset: CGFloat = 12
    #else
    private static let height: CGFloat = 4
    private static let inset: CGFloat = 8
    #endif

    var body: some View {
        if !tile.watched, tile.progress > 0 {
            Capsule()
                .fill(.white.opacity(0.35))
                .overlay(alignment: .leading) {
                    GeometryReader { space in
                        Capsule().fill(.white).frame(width: space.size.width * min(max(tile.progress, 0), 1))
                    }
                }
                .frame(height: Self.height)
                .padding(Self.inset)
                .accessibilityElement()
                .accessibilityLabel("\(Int((tile.progress * 100).rounded())) percent watched")
        }
    }
}

/// A movie's or a season's lists, as a menu: its star filled if it's on
/// any, its name the same whatever it's on, so nothing beside it moves.
struct ListsMenu: View {
    let key: String
    @Environment(Library.self) private var library

    var body: some View {
        ListsStar(on: library.lists(holding: key).map(\.name)) { ListToggles(key: key) }
    }
}

/// A menu's lists, each checked if `key` is on it, chosen to put it on or
/// take it off; then New List…, putting it on the new one.
struct ListToggles: View {
    let key: String
    @Environment(Library.self) private var library
    @Environment(WindowRequests.self) private var requests

    var body: some View {
        #if DEBUG
        let _ = Library.trace("ListToggles \(key) lists=\(library.myLists.count)")
        #endif
        ForEach(library.myLists) { list in
            Toggle(list.name, isOn: Binding(get: { list.titles.contains(key) }, set: { $0 ? library.addToList(key, list.id) : library.removeFromList(key, list.id) }))
        }
        if !library.myLists.isEmpty { Divider() }
        Button("New List…") { requests.listPrompt = .init(kind: .create(adding: [key])) }
    }
}

/// Asking for a list's name: a new one's (to put titles on: a title, or a
/// series' seasons), or another for one.
struct ListPrompt: Identifiable {
    enum Kind {
        case create(adding: [String])
        case rename(UserList)
    }

    let id = UUID()
    let kind: Kind
}

/// What a window asks of the person: a list's name, or a confirmation;
/// each window's own (`windowRequests`), as the library is every
/// window's, and a dialog shown from its state showed in every library
/// window at once, the system moving it between them. Whatever asks (a
/// context menu, the menu bar's command for the window in front, a
/// Library method needing a confirmation) sets it in its window's.
@MainActor @Observable
final class WindowRequests {
    /// A list's name asked for (a new one's, or another for one), and a
    /// list to delete once confirmed, wherever in the window it was asked
    /// from (a context menu's gone by the time it's answered).
    var listPrompt: ListPrompt?
    var deletingList: UserList?
    /// A list to share once confirmed, as other members' devices keep what
    /// they receive.
    var sharingList: UserList?
    /// Downloads to delete once confirmed, since they hold only copies
    /// (`Library.deleteDownload`).
    var deletingDownloads: String?
    /// A list whose downloads to delete once confirmed, as some are only
    /// copies (`Library.deleteDownloads(of:)`).
    var deletingListDownloads: UserList?
}

extension View {
    /// The window's own requests (`WindowRequests`), at its root: in its
    /// environment, and on the Mac the menu bar's, while it's in front.
    func windowRequests() -> some View {
        modifier(OwnRequests())
    }
}

private struct OwnRequests: ViewModifier {
    @State private var requests = WindowRequests()

    func body(content: Content) -> some View {
        content
            .environment(requests)
            #if os(macOS)
            .focusedSceneValue(\.requests, requests)
            #endif
    }
}

/// Answers the window's requests about lists (`WindowRequests`): a
/// list's name (on tvOS, the full-screen keyboard at once, as Settings'
/// names, an alert's field bringing up the keyboard over it; on iOS, a
/// sheet, as Reminders' Add List, a menu holding no field; on the Mac, the
/// browser makes it, named in place in the sidebar), and deleting or
/// sharing one, confirmed first, as it's for good.
struct ListRequests: ViewModifier {
    @Environment(Library.self) private var library
    @Environment(WindowRequests.self) private var requests

    func body(content: Content) -> some View {
        let renaming: UserList? = if case .rename(let list) = requests.listPrompt?.kind { list } else { nil }
        let prompting = Binding(get: { requests.listPrompt != nil }, set: { if !$0 { requests.listPrompt = nil } })
        content
            #if os(tvOS)
            .background {
                KeyboardField(title: renaming == nil ? "New List" : "Rename List", text: renaming?.name ?? "", typing: prompting) { answer($0) }
                    .unseen()
            }
            #elseif os(iOS)
            .sheet(isPresented: prompting) {
                ListNameSheet(title: renaming == nil ? "New List" : "Rename List", action: renaming == nil ? "Create" : "Rename", name: renaming?.name ?? "") { answer($0) }
            }
            #endif
            .confirmationDialog("Delete “\(requests.deletingList?.name ?? "")”?", isPresented: Binding(get: { requests.deletingList != nil }, set: { if !$0 { requests.deletingList = nil } }), titleVisibility: .visible, presenting: requests.deletingList) { list in
                Button("Delete List", role: .destructive) { library.removeList(list.id) }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("Its titles stay in the library. This can’t be undone.")
            }
            .confirmationDialog("Share “\(requests.sharingList?.name ?? "")” with everyone in the library?", isPresented: Binding(get: { requests.sharingList != nil }, set: { if !$0 { requests.sharingList = nil } }), titleVisibility: .visible, presenting: requests.sharingList) { list in
                Button("Share") { library.shareList(list.id) }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("They’ll see its titles, and only you can change it. If you stop sharing it, their devices keep what they’ve already received.")
            }
    }

    /// A blank name is ignored, as the keyboard can't refuse one.
    private func answer(_ typed: String) {
        let named = typed.trimmingCharacters(in: .whitespaces)
        guard let prompt = requests.listPrompt, !named.isEmpty else { return }
        switch prompt.kind {
        case .create(let keys):
            library.createList(named: named, holding: keys)
        case .rename(let list):
            library.renameList(list.id, to: named)
        }
    }
}

#if os(iOS)
/// A list's name, in a small sheet: typed, with the keyboard up, and made
/// by Return or `action`; Cancel leaves it.
private struct ListNameSheet: View {
    let title: String
    let action: String
    @State var name: String
    let done: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @FocusState private var typing: Bool

    init(title: String, action: String, name: String, done: @escaping (String) -> Void) {
        self.title = title
        self.action = action
        _name = State(initialValue: name)
        self.done = done
    }

    private var blank: Bool { name.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $name, prompt: Text("Watchlist"))
                    .focused($typing)
                    .submitLabel(.done)
                    .onSubmit(finish)
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button(action, action: finish).disabled(blank) }
            }
            .onAppear { typing = true }
        }
        .presentationDetents([.height(200)])
    }

    private func finish() {
        guard !blank else { return }
        done(name)
        dismiss()
    }
}
#endif

#if os(tvOS) || os(iOS)
/// The quality a title page plays in, by short names (the Apple TV's and
/// the iPhone's): a picker, or, of one quality, it as text, so every title
/// says what it plays in.
struct QualityPicker: View {
    let detail: TitleDetail
    let items: [TitleDetail.Item]
    @Binding var chosen: String?

    var body: some View {
        let labels = QualityChoice.labels(items)
        let short = QualityChoice.shortNames(labels, in: items)
        if labels.count == 1, let label = labels.first {
            Text(short[label] ?? label)
                #if os(iOS)
                .font(.subheadline)
                #endif
                .foregroundStyle(.secondary)
        } else if labels.count > 1 {
            Picker(selection: Binding(get: { detail.quality(for: items, chosen: chosen) }, set: { chosen = $0 })) {
                ForEach(labels, id: \.self) { Text(short[$0] ?? $0).tag(Optional($0)) }
            } label: {
                Label("Quality", systemImage: "slider.horizontal.3")
            }
            .pickerStyle(.menu)
        }
    }
}
#endif
