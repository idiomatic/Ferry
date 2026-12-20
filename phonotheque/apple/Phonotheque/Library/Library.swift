// The core's C interface in Swift types: results copied out and freed.
// What's Ferry's and Freight's is in its extensions (Library+Ferry.swift,
// Library+Sources.swift), on the handles the core gives.

import CFerry
import CPhonotheque
import Foundation
import FreightKit

/// What this device keeps of a book.
enum DownloadState {
    case none, wanted, held

    init(_ s: pq_download_state) {
        switch s {
        case PQ_DOWNLOAD_WANTED: self = .wanted
        case PQ_DOWNLOAD_HELD: self = .held
        default: self = .none
        }
    }
}

struct Book: Identifiable, Hashable {
    var id: String { key }
    let key: String
    let name: String
    /// Its name as it sorts, less a leading article (the core's).
    let nameSort: String
    let authors: String
    let narrators: String
    let series: String
    /// Its series as it sorts, less a leading article (the core's).
    let seriesSort: String
    let place: String
    /// Its cover as recorded (its source, path, range, and stamp), new as
    /// its cover is, so what shows it reads it again; empty if none.
    let art: String
    let durationMs: Int64
    var positionMs: Int64
    /// When this person's place in it was last written, as it was last
    /// played (wall ms; 0 if never).
    let playedMs: Int64
    /// This person's finished it: its last 30 seconds reached, or marked
    /// so by hand.
    let finished: Bool
    let download: DownloadState
    /// Some file this device holds of it is the only copy anywhere, so
    /// deleting its download loses it.
    let onlyCopy: Bool
    /// Every track of the variant it plays is in one of this device's own
    /// folders on its own disks: nothing to download.
    let onDisk: Bool
    /// A source holds its transcript (`<book>/t`), downloaded with it.
    let transcript: Bool

    init(_ b: pq_book) {
        key = String(cString: b.key)
        name = String(cString: b.name)
        nameSort = String(cString: b.name_sort)
        authors = String(cString: b.authors)
        narrators = String(cString: b.narrators)
        series = String(cString: b.series)
        seriesSort = String(cString: b.series_sort)
        place = String(cString: b.place)
        art = String(cString: b.art)
        durationMs = b.duration_ms
        positionMs = b.position_ms
        playedMs = b.played_ms
        finished = b.finished
        download = DownloadState(b.download)
        onlyCopy = b.only_copy
        onDisk = b.on_disk
        transcript = b.transcript
    }

    /// One book, whatever its place: a selection holds as its place moves.
    /// So SwiftUI, comparing a view's inputs by this, takes a book with a
    /// new place or download state for the same one: a child view showing
    /// those is given them as values of their own, or reads the book from
    /// the model itself.
    static func == (a: Book, b: Book) -> Bool { a.key == b.key }
    func hash(into h: inout Hasher) { h.combine(key) }

    /// Within a series: by place (numbers as numbers; none last), then name.
    static func inSeries(_ a: Book, _ b: Book) -> Bool {
        let pa = Double(a.place) ?? .infinity, pb = Double(b.place) ?? .infinity
        if pa != pb { return pa < pb }
        return a.name.localizedStandardCompare(b.name) == .orderedAscending
    }

    /// By name as it sorts, then authors.
    static func byName(_ a: Book, _ b: Book) -> Bool {
        let o = a.nameSort.localizedStandardCompare(b.nameSort)
        return o == .orderedSame ? a.authors.localizedStandardCompare(b.authors) == .orderedAscending : o == .orderedAscending
    }

    /// Begun and not finished: finished in its last 30 seconds, or by hand.
    var listening: Bool { listening(at: positionMs) }

    /// Whether a place in it is one being listened to: begun, not finished.
    func listening(at ms: Int64) -> Bool { !finished && ms > 0 && durationMs > 0 && ms < durationMs - Self.finishingMs }
    /// The end a place within finishes a book.
    static let finishingMs: Int64 = 30_000

    /// Whether `ms`, a place in it, is short of its last 30 seconds: one
    /// marking it unfinished would forget, so it's asked first; a place
    /// there is its end, forgotten unasked.
    func shortOfEnd(_ ms: Int64) -> Bool { ms > 0 && (durationMs <= 0 || ms < durationMs - Self.finishingMs) }
}

struct Track: Hashable {
    let title: String
    let url: URL
    let startMs: Int64
    let durationMs: Int64
}

struct Chapter: Hashable, Identifiable {
    var id: Int64 { startMs }
    let title: String
    let startMs: Int64
}

/// How a variant's chapters were found.
enum ChaptersBy: String {
    /// Its tracks (joined where their titles show it), or their markers.
    case tracks = ""
    /// A survey of what its tracks say first.
    case spoken
    /// A person, which no survey replaces.
    case hand
}

