// A book's transcript file on this Mac (gzipped WebVTT, a cue a sentence,
// each word after its inline timestamp), read into timed words.

import Foundation
import FreightKit

enum Transcript {
    /// The transcripts folder: the Mac's in Music, the iPhone's in the
    /// app's documents.
    static var folder: URL {
        #if os(macOS)
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Music/Phonotheque/Transcripts")
        #else
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Transcripts")
        #endif
    }

    /// Where a book's transcript is kept on this device: its transcripts
    /// folder, by its key's author and title.
    static func url(for key: String) -> URL? {
        let parts = key.split(separator: "/")
        guard parts.count == 3, parts[0] == "a" else { return nil }
        return folder
            .appendingPathComponent(String(parts[1]))
            .appendingPathComponent("\(parts[2]).vtt.gz")
    }

    static func exists(for key: String) -> Bool {
        url(for: key).map { FileManager.default.fileExists(atPath: $0.path) } ?? false
    }

    /// The most a transcript file may be: a 16-hour book's is 1 MB.
    static let largest: Int64 = 16 << 20
    /// The most one may unzip to: a 16-hour book's is 3.4 MB.
    static let largestUnzipped = 64 << 20

    /// Sources' transcripts, fetched by FreightKit's `FileCache` (where
    /// `Reach` allows, a redirect followed only within its origin, a file
    /// refused past `largest` as it streams), kept in the caches folder,
    /// twice `largest` in all, the least lately used going.
    private static let fetched = FileCache(directory: "com.rbrian.phonotheque/Shared Transcripts", limit: 2 * largest)

    /// A transcript's bytes: a file's (this device's own, or its
    /// download), or a source's copy fetched; either no more than
    /// `largest`.
    static func data(_ url: URL) async throws -> Data {
        let file = try await fetched.file(for: url)
        let size = (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        guard size <= largest else { throw FileCache.Failure.tooLarge }
        return try Data(contentsOf: file)
    }

    /// Why a transcript couldn't be read, in words.
    static func reason(_ error: Error) -> String {
        switch error {
        case FileCache.Failure.ownNetwork: "its source is another device's, at this device's own network"
        case FileCache.Failure.refused: "its source didn't send it"
        case FileCache.Failure.tooLarge: "it's larger than a transcript can be (\(largest >> 20) MB)"
        case Gzip.Failure.tooLarge: "it unzips larger than a transcript can be (\(largestUnzipped >> 20) MB)"
        case Gzip.Failure.notGzip: "it isn't a gzipped transcript"
        case Gzip.Failure.damaged: "it's damaged"
        default: error.localizedDescription
        }
    }

    /// A gzipped WebVTT's words, in order, each with its start in ms; one
    /// unzipping past `largestUnzipped` refused.
    static func words(gzipped data: Data) throws -> [TimedWord] {
        WebVTT.words(try vtt(gzipped: data)).map { TimedWord(ms: $0.ms, text: $0.text, confidence: $0.confidence) }
    }

    /// A gzipped WebVTT unzipped, as it's stored; one unzipping past
    /// `largestUnzipped` refused.
    static func vtt(gzipped data: Data) throws -> String {
        guard let vtt = String(data: try Gzip.decompress(data, limit: largestUnzipped), encoding: .utf8) else { throw Gzip.Failure.damaged }
        return vtt
    }

    /// `words` as gzipped WebVTT.
    static func gzipped(_ words: [TimedWord]) throws -> Data {
        try Gzip.compress(Data(WebVTT.make(words.map { (ms: $0.ms, text: $0.text, confidence: $0.confidence) }).utf8))
    }
}
