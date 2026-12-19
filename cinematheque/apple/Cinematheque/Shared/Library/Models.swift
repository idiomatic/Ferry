import CCinematheque
import CFerry
import FerryKit
import Foundation
import FreightKit

extension Cover {
    /// The core's (`cq_cover`): a byte range of a file in a source, and
    /// the same file at others.
    nonisolated init(_ c: cq_cover) {
        let others = (0..<c.other_count).compactMap { c.others[$0].map { String(cString: $0) } }
        self.init(url: String(cString: c.url), others: others, offset: Int(c.offset), length: Int(c.length), stamp: String(cString: c.stamp))
    }
}

/// A count the core gives as -1 for none.
nonisolated func optional(_ n: Int32) -> Int? {
    n < 0 ? nil : Int(n)
}

/// Fields the core gives, by name.
nonisolated func fieldsOf(_ fields: UnsafePointer<cq_field>?, _ count: Int) -> [String: String] {
    var out: [String: String] = [:]
    for i in 0..<count { out[String(cString: fields![i].name)] = String(cString: fields![i].value) }
    return out
}

/// A title's kind, as the core names it.
nonisolated enum TitleKind: Hashable {
    case movie, series
}

/// One tile of the grid: a movie, or a season of a series.
nonisolated struct Tile: Identifiable, Hashable {
    let key: String
    let name: String
    let year: Int?
    let kind: TitleKind
    let season: Int?
    let cover: Cover?
    /// The cover's width over its height, if the core could read it.
    let aspect: Double?
    /// This person's: every item watched; how far along (0 to 1), by running
    /// time: how many milliseconds have `elapsed` (watched items whole,
    /// those partway to their positions) of the `runtime`; and whether any
    /// item has progress.
    var watched: Bool
    var progress: Double
    var elapsed: Int
    let runtime: Int
    var started: Bool
    /// How many items it holds: a season's episodes (an episode's versions
    /// and parts counting once), a movie's versions and parts.
    let items: Int
    /// Every copy it has is on a drive that isn't there (an unavailable
    /// directory of its source's): shown dimmed.
    var unavailable = false
    /// Its title's place in each order, as the core decides them.
    let order: Order
    /// A placeholder's note (empty if none): a title not in the library
    /// yet, put on a list by name, which its file's tile takes the place of
    /// when it comes, as it's keyed alike.
    var wanted: String? = nil
    /// What a search finds it by: its name, the core's details, and
    /// whether it has a cover (`Search.text`).
    let searched: Search.Index

    var isWanted: Bool { wanted != nil }

    /// A placeholder's tile, from its key (`t/m/<name>/<year>`, or a
    /// season's, `t/s/<name>/<year>#<season>`) and its name as typed.
    init(wanted w: UserList.Wanted) {
        let fields = Wanting(w)
        self.init(key: String(w.key.split(separator: "#", maxSplits: 1)[0]), name: w.name, year: fields.year, kind: fields.kind,
                  season: fields.season, cover: nil, aspect: nil, watched: false, progress: 0, elapsed: 0,
                  runtime: 0, started: false, items: 0, order: .init(title: .max, released: nil, added: nil, modified: nil, watched: nil),
                  wanted: w.note)
    }

    init(key: String, name: String, year: Int?, kind: TitleKind, season: Int?, cover: Cover?, aspect: Double?, watched: Bool, progress: Double,
         elapsed: Int, runtime: Int, started: Bool, items: Int, unavailable: Bool = false, order: Order, wanted: String? = nil, searched: Search.Index? = nil) {
        self.key = key
        self.name = name
        self.year = year
        self.kind = kind
        self.season = season
        self.cover = cover
        self.aspect = aspect
        self.watched = watched
        self.progress = progress
        self.elapsed = elapsed
        self.runtime = runtime
        self.started = started
        self.items = items
        self.unavailable = unavailable
        self.order = order
        self.wanted = wanted
        self.searched = searched ?? Search.text(name: name)
    }

    /// Places counting from what comes first in each order's usual
    /// direction (A to Z, the newest released, the latest added, the
    /// latest watched); a title with nothing to order it by has none, and
    /// goes last.
    struct Order: Hashable {
        let title: Int
        let released: Int?
        let added: Int?
        let modified: Int?
        let watched: Int?
    }

    /// The core's tiles.
    static func all(_ list: cq_tile_list) -> [Tile] {
        (0..<list.count).map { Tile(list.items[$0]) }
    }

    init(_ t: cq_tile) {
        self.init(key: String(cString: t.key), name: String(cString: t.name), year: optional(t.year), kind: t.kind == CQ_SERIES ? .series : .movie,
                  season: optional(t.season), cover: t.cover.map { Cover($0.pointee) }, aspect: t.aspect > 0 ? t.aspect : nil, watched: t.watched,
                  progress: t.progress, elapsed: Int(t.elapsed), runtime: Int(t.runtime), started: t.started, items: Int(t.items),
                  unavailable: t.unavailable,
                  order: .init(title: Int(t.order.title), released: optional(t.order.released), added: optional(t.order.added),
                               modified: optional(t.order.modified), watched: optional(t.order.watched)),
                  searched: Search.text(name: String(cString: t.name), details: String(cString: t.details), cover: t.cover != nil))
    }

    var id: String { season.map { "\(key)#\($0)" } ?? key }
    var isSeries: Bool { kind == .series }
    /// "Season 3", "Specials" for season 0, or a dated series' season's
    /// year alone, "2026" (a season of 1000 or more, as the core reads
    /// it), as "Season 2026" read as a 2,026th.
    var seasonName: String? { season.map { $0 == 0 ? "Specials" : $0 >= 1000 ? String($0) : "Season \($0)" } }
}

