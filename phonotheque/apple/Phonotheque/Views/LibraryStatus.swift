// The library window's status bar (the Mac's), below the book list,
// FerryKit's: what runs (Look for New Books, Refresh Cover and Details,
// Transcribe Book, downloads, a sync), else the shelf's counts, or what went
// wrong, as Cinematheque's says them.

#if os(macOS)
import FerryKit
import SwiftUI

extension StatusLine {
    /// What the library window's bar says: what went wrong (what an
    /// action came to, briefly, else what stays wrong until it next
    /// succeeds: a book's transcribing until it's asked again or another's
    /// transcript is written), unless another of the app's windows is key
    /// (Settings, which says it itself), so it's said once; what runs, the
    /// one asked for first; and the shelf's counts.
    @MainActor static func library(_ model: Model, counts: String, state: ControlActiveState) -> StatusLine {
        let shown = state == .active ? nil : problem(model)
        return StatusLine(rest: counts, problem: shown, problemHelp: shown != nil && shown == shortDownloadFailure(model) ? model.downloadFailureWhole : nil, activity: activity(model))
    }

    /// Downloading's failure, briefly, as the bar says it.
    @MainActor private static func shortDownloadFailure(_ model: Model) -> String? {
        model.sharing?.downloadFailure.map { $0.short(model.bookName($0.book)) }
    }

    @MainActor private static func problem(_ model: Model) -> String? {
        guard let sharing = model.sharing else { return model.failure.map { "Couldn't open the library: \($0)" } }
        if let said = sharing.said { return said }
        if let f = model.bookTranscriptions?.failure { return "Couldn't transcribe \(f.name): \(f.why)" }
        if let failure = sharing.crawled?.failure { return "Couldn't reach every source as Phonotheque looked for new books (\(failure)): Settings › Sources says which." }
        if sharing.noRoom { return "Some downloads are waiting for space: downloads leave \(ByteCount.string(Platform.floorBytes)) free." }
        return shortDownloadFailure(model)
    }

    /// What runs: what was asked for (looking for new books, reading a
    /// book again, transcribing one) first, then what goes on by itself
    /// (downloads, a sync each minute).
    @MainActor private static func activity(_ model: Model) -> StatusActivity? {
        guard let sharing = model.sharing else { return nil }
        if sharing.looking {
            if let s = sharing.crawlSteps {
                let at = min(s.done + 1, s.total)
                // The count first, kept as a narrow column cuts the rest.
                let count = "Looking in \(at) of \(s.total) \(s.total == 1 ? "source" : "sources")"
                let which = s.under.map { "\(count): \($0)…" } ?? count + "…"
                return StatusActivity(which, progress: Double(s.done) / Double(s.total))
            }
            if let s = sharing.syncSteps, s.total > 0 {
                return StatusActivity(syncing(s), progress: Double(s.done) / Double(s.total))
            }
            return StatusActivity("Looking for new books…")
        }
        if !model.refreshing.isEmpty {
            let names = model.books.filter { model.refreshing.contains($0.key) }.map(\.name)
            let what = names.count == 1 ? names[0] : "\(model.refreshing.count) books"
            return StatusActivity("Reading the cover and details of \(what) again…")
        }
        if let t = model.bookTranscriptions?.current {
            let waiting = model.bookTranscriptions?.queue.count ?? 0
            let line = waiting == 0 ? "" : waiting == 1 ? ", 1 more book waiting" : ", \(waiting) more books waiting"
            guard t.total > 0 else { return StatusActivity("Getting ready to transcribe \(t.name)\(line)…") }
            let progress = (Double(t.done) + Double(t.percent) / 100) / Double(t.total)
            // How far, its gauge's alone, not in words.
            return StatusActivity("Transcribing \(t.name)\(line)…", progress: progress)
        }
        if let d = sharing.downloads, let f = d.fetching, let w = d.of(f.book) {
            let name = model.books.first { $0.key == f.book }?.name ?? "a book"
            let done = min(w.bytes, w.held + f.done)
            return StatusActivity("Downloading \(name), \(ByteCount.string(done)) of \(ByteCount.string(w.bytes))…", progress: w.bytes > 0 ? Double(done) / Double(w.bytes) : nil)
        }
        if let s = sharing.syncSteps, s.total > 0 {
            return StatusActivity(syncing(s), progress: Double(s.done) / Double(s.total))
        }
        return nil
    }

    /// "Syncing with 1 of 2 devices…"
    private static func syncing(_ s: Library.Steps) -> String {
        "Syncing with \(min(s.done + 1, s.total)) of \(s.total) \(s.total == 1 ? "device" : "devices")…"
    }
}

extension Shelf {
    /// What the library window's bar says of a shelf or list at rest: its
    /// books ("24 books"; Authors' and Series' groups too, "12 authors, 24
    /// books"), or, searched, how many match ("3 of 24 books match
    /// “dune”").
    @MainActor static func counts(_ all: [Book], shelf: Shelf, list: UserList?, search: String) -> String {
        func books(_ n: Int) -> String { "\(n.formatted()) \(n == 1 ? "book" : "books")" }
        let shown = BookList.books(all, shelf: shelf, list: list, search: "")
        if !search.isEmpty {
            let matching = BookList.books(all, shelf: shelf, list: list, search: search).count
            return "\(matching.formatted()) of \(books(shown.count)) match “\(search)”"
        }
        guard list == nil else { return books(shown.count) }
        switch shelf {
        case .authors:
            let n = Set(shown.map(\.authors)).count
            return "\(n.formatted()) \(n == 1 ? "author" : "authors"), \(books(shown.count))"
        case .series:
            let n = Set(shown.map(\.series)).count
            return "\(n.formatted()) series, \(books(shown.count))"
        case .listening, .books, .downloaded:
            return books(shown.count)
        }
    }
}
#endif
