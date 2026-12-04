// `--check`: what the app would show, printed, without a window.

import Foundation
import FreightKit

@MainActor
func check() {
    do {
        let lib = try Library(dataDir: ProcessInfo.processInfo.environment["PHONOTHEQUE_DATA"])
        let books = try lib.books()
        print("\(books.count) books, \(books.filter(\.listening).count) listening")
        for b in books.prefix(3) + books.filter({ $0.name == "Wool" || $0.name == "How To" }) {
            let p = try lib.playable(b.key)
            print("\(b.name) by \(b.authors): \(p.encoding), \(p.tracks.count) tracks, \(clock(p.durationMs)), \(p.chapters.count) chapters")
            for t in p.tracks.prefix(2) { print("  \(clock(t.startMs)) \(t.title)  \(t.url)") }
            if let c = lib.cover(b.key) { print("  cover: \(c.length) bytes at \(c.offset) of \((c.url as NSString).lastPathComponent)") }
        }
        lib.close()
    } catch {
        print("error: \(error)")
    }
}
