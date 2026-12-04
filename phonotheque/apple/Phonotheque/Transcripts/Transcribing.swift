// Transcribing, as each kind of it does (LiveTranscriber.swift's as a book
// plays, BookTranscriber.swift's a whole book, ChapterSurvey.swift's
// tracks' openings, its own): whether this device can, a book's own words
// to steer it toward, a file's span into timed words, and why it failed,
// in words. The speech model itself is TranscriptKit's (Transcribers.swift).

import AVFoundation
import Foundation
import OSLog
import Speech

/// Transcribing's log.
let transcribingLog = Logger(subsystem: "com.rbrian.phonotheque", category: "transcribing")

@available(macOS 26, iOS 26, *)
enum Transcribing {
    /// Whether this device can transcribe English at all: logged, with what
    /// the system offers, as a simulator's says it can't.
    static func supported() async -> Bool {
        let locale = await SpeechModel.english()
        let supported = await SpeechTranscriber.supportedLocales.map(\.identifier)
        let installed = await SpeechTranscriber.installedLocales.map(\.identifier)
        transcribingLog.info("transcribing: available \(SpeechTranscriber.isAvailable), en-US as \(locale?.identifier ?? "none", privacy: .public); \(supported.count) locales supported, installed: \(installed.joined(separator: ", "), privacy: .public)")
        return locale != nil
    }

    /// A book's own words, which transcribing's steered toward: its words
    /// list beside its transcript, its names, and its chapters' titles.
    static func vocabulary(_ p: Playable) -> [String] {
        let b = p.book
        return Vocabulary.of(
            list: Transcript.url(for: b.key).map { Vocabulary.read(Vocabulary.listURL(beside: $0)) } ?? [],
            names: [b.name, b.authors, b.narrators, b.series],
            chapters: p.chapters.map(\.title))
    }

    /// Why transcribing failed, in words.
    static func reason(_ error: Error) -> String {
        if let e = error as? URLError {
            return switch e.code {
            case .badServerResponse: "its track's source didn't send it"
            case .notConnectedToInternet, .cannotConnectToHost, .cannotFindHost, .timedOut, .networkConnectionLost: "its track's source couldn't be reached"
            default: e.localizedDescription
            }
        }
        return error.localizedDescription
    }

    /// The words of a file's span, `startMs` to `endMs`, in ms into the
    /// file: read with `overlapMs` either side, so no word's cut at its
    /// edges, those starting within it kept.
    nonisolated static func words(in file: URL, from startMs: Int64, to endMs: Int64, overlapMs: Int64 = 0, locale: Locale, vocabulary: [String] = [], waitingTurn: (@Sendable () async throws -> Void)? = nil, progress: (@Sendable (Int) -> Void)? = nil) async throws -> [TimedWord] {
        let transcriber = SpeechTranscriber.timed(locale)
        let format = try await format(for: transcriber)
        let audio = try AVAudioFile(forReading: file)
        let rate = audio.processingFormat.sampleRate
        let from = AVAudioFramePosition(Double(max(0, startMs - overlapMs)) / 1000 * rate)
        let to = min(audio.length, AVAudioFramePosition(Double(endMs + overlapMs) / 1000 * rate))
        guard to > from, let converter = AVAudioConverter(from: audio.processingFormat, to: format) else { return [] }
        audio.framePosition = from
        // A second at a time, as the analyzer asks for it (so a long track
        // is never held whole, and a stop's taken between seconds),
        // converted to its format; the first stamped with where it starts
        // in the track, the rest following it (the converter carries
        // samples from one to the next, so each its own source's time would
        // overlap).
        let reader = Seconds(audio: audio, converter: converter, format: format, rate: rate, from: from, to: to)
        let input = AsyncThrowingStream<AnalyzerInput, Error>(unfolding: {
            try await waitingTurn?()
            let next = try reader.next()
            // How far it's read, each whole percent once.
            if let progress, let p = reader.newPercent() { progress(p) }
            return next
        })
        let words = try await transcribe(input, by: transcriber, in: format, vocabulary: vocabulary, into: [TimedWord]()) { words, result in
            for run in result.text.runs {
                let t = String(result.text[run.range].characters).trimmingCharacters(in: .whitespaces)
                guard let range = run.audioTimeRange, !t.isEmpty else {
                    if !t.isEmpty, let last = words.popLast() { words.append(TimedWord(ms: last.ms, text: last.text + t, confidence: last.confidence)) }
                    continue
                }
                words.append(TimedWord(ms: Int64(range.start.seconds * 1000), text: t, confidence: run.transcriptionConfidence))
            }
        }
        return words.filter { $0.ms >= startMs && $0.ms < endMs }
    }

