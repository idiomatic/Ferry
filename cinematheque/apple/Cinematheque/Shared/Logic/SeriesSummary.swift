import Foundation

/// A series' whole, as the core sums it with its detail
/// (`cq_series_summary`, core/README.md's "A series' summary"), and its
/// rows as a series' page ends with them, the TV app's show page's
/// Information and Cast & Crew, worded once as it's read, not as it's
/// drawn; tested apart (CinemathequeTests).
nonisolated struct SeriesSummary: Hashable {
    struct Size: Hashable {
        let label: String
        let short: String
        let size: Int64
        let episodes: Int
    }

    /// Within `season`, `first` to `last` missing; both nil, the whole
    /// season.
    struct Gap: Hashable {
        let season: Int
        let first: Int?
        let last: Int?
    }

    struct Credited: Hashable {
        let name: String
        let episodes: Int
    }

    let sizes: [Size]
    /// Episodes held, specials too, as a quality's `episodes` is counted.
    let held: Int
    /// Years, Seasons, Episodes, and Running time, those known.
    let information: [Credit]
    /// "S2 E5", "S4 E11–12", "Season 3", then "and 4 more"; none without
    /// gaps.
    let gaps: [String]
    /// Starring, then Directors and Writers, each name's episodes counted.
    let castAndCrew: [Credit]

    init(firstYear: Int?, lastYear: Int?, seasons: Int, specials: Int, episodes: Int, typicalMs: Int, totalMs: Int,
         sizes: [Size], gaps: [Gap], moreGaps: Int, starring: [Credited], directors: [Credited], writers: [Credited]) {
        self.sizes = sizes
        held = episodes + specials
        var info: [(String, String)] = []
        if let firstYear {
            let last = lastYear ?? firstYear
            info.append(last == firstYear ? ("Year", String(firstYear)) : ("Years", "\(firstYear)–\(last)"))
        }
        if seasons > 0 {
            info.append(("Seasons", Self.count(seasons) + (specials > 0 ? ", and \(Self.count(specials, "special"))" : "")))
        } else if specials > 0 {
            info.append(("Specials", Self.count(specials)))
        }
        if episodes > 0 { info.append(("Episodes", Self.count(episodes))) }
        if typicalMs > 0 {
            info.append(("Running time", episodes + specials > 1
                ? "about \(Self.length(typicalMs)) an episode, \(Self.whole(totalMs)) in all"
                : "about \(Self.length(typicalMs))"))
        }
        information = info.map { Credit(field: $0.0, names: [$0.1], label: $0.0) }
        self.gaps = gaps.map(Self.said) + (moreGaps > 0 ? ["and \(moreGaps) more"] : [])
        castAndCrew = [
            Self.credit("starring", starring, one: "Starring", more: "Starring", noted: false),
            Self.credit("directors", directors, one: "Director", more: "Directors", noted: true),
            Self.credit("writers", writers, one: "Writer", more: "Writers", noted: true),
        ].compactMap { $0 }
    }

    /// A gap, as a list of them says it.
    static func said(_ gap: Gap) -> String {
        guard let first = gap.first else { return "Season \(gap.season)" }
        let last = gap.last ?? first
        return last == first ? "S\(gap.season) E\(first)" : "S\(gap.season) E\(first)–\(last)"
    }

    private static func credit(_ field: String, _ list: [Credited], one: String, more: String, noted: Bool) -> Credit? {
        guard !list.isEmpty else { return nil }
        let names = list.map(\.name)
        return Credit(field: field, names: names, label: list.count == 1 ? one : more, terms: names,
                      counts: noted ? list.map(\.episodes) : [])
    }

    /// Over a credit's counts, the unit they're in, said once.
    static let countsHeading = "Episodes"

    /// A credit's count, as it's read aloud and its help says it.
    static func episodes(_ n: Int) -> String { count(n, "episode") }

    /// "3", or with its noun, "1 special", "3 specials".
    private static func count(_ n: Int, _ noun: String? = nil) -> String {
        let number = n.formatted()
        guard let noun else { return number }
        return "\(number) \(noun)\(n == 1 ? "" : "s")"
    }

    /// An episode's length in whole minutes ("22 min"), at least 1.
    private static func length(_ ms: Int) -> String { "\(max(1, (ms + 30_000) / 60_000)) min" }

    /// A whole series' length: in minutes under 2 hours, else in hours.
    private static func whole(_ ms: Int) -> String {
        ms < 2 * 3_600_000 ? length(ms) : count((ms + 1_800_000) / 3_600_000, "hour")
    }
}
