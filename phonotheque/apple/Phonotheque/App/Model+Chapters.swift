// A book's chapters, found by what its tracks say first (ChapterSurvey.swift)
// as it's first played or as its page's Find Chapters asks, one book at a
// time; and set by hand from its page's chapter list (joined with the one
// before, split at the place playing, back to its tracks'), which no survey
// replaces.

import FerryKit
import Foundation

/// A survey under way, or what the last one (or a change by hand) said.
struct SurveyState: Equatable {
    /// Its book's variant.
    let variant: String
    var read = 0
    var total = 0
    /// What it found, once done ("Found 42 chapters"; "No chapter headings
    /// heard").
    var outcome: String?
}

extension Model {
    /// Whether a survey runs on its own for `p`: its chapters its tracks'
    /// still, which name none (no markers, titles saying nothing apart from
    /// the book and their numbers), three tracks or more, on a device that
    /// transcribes. Find Chapters runs one for any book, asked.
    func surveyable(_ p: Playable) -> Bool {
        canTranscribe && p.chaptersBy == .tracks && !p.chaptersNamed && p.tracks.count >= 3
    }

    /// Why Find Chapters can't run for `p`, if it can't.
    func cantFindChapters(_ p: Playable) -> String? {
        if !canTranscribe { return "This \(ThisDevice.kind) can't transcribe, which finding chapters takes" }
        if p.chaptersBy == .hand { return "Its chapters were set by hand: Use Tracks' Chapters first" }
        if p.tracks.count < 3 { return "It has too few tracks to find chapters among" }
        if survey?.variant == p.variantKey, survey?.outcome == nil { return "Finding its chapters…" }
        return nil
    }

    private static func surveyedKey(_ p: Playable) -> String { "chapters-surveyed:\(p.variantKey)" }

    /// As a book's first played: surveyed, unless it was here before.
    func surveyOnFirstPlay(_ p: Playable) {
        guard surveyable(p), library?.local(Self.surveyedKey(p)) == nil else { return }
        findChapters(p)
    }

    /// Surveys `p`'s tracks for its chapters, one book at a time, keeping
    /// what it finds for every device.
    func findChapters(_ p: Playable) {
        guard #available(macOS 26, iOS 26, *), canTranscribe, p.chaptersBy != .hand else { return }
        surveyTask?.cancel()
        survey = SurveyState(variant: p.variantKey, total: p.tracks.count)
        let s = ChapterSurvey(playable: p)
        s.onProgress = { [weak self] read, total in
            guard self?.survey?.variant == p.variantKey else { return }
            self?.survey?.read = read
            self?.survey?.total = total
        }
        surveyTask = Task {
            let found: [Chapter]?
            do { found = try await s.run() } catch {
                if !(error is CancellationError) { survey?.outcome = "Couldn't find its chapters: \(error.localizedDescription)" }
                return
            }
            library?.setLocal(Self.surveyedKey(p), Data("1".utf8))
            guard let found else {
                survey?.outcome = "No chapter headings heard in its tracks"
                return
            }
            setChapters(p, found, by: .spoken)
            survey?.outcome = "Found \(found.count) chapters"
        }
    }

    /// Keeps `chapters` as `p`'s, then shows them: the player and pages
    /// read them again.
    func setChapters(_ p: Playable, _ chapters: [Chapter], by: ChaptersBy) {
        guard let library else { return }
        do {
            try library.setChapters(p.variantKey, chapters, by: by)
        } catch {
            survey = SurveyState(variant: p.variantKey, outcome: "Couldn't keep its chapters: \(reason(error as? CoreError ?? CoreError()))")
            return
        }
        chaptersSet(p)
    }

    /// Chapter `i` joined with the one before.
    func joinWithPrevious(_ p: Playable, _ i: Int) {
        guard i > 0, p.chapters.indices.contains(i) else { return }
        var c = p.chapters
        c.remove(at: i)
        setChapters(p, c, by: .hand)
    }

    /// A chapter begun at `ms`, within chapter `i`, titled as it is.
    func split(_ p: Playable, _ i: Int, at ms: Int64) {
        guard p.chapters.indices.contains(i), ms > p.chapters[i].startMs else { return }
        var c = p.chapters
        c.insert(Chapter(title: p.chapters[i].title, startMs: ms), at: i + 1)
        setChapters(p, c, by: .hand)
    }

    /// Its tracks' chapters again (joined where their titles show it).
    func useTracksChapters(_ p: Playable) {
        guard let library else { return }
        do {
            try library.setChapters(p.variantKey, [], by: .tracks)
        } catch {
            survey = SurveyState(variant: p.variantKey, outcome: "Couldn't change its chapters: \(reason(error as? CoreError ?? CoreError()))")
            return
        }
        library.removeLocal(Self.surveyedKey(p))
        chaptersSet(p)
    }

    private func chaptersSet(_ p: Playable) {
        if let fresh = try? library?.playable(p.book.key) { player?.refresh(fresh) }
        chaptersChanged += 1
    }
}