struct Playable {
    let book: Book
    let encoding: String
    let bytes: Int64
    let tracks: [Track]
    let chapters: [Chapter]
    let chaptersBy: ChaptersBy
    /// Whether its tracks name its chapters (markers, or titles saying
    /// something): if not, they're surveyed as it's first played.
    let chaptersNamed: Bool
    /// Its transcript's downloaded file, else a source's copy reached now.
    let transcriptURL: URL?

    /// Its variant's key: `<book>/<encoding>`.
    var variantKey: String { "\(book.key)/\(encoding)" }

    var durationMs: Int64 { tracks.last.map { $0.startMs + $0.durationMs } ?? 0 }

    /// The track holding `ms` of the book, and how far into it.
    func locate(_ ms: Int64) -> (index: Int, offsetMs: Int64) {
        for (i, t) in tracks.enumerated().reversed() where ms >= t.startMs {
            return (i, ms - t.startMs)
        }
        return (0, 0)
    }

    /// Where chapter `i` ends: the next's start, the last's the book's end.
    func end(ofChapter i: Int) -> Int64 {
        i + 1 < chapters.count ? chapters[i + 1].startMs : durationMs
    }

    func chapter(at ms: Int64) -> Chapter? {
        chapters.last { $0.startMs <= ms }
    }
}

struct CoreError: LocalizedError, CustomStringConvertible {
    let name: String
    let error: FerryError
    nonisolated init() {
        name = String(cString: pq_error_name())
        error = ferry_error()
    }
    /// In words, wherever it's shown (`"\(error)"`, `localizedDescription`).
    var description: String { reason(self) }
    var errorDescription: String? { description }
}

/// The core's handle, passed to work off the main thread: the core's long
/// operations each take a connection of their own.
nonisolated final class Handle: @unchecked Sendable {
    let pointer: OpaquePointer
    init(_ pointer: OpaquePointer) { self.pointer = pointer }
}

@MainActor
final class Library {
    let handle: Handle
    var lib: OpaquePointer { handle.pointer }

    /// Opens this device's data directory, which may hold no library yet.
    init(dataDir: String?) throws {
        guard let l = dataDir.map({ pq_open($0) }) ?? pq_open(nil) else { throw CoreError() }
        handle = Handle(l)
    }

    func close() { pq_close(lib) }

    /// Whether there's a library: created here or joined by pairing.
    var hasLibrary: Bool { pq_ferry_collection(lib) != nil }
    var suite: OpaquePointer { pq_ferry_suite(lib) }
    var collection: OpaquePointer? { pq_ferry_collection(lib) }

    /// Opens the library's collection once there's one (created, or paired
    /// into).
    func openCollection() throws {
        if pq_open_collection(lib) != 0 { throw CoreError() }
    }

    func books() throws -> [Book] { try Self.books(handle) }

    /// Any thread, on a connection of its own: reloading reads off the main
    /// thread, as a sync or crawl commits.
    nonisolated static func books(_ h: Handle) throws -> [Book] {
        guard let r = pq_list_books(h.pointer) else { throw CoreError() }
        defer { pq_free(r) }
        return (0..<r.pointee.count).map { Book(r.pointee.books[$0]) }
    }

    func playable(_ key: String) throws -> Playable {
        guard let r = pq_playable_book(lib, key) else { throw CoreError() }
        defer { pq_free(r) }
        let p = r.pointee
        let tracks: [Track] = (0..<p.track_count).compactMap {
            let t = p.tracks[$0]
            guard let url = URL(string: String(cString: t.url)) else { return nil }
            return Track(title: String(cString: t.title), url: url, startMs: t.start_ms, durationMs: t.duration_ms)
        }
        let chapters = (0..<p.chapter_count).map {
            Chapter(title: String(cString: p.chapters[$0].title), startMs: p.chapters[$0].start_ms)
        }
        return Playable(book: Book(p.book), encoding: String(cString: p.encoding), bytes: p.bytes, tracks: tracks, chapters: chapters,
                        chaptersBy: ChaptersBy(rawValue: String(cString: p.chapters_by)) ?? .tracks,
                        chaptersNamed: p.chapters_named,
                        transcriptURL: URL(string: String(cString: p.transcript_url)))
    }

    /// Where a book's cover is: a track's URL and the image's bytes in it,
    /// as its `art` says, another device's word, bounded as it's fetched
    /// (`ArtCache`).
    func cover(_ key: String) -> Cover? {
        guard let r = pq_cover_of(lib, key) else { return nil }
        defer { pq_free(r) }
        let c = r.pointee
        return Cover(url: String(cString: c.url), offset: Int(c.offset), length: Int(c.length), stamp: String(cString: c.stamp))
    }

    /// What reading a book's tracks again came to: its key now (its tags
    /// may move it, another name or author), and why it failed, a sentence
    /// naming the source, if it did.
    struct Refreshed: Sendable {
        var key: String
        var failure: String?
    }