/// A full item key, as the core writes it: its title's key (four segments,
/// `t/s/<name>/<year>`), then the item's (`v/-`; `e/s03e17`, `e/s2024e0312`
/// dated, `e/s00-<title>` a special, each perhaps with `/v/…` and `/p/<n>`).
nonisolated struct ItemKey {
    let title: String
    /// The item's key within its title, as `TitleDetail.Item.key`.
    let item: String
    /// An episode's season (a dated one's, its year; a special's, 0).
    let season: Int?

    init?(_ key: String) {
        let parts = key.split(separator: "/", maxSplits: 4, omittingEmptySubsequences: false)
        guard parts.count == 5 else { return nil }
        title = parts[0..<4].joined(separator: "/")
        item = String(parts[4])
        season = item.hasPrefix("e/s") ? Int(item.dropFirst(3).prefix(while: \.isNumber)) : nil
    }

    /// Its tile's ID: its title's key, or its season's (`<title>#<season>`).
    var tile: String { season.map { "\(title)#\($0)" } ?? title }

    /// A movie's or season's key as downloads take it: its title's, or a
    /// season's `<title>/e/s01` (two digits at least, as episodes' are).
    static func download(title: String, season: Int?) -> String {
        season.map { title + String(format: "/e/s%02d", $0) } ?? title
    }

    /// As `download(title:season:)`, by a tile's ID (`<title>#<season>`).
    static func download(tile id: String) -> String {
        guard let mark = id.firstIndex(of: "#") else { return id }
        return download(title: String(id[..<mark]), season: Int(id[id.index(after: mark)...]))
    }
}

