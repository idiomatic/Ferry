// A movie's credits (Credits.swift), as the Mac's inspector shows them:
// its artist left out where it's its directors.

import Testing
@testable import Logic

private func shown(_ fields: [String: String]) -> [String] {
    Credit.of(fields).map(\.label)
}

@Test func rolesInOrderPluralForMore() {
    let fields = ["producers": "Gale Anne Hurd", "cast": "Sigourney Weaver\nTom Skerritt", "directors": "Ridley Scott", "artist": "Jerry Goldsmith"]
    #expect(shown(fields) == ["Artist", "Director", "Cast", "Producer"])
    #expect(Credit.of(fields)[2].names == ["Sigourney Weaver", "Tom Skerritt"])
    #expect(shown([:]).isEmpty)
}

@Test func anArtistWhoIsTheDirectorIsLeftOut() {
    // One director, the same name but for case, accents, and space.
    #expect(shown(["artist": "  ridley scott ", "directors": "Ridley Scott"]) == ["Director"])
    #expect(shown(["artist": "Jean-Pierre Jeunet", "directors": "Jean-Pierre Jeunét"]) == ["Director"])
    // Several, joined as taggers join them, in any order.
    #expect(shown(["artist": "Joel Coen & Ethan Coen", "directors": "Ethan Coen\nJoel Coen"]) == ["Directors"])
    #expect(shown(["artist": "Lana Wachowski, Lilly Wachowski", "directors": "Lana Wachowski\nLilly Wachowski"]) == ["Directors"])
    #expect(shown(["artist": "Lana Wachowski and Lilly Wachowski", "directors": "Lilly Wachowski\nLana Wachowski"]) == ["Directors"])
    #expect(shown(["artist": "A, B, and C", "directors": "A\nB\nC"]) == ["Directors"])
}

@Test func anArtistWhoIsntIsKept() {
    #expect(shown(["artist": "Jerry Goldsmith", "directors": "Ridley Scott"]) == ["Artist", "Director"])
    // Only some of the directors, or more than them.
    #expect(shown(["artist": "Joel Coen", "directors": "Joel Coen\nEthan Coen"]) == ["Artist", "Directors"])
    #expect(shown(["artist": "Joel Coen & Frances McDormand", "directors": "Joel Coen"]) == ["Artist", "Director"])
    // "and" only as a word: Anderson is one name.
    #expect(shown(["artist": "Wes Anderson", "directors": "Wes\nerson"]) == ["Artist", "Directors"])
    // With no directors, the artist stays.
    #expect(shown(["artist": "Ridley Scott"]) == ["Artist"])
}
