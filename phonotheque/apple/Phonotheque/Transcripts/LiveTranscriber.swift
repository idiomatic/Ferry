// Transcribing a book as it plays, where it has no transcript: a track at
// a time, each whole in one pass (as a track cut into segments loses words
// and sentences at its seams): the track playing first, then the next,
// begun so it's expected to be done with a tenth of the playing one still
// to play, by how fast this device has been transcribing tracks (fetching
// included) and the speed playing; each added to the text as it's done,
// and kept (TranscriptCache.swift).

import FerryKit
import Foundation
import FreightKit

@available(macOS 26, iOS 26, *)
@MainActor
final class LiveTranscriber {
    /// What's left of the playing track, as a share of it, when the next
    /// is to be done.
    static let lead = 0.1
    /// Transcribing's pace before a track's measured: audio seconds a
    /// second, fetching included, slower than seen (some 50), so the first
    /// next track starts early rather than late.
    static let firstPace = 20.0
    static let retrySeconds: TimeInterval = 30

    let text: TranscriptText
    private let playable: Playable
    /// The book's own words, which it's steered toward.
    private let vocabulary: [String]
    private weak var player: Player?
    /// Tracks transcribed, by index.
    private var done: Set<Int> = []
    /// Tracks that failed, and when: tried again `retrySeconds` after.
    private var failed: [Int: Date] = [:]
    /// What failed last, said until a track's transcribed.
    private var failure: String?
    /// The track being transcribed, if one is, whose progress is told.
    private var working: Int?
    /// Audio seconds transcribed a second, fetching included, as measured.
    private var pace = LiveTranscriber.firstPace
    private var loop: Task<Void, Never>?
    private(set) var status = "Getting ready…"
    /// Told what it says, and whether that's how far it's come or what
    /// went wrong.
    var onStatus: ((String, TranscriptSaying) -> Void)?
    /// Told how much of the track under way it's read, 0 to 1; nil while
    /// there's nothing to measure (fetching it, or none under way).
    var onProgress: ((Double?) -> Void)?
    /// Told as a track's words are added (kept from before, or made).
    var onTrack: (() -> Void)?

    init(playable: Playable, player: Player) {
        self.playable = playable
        self.player = player
        text = TranscriptText(chapters: playable.chapters)
        vocabulary = Transcribing.vocabulary(playable)
    }

    func start() {
        guard loop == nil else { return }
        loop = Task { [weak self] in await self?.run() }
    }

    func stop() {
        loop?.cancel()
        loop = nil
    }

