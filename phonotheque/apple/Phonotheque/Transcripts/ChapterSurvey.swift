// Finding a book's chapters by what its tracks say first, for a book whose
// tracks are cut every few minutes and whose titles name nothing: each
// track's first 15 seconds transcribed (read by range from wherever the
// track is), a heading ("Chapter seven", "Part two", "Prologue") beginning
// a chapter, none carrying on the one before. From each chapter's start it
// reads ahead 1, 2, 4, … tracks until one begins a chapter, then back by
// halves to the first after one that carries on; a jump of more than one
// in the chapters' numbers has every track between read, as a short
// chapter may hide there.

import AVFoundation
import Foundation
import FreightKit
import Speech

/// A track's opening, as the survey hears it.
enum Heading: Equatable {
    /// "Chapter 7" and its number.
    case chapter(Int)
    /// Another start, by its name as said ("Part 2", "Prologue").
    case named(String)
    /// No heading: the chapter before carries on.
    case carriesOn

    var title: String? {
        switch self {
        case .chapter(let n): "Chapter \(n)"
        case .named(let name): name
        case .carriesOn: nil
        }
    }

    /// What a track's first words say of it.
    static func of(_ text: String) -> Heading {
        let words = text.lowercased()
            .components(separatedBy: CharacterSet.letters.union(.decimalDigits).union(CharacterSet(charactersIn: "-'")).inverted)
            .filter { !$0.isEmpty }
        // A credit or a title may come first ("Audible Studios presents"):
        // a heading within the first dozen words.
        for i in words.indices.prefix(12) {
            let w = words[i]
            if w == "chapter", let n = number(words, from: i + 1) { return .chapter(n) }
            if w == "part" || w == "book", let n = number(words, from: i + 1) { return .named("\(w.capitalized) \(n)") }
            if let name = sections[w] { return .named(name) }
        }
        return .carriesOn
    }

    static let sections = [
        "prologue": "Prologue",
        "epilogue": "Epilogue",
        "interlude": "Interlude",
        "foreword": "Foreword",
        "preface": "Preface",
        "afterword": "Afterword",
        "introduction": "Introduction",
        "acknowledgments": "Acknowledgments",
        "acknowledgements": "Acknowledgements",
    ]

    /// A number written or spoken from `words[i]` ("7", "seven", "twenty
    /// one", "one hundred and twelve").
    static func number(_ words: [String], from i: Int) -> Int? {
        guard i < words.count else { return nil }
        if let n = Int(words[i]) { return n }
        let units = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten",
                     "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen"]
        let tens = ["twenty": 20, "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90]
        var value = 0
        var j = i
        while j < words.count {
            let parts = words[j].split(separator: "-").map(String.init)
            var matched = true
            for p in parts {
                if let u = units.firstIndex(of: p) { value += u }
                else if let t = tens[p] { value += t }
                else if p == "hundred" { value = max(1, value) * 100 }
                else if p == "and", j > i {}
                else { matched = false }
            }
            guard matched else { break }
            j += 1
        }
        return j > i ? value : nil
    }
}

@available(macOS 26, iOS 26, *)
@MainActor
final class ChapterSurvey {
    /// How much of each track's start is heard.
    nonisolated static let openingSeconds: Double = 15

    let playable: Playable
    /// Told of tracks read, and those there are, as it goes.
    var onProgress: ((Int, Int) -> Void)?
    private var read = 0
    private var heard: [Int: Heading] = [:]

    init(playable: Playable) { self.playable = playable }

    /// The chapters its tracks' openings show, or nil if they show fewer
    /// than two (no headings to go by).
    func run() async throws -> [Chapter]? {
        guard let locale = await SpeechModel.english() else { return nil }
        let tracks = playable.tracks
        guard tracks.count >= 2 else { return nil }
        var starts: [(Int, Heading)] = [(0, try await hear(0, locale))]
        var i = 0
        while i < tracks.count - 1 {
            try Task.checkCancellation()
            // Ahead by 1, 2, 4, … until a track begins a chapter.
            var last = i, step = 1
            var found: (Int, Heading)?
            while true {
                let j = min(i + step, tracks.count - 1)
                let h = try await hear(j, locale)
                if h != .carriesOn { found = (j, h); break }
                last = j
                if j == tracks.count - 1 { break }
                step *= 2
            }
            guard let found else { break }
            var (hi, heading) = found
            // Back by halves, to the first start after `last`.
            var lo = last
            while hi - lo > 1 {
                let mid = (lo + hi) / 2
                let h = try await hear(mid, locale)
                if h == .carriesOn { lo = mid } else { (hi, heading) = (mid, h) }
            }
            // A jump in the numbers: every track between heard.
            if case .chapter(let m) = heading, let n = Self.lastNumber(starts), m > n + 1 {
                for k in (i + 1)..<hi where heard[k] == nil {
                    let h = try await hear(k, locale)
                    if h != .carriesOn { starts.append((k, h)) }
                }
            }
            starts.append((hi, heading))
            starts.sort { $0.0 < $1.0 }
            i = hi
        }
        guard starts.count >= 2 else { return nil }
        // Track 0 begins one whatever it says (credits first), titled as
        // heard, else the book's opening.
        return starts.map { idx, h in
            Chapter(title: h.title ?? (idx == 0 ? "Opening" : "Chapter"), startMs: tracks[idx].startMs)
        }
    }

    private static func lastNumber(_ starts: [(Int, Heading)]) -> Int? {
        for (_, h) in starts.reversed() { if case .chapter(let n) = h { return n } }
        return nil
    }

    /// Track `i`'s opening, heard once.
    private func hear(_ i: Int, _ locale: Locale) async throws -> Heading {
        if let h = heard[i] { return h }
        let text = (try? await Self.opening(playable.tracks[i].url, locale: locale)) ?? ""
        let h = Heading.of(text)
        heard[i] = h
        read += 1
        onProgress?(read, playable.tracks.count)
        return h
    }

    /// A track's first seconds, transcribed: read by AVFoundation from
    /// wherever it is (a download's file, or a source by range), decoded in
    /// the analyzer's format.
    nonisolated static func opening(_ url: URL, locale: Locale) async throws -> String {
        // Read only where a player may play it: not another device's
        // source at this device's own network.
        guard await Failover.allowed(url, reach: .shared) else { return "" }
        let transcriber = SpeechTranscriber(locale: locale, preset: .transcription)
        let format = try await Transcribing.format(for: transcriber)
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { return "" }
        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = CMTimeRange(start: .zero, duration: CMTime(seconds: openingSeconds, preferredTimescale: 600))
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: format.settings)
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? CocoaError(.fileReadUnknown) }
        let input = AsyncStream<AnalyzerInput> { continuation in
            while let sample = output.copyNextSampleBuffer() {
                let frames = AVAudioFrameCount(CMSampleBufferGetNumSamples(sample))
                guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { continue }
                buffer.frameLength = frames
                guard CMSampleBufferCopyPCMDataIntoAudioBufferList(sample, at: 0, frameCount: Int32(frames), into: buffer.mutableAudioBufferList) == noErr else { continue }
                continuation.yield(AnalyzerInput(buffer: buffer))
            }
            continuation.finish()
        }
        return try await Transcribing.transcribe(input, by: transcriber, in: format, into: "") { text, result in
            text += String(result.text.characters) + " "
        }
    }
}
