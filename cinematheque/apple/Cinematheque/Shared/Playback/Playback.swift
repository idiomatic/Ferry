import Foundation
import FreightKit

/// What to play: a copy's URL, the item it's a copy of (for its progress),
/// where to start, and the quality chosen, in which each episode played on
/// after it plays (`Playback.after`). Each comes with the item's other
/// copies, to play if one doesn't load.
struct PlayRequest: Codable, Hashable, Identifiable {
    struct Entry: Codable, Hashable {
        var url: URL
        let item: String
        let title: String
        /// The item's other copies, in the order to try them.
        var alternates: [URL] = []
        /// How many copies, from `url` on, copy racing orders: the chosen
        /// quality's (available) ones. The rest, other qualities' and
        /// those on drives that aren't there, stay after them, in order,
        /// for when none of them loads: the race picks the fastest copy,
        /// never another quality.
        var contenders = 1
        /// Its description (an episode's, else its title's), from the
        /// details it was chosen from, for a player's info panel: so
        /// describing it reads nothing, as one played on is described on
        /// the main thread mid-play.
        var summary: String?

        /// The same item from `url`, one of `copies`, the rest its
        /// alternates.
        func copy(_ url: URL, of copies: [URL]) -> Entry {
            var entry = self
            entry.url = url
            entry.alternates = copies.filter { $0 != url }
            return entry
        }
    }

    /// What plays first, and where in it.
    let first: Entry
    let start: Double
    /// The quality chosen, for the episodes played on after the first.
    var quality: String?
    /// Itself, for presenting a player by it.
    var id: Self { self }

    /// The same, from its first item's beginning (Start Over).
    var fromBeginning: PlayRequest { PlayRequest(first: first, start: 0, quality: quality) }
}

/// What to play, and what plays on after it.
enum Playback {
    /// A movie's first item, resuming where this person left off; or a
    /// season's episode in progress (the latest, if more than one), else its
    /// next unwatched (or its first, if all are watched), playing on after
    /// it (`after`; `fromBeginning` for Start Over). In the
    /// `quality` chosen, if its items have it, else the one Play plays, so
    /// every way of playing them (a tile's, a series') plays the same.
    static func next(in detail: TitleDetail, season: Int?, quality: String? = nil) -> PlayRequest? {
        let items = items(detail, season: season)
        guard !items.isEmpty else { return nil }
        return request(detail, item: items[nextIndex(items)], quality: detail.quality(for: items, chosen: quality))
    }

    /// Which of `items` Play plays, as the core marks it (`next`).
    static func nextIndex(_ items: [TitleDetail.Item]) -> Int {
        items.firstIndex(where: \.next) ?? 0
    }

    /// The items of a movie, or of one season, in the core's order.
    static func items(_ detail: TitleDetail, season: Int?) -> [TitleDetail.Item] {
        guard let season else { return detail.items }
        return detail.items.filter { $0.episode?.season == season }
    }

    /// The episode that plays on after `item` (its key within `detail`):
    /// its season's next, else the next season's first, to the series'
    /// last; none after that, a special, or a movie, as the core decides
    /// (`TitleDetail.Item.after`). Asked by every player as each episode
    /// starts, so only the next is ever handed to the player ahead.
    static func after(_ item: String, in detail: TitleDetail) -> TitleDetail.Item? {
        guard let next = detail.items.first(where: { $0.key == item })?.after else { return nil }
        return detail.items.first { $0.key == next }
    }

    /// Plays `item`, where this person left off unless watched, then plays
    /// on (`after`).
    static func request(_ detail: TitleDetail, item: TitleDetail.Item, quality: String? = nil) -> PlayRequest? {
        guard let first = entry(item, in: detail, quality: quality) else { return nil }
        return PlayRequest(first: first, start: item.watched ? 0 : Double(item.position) / 1000, quality: quality)
    }

    /// `item`'s copies to play, in `quality` or the nearest it has
    /// (`copies`); nil if it has none.
    static func entry(_ item: TitleDetail.Item, in detail: TitleDetail, quality: String?) -> PlayRequest.Entry? {
        let ordered = copies(item, quality: quality, in: detail)
        let urls = ordered.copies.compactMap { URL(string: $0.url) }
        guard let url = urls.first else { return nil }
        return .init(url: url, item: "\(detail.key)/\(item.key)", title: name(item, in: detail), alternates: Array(urls.dropFirst()), contenders: max(1, min(ordered.contenders, urls.count)), summary: item.fields["description"] ?? detail.fields["description"])
    }

