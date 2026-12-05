// The playing book's transcript, opened: from this device's own file, else
// the book's (`<book>/t`: downloaded, or a source's), else made as it plays
// (LiveTranscriber.swift); one unread (its source away, its file damaged)
// made as it plays where it can be, else saying why. Shown at once, its
// text nil ("Opening the Transcript…") while a file's read, waiting (a
// spinner and what it's doing) while it's made and has no words yet.

import Foundation
import Observation

/// What a transcript's status says: how far it's come, or what went wrong.
enum TranscriptSaying {
    case progress
    case trouble
}

@MainActor
@Observable
final class OpenTranscript {
    /// Its book's key.
    let key: String
    /// Its text; nil while its file's read.
    private(set) var text: TranscriptText?
    /// What it's doing, or why it failed; "" when there's nothing to say.
    private(set) var status = ""
    /// Whether `status` says how far it's come or what went wrong.
    private(set) var saying = TranscriptSaying.progress
    /// Whether it's being made and has no words yet.
    /// Whether it's being made and the place playing has no words yet:
    /// the track playing not yet transcribed, whatever others are (kept
    /// from before), so the spinner's shown, not another track's words.
    var waiting: Bool {
        _ = said
        guard #available(macOS 26, iOS 26, *), let live = live as? LiveTranscriber, let player else { return false }
        return !live.transcribed(at: player.positionMs)
    }
    /// How much of the track being made it's read, 0 to 1; nil while
    /// there's nothing to measure.
    private(set) var progress: Double?
    /// Counted as the transcriber says anything (a track done among it), so
    /// `waiting` is looked at again; and as the place moves, by the player.
    private var said = 0
    @ObservationIgnored private weak var player: Player?
    @ObservationIgnored private var live: AnyObject?
    @ObservationIgnored private var closed = false

    private init(key: String) { self.key = key }

    /// `p`'s transcript, opened; nil where it has none and this device
    /// can't make one.
    static func open(_ p: Playable, player: Player, canTranscribe: Bool) -> OpenTranscript? {
        let key = p.book.key
        let own = Transcript.exists(for: key) ? Transcript.url(for: key) : nil
        let t = OpenTranscript(key: key)
        if let url = own ?? p.transcriptURL {
            t.read(url, p, player: player, canTranscribe: canTranscribe)
            return t
        }
        return t.makeLive(p, player: player, canTranscribe: canTranscribe) ? t : nil
    }

    /// Stops what it's doing, as another book plays.
    func close() {
        closed = true
        if #available(macOS 26, iOS 26, *) { (live as? LiveTranscriber)?.stop() }
        live = nil
    }

    /// Reads a transcript file off the main thread.
    private func read(_ url: URL, _ p: Playable, player: Player, canTranscribe: Bool) {
        Task {
            let read = await Task.detached { () -> Result<[TimedWord], Error> in
                do { return .success(try Transcript.words(gzipped: try await Transcript.data(url))) } catch { return .failure(error) }
            }.value
            guard !closed else { return }
            switch read {
            case .success(let words) where !words.isEmpty:
                let text = TranscriptText(chapters: p.chapters)
                text.add(startMs: 0, endMs: .max, words: words)
                self.text = text
            default:
                if makeLive(p, player: player, canTranscribe: canTranscribe) { return }
                text = TranscriptText(chapters: p.chapters)
                saying = .trouble
                if case .failure(let e) = read {
                    status = "Couldn't read this book's transcript: \(Transcript.reason(e))."
                } else {
                    status = "This book's transcript has no words."
                }
            }
        }
    }

    /// Transcribes the book as it plays; false where this device can't.
    private func makeLive(_ p: Playable, player: Player, canTranscribe: Bool) -> Bool {
        guard #available(macOS 26, iOS 26, *), canTranscribe else { return false }
        let t = LiveTranscriber(playable: p, player: player)
        // Waiting while the place playing has no words: looked at again as
        // it says anything, or adds a track.
        t.onStatus = { [weak self] s, saying in
            self?.status = s
            self?.saying = saying
            self?.said += 1
        }
        t.onTrack = { [weak self] in self?.said += 1 }
        t.onProgress = { [weak self] p in self?.progress = p }
        self.player = player
        live = t
        text = t.text
        t.start()
        return true
    }
}
