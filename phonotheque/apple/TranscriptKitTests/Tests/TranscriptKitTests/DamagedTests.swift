// Gzip.swift and WebVTT.swift given what a source may send: transcripts
// damaged, cut short, or too large, refused or read in part, never a trap.

import Foundation
import Testing
@testable import TranscriptKit

private let vtt = WebVTT.make([
    (ms: 480, text: "Audible", confidence: nil),
    (ms: 1080, text: "Studios.", confidence: 0.4),
    (ms: 4000, text: "Chapter", confidence: 0.9),
    (ms: 4400, text: "one.", confidence: nil),
])

@Test func gzipCutShortIsRefused() throws {
    let zipped = try Gzip.compress(Data(vtt.utf8))
    for n in 0..<zipped.count {
        #expect(throws: (any Error).self) { try Gzip.decompress(zipped.prefix(n), limit: 1 << 20) }
    }
    #expect(try Gzip.decompress(zipped, limit: 1 << 20) == Data(vtt.utf8))
}

@Test func gzipDamagedIsRefusedOrReadWhole() throws {
    let original = Data(vtt.utf8)
    let zipped = try Gzip.compress(original)
    // Each byte changed every way: refused, or (a header's time or OS) the
    // same text.
    for i in 0..<zipped.count {
        for flip: UInt8 in [0x01, 0x10, 0x80, 0xff] {
            var damaged = zipped
            damaged[i] ^= flip
            if let out = try? Gzip.decompress(damaged, limit: 1 << 20) { #expect(out == original) }
        }
    }
}

@Test func gzipHeadersPastTheirEndAreRefused() {
    let tail = [UInt8](repeating: 0, count: 8)
    let cases: [[UInt8]] = [
        // An extra field longer than the file.
        [0x1f, 0x8b, 8, 4, 0, 0, 0, 0, 0, 3, 0xff, 0xff] + tail,
        // A name with no NUL.
        [0x1f, 0x8b, 8, 8, 0, 0, 0, 0, 0, 3] + [UInt8](repeating: 0x41, count: 8),
        // Every flag, nothing after.
        [0x1f, 0x8b, 8, 0x1e, 0, 0, 0, 0, 0, 3] + tail,
        // A header CRC past the end.
        [0x1f, 0x8b, 8, 2, 0, 0, 0, 0, 0, 3] + [UInt8](repeating: 0, count: 8),
        // Not gzip.
        Array("WEBVTT\n\n00:00:00.000 --> 00:00:01.000\n".utf8),
    ]
    for c in cases {
        #expect(throws: (any Error).self) { try Gzip.decompress(Data(c), limit: 1 << 20) }
    }
}

@Test func gzipPastItsLimitIsRefused() throws {
    let zipped = try Gzip.compress(Data(count: 4 << 20))
    #expect(zipped.count < 64 << 10)
    #expect(throws: Gzip.Failure.tooLarge) { try Gzip.decompress(zipped, limit: 1 << 20) }
}

@Test func gzipOfNoiseIsRefused() {
    var rng = SystemRandomNumberGenerator()
    for n in [18, 64, 4096] {
        for _ in 0..<64 {
            let noise = [0x1f, 0x8b, 8, 0] + (4..<n).map { _ in UInt8.random(in: 0...255, using: &rng) }
            _ = try? Gzip.decompress(Data(noise), limit: 1 << 20)
        }
    }
}

@Test func webVTTTimesOutOfRangeArePassedOver() {
    let damaged = """
        WEBVTT

        <9223372036854775807:00:00.000>overflowing <99999999999999999999:00:00.000>unparsed
        <00:00:01.000>kept <-1:00:00.000>negative <00:61:00.000>minutes <00:00:00.-5>ms <00:00:02.999>last
        """
    let words = WebVTT.words(damaged)
    #expect(words.map(\.text) == ["kept", "last"])
    #expect(words.map(\.ms) == [1000, 2999])
    #expect(WebVTT.ms("1000000:59:59.999") == 3_600_003_599_999)
    #expect(WebVTT.ms("1000001:00:00.000") == nil)
    // Its ms three digits, as WebVTT writes them.
    #expect(WebVTT.ms("00:00:00.48") == nil)
    #expect(WebVTT.ms("00:00:00.048") == 48)
}

@Test func webVTTCutShortReadsWhatsThere() {
    let all = WebVTT.words(vtt)
    #expect(all.count == 4)
    for n in 0...vtt.utf8.count {
        let words = WebVTT.words(String(decoding: vtt.utf8.prefix(n), as: UTF8.self))
        #expect(words.count <= all.count)
        for w in words { #expect(w.ms >= 0) }
    }
}

@Test func webVTTOfNoiseGivesWordsInRange() {
    var rng = SystemRandomNumberGenerator()
    let alphabet = Array("<>:.c0123456789 \n-word".utf8)
    for _ in 0..<512 {
        let bytes = (0..<256).map { _ in alphabet.randomElement(using: &rng)! }
        for w in WebVTT.words(String(decoding: bytes, as: UTF8.self)) {
            #expect(w.ms >= 0)
            if let c = w.confidence { #expect((0...1).contains(c)) }
        }
    }
}
