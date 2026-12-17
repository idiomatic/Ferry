// Search (Search.swift): a title by its name or one of its details, and
// by terms.

import Testing
@testable import Logic

private let alien = Search.text(name: "Alien", details: """
    year\t1979
    released\t
    description\t
    read\t
    genre\tHorror
    rating\tR
    directors\tRidley Scott
    cast\tSigourney Weaver
    cast\tTom Skerritt
    audio\ten\tSurround 5.1
    audio\tfr\tCommentary
    subtitles\ten-US\t
    subtitles\tfra\tForced
    """, cover: true)

/// Read, its file saying nothing: no cover, description, or credits.
private let brazil = Search.text(name: "Brazil", details: "year\t1985\nread\t")
/// Its file unread (an MKV).
private let heat = Search.text(name: "Heat", details: "year\t1995\nunread\t")
/// Not described yet.
private let contact = Search.text(name: "Contact", details: "year\t1997")
/// A season of 2001.
private let odyssey = Search.text(name: "2001: A Space Odyssey", details: "year\t1968\nread\t")
private let season = Search.text(name: "Devs", details: "year\t2001\nread\t\nnetwork\tFX")

private func finds(_ typed: String, _ index: Search.Index = alien) -> Bool {
    Search.matches(index, Search.query(typed))
}

private func found(_ typed: String) -> [String] {
    [("Alien", alien), ("Brazil", brazil), ("Heat", heat), ("Contact", contact), ("2001", odyssey), ("Devs", season)]
        .filter { Search.matches($0.1, Search.query(typed)) }.map(\.0)
}

@Test func byNameOrADetail() {
    #expect(finds("ali"))
    #expect(finds("Sigourney Weaver"))
    #expect(finds("horror"))
    #expect(finds(""))
    #expect(!finds("Aliens"))
    // Not by what only terms ask of: a track, a rating, a fact.
    #expect(!finds("Commentary"))
    #expect(!finds("read"))
}

@Test func withoutCaseAccentsOrSurroundingSpace() {
    #expect(finds("  SIGOURNEY weaver "))
    #expect(finds("Amélie", Search.text(name: "Amelie")))
    #expect(finds("amelie", Search.text(name: "AMÉLIE")))
    // Every script's case, as Foundation folds it.
    #expect(finds("женя", Search.text(name: "ЖЕНЯ")))
}

@Test func aPhraseWithinOneDetailNotAcrossThem() {
    #expect(!finds("Tom Hanks"))
    #expect(finds("Tom"))
    #expect(!finds("Weaver Tom"))
    #expect(!finds("Weaver\nTom"))
    #expect(!finds("Alien Horror"))
}

@Test func hasAndMissing() {
    #expect(found("has:cover") == ["Alien"])
    #expect(found("has:subtitles") == ["Alien"])
    #expect(found("has:director") == ["Alien"])
    #expect(found("HAS:Directors") == ["Alien"])
    #expect(found("has:network") == ["Devs"])
    #expect(found("has:details") == ["Alien"])
    // Missing: read and lacking it, not unread nor undescribed.
    #expect(found("missing:cover") == ["Brazil", "2001", "Devs"])
    #expect(found("missing:description") == ["Brazil", "2001", "Devs"])
    #expect(found("missing:details") == ["Brazil", "2001", "Devs"])
    #expect(found("missing:audio") == ["Brazil", "2001", "Devs"])
    #expect(found("missing:rating") == ["Brazil", "2001", "Devs"])
    #expect(found("is:unread") == ["Heat"])
}

@Test func values() {
    #expect(finds("genre:horror"))
    #expect(finds("cast:weaver"))
    #expect(finds("cast:\"Sigourney Weaver\""))
    #expect(!finds("cast:\"Weaver Tom\""))
    #expect(finds("director:Ridley"))
    #expect(!finds("director:Weaver"))
    #expect(finds("rating:r"))
    #expect(!finds("rating:PG"))
    #expect(found("network:fx") == ["Devs"])
}

@Test func tracksByLanguageOrName() {
    #expect(finds("audio:\"Surround 5.1\""))
    #expect(finds("audio:surround"))
    #expect(!finds("audio:\"Surround 7.1\""))
    // A language: its code, two letters or three, or its name.
    #expect(finds("audio:en"))
    #expect(finds("audio:fra"))
    #expect(finds("audio:French"))
    #expect(!finds("audio:de"))
    #expect(!finds("audio:German"))
    // A tag's language ("en-US"), a three-letter code stored ("fra").
    #expect(finds("subtitles:en"))
    #expect(finds("subtitles:English"))
    #expect(finds("subtitles:fr"))
    #expect(finds("subtitles:forced"))
    #expect(!finds("subtitles:commentary"))
    // A quoted value is a name, not a language.
    #expect(!finds("audio:\"fr\""))
}

@Test func years() {
    #expect(found("year:1979") == ["Alien"])
    #expect(found("year:1980-1995") == ["Brazil", "Heat"])
    #expect(found("year:1990s") == ["Heat", "Contact"])
    #expect(found("year:<1979") == ["2001"])
    #expect(found("year:<=1979") == ["Alien", "2001"])
    #expect(found("year:>1997") == ["Devs"])
    #expect(found("year:>=1997") == ["Contact", "Devs"])
    // A plain year: a name holding it, or a title of that year.
    #expect(found("2001") == ["2001", "Devs"])
    #expect(found("1985") == ["Brazil"])
    #expect(found("brazil 1985") == ["Brazil"])
    #expect(found("alien 1985").isEmpty)
    // Not a year: as plain words.
    #expect(found("year:abc").isEmpty)
    #expect(found("year:1999-1990").isEmpty)
    #expect(found("year:1995s").isEmpty)
}

@Test func combinedTermsAndWords() {
    #expect(found("has:cover year:1970s") == ["Alien"])
    #expect(found("missing:cover year:1960s") == ["2001"])
    #expect(found("alien has:subtitles audio:fr") == ["Alien"])
    #expect(found("brazil has:subtitles").isEmpty)
}

@Test func unknownTermsAndColonsAreWords() {
    #expect(finds("Star Wars: A New", Search.text(name: "Star Wars: A New Hope")))
    #expect(!finds("foo:bar"))
    #expect(finds("foo:bar", Search.text(name: "Foo:Bar")))
    #expect(!finds("has:nothing"))
    #expect(finds("has:nothing", Search.text(name: "has:nothing")))
    // A key with no value yet, as it's typed: nothing asked.
    #expect(found("has:").count == 6)
    #expect(found("alien missing:") == ["Alien"])
}
