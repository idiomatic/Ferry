// What's kept in the caches folder, by size: each cache's files, the least
// lately used (by their modification dates, set as they're read) going past
// its limit.

import CryptoKit
import Foundation

enum Caches {
    /// A name for what's cached by `key` (a book's key, a track's URL):
    /// 12 bytes of its SHA-256 in hex, as keys hold `/` and any character.
    static func name(_ key: String) -> String {
        SHA256.hash(data: Data(key.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    /// A cache's directory in the caches folder, made if it isn't.
    static func directory(_ name: String) -> URL {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("com.rbrian.phonotheque/\(name)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// A file used: its date set to now, so it goes last.
    static func touch(_ file: URL) {
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
    }

    /// The files under `dir`, at any depth, the least lately used deleted
    /// until they hold `limit` bytes or fewer.
    static func trim(_ dir: URL, to limit: Int64) {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]
        guard let walk = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: keys) else { return }
        var entries: [(URL, Int64, Date)] = []
        for case let f as URL in walk {
            guard let v = try? f.resourceValues(forKeys: Set(keys)), v.isRegularFile == true,
                  let size = v.fileSize, let date = v.contentModificationDate else { continue }
            entries.append((f, Int64(size), date))
        }
        var total = entries.reduce(0) { $0 + $1.1 }
        entries.sort { $0.2 < $1.2 }
        for (f, size, _) in entries where total > limit {
            try? FileManager.default.removeItem(at: f)
            total -= size
        }
    }
}
