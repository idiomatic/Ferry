// Tracks' transcripts made as books play, a track a file in the caches
// folder (`Transcripts/<book key's hash>/<encoding>/<track>.vtt.gz`:
// gzipped WebVTT, its words' times within its track, so a track's length
// corrected moves them with it), 5 MB across every book, the least lately
// used going: the only way one goes. By book and variant, as another
// variant's tracks divide the book otherwise; never synced. Read too by
// Transcribe Book, which then needn't make a track again.

import Foundation

actor TranscriptCache {
    static let shared = TranscriptCache()

    /// The most kept: some five long books' transcripts.
    static let limit: Int64 = 5 << 20

    private let dir: URL

    init() {
        // Segments kept before tracks were transcribed whole (`Segments`,
        // `<track>-<start>.vtt.gz`): gone, once, as they'd read as tracks.
        try? FileManager.default.removeItem(at: Caches.directory("Segments"))
        dir = Caches.directory("Transcripts")
    }

    /// A variant's tracks kept, by number from 1, each touched, as reading
    /// is using.
    func tracks(_ book: String, _ encoding: String) -> [(track: Int, data: Data)] {
        guard let files = try? FileManager.default.contentsOfDirectory(at: folder(book, encoding), includingPropertiesForKeys: nil) else { return [] }
        return files.compactMap { f in
            guard let n = Int(f.deletingPathExtension().deletingPathExtension().lastPathComponent),
                  let data = try? Data(contentsOf: f) else { return nil }
            Caches.touch(f)
            return (n, data)
        }
    }

    /// One track's, by number from 1, touched; nil if it isn't kept.
    func track(_ book: String, _ encoding: String, _ track: Int) -> Data? {
        let f = file(book, encoding, track)
        guard let data = try? Data(contentsOf: f) else { return nil }
        Caches.touch(f)
        return data
    }

    /// A track kept, by number from 1, then the cache trimmed to its limit.
    func keep(_ book: String, _ encoding: String, _ track: Int, _ data: Data) {
        try? FileManager.default.createDirectory(at: folder(book, encoding), withIntermediateDirectories: true)
        try? data.write(to: file(book, encoding, track), options: .atomic)
        Caches.trim(dir, to: Self.limit)
    }

    private func folder(_ book: String, _ encoding: String) -> URL {
        dir.appendingPathComponent(Caches.name(book)).appendingPathComponent(encoding)
    }

    private func file(_ book: String, _ encoding: String, _ track: Int) -> URL {
        folder(book, encoding).appendingPathComponent("\(track).vtt.gz")
    }
}
