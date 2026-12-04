// Spike 3, word timings: a book's tracks, in order, transcribed on this
// device by SpeechTranscriber into one WebVTT file on the book's timeline,
// a cue a result, each word an inline timestamp; with how long it took
// against the audio, peak memory, and how its words' times sit in each
// track.
//
//   transcribe [--dictation] [--words FILE] OUT.vtt.gz TRACK...
//
// gzipped, as transcripts are kept; steered toward the book's words (a
// word or phrase a line), else those of `OUT.words` beside it, if any.

import AVFoundation
import Foundation
import Speech

struct Word {
    let text: String
    let start: Double
    let end: Double
}

func peakMemoryMB() -> Double {
    var usage = rusage()
    getrusage(RUSAGE_SELF, &usage)
    return Double(usage.ru_maxrss) / 1_048_576
}

func stamp(_ seconds: Double) -> String {
    WebVTT.stamp(Int64((seconds * 1000).rounded()))
}

func log(_ s: String) {
    FileHandle.standardError.write(Data((s + "\n").utf8))
}

/// A transcriber's results as their ranges and texts, so either model's
/// read alike.
func relay<Results: AsyncSequence & Sendable>(_ results: Results, _ cue: @escaping @Sendable (Results.Element) -> (CMTimeRange, AttributedString)) -> AsyncThrowingStream<(CMTimeRange, AttributedString), Error> {
    AsyncThrowingStream { c in
        Task {
            do {
                for try await r in results { c.yield(cue(r)) }
                c.finish()
            } catch {
                c.finish(throwing: error)
            }
        }
    }
}

@main
struct Transcribe {
    static func main() async throws {
        guard #available(macOS 26, iOS 26, *) else {
            log("transcribing takes macOS 26")
            exit(1)
        }
        try await run()
    }

    @available(macOS 26, iOS 26, *)
    static func run() async throws {
        var args = Array(CommandLine.arguments.dropFirst())
        var wordsFile: URL?
        var dictation = false
        while let first = args.first, first.hasPrefix("--") {
            if first == "--dictation" {
                dictation = true
                args.removeFirst()
            } else if first == "--words", args.count > 1 {
                wordsFile = URL(fileURLWithPath: args[1])
                args.removeFirst(2)
            } else { break }
        }
        guard args.count >= 2 else {
            log("usage: transcribe [--dictation] [--words FILE] OUT.vtt.gz TRACK...")
            exit(2)
        }
        let out = URL(fileURLWithPath: args[0])
        let words = Vocabulary.of(list: Vocabulary.read(wordsFile ?? Vocabulary.listURL(beside: out)), names: [], chapters: [])
        let context = AnalysisContext()
        context.contextualStrings[.general] = words
        if !words.isEmpty { log("steered toward \(words.count) words: \(words.prefix(10).joined(separator: ", "))") }
        let tracks = args.dropFirst().map { URL(fileURLWithPath: $0) }

        guard let locale = await SpeechModel.english() else {
            log("no transcriber for en-US")
            exit(1)
        }
        try await SpeechModel.install(locale) { log("installing the \(locale.identifier) model…") }
        // `--dictation`: the dictation model, which may heed the book's
        // words where the long-form one doesn't.
        func dictator() -> DictationTranscriber {
            DictationTranscriber(locale: locale, contentHints: [], transcriptionOptions: [], reportingOptions: [], attributeOptions: [.audioTimeRange])
        }
        if dictation, let request = try await AssetInventory.assetInstallationRequest(supporting: [dictator()]) {
            log("installing the dictation model…")
            try await request.downloadAndInstall()
        }

        var vtt = "WEBVTT\n\n"
        var offset = 0.0
        var allWords = 0
        let started = Date()
        for (i, track) in tracks.enumerated() {
            let file = try AVAudioFile(forReading: track)
            let duration = Double(file.length) / file.processingFormat.sampleRate
            let t0 = Date()
            // A transcriber and analyzer a track, as each file's times
            // start at zero.
            let module: any SpeechModule
            let results: AsyncThrowingStream<(CMTimeRange, AttributedString), Error>
            if dictation {
                let d = dictator()
                (module, results) = (d, relay(d.results) { ($0.range, $0.text) })
            } else {
                let s = SpeechTranscriber.timed(locale)
                (module, results) = (s, relay(s.results) { ($0.range, $0.text) })
            }
            let analyzer = SpeechAnalyzer(modules: [module])
            try await analyzer.setContext(context)
            let collector = Task { () -> [(Double, Double, [Word])] in
                var cues: [(Double, Double, [Word])] = []
                for try await (cueRange, cueText) in results {
                    var words: [Word] = []
                    for run in cueText.runs {
                        let text = String(cueText[run.range].characters)
                        guard let range = run.audioTimeRange, !text.trimmingCharacters(in: .whitespaces).isEmpty else {
                            // Text without a time (spacing, punctuation) joins the word before.
                            if let last = words.popLast() { words.append(Word(text: last.text + text, start: last.start, end: last.end)) }
                            continue
                        }
                        words.append(Word(text: text, start: range.start.seconds, end: range.end.seconds))
                    }
                    if !words.isEmpty { cues.append((cueRange.start.seconds, cueRange.end.seconds, words)) }
                }
                return cues
            }
            if let last = try await analyzer.analyzeSequence(from: file) {
                try await analyzer.finalizeAndFinish(through: last)
            } else {
                await analyzer.cancelAndFinishNow()
            }
            let cues = try await collector.value
            let took = Date().timeIntervalSince(t0)

            // How its times sit: in order, and within the track.
            let words = cues.flatMap(\.2)
            var backwards = 0
            for (a, b) in zip(words, words.dropFirst()) where b.start < a.start { backwards += 1 }
            let lastEnd = words.last?.end ?? 0
            for (start, end, ws) in cues {
                vtt += "\(stamp(offset + start)) --> \(stamp(offset + end))\n"
                vtt += ws.map { "<\(stamp(offset + $0.start))>\($0.text.trimmingCharacters(in: .whitespaces))" }.joined(separator: " ")
                vtt += "\n\n"
            }
            allWords += words.count
            log(String(format: "%3d/%d %@: %.0f s of audio in %.1f s (%.1f×), %d words, last ends %.1f s before its end, %d out of order, peak %.0f MB",
                       i + 1, tracks.count, track.lastPathComponent, duration, took, duration / took, words.count, duration - lastEnd, backwards, peakMemoryMB()))
            offset += duration
        }
        try Gzip.compress(Data(vtt.utf8)).write(to: out, options: .atomic)
        let took = Date().timeIntervalSince(started)
        log(String(format: "all: %.0f s of audio in %.0f s (%.1f×), %d words, peak %.0f MB → %@", offset, took, offset / took, allWords, peakMemoryMB(), out.path))
    }
}