    /// Whether a book can be read again now, as far as this device knows.
    enum Refreshable {
        /// A source holding its tracks may be reached.
        case reachable
        /// Sources hold them, but none can be reached now (a device's own
        /// whose device hasn't said where it serves; another may, until
        /// tried), or this device couldn't tell.
        case outOfReach
        /// No source holds them, but devices' downloads maybe, which aren't
        /// read again (its files moved or renamed on its sources).
        case unheld
    }

    func refreshable(_ key: String) -> Refreshable {
        switch pq_refreshable(lib, key) {
        case Int32(PQ_REFRESH_REACHABLE.rawValue): .reachable
        case Int32(PQ_REFRESH_UNHELD.rawValue): .unheld
        default: .outOfReach
        }
    }

    /// Long: reads a book's tracks again from every source holding them,
    /// however unchanged their files look, replacing what they say of it.
    nonisolated static func refreshBook(_ h: Handle, _ key: String) -> Refreshed {
        guard let r = pq_refresh_book(h.pointer, key) else {
            let e = CoreError()
            return Refreshed(key: key, failure: "Couldn't read its cover and details again: \(e.name == "NoSuchKey" ? "no source holds its tracks now" : Self.refreshReason(e.name)).")
        }
        defer { pq_free(r) }
        let x = r.pointee
        let failure = x.error.map { e in
            let source = x.failed_source.map { String(cString: $0) } ?? "a source"
            return "Couldn't read its cover and details again from \(source): \(Self.refreshReason(String(cString: e)))."
        }
        return Refreshed(key: String(cString: x.key), failure: failure)
    }

    /// A refresh's failure, by the core's error's name, in words.
    nonisolated private static func refreshReason(_ name: String) -> String {
        switch name {
        case "DeviceAway": "its device isn't serving it now; open Phonotheque on it, then try again"
        case "Unreachable", "ConnectionRefused", "ConnectionTimedOut", "ConnectionResetByPeer", "UnknownHostName", "NetworkUnreachable", "HostUnreachable", "TemporaryNameServerFailure", "NameServerFailure":
            "it couldn't be reached; wake it or check it's on, then try again"
        case "Stopped": "it was stopped before it was done"
        default: reason(named: name)
        }
    }

    /// This device's own values, never synced.
    func setLocal(_ key: String, _ value: Data) {
        let ok = value.withUnsafeBytes { raw in
            pq_set_local(lib, key, raw.bindMemory(to: UInt8.self).baseAddress, raw.count) == 0
        }
        if !ok { log("keeping \(key): \(CoreError().name)") }
    }

    func local(_ key: String) -> Data? {
        guard let r = pq_get_local(lib, key) else { return nil }
        defer { pq_free(r) }
        return Data(bytes: r.pointee.bytes, count: r.pointee.count)
    }

    func removeLocal(_ key: String) {
        if pq_remove_local(lib, key) != 0 { log("removing \(key): \(CoreError().name)") }
    }

    func localKeys(_ prefix: String) -> [String] {
        guard let r = pq_local_keys(lib, prefix) else { return [] }
        defer { pq_free(r) }
        return (0..<r.pointee.count).map { String(cString: r.pointee.keys[$0]!) }
    }

