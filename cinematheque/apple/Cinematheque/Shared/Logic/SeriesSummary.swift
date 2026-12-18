import Foundation

/// A series' whole, or one season's, as the core sums it with its detail
/// (`cq_series_summary`, core/README.md's "A series' summary"), and its
/// rows as a series' or season's page ends with them, the TV app's show page's
/// Information and Cast & Crew, worded once as it's read, not as it's
/// drawn; tested apart (CinemathequeTests).
nonisolated struct SeriesSummary: Hashable {
    /// What it sums: a season's has no Seasons row, counts its specials
    /// as episodes, and gives its gaps without their season.
    enum Scope: Hashable { case series, season }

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
    /// "S2 E5", "S4 E11–12", "Season 3", then "and 4 more" (a season's,
    /// "E5"); none without gaps.
    let gaps: [String]
    /// Starring, then Directors and Writers; their episodes counted only
    /// if every episode credits someone, else said once (`castNote`).
    let castAndCrew: [Credit]
    /// "From 39 of 211 episodes", under Cast & Crew if not every episode
    /// credits anyone; else nil.
    let castNote: String?

    init(_ scope: Scope, firstYear: Int?, lastYear: Int?, seasons: Int, specials: Int, episodes: Int, typicalMs: Int, totalMs: Int,
         timed: Int, credited: Int, sizes: [Size], gaps: [Gap], moreGaps: Int, starring: [Credited], directors: [Credited], writers: [Credited]) {
        self.sizes = sizes
        held = episodes + specials
        var info: [(String, String)] = []
        if let firstYear {
            let last = lastYear ?? firstYear
            info.append(last == firstYear ? ("Year", String(firstYear)) : ("Years", "\(firstYear)–\(last)"))
        }
        switch scope {
        case .series:
            if seasons > 0 {
                info.append(("Seasons", Self.count(seasons) + (specials > 0 ? ", and \(Self.count(specials, "special"))" : "")))
            } else if specials > 0 {
                info.append(("Specials", Self.count(specials)))
            }
            if episodes > 0 { info.append(("Episodes", Self.count(episodes))) }
        case .season:
            if held > 0 { info.append(("Episodes", Self.count(held))) }
        }
        // Its total only if every length is known, none guessed.
        if typicalMs > 0 {
            info.append(("Running time", held == 1 ? "about \(Self.length(typicalMs))"
                : timed < held ? "about \(Self.length(typicalMs)) an episode (from \(Self.count(timed)) of \(Self.count(held)))"
                : "about \(Self.length(typicalMs)) an episode, \(Self.whole(totalMs)) in all"))
        }
        information = info.map { Credit(field: $0.0, names: [$0.1], label: $0.0) }
        self.gaps = gaps.map { Self.said($0, scope) } + (moreGaps > 0 ? ["and \(moreGaps) more"] : [])
        let counted = credited >= held
        castAndCrew = [
            Self.credit("starring", starring, one: "Starring", more: "Starring", noted: false),
            Self.credit("directors", directors, one: "Director", more: "Directors", noted: counted),
            Self.credit("writers", writers, one: "Writer", more: "Writers", noted: counted),
        ].compactMap { $0 }
        castNote = counted || castAndCrew.isEmpty ? nil : "From \(Self.count(credited)) of \(Self.count(held)) episodes"
    }

    /// A gap, as a list of them says it; a season's, without its season.
    private static func said(_ gap: Gap, _ scope: Scope) -> String {
        guard let first = gap.first else { return "Season \(gap.season)" }
        let last = gap.last ?? first
        let season = scope == .series ? "S\(gap.season) " : ""
        return season + (last == first ? "E\(first)" : "E\(first)–\(last)")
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