/// One title in full: its metadata, covers, items, and where each copy is.
/// It and its items compare by a hash of what they hold, taken as they're
/// read (off the main thread), as SwiftUI compares them at each redraw: a
/// long series' every episode and copy, compared whole, took a second on
/// an Apple TV.
nonisolated struct TitleDetail: Equatable {
    struct Copy: Hashable {
        let url: String
        let size: Int
        let source: String
        /// On a drive that isn't there: tried last.
        var unavailable = false
    }

    struct Quality: Hashable {
        let label: String
        /// As its sources give it.
        let name: String
        /// For a picker, as the core names it ("1080p", "4K HDR", "720p
        /// Very Fast").
        let short: String
        /// Its resolution's lines (2160 for 4K), if it says.
        let height: Int?
        /// Whether Apple's players play one of its copies, and one's there
        /// (not on a drive unplugged), as the core weighs them
        /// (`QualityChoice.best`).
        let plays: Bool
        let present: Bool
        let copies: [Copy]

        /// How much Play, showing `lines`, wants it, the most first, as the
        /// core ranks it (`cq_play_rank`), Same as Playing's downloads alike.
        func playRank(lines: UInt32) -> Int64 {
            cq_play_rank(lines, Int32(height ?? -1), plays, present)
        }
    }

    /// An item, as the core names it (no key is read here).
    struct Item: Hashable, Identifiable {
        let key: String
        /// An episode's season and number (a special's number null; a dated
        /// one's season its year).
        let season: Int?
        let number: Int?
        /// "Episode 3", "Special", "March 12", or a version's name.
        let label: String
        /// In a list: "3. Title", or a special's or dated episode's title.
        let name: String
        /// A dated episode's air date, `2024-03-12`.
        let aired: String?
        /// An episode's `title`, `description`, and `duration`.
        let fields: [String: String]
        let qualities: [Quality]
        /// This person's progress, in milliseconds.
        let position: Int
        let duration: Int
        let watched: Bool
        /// The one Play plays, of its season or the movie's versions, as
        /// the core decides.
        let next: Bool
        /// A movie's item's version, its parts' alike ("Standard").
        let version: String?
        /// Whether it was described from one of its files as that file is
        /// now, as the core decides; else it's described as it's shown.
        let described: Bool?
        /// The key of the item that plays on after it, as the core
        /// decides (`Playback.after`).
        let after: String?
        var id: String { key }
        /// What it holds, hashed as it's read.
        private var digest = 0

        /// An episode's season and number (a special's, 0).
        var episode: (season: Int, number: Int)? { season.map { ($0, number ?? 0) } }

        static func == (a: Item, b: Item) -> Bool { a.digest == b.digest && a.key == b.key }
        func hash(into hasher: inout Hasher) { hasher.combine(digest) }

        fileprivate mutating func sign() {
            var h = Hasher()
            h.combine(key)
            h.combine(season)
            h.combine(number)
            h.combine(label)
            h.combine(name)
            h.combine(aired)
            h.combine(fields)
            h.combine(qualities)
            h.combine(position)
            h.combine(duration)
            h.combine(watched)
            h.combine(next)
            h.combine(version)
            h.combine(described)
            h.combine(after)
            digest = h.finalize()
        }
    }

    let key: String
    let name: String
    let year: Int?
    /// `description`, `genre`, `released`, and `network`.
    let fields: [String: String]
    /// By field: `art`, `art:s01`...
    let covers: [String: Cover]
    let items: [Item]
    /// A series' whole; nil for a movie.
    let seriesSummary: SeriesSummary?
    /// Each of a series' seasons' own, by its number.
    let seasonSummaries: [Int: SeriesSummary]
    private let digest: Int

    static func == (a: TitleDetail, b: TitleDetail) -> Bool { a.digest == b.digest && a.key == b.key }

    init(_ t: cq_title_detail) {
        key = String(cString: t.key)
        name = String(cString: t.name)
        year = optional(t.year)
        fields = fieldsOf(t.fields, t.field_count)
        var covers: [String: Cover] = [:]
        for i in 0..<t.cover_count { covers[String(cString: t.covers[i].field)] = Cover(t.covers[i].cover) }
        self.covers = covers
        items = (0..<t.item_count).map { Item(t.items[$0]) }
        seriesSummary = t.summary.map { SeriesSummary(.series, $0.pointee) }
        seasonSummaries = Dictionary(uniqueKeysWithValues: (0..<(t.season_summaries == nil ? 0 : t.season_count)).map {
            (Int(t.seasons[$0]), SeriesSummary(.season, t.season_summaries[$0]))
        })
        var h = Hasher()
        h.combine(name)
        h.combine(year)
        h.combine(fields)
        h.combine(covers)
        h.combine(items)
        h.combine(seriesSummary)
        h.combine(seasonSummaries)
        digest = h.finalize()
    }
}

extension SeriesSummary {
    nonisolated init(_ scope: Scope, _ s: cq_series_summary) {
        let credited = { (list: UnsafePointer<cq_credited>?, count: Int) in
            (0..<count).map { Credited(name: String(cString: list![$0].name), episodes: Int(list![$0].episodes)) }
        }
        self.init(scope, firstYear: optional(s.first_year), lastYear: optional(s.last_year), seasons: Int(s.seasons), specials: Int(s.specials),
                  episodes: Int(s.episodes), typicalMs: Int(s.typical_ms), totalMs: Int(s.total_ms),
                  timed: Int(s.timed), credited: Int(s.credited),
                  sizes: (0..<s.size_count).map { i in
                      let q = s.sizes[i]
                      return Size(label: String(cString: q.label), short: String(cString: q.short_name), size: Int64(q.size), episodes: Int(q.episodes))
                  },
                  gaps: (0..<s.gap_count).map { Gap(season: Int(s.gaps[$0].season), first: optional(s.gaps[$0].first), last: optional(s.gaps[$0].last)) },
                  moreGaps: s.more_gaps, starring: credited(s.starring, s.starring_count),
                  directors: credited(s.directors, s.director_count), writers: credited(s.writers, s.writer_count))
    }
}