    /// Sets a variant's chapters, and how they were found; none, its
    /// tracks' again.
    func setChapters(_ variantKey: String, _ chapters: [Chapter], by: ChaptersBy) throws {
        let text = chapters.map { "\($0.startMs)\t\($0.title.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\t", with: " "))" }.joined(separator: "\n")
        if pq_set_chapters(lib, variantKey, text, by.rawValue) != 0 { throw CoreError() }
    }

    func setPosition(_ key: String, positionMs: Int64, durationMs: Int64) {
        // Logged as the failure changes, not each time the place is saved.
        let failure = pq_set_position(lib, key, positionMs, durationMs) != 0 ? CoreError().name : nil
        if let failure, failure != positionFailure { NSLog("saving the place in %@: %@", key, failure) }
        positionFailure = failure
    }
    private var positionFailure: String?

    /// Marks a book finished, by hand, its place kept.
    func markFinished(_ key: String) throws {
        if pq_mark_finished(lib, key) != 0 { throw CoreError() }
    }

    /// Marks a book unfinished, its place forgotten, so it plays from the
    /// beginning.
    func markUnfinished(_ key: String) throws {
        if pq_mark_unfinished(lib, key) != 0 { throw CoreError() }
    }

    // Downloads.

    /// Where this device keeps downloads, set once (Freight's downloads
    /// folder, a source of this device's own).
    func setDownloadsFolder(_ path: String) throws {
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        if pq_downloads_folder(lib, path) != 0 { throw CoreError() }
    }

    func download(_ key: String) throws {
        if pq_download(lib, key) != 0 { throw CoreError() }
    }

    func removeDownload(_ key: String) throws {
        if pq_download_remove(lib, key) != 0 { throw CoreError() }
    }

    func downloads() -> Downloads? {
        guard let r = pq_downloads_report(lib) else { return nil }
        defer { pq_free(r) }
        return Downloads(r.pointee)
    }

    /// What reconciling came to: files fetched, kept, deleted, failed, and
    /// left for want of room; whether another ran; and the last failure.
    struct Reconciled: Sendable {
        var fetched: UInt64 = 0
        var kept: UInt64 = 0
        var deleted: UInt64 = 0
        var failed: UInt64 = 0
        var noRoom: UInt64 = 0
        var busy = false
        var error: String?
        /// The last failure's book, and its file's path in the downloads
        /// folder (for `PathTaken`, the file in the way).
        var book: String?
        var path: String?
        /// The source a file left away waits on, its ID.
        var awaySource: String?
    }

    /// Long: fetches wanted books' tracks and deletes those no longer
    /// wanted.
    nonisolated static func reconcile(_ h: Handle) -> Reconciled {
        guard let r = pq_reconcile(h.pointer) else { return Reconciled(error: CoreError().name) }
        defer { pq_free(r) }
        let x = r.pointee
        return Reconciled(fetched: x.fetched, kept: x.kept, deleted: x.deleted, failed: x.failed, noRoom: x.no_room, busy: x.busy, error: x.error.map { String(cString: $0) },
                          book: x.failed_book.map { String(cString: $0) }, path: x.failed_path.map { String(cString: $0) },
                          awaySource: x.away_source.map { String(cString: $0) })
    }

    nonisolated static func stopReconciling(_ h: Handle) { pq_reconcile_stop(h.pointer) }

    /// What a crawl came to: done, with why the first source that failed
    /// did, if one did; or stopped partway, the source under way filing
    /// nothing.
    enum Crawled: Sendable {
        case done(failure: String?)
        case stopped
    }

    /// Long: crawls every source.
    nonisolated static func crawl(_ h: Handle) -> Crawled {
        guard let r = pq_crawl(h.pointer) else { return .done(failure: reason(CoreError())) }
        defer { pq_free(r) }
        if r.pointee.stopped { return .stopped }
        guard r.pointee.failed > 0 else { return .done(failure: nil) }
        let why = r.pointee.error.map { reason(named: String(cString: $0)) } ?? "it failed"
        return .done(failure: r.pointee.failed == 1 ? why : "\(why) (and \(r.pointee.failed - 1) more)")
    }

    /// Any thread: stops the crawl under way.
    nonisolated static func stopCrawling(_ h: Handle) { pq_crawl_stop(h.pointer) }

    /// How far a long run has come: steps done of a total, and the one
    /// under way, if it's named (a crawl's source, as shown).
    struct Steps: Equatable, Sendable {
        let done: Int
        let total: Int
        var under: String? = nil
    }

    /// Any thread: how far the crawl under way has come; nil while none
    /// runs.
    nonisolated static func crawlSteps(_ h: Handle) -> Steps? {
        guard let r = pq_crawl_progress(h.pointer) else { return nil }
        defer { pq_free(r) }
        guard r.pointee.total > 0 else { return nil }
        return Steps(done: r.pointee.done, total: r.pointee.total, under: r.pointee.source.map { String(cString: $0) })
    }
}

/// This device's downloads: where, the space free, each book wanted, and
/// the file under way.
struct Downloads: Equatable {
    struct Wanted: Equatable, Identifiable {
        var id: String { book }
        let book: String
        let encoding: String
        let bytes: Int64
        let held: Int64
    }

    let dir: String?
    let free: Int64?
    let wanted: [Wanted]
    let running: Bool
    let fetching: Fetching?

    /// The file under way: its book, and how much of it is here.
    struct Fetching: Equatable {
        let book: String
        let done: Int64
        let size: Int64
    }

    init(_ r: pq_downloads) {
        dir = r.dir.map { String(cString: $0) }
        free = r.free < 0 ? nil : r.free
        wanted = (0..<r.wanted_count).map {
            let w = r.wanted[$0]
            return Wanted(book: String(cString: w.book), encoding: String(cString: w.encoding), bytes: w.bytes, held: w.held)
        }
        running = r.running
        fetching = r.fetching.map { Fetching(book: String(cString: $0), done: r.fetching_done, size: r.fetching_size) }
    }

    func of(_ book: String) -> Wanted? { wanted.first { $0.book == book } }

    /// The space downloads use: each book's tracks here.
    var used: Int64 { wanted.reduce(0) { $0 + $1.held } }

    /// What's asked for that isn't here whole yet.
    var coming: [Wanted] { wanted.filter { $0.held < $0.bytes } }
}
