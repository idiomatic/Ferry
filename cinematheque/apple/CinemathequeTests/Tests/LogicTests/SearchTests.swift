// Search (Search.swift): a title by its name or one of its details.

import Testing
@testable import Logic

private let alien = Search.text(name: "Alien", details: "Horror\nRidley Scott\nSigourney Weaver\nTom Skerritt")

private func finds(_ typed: String, _ text: String = alien) -> Bool {
    Search.matches(text, Search.query(typed))
}

@Test func byNameOrADetail() {
    #expect(finds("ali"))
    #expect(finds("Sigourney Weaver"))
    #expect(finds("horror"))
    #expect(finds(""))
    #expect(!finds("Aliens"))
}

@Test func withoutCaseAccentsOrSurroundingSpace() {
    #expect(finds("  SIGOURNEY weaver "))
    #expect(finds("Amélie", Search.text(name: "Amelie")))
    #expect(finds("amelie", Search.text(name: "AMÉLIE")))
    // Every script's case, as Foundation folds it.
    #expect(finds("женя", Search.text(name: "ЖЕНЯ")))
}

@Test func aPhraseWithinOneDetailNotAcrossThem() {
    // A name, whole: not every Tom's title, nor one detail's end and the
    // next's start.
    #expect(!finds("Tom Hanks"))
    #expect(finds("Tom"))
    #expect(!finds("Weaver Tom"))
    #expect(!finds("Weaver\nTom"))
    #expect(!finds("Alien Horror"))
}