    /// An item's qualities in the order to play them: the chosen one, then
    /// the nearest at or below its resolution (so a missing quality costs
    /// picture, not bandwidth or space), then the nearest above, those of
    /// unknown resolution last.
    static func qualities(_ item: TitleDetail.Item, near quality: String?, in detail: TitleDetail) -> [TitleDetail.Quality] {
        let height = detail.items.lazy.flatMap(\.qualities).first { $0.label == quality }?.height
        func rank(_ q: TitleDetail.Quality, _ offset: Int) -> (Int, Int, Int) {
            if q.label == quality { return (0, 0, offset) }
            guard let height, let h = q.height else { return (3, 0, offset) }
            return h <= height ? (1, -h, offset) : (2, h, offset)
        }
        return item.qualities.enumerated().sorted { rank($0.element, $0.offset) < rank($1.element, $1.offset) }.map(\.element)
    }

    /// The quality an item plays in place of the chosen one, which it
    /// lacks; nil if it has it.
    static func standIn(_ item: TitleDetail.Item, for quality: String?, in detail: TitleDetail) -> TitleDetail.Quality? {
        guard let quality, !item.qualities.contains(where: { $0.label == quality }) else { return nil }
        return qualities(item, near: quality, in: detail).first
    }

    /// The copies to try, in order: by quality (see `qualities`), so one
    /// on a device that's asleep, or a drive that's unplugged, gives way to
    /// another.
    /// With how many of them, from the first, copy racing orders: the
    /// first quality's available copies (none to race before a download).
    static func copies(_ item: TitleDetail.Item, quality: String?, in detail: TitleDetail) -> (copies: [TitleDetail.Copy], contenders: Int) {
        let ordered = qualities(item, near: quality, in: detail)
        guard let chosen = ordered.first else { return ([], 0) }
        let others = ordered.dropFirst().flatMap(\.copies)
        // A download on this device first, from its file, in whatever
        // quality: it's there to play, online or not; by this device's own
        // record first, as its shared one may have gone with a source.
        let own = localFiles["\(detail.key)/\(item.key)"].flatMap { file in
            FileManager.default.fileExists(atPath: file.url.path) ? TitleDetail.Copy(url: file.url.absoluteString, size: file.size, source: downloads?.source ?? "", unavailable: false) : nil
        }
        let recorded = (chosen.copies + others).compactMap(downloaded)
        let local = (own.map { [$0] } ?? []) + recorded.filter { $0.url != own?.url }
        let streamed = { (copies: [TitleDetail.Copy]) in copies.filter { $0.source != downloads?.source } }
        let mine = streamed(chosen.copies).filter { !$0.unavailable }
        let theirs = streamed(others).filter { !$0.unavailable }
        // Those on a drive that isn't there, last.
        let gone = streamed(chosen.copies + others).filter(\.unavailable)
        return (local + mine + theirs + gone, local.isEmpty ? mine.count : 0)
    }

    /// This device's downloads, if it has any: their source, the URL
    /// it's served at, and their folder.
    struct Downloads {
        let source: String
        let base: String
        let dir: String
    }

    static var downloads: Downloads?

    /// This device's downloads by its own records: each item's file (its
    /// full key's) and size, played first, whether or not a source's record
    /// of it is left.
    static var localFiles: [String: (url: URL, size: Int)] = [:]

    /// A copy of this device's downloads, as its file, if it's there.
    static func downloaded(_ copy: TitleDetail.Copy) -> TitleDetail.Copy? {
        guard let d = downloads, copy.source == d.source, let path = copyPath(copy.url, under: d.base),
              let file = URL(fileURLWithPath: d.dir).within(path) else { return nil }
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        return TitleDetail.Copy(url: file.absoluteString, size: copy.size, source: copy.source, unavailable: false)
    }

    static func name(_ item: TitleDetail.Item, in detail: TitleDetail) -> String {
        if let e = item.episode, e.season == 0 || item.aired != nil {
            // A special by its title; a dated episode by its date, then title.
            return "\(detail.name) · " + (item.aired == nil ? item.name : item.label + (item.fields["title"].map { " · \($0)" } ?? ""))
        }
        if let e = item.episode {
            return "\(detail.name) · S\(e.season)E\(e.number)" + (item.fields["title"].map { " · \($0)" } ?? "")
        }
        return detail.name
    }
}