extension TitleDetail.Item {
    nonisolated init(_ i: cq_item) {
        key = String(cString: i.key)
        season = optional(i.season)
        number = optional(i.number)
        label = String(cString: i.label)
        name = String(cString: i.name)
        aired = string(i.aired)
        fields = fieldsOf(i.fields, i.field_count)
        qualities = (0..<i.quality_count).map { q in
            let quality = i.qualities[q]
            return TitleDetail.Quality(label: String(cString: quality.label), name: String(cString: quality.name), short: String(cString: quality.short_name),
                                       height: optional(quality.height), plays: quality.plays, present: quality.present,
                                       copies: (0..<quality.copy_count).map { c in
                                           let copy = quality.copies[c]
                                           return TitleDetail.Copy(url: String(cString: copy.url), size: Int(copy.size), source: String(cString: copy.source),
                                                                   unavailable: copy.unavailable)
                                       })
        }
        position = Int(i.position)
        duration = Int(i.duration)
        watched = i.watched
        next = i.next
        version = String(cString: i.version)
        described = i.described
        after = string(i.after)
        sign()
    }
}

nonisolated struct Source: Identifiable, Hashable {
    /// A directory of it that held files and lists none now (an unplugged
    /// drive's mount point): relative to it, empty for the whole of it, and
    /// when it was noticed, in milliseconds since the epoch.
    struct Unavailable: Hashable {
        let dir: String
        let since: Double

        var name: String { dir.isEmpty ? "All of it" : dir }
        var date: Date { Date(timeIntervalSince1970: since / 1000) }
    }

    let id: String
    /// What it is: a server's address, or a device's own folder's,
    /// port-free (`cqdevice://<its key>/<path>`).
    let url: String
    /// Where it's reached now: its `url`, or for a device's own folder,
    /// where that device says it serves (none until it has).
    let address: String?
    /// Its address if it has one, else what it is: shown, and opened.
    var reached: String { address ?? url }
    /// Its server, then its folders, as a person reads them, as the core
    /// gives them: `displayName`'s parts.
    let path: [String]
    /// Where its files' quality comes from, and the name, if named.
    let quality_from: QualityFrom
    let quality: String
    let skip: String

    /// Where a source's files' quality comes from, as the core names it:
    /// the nearest of a file's name and folders that says one (the
    /// default), one name, or a newer device's setting, which this one
    /// doesn't crawl by.
    enum QualityFrom: Hashable { case path, named, unknown }

    /// Its quality setting, the name with it.
    var qualitySetting: Quality { Quality(from: quality_from, name: quality) }

    /// A quality setting: where it comes from, a name with `named`.
    enum Quality: Hashable {
        case path, named(String), unknown

        /// Where it comes from, and the name, if named.
        init(from: QualityFrom, name: String) {
            switch from {
            case .path: self = .path
            case .named: self = .named(name)
            case .unknown: self = .unknown
            }
        }

        /// As video keeps it in a source's settings, which Ferry carries
        /// unread: `quality-by` (`path`, or empty for a name) and
        /// `rendition`; one another build wrote that this one can't apply,
        /// unknown.
        init(settings: [String: String]) {
            let by = settings["quality-by"] ?? ""
            let name = settings["rendition"] ?? ""
            if by == "path" || by.isEmpty && name.isEmpty { self = .path }
            else if by.isEmpty { self = .named(name) }
            else { self = .unknown }
        }

        /// Its settings, to store: `quality-by` and `rendition`, an empty
        /// one as none; nil for one this build can't write.
        var settings: [(String, String)]? {
            switch self {
            case .path: [("quality-by", "path"), ("rendition", "")]
            case .named(let name): [("quality-by", ""), ("rendition", name)]
            case .unknown: nil
            }
        }

        var from: QualityFrom {
            switch self {
            case .path: .path
            case .named: .named
            case .unknown: .unknown
            }
        }

        var name: String { if case .named(let name) = self { name } else { "" } }
    }
    let copies: Int
    /// How many videos it holds, in words: "1 video", "12 videos".
    var videosText: String { copies == 1 ? "1 video" : "\(copies.formatted()) videos" }
    var unavailable: [Unavailable] = []
    /// A device's downloads, which no one crawls (see the core's
    /// download.zig).
    var managed = false
    /// The device that wrote it, whose own network it may be fetched from
    /// (`Reach`).
    var owner: String?
    /// How this device's last crawl of it went, nil if it hasn't crawled
    /// it: kept on this device alone (Freight's), as each device reaches
    /// sources its own way.
    var last: LastCrawl?

    /// A source's last crawl here: when, and how it went: crawled; away,
    /// its device not saying where it serves or not answering, no failure;
    /// failed, with why; or declined, this app choosing not to crawl it,
    /// with why (a newer device's quality setting).
    struct LastCrawl: Hashable {
        enum Outcome: Hashable { case crawled, away, failed(Failure), declined(String) }
        let at: Date
        let outcome: Outcome

        /// Freight's, nil for none or an outcome this build doesn't know.
        init?(_ s: FreightSource) {
            switch s.last {
            case FREIGHT_LAST_CRAWLED: outcome = .crawled
            case FREIGHT_LAST_AWAY: outcome = .away
            case FREIGHT_LAST_FAILED: outcome = .failed(Failure(s.last_failure, cause: string(s.last_cause) ?? ""))
            case FREIGHT_LAST_DECLINED: outcome = .declined(string(s.last_cause) ?? "")
            default: return nil
            }
            at = Date(timeIntervalSince1970: Double(s.last_ms) / 1000)
        }
    }

    /// Why its last crawl here failed, if it did.
    var failure: Failure? {
        if case .failed(let failure) = last?.outcome { failure } else { nil }
    }
    /// Why this device declined to crawl it, by the core's error's name
    /// (`UnknownQualitySetting`), if it did.
    var declined: String? {
        if case .declined(let cause) = last?.outcome { cause } else { nil }
    }
    /// Whether its device was away when last crawled here.
    var away: Bool { last?.outcome == .away }

    /// Its server and folders, as a person reads them: "art › Movies ›
    /// 2160p".
    var displayName: String { path.joined(separator: " › ") }
}

