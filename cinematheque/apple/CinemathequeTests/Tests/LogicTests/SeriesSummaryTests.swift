// A series' whole, or a season's (SeriesSummary.swift), as the Mac's
// inspector words it below its seasons or episodes; the core decides what it counts (series.zig).

import Testing
@testable import Logic

private func summary(_ scope: SeriesSummary.Scope = .series, firstYear: Int? = 2005, lastYear: Int? = 2013, seasons: Int = 9, specials: Int = 0, episodes: Int = 201,
                     typicalMs: Int = 22 * 60_000, totalMs: Int = 74 * 3_600_000, timed: Int? = nil, credited: Int? = nil, gaps: [SeriesSummary.Gap] = [], moreGaps: Int = 0,
                     starring: [SeriesSummary.Credited] = [], directors: [SeriesSummary.Credited] = []) -> SeriesSummary {
    SeriesSummary(scope, firstYear: firstYear, lastYear: lastYear, seasons: seasons, specials: specials, episodes: episodes, typicalMs: typicalMs,
                  totalMs: totalMs, timed: timed ?? episodes + specials, credited: credited ?? episodes + specials, sizes: [], gaps: gaps, moreGaps: moreGaps, starring: starring, directors: directors, writers: [])
}

private func rows(_ s: SeriesSummary) -> [String] { s.information.map { "\($0.label): \($0.names[0])" } }

@Test func information() {
    #expect(rows(summary()) == ["Years: 2005–2013", "Seasons: 9", "Episodes: 201", "Running time: about 22 min an episode, 74 hours in all"])
    #expect(rows(summary(lastYear: 2005, specials: 3))[0...1] == ["Year: 2005", "Seasons: 9, and 3 specials"])
    #expect(rows(summary(specials: 1))[1] == "Seasons: 9, and 1 special")
}

@Test func oneSeasonOneEpisodeAndUnknowns() {
    // Unknown lengths and years: no row for them.
    #expect(rows(summary(firstYear: nil, lastYear: nil, typicalMs: 0, totalMs: 0)) == ["Seasons: 9", "Episodes: 201"])
    // One episode: its length alone; a short series' total in minutes.
    #expect(rows(summary(seasons: 1, episodes: 1, typicalMs: 44 * 60_000, totalMs: 44 * 60_000)).last == "Running time: about 44 min")
    #expect(rows(summary(seasons: 1, episodes: 3, totalMs: 66 * 60_000)).last == "Running time: about 22 min an episode, 66 min in all")
    // Specials alone.
    #expect(rows(summary(seasons: 0, specials: 2, episodes: 0))[1] == "Specials: 2")
}

@Test func gaps() {
    let s = summary(gaps: [.init(season: 2, first: 5, last: 5), .init(season: 3, first: nil, last: nil), .init(season: 4, first: 11, last: 12)], moreGaps: 4)
    #expect(s.gaps == ["S2 E5", "Season 3", "S4 E11–12", "and 4 more"])
    #expect(summary().gaps.isEmpty)
}

@Test func seasonScope() {
    // No Seasons row; specials counted as its episodes; gaps without S.
    let s = summary(.season, lastYear: 2005, seasons: 1, episodes: 12, totalMs: 12 * 22 * 60_000,
                    gaps: [.init(season: 1, first: 5, last: 5), .init(season: 1, first: 11, last: 12)])
    #expect(rows(s) == ["Year: 2005", "Episodes: 12", "Running time: about 22 min an episode, 4 hours in all"])
    #expect(s.gaps == ["E5", "E11–12"])
    #expect(rows(summary(.season, seasons: 0, specials: 3, episodes: 0))[1] == "Episodes: 3")
}

@Test func someLengthsUnknown() {
    // No total guessed: the median, and how many it's from.
    #expect(rows(summary(episodes: 211, typicalMs: 42 * 60_000, totalMs: 39 * 42 * 60_000, timed: 39)).last
        == "Running time: about 42 min an episode (from 39 of 211)")
    #expect(rows(summary(.season, seasons: 1, episodes: 24, typicalMs: 52 * 60_000, totalMs: 52 * 60_000, timed: 1)).last
        == "Running time: about 52 min an episode (from 1 of 24)")
}

@Test func someUncredited() {
    let directors: [SeriesSummary.Credited] = [.init(name: "Ken Kwapis", episodes: 12)]
    // Every episode credited: counts, and no note.
    let all = summary(directors: directors)
    #expect(all.castAndCrew[0].counts == [12])
    #expect(all.castNote == nil)
    // Some: names ranked as before, without counts, and what they're from.
    let some = summary(episodes: 211, credited: 39, directors: directors)
    #expect(some.castAndCrew[0].names == ["Ken Kwapis"])
    #expect(some.castAndCrew[0].counts.isEmpty)
    #expect(some.castNote == "From 39 of 211 episodes")
    // Nobody listed: no note.
    #expect(summary(episodes: 211, credited: 1).castNote == nil)
}

@Test func castAndCrew() {
    let s = summary(starring: [.init(name: "Steve Carell", episodes: 188)], directors: [.init(name: "Ken Kwapis", episodes: 12), .init(name: "Paul Feig", episodes: 1)])
    #expect(s.castAndCrew.map(\.label) == ["Starring", "Directors"])
    #expect(s.castAndCrew[0].counts.isEmpty)
    #expect(s.castAndCrew[1].names == ["Ken Kwapis", "Paul Feig"])
    #expect(s.castAndCrew[1].terms == ["Ken Kwapis", "Paul Feig"])
    #expect(s.castAndCrew[1].counts == [12, 1])
    #expect([12, 1].map(SeriesSummary.episodes) == ["12 episodes", "1 episode"])
    #expect(summary(directors: [.init(name: "Ken Kwapis", episodes: 3)]).castAndCrew.map(\.label) == ["Director"])
}
