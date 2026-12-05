// Transcribe Book's queue (the Mac's): one book at a time, each to its end
// (BookTranscriber.swift), others asked meanwhile waiting their turn in the
// order asked; a failure kept for its book's row until it's asked again,
// the next going on. A transcript written, its owner's told, to look for
// new books, so it's filed.

#if os(macOS)
import Foundation
import Observation

@MainActor
@Observable
final class BookTranscriptions {
    /// The book under way, and how far.
    struct Progress: Equatable {
        let key: String
        let name: String
        var done = 0
        var total = 0
        /// How much of the track under way it's read, in percent.
        var percent = 0
    }

    private(set) var current: Progress?
    /// Books waiting their turn, in the order asked.
    private(set) var queue: [Book] = []
    /// Why a book's transcribing stopped, by key, until it's asked again.
    private(set) var failures: [String: String] = [:]
    /// Told as a book's transcript is written.
    @ObservationIgnored var onWritten: () -> Void = {}
    /// Told as a book's transcribing stops for a failure, and why.
    @ObservationIgnored var onFailed: (Book, String) -> Void = { _, _ in }
    @ObservationIgnored private let library: Library
    @ObservationIgnored private var transcriber: AnyObject?

    init(library: Library) { self.library = library }

    /// Transcribes `book` now, or once those ahead are done.
    func add(_ book: Book) {
        failures[book.key] = nil
        guard current?.key != book.key, !queue.contains(where: { $0.key == book.key }) else { return }
        if current != nil {
            queue.append(book)
        } else {
            start(book)
        }
    }

    /// Takes a book out of the line, if it's waiting.
    func remove(_ key: String) {
        queue.removeAll { $0.key == key }
    }

    /// Stops the book under way (kept as far as it got, for its next turn),
    /// and goes on to the next waiting.
    func stop() {
        if #available(macOS 26, *) { (transcriber as? BookTranscriber)?.stop() }
        transcriber = nil
        current = nil
        next()
    }

    private func next() {
        guard current == nil, !queue.isEmpty else { return }
        start(queue.removeFirst())
    }

    private func start(_ book: Book) {
        guard #available(macOS 26, *) else { return }
        let t = BookTranscriber(book: book)
        current = Progress(key: book.key, name: book.name)
        t.onChange = { [weak self, weak t] in
            // Only the run under way reports: one stopped says nothing more.
            guard let self, let t, transcriber === t else { return }
            guard t.finished || t.failure != nil else {
                current = Progress(key: book.key, name: book.name, done: t.done, total: t.total, percent: t.percent)
                return
            }
            if !t.finished, let why = t.failure {
                failures[book.key] = why
                onFailed(book, why)
            }
            current = nil
            transcriber = nil
            if t.finished { onWritten() }
            next()
        }
        transcriber = t
        t.start(library)
    }
}
#endif