/// A device just paired: its person's ID and its own.
nonisolated struct Paired {
    let person: String
    let device: String
}

/// A folder on this device, served as a source at `prefix`.
struct Folder: Codable, Identifiable, Hashable {
    let prefix: String
    let path: String
    /// The source's URL, port-free (`cqdevice://`).
    var url: String
    var id: String { prefix }
    var name: String { URL(fileURLWithPath: path).lastPathComponent }
}

struct Status: Equatable {
    let person: String
    /// This device's ID, for its own folders' addresses (`cqdevice://`).
    let device: String
    let library: String?
    /// How many other devices this person has, named or not.
    let others: Int
    /// How often refreshes not asked for look for new videos, in hours; 0,
    /// only when asked (Refresh Library).
    let crawl_every: Int
    /// Whether this device holds what it had before Cinematheque's suite
    /// was its own, set aside, not yet carried into a library.
    var carryPending = false
}

/// The core's handle, shared with long operations on other threads, which
/// the core allows (see cinematheque.h).
nonisolated struct Handle: @unchecked Sendable {
    let pointer: OpaquePointer
}

/// One of this person's lists (a Watchlist, Favorites): movies' title keys
/// and seasons' tiles (`<title key>#<season>`).
nonisolated struct UserList: Identifiable, Hashable {
    /// Its ID; another member's, `<owner>/<id>`.
    let id: String
    let name: String
    /// Its owner's person ID, and name, empty if not set.
    let owner: String
    let ownerName: String
    /// Only its owner changes it; every member sees it, if shared.
    let mine: Bool
    let mode: Mode
    let titles: [String]
    /// The placeholders among its titles: not in the library when put on
    /// it, by name, keyed as their files will be.
    let wanted: [Wanted]

    struct Wanted: Hashable {
        let key: String
        let name: String
        let note: String
    }

    var isMine: Bool { mine }
    var isShared: Bool { mode == .shared }

    /// Who sees it: its owner alone, or every member.
    enum Mode: Hashable { case `private`, shared }

    /// Its name as shown: another member's, as theirs, if they're named
    /// (a shared list's marked by a symbol of people, wherever it's named).
    var shownName: String {
        if isMine { return name }
        if !ownerName.isEmpty { return "\(ownerName)’s \(name)" }
        return name
    }

    /// Why it can't be renamed, shared, or deleted here; nil if it's this
    /// person's.
    var unchangeable: String? {
        if isMine { return nil }
        return ownerName.isEmpty ? "Only the person who made it can change it" : "Only \(ownerName) can change it"
    }

    /// The mark of a shared list, this person's or another's.
    static let sharedSymbol = "person.2"
}

/// A placeholder's fields: a movie, or a series' season, by its name and
/// year as its file will be named, and a note (as an article's address).
nonisolated struct Wanting: Equatable {
    var kind: TitleKind = .movie
    var name = ""
    var year: Int?
    /// A series' season; the first if none.
    var season: Int?
    var note = ""

    init() {}

    /// A placeholder's, from its key (`t/m/<name>/<year>`, or a season's,
    /// `t/s/<name>/<year>#<season>`) and its name as typed.
    init(_ w: UserList.Wanted) {
        let parts = w.key.split(separator: "#", maxSplits: 1)
        let key = String(parts[0])
        kind = key.hasPrefix("t/s/") ? .series : .movie
        name = w.name
        year = key.split(separator: "/").last.flatMap { Int($0) }
        season = parts.count > 1 ? Int(parts[1]) : nil
        note = w.note
    }
}
