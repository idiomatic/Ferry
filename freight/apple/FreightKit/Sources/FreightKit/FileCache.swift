import CryptoKit
import Foundation

/// Copies fetched whole from their sources (where `Reach` allows), for
/// what reads files rather than streams (a speech analyzer), kept in the
/// app's caches folder, the least lately used going past its limit; a
/// download's read where it is. Each app keeps its own, one a directory,
/// where and as large as it says.
public actor FileCache {
    private let directory: URL
    /// The most kept (past it a while, as what's been used in the last
    /// `recent` is spared), and the most one file may be, half of it.
    private let limit: Int64
    private let reach: Reach
    /// Each file being fetched: its fetch, and those waiting for it, by
    /// their own IDs, the fetch canceled once none is left, but kept here
    /// until it ends, so no other fetch writes its part meanwhile.
    private var fetching: [String: Fetch] = [:]

    private struct Fetch {
        let task: Task<URL, Error>
        var waiters: Set<UUID>
        /// Its waiters all gone: a new one waits for it to end, and
        /// fetches again.
        var canceled = false
    }

    public enum Failure: Error {
        /// Refused by `Reach`: another device's source at this device's
        /// own network.
        case ownNetwork
        /// Its server's answer wasn't the file (a status other than 200).
        case refused
        /// Larger than half the cache.
        case tooLarge
    }

    /// How long a file handed out is spared trimming, so a reader opens
    /// it before another fetch's trim can delete it.
    static let recent: TimeInterval = 60

    /// Caches files in `directory` (in the caches folder, as
    /// `com.example.hal/tracks`), at most `limit` bytes; partial files
    /// there, left by a fetch the app's end cut short, deleted, as none of
    /// this cache's fetches has begun.
    public init(directory name: String, limit: Int64, reach: Reach = .shared) {
        directory = URL.cachesDirectory.appending(path: name, directoryHint: .isDirectory)
        self.limit = limit
        self.reach = reach
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        Self.removeParts(directory)
    }

    /// A copy's file here, fetched if it isn't; a download's, where it is.
    /// Kept by its URL without its query, as a device's folder's copy's
    /// token (`?ferry=`) changes each time it's read.
    public func file(for url: URL) async throws -> URL {
        if url.isFileURL { return url }
        let key = Self.key(url)
        let local = directory.appending(path: Self.name(key)).appendingPathExtension(url.pathExtension)
        if FileManager.default.fileExists(atPath: local.path) {
            try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: local.path)
            return local
        }
        let waiter = UUID()
        let task: Task<URL, Error>
        if let shared = fetching[key], !shared.canceled {
            task = shared.task
            fetching[key]?.waiters.insert(waiter)
        } else {
            let (reach, cap) = (reach, limit / 2)
            // One canceled, still ending: this one after it, as both would
            // write one part.
            let before = fetching[key]?.task
            task = Task { () throws -> URL in
                if let before {
                    _ = await before.result
                    try Task.checkCancellation()
                    if FileManager.default.fileExists(atPath: local.path) { return local }
                }
                guard await reach.allows(url) else { throw Failure.ownNetwork }
                try await Self.fetch(url, to: local, cap: cap)
                return local
            }
            fetching[key] = Fetch(task: task, waiters: [waiter])
        }
        let got: URL
        do {
            got = try await withTaskCancellationHandler {
                try await task.value
            } onCancel: {
                Task { await self.leave(key, waiter) }
            }
        } catch {
            done(key, task)
            throw error
        }
        // The first back trims, sparing what's just been handed out.
        if done(key, task) { Self.trim(directory, to: limit) }
        try Task.checkCancellation()
        return got
    }

    /// A waiter canceled: the fetch it waited for canceled too, once no
    /// one else waits for it, forgotten as it ends (by `done`, as each
    /// waiter, canceled too, awaits its end).
    private func leave(_ key: String, _ waiter: UUID) {
        guard fetching[key]?.waiters.remove(waiter) != nil, fetching[key]?.waiters.isEmpty == true else { return }
        fetching[key]?.task.cancel()
        fetching[key]?.canceled = true
    }

    /// A fetch ended: forgotten, if it's still the one for `key` (not one
    /// begun after it, it canceled); whether it was.
    @discardableResult
    private func done(_ key: String, _ task: Task<URL, Error>) -> Bool {
        guard fetching[key]?.task == task else { return false }
        fetching[key] = nil
        return true
    }

    /// `url` without its query or fragment.
    static func key(_ url: URL) -> String {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url.absoluteString }
        parts.query = nil
        parts.fragment = nil
        return parts.string ?? url.absoluteString
    }

    /// 12 bytes of the key's SHA-256 in hex, as keys hold `/` and any
    /// character.
    static func name(_ key: String) -> String {
        SHA256.hash(data: Data(key.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    /// Fetches `url` to `local` by way of a partial file beside it, deleted
    /// if the fetch fails, refusing more than `cap` bytes; paced, a step
    /// (`Fetching.step`) to answer and one for each mebibyte after, else
    /// `URLError(.timedOut)`.
    static func fetch(_ url: URL, to local: URL, cap: Int64, step: Duration = Fetching.step) async throws {
        let part = local.appendingPathExtension("part")
        do {
            try await Fetching.paced(step: step) { pace in
                let (bytes, response) = try await Fetching.session.bytes(from: url)
                pace.beat()
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Failure.refused }
                if response.expectedContentLength > cap { throw Failure.tooLarge }
                FileManager.default.createFile(atPath: part.path, contents: nil)
                let out = try FileHandle(forWritingTo: part)
                defer { try? out.close() }
                var buffer = Data(capacity: 1 << 20)
                var total: Int64 = 0
                for try await byte in bytes {
                    buffer.append(byte)
                    if buffer.count == 1 << 20 {
                        total += Int64(buffer.count)
                        if total > cap { throw Failure.tooLarge }
                        try out.write(contentsOf: buffer)
                        buffer.removeAll(keepingCapacity: true)
                        pace.beat()
                    }
                }
                total += Int64(buffer.count)
                if total > cap { throw Failure.tooLarge }
                try out.write(contentsOf: buffer)
            }
        } catch {
            try? FileManager.default.removeItem(at: part)
            throw error
        }
        try? FileManager.default.removeItem(at: local)
        try FileManager.default.moveItem(at: part, to: local)
    }

    /// The files in `dir`, the least lately used deleted until they hold
    /// `limit` bytes or fewer, but those used (fetched, or handed out from
    /// here, which touches them) within `recent` of `now`, as a reader may
    /// not have opened them yet, and those coming.
    static func trim(_ dir: URL, to limit: Int64, now: Date = .now) {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]
        guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: keys) else { return }
        var entries: [(url: URL, size: Int64, date: Date)] = []
        // Not one still coming.
        for f in files where f.pathExtension != "part" {
            guard let v = try? f.resourceValues(forKeys: Set(keys)), v.isRegularFile == true,
                  let size = v.fileSize, let date = v.contentModificationDate else { continue }
            entries.append((f, Int64(size), date))
        }
        var total = entries.reduce(0) { $0 + $1.size }
        let spared = now.addingTimeInterval(-recent)
        for entry in entries.sorted(by: { $0.date < $1.date }) where total > limit && entry.date < spared {
            try? FileManager.default.removeItem(at: entry.url)
            total -= entry.size
        }
    }

    /// Deletes the partial files in `dir`.
    static func removeParts(_ dir: URL) {
        guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return }
        for f in files where f.pathExtension == "part" { try? FileManager.default.removeItem(at: f) }
    }
}