    /// The analyzer's best format for `transcriber`.
    nonisolated static func format(for transcriber: SpeechTranscriber) async throws -> AVAudioFormat {
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else { throw CocoaError(.featureUnsupported) }
        return format
    }

    /// `transcriber` over `input`, in `format`, steered toward
    /// `vocabulary`: each result folded into `initial` as it comes.
    nonisolated static func transcribe<Input: AsyncSequence & Sendable, Folded: Sendable>(
        _ input: Input, by transcriber: SpeechTranscriber, in format: AVAudioFormat, vocabulary: [String] = [],
        into initial: Folded, _ fold: @escaping @Sendable (inout Folded, SpeechTranscriber.Result) -> Void
    ) async throws -> Folded where Input.Element == AnalyzerInput {
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        if !vocabulary.isEmpty {
            let context = AnalysisContext()
            context.contextualStrings[.general] = vocabulary
            try await analyzer.setContext(context)
        }
        try await analyzer.prepareToAnalyze(in: format)
        let collector = Task { () throws -> Folded in
            var folded = initial
            for try await result in transcriber.results { fold(&folded, result) }
            return folded
        }
        if let last = try await analyzer.analyzeSequence(input) {
            try await analyzer.finalizeAndFinish(through: last)
        } else {
            await analyzer.cancelAndFinishNow()
        }
        return try await collector.value
    }
}

/// A track's audio a second at a time, read and converted as it's asked
/// for. Used by one analyzer, in turn, so unchecked as Sendable.
@available(macOS 26, iOS 26, *)
private final class Seconds: @unchecked Sendable {
    private let audio: AVAudioFile
    private let converter: AVAudioConverter
    private let format: AVAudioFormat
    private let rate: Double
    private let from: AVAudioFramePosition
    private let to: AVAudioFramePosition
    private var at: AVAudioFramePosition

    init(audio: AVAudioFile, converter: AVAudioConverter, format: AVAudioFormat, rate: Double, from: AVAudioFramePosition, to: AVAudioFramePosition) {
        self.audio = audio
        self.converter = converter
        self.format = format
        self.rate = rate
        self.from = from
        self.to = to
        at = from
    }

    private var told = -1

    /// How much of the span it's read, in whole percent, if that's moved
    /// since it was last asked.
    func newPercent() -> Int? {
        let p = Int(Double(at - from) / Double(max(1, to - from)) * 100)
        guard p != told else { return nil }
        told = p
        return p
    }

    /// The next second, converted; nil past the end.
    func next() throws -> AnalyzerInput? {
        try Task.checkCancellation()
        guard at < to else { return nil }
        let n = AVAudioFrameCount(min(Int64(AVAudioFrameCount(rate)), to - at))
        guard let source = AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: n),
              let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(Double(n) * format.sampleRate / rate) + 64)
        else { return nil }
        try audio.read(into: source, frameCount: n)
        var given = false
        var problem: NSError?
        converter.convert(to: out, error: &problem) { _, status in
            if given {
                status.pointee = .noDataNow
                return nil
            }
            given = true
            status.pointee = .haveData
            return source
        }
        if let problem { throw problem }
        let input = AnalyzerInput(buffer: out, bufferStartTime: at == from ? CMTime(value: at, timescale: CMTimeScale(rate)) : nil)
        at += AVAudioFramePosition(n)
        return input
    }
}

/// What's on screen before what isn't: the playing book's track,
/// transcribed for its transcript, holds the turn while it's made; a whole
/// book's (Transcribe Book) waits its turn between seconds meanwhile,
/// losing nothing, a stop taken as it waits.
actor TranscribingTurn {
    static let shared = TranscribingTurn()
    private var held = 0

    func hold() { held += 1 }
    func release() { held = max(0, held - 1) }

    /// Waits while the turn's held, looking every quarter second.
    func wait() async throws {
        while held > 0 { try await Task.sleep(for: .milliseconds(250)) }
    }
}
