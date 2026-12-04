// A transcript as plain text (PlainText.swift), from WebVTT as it's stored.

import Testing
@testable import TranscriptKit

/// A transcript's words, as `PlainText` takes them, read from WebVTT.
private func words(_ vtt: String) -> [(ms: Int64, text: String)] {
    WebVTT.words(vtt).map { (ms: $0.ms, text: $0.text) }
}

@Test func chaptersUnderTheirTitles() {
    let vtt = WebVTT.make([
        (ms: 0, text: "Opening", confidence: nil),
        (ms: 400, text: "credits.", confidence: nil),
        (ms: 10_000, text: "It", confidence: 0.9),
        (ms: 10_300, text: "began.", confidence: 0.4),
        (ms: 13_000, text: "Then", confidence: nil),
        (ms: 13_300, text: "more.", confidence: nil),
        // Chapter 2 holds no words: passed over.
        (ms: 40_000, text: "The", confidence: nil),
        (ms: 40_300, text: "end.", confidence: nil),
    ])
    let text = PlainText.transcript(
        name: "Project Hail Mary", authors: "Andy Weir",
        chapters: [(title: "Chapter 1: Astrophage", startMs: 10_000), (title: "Chapter 2", startMs: 20_000), (title: "Chapter 3: The Petrova Line", startMs: 30_000)],
        words: words(vtt))
    #expect(text == """
        Project Hail Mary
        by Andy Weir

        Opening credits.

        Chapter 1: Astrophage

        It began.

        Then more.

        Chapter 3: The Petrova Line

        The end.

        """)
}

@Test func noChapters() {
    let text = PlainText.transcript(
        name: "Wool", authors: "",
        chapters: [],
        words: [(ms: 0, text: "One"), (ms: 300, text: "two,"), (ms: 5_000, text: "after"), (ms: 5_300, text: "a"), (ms: 5_600, text: "pause."), (ms: 9_000, text: "Next.")])
    // A pause mid-sentence begins no paragraph; one after its end does.
    #expect(text == "Wool\n\nOne two, after a pause.\n\nNext.\n")
}

@Test func inlineTimestampMidSentence() {
    let vtt = """
        WEBVTT

        00:00:01.000 --> 00:00:03.000
        <00:00:01.000>Hello <00:00:01.500><c.c40>there</c> <00:00:02.000>friend.

        """
    let read = WebVTT.words(vtt)
    #expect(read.map(\.text) == ["Hello", "there", "friend."])
    #expect(read.map(\.ms) == [1000, 1500, 2000])
    #expect(read[1].confidence == 0.4)
    #expect(PlainText.transcript(name: "A", authors: "B", chapters: [], words: words(vtt)) == "A\nby B\n\nHello there friend.\n")
}

@Test func sentenceEnds() {
    #expect(PlainText.endsSentence("end."))
    #expect(PlainText.endsSentence("said.”"))
    #expect(PlainText.endsSentence("why?)"))
    #expect(!PlainText.endsSentence("Mr"))
    #expect(!PlainText.endsSentence("two,"))
}