    private func run() async {
        await loadKept()
        guard let locale = await SpeechModel.english() else {
            say("This \(ThisDevice.kind) can't transcribe English.", .trouble)
            return
        }
        do {
            try await SpeechModel.install(locale) { say("Getting the speech model…") }
        } catch {
            say("Couldn't get the speech model: \(error.localizedDescription)", .trouble)
            return
        }
        while !Task.isCancelled {
            let (next, wait) = plan()
            guard let i = next else {
                if let failure { say(failure, .trouble) } else { say(readyStatus()) }
                try? await Task.sleep(for: .seconds(wait))
                continue
            }
            let track = playable.tracks[i]
            // Made meanwhile by Transcribe Book: taken as it is.
            if let data = await TranscriptCache.shared.track(playable.book.key, playable.encoding, i + 1),
               let words = await Task.detached(operation: { try? Transcript.words(gzipped: data) }).value {
                add(i, words)
                continue
            }
            let what = chapters(of: i)
            say("Transcribing \(what)… \(readyStatus())".trimmingCharacters(in: .whitespaces))
            let t0 = Date()
            // On screen: its turn first, a whole book's waiting.
            await TranscribingTurn.shared.hold()
            working = i
            onProgress?(nil)
            defer {
                working = nil
                onProgress?(nil)
                Task { await TranscribingTurn.shared.release() }
            }
            do {
                let local = try await TrackCache.shared.file(for: track.url)
                // Where it's being read now first: a track left behind (a
                // skip, a chapter chosen) dropped, before or as it's
                // transcribed, between seconds.
                guard stillWanted(i) else { throw Skipped() }
                let words = try await Transcribing.words(in: local, from: 0, to: track.durationMs, locale: locale, vocabulary: vocabulary, waitingTurn: { [weak self] in
                    if let self, await !self.stillWanted(i) { throw Skipped() }
                }, progress: { [weak self] p in
                    Task { @MainActor in
                        guard let self, self.working == i else { return }
                        self.onProgress?(Double(p) / 100)
                    }
                })
                try Task.checkCancellation()
                let took = Date().timeIntervalSince(t0)
                if took > 0 { pace = Double(track.durationMs) / 1000 / took }
                await keep(i, words)
                add(i, words)
                failure = nil
                log(String(format: "transcribed track %d (%@): %d words in %.1f s, %.0f× its length", i + 1, clock(track.durationMs), words.count, took, pace))
            } catch is CancellationError {
                return
            } catch is Skipped {
                log("left track \(i + 1) for where it's read now")
            } catch {
                failed[i] = Date()
                log("transcribing track \(i + 1): \(error)")
                let why = "Couldn't transcribe \(what): \(Transcribing.reason(error)). Trying again in \(Int(Self.retrySeconds)) seconds."
                failure = why
                say(why, .trouble)
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    /// A track left behind as it was transcribed, its work dropped.
    private struct Skipped: Error {}

    /// Whether track `i` is still wanted now: the track playing, or the next
    /// once the one playing is done; not one a skip left behind, nor the
    /// next while the one playing isn't done.
    private func stillWanted(_ i: Int) -> Bool {
        guard let player, !playable.tracks.isEmpty else { return false }
        let current = playable.locate(player.positionMs).index
        return i == current || (i == current + 1 && done.contains(current))
    }

    /// Track `i` as a listener knows it: by the chapters it holds, in full
    /// ("Chapter 22", "Chapter 21 to Chapter 24"), as tracks aren't shown;
    /// else by its number.
    private func chapters(of i: Int) -> String {
        let track = playable.tracks[i]
        let end = track.startMs + track.durationMs
        let held = playable.chapters.indices.filter { c in
            playable.chapters[c].startMs < end && playable.end(ofChapter: c) > track.startMs
        }
        guard let first = held.first, let last = held.last else { return "track \(i + 1) of \(playable.tracks.count)" }
        let a = playable.chapters[first].title, b = playable.chapters[last].title
        return first == last ? a : "\(a) to \(b)"
    }

    /// Whether the track holding `ms` of the book is transcribed.
    func transcribed(at ms: Int64) -> Bool {
        !playable.tracks.isEmpty && done.contains(playable.locate(ms).index)
    }

    /// Says `s`, if it's news.
    private func say(_ s: String, _ saying: TranscriptSaying = .progress) {
        guard s != status else { return }
        status = s
        onStatus?(s, saying)
    }

    /// The tracks kept from before, into the text.
    private func loadKept() async {
        let t0 = Date()
        var count = 0
        for (n, data) in await TranscriptCache.shared.tracks(playable.book.key, playable.encoding) {
            guard n >= 1, n <= playable.tracks.count, !done.contains(n - 1),
                  let words = await Task.detached(operation: { try? Transcript.words(gzipped: data) }).value else { continue }
            add(n - 1, words)
            count += 1
        }
        if count > 0 { log(String(format: "kept tracks: %d read in %.2f s", count, Date().timeIntervalSince(t0))) }
    }

    /// A track's words, in ms into it, into the text.
    private func add(_ i: Int, _ words: [TimedWord]) {
        let track = playable.tracks[i]
        text.add(startMs: track.startMs, endMs: track.startMs + track.durationMs,
                 words: words.map { TimedWord(ms: track.startMs + $0.ms, text: $0.text, confidence: $0.confidence) })
        done.insert(i)
        onTrack?()
    }

    /// A track's words, kept, in ms into it.
    private func keep(_ i: Int, _ words: [TimedWord]) async {
        guard let data = await Task.detached(operation: { try? Transcript.gzipped(words) }).value else { return }
        await TranscriptCache.shared.keep(playable.book.key, playable.encoding, i + 1, data)
    }

    /// The track to transcribe now, if any: the one playing, else the next
    /// once it's time to begin it; else how long to wait before looking
    /// again (until its time, at most 10 seconds while playing, as a seek
    /// or a change of speed moves it; 5 while paused).
    private func plan() -> (track: Int?, wait: Double) {
        guard let player, !playable.tracks.isEmpty else { return (nil, 5) }
        let (current, offset) = playable.locate(player.positionMs)
        if want(current) { return (current, 0) }
        let next = current + 1
        guard next < playable.tracks.count, want(next) else { return (nil, player.playing ? 10 : 5) }
        guard player.playing else { return (nil, 5) }
        let speed = Double(max(player.speed, 0.1))
        let length = Double(playable.tracks[current].durationMs) / 1000
        // Seconds until the playing track ends, at the speed playing, less
        // the lead it's to be done by, less what the next will take.
        let left = (length - Double(offset) / 1000) / speed
        let takes = Double(playable.tracks[next].durationMs) / 1000 / pace
        let until = left - length * Self.lead / speed - takes
        return until <= 0 ? (next, 0) : (nil, min(until, 10))
    }

    /// Whether track `i` is to be transcribed: not done, and not failed
    /// lately.
    private func want(_ i: Int) -> Bool {
        !done.contains(i) && (failed[i].map { Date().timeIntervalSince($0) >= Self.retrySeconds } ?? true)
    }

    /// How far it's transcribed from the place playing, if past it.
    private func readyStatus() -> String {
        guard let pos = player?.positionMs, !playable.tracks.isEmpty else { return "" }
        var i = playable.locate(pos).index
        var through = pos
        while i < playable.tracks.count, done.contains(i) {
            through = playable.tracks[i].startMs + playable.tracks[i].durationMs
            i += 1
        }
        return through > pos ? "Ready through \(clock(through))." : ""
    }
}
