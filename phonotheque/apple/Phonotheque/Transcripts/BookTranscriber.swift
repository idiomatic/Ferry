// Transcribe Book (the Mac's): a whole book, a track at a time, each whole
// in one pass (Transcribing.swift's `words` over the track), as a track
// cut into segments loses words and sentences at its seams; each track's
// words kept as it's done, in a work folder of the book's in the caches
// folder (`Books/<book key's hash>/<encoding>/<track>.vtt.gz`), so one
// stopped goes on where it was, the folder deleted once the book's
// written; a track made as it played (TranscriptCache.swift) taken as it
// is; written to this Mac's transcripts folder
// (`<author>/<title>.vtt.gz`), which it serves as a source, so the
// library's devices read it and download it with the book. One book at a
// time, each to its end, others waiting their turn (BookTranscriptions.swift's
// queue).

#if os(macOS)
import Foundation
import FreightKit

@available(macOS 26, *)
@MainActor
final class BookTranscriber {
    let book: Book
    /// Tracks done, of how many; what failed, if it stopped for it.
    private(set) var done = 0
    private(set) var total = 0
    /// How much of the track under way it's read, in percent.
    private(set) var percent = 0
    private(set) var failure: String?
    private(set) var finished = false
    /// Told as it moves on, fails, or finishes.
    var onChange: (() -> Void)?
    private var task: Task<Void, Never>?

    init(book: Book) { self.book = book }

    func start(_ library: Library) {
        guard task == nil else { return }
        task = Task { [weak self] in await self?.run(library) }
    }

    func stop() {
        task?.cancel()
        task = nil
    }

    private func say() { onChange?() }

    private func run(_ library: Library) async {
        do {
            let p = try library.playable(book.key)
            guard let locale = await SpeechModel.english() else {
                return fail("This Mac can't transcribe English.")
            }
            try await SpeechModel.install(locale)
            let vocabulary = Transcribing.vocabulary(p)
            let work = Self.workFolder(book.key, p.encoding)
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
            total = p.tracks.count
            say()
            var words: [TimedWord] = []
            for (i, track) in p.tracks.enumerated() {
                try Task.checkCancellation()
                let kept = work.appendingPathComponent("\(i + 1).vtt.gz")
                let these: [TimedWord]
                if let data = try? Data(contentsOf: kept), let read = try? Transcript.words(gzipped: data) {
                    these = read
                } else if let data = await TranscriptCache.shared.track(book.key, p.encoding, i + 1), let read = try? Transcript.words(gzipped: data) {
                    // Made whole as it played: taken as it is.
                    these = read
                    try data.write(to: kept, options: .atomic)
                } else {
                    // The whole track, in one pass.
                    these = try await transcribed(track, locale: locale, vocabulary: vocabulary)
                    let data = try Transcript.gzipped(these)
                    try data.write(to: kept, options: .atomic)
                    // For the book as it plays, before it's whole.
                    await TranscriptCache.shared.keep(book.key, p.encoding, i + 1, data)
                }
                try Task.checkCancellation()
                words += these.map { TimedWord(ms: track.startMs + $0.ms, text: $0.text, confidence: $0.confidence) }
                done += 1
                percent = 0
                say()
            }
            guard let url = Transcript.url(for: book.key) else { return fail("This book's key names no author and title to file its transcript by.") }
            let data = try Transcript.gzipped(words)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            try? FileManager.default.removeItem(at: work.deletingLastPathComponent())
            finished = true
            task = nil
            say()
        } catch is CancellationError {
            task = nil
        } catch {
            fail(Transcribing.reason(error))
        }
    }

    /// Where a book's tracks' words are kept as they're done: by its key's
    /// hash, as keys hold `/` and any character, and the variant's encoding.
    private static func workFolder(_ key: String, _ encoding: String) -> URL {
        Caches.directory("Books").appendingPathComponent(Caches.name(key)).appendingPathComponent(encoding)
    }

    /// A whole track's words, in ms into it: tried again once, 5 seconds
    /// on, as a source can drop a fetch.
    private func transcribed(_ track: Track, locale: Locale, vocabulary: [String]) async throws -> [TimedWord] {
        func attempt() async throws -> [TimedWord] {
            // What's on screen first: waiting its turn between seconds.
            try await Transcribing.words(in: try await TrackCache.shared.file(for: track.url), from: 0, to: track.durationMs, locale: locale, vocabulary: vocabulary,
                                         waitingTurn: { try await TranscribingTurn.shared.wait() },
                                         progress: { [weak self] p in
                Task { @MainActor in
                    guard let self, !Task.isCancelled else { return }
                    self.percent = p
                    self.say()
                }
            })
        }
        do {
            return try await attempt()
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            try await Task.sleep(for: .seconds(5))
            return try await attempt()
        }
    }

    private func fail(_ why: String) {
        failure = why
        task = nil
        say()
    }
}
#endif
