import CryptoKit
import Foundation
import ImageIO

/// A cover (art): a byte range of a copy, as an app's content type names
/// it, fetched by one range request: from `url`, else from each of
/// `others` in turn, the same file at other sources.
public struct Cover: Hashable, Sendable {
    public let url: String
    public let others: [String]
    public let offset: Int
    public let length: Int
    /// Changes when the file does.
    public let stamp: String

    public init(url: String, others: [String] = [], offset: Int, length: Int, stamp: String) {
        self.url = url
        self.others = others
        self.offset = offset
        self.length = length
        self.stamp = stamp
    }
}

/// Covers, fetched from sources by range request (where `Reach` allows,
/// and no more than `largest`), scaled down off the main thread to the
/// pixels asked for, and kept: in memory for what's on screen and near it,
/// and on disk, in the app's caches, for the rest. Each app keeps its own,
/// where and as large as it says.
public actor ArtCache {
    /// NSCache is safe to use from any thread.
    nonisolated(unsafe) private let memory = NSCache<NSString, CGImageBox>()
    /// Covers loading, each with whether it was fetched and saved.
    private var loading: [String: Task<(CGImage, saved: Bool)?, Never>] = [:]
    /// When each cover that failed to load did, so scrolling back doesn't
    /// ask again at once (for `retry`); older ones dropped as one's added.
    private var failed: [String: ContinuousClock.Instant] = [:]
    /// Covers saved to disk since it was last pruned.
    private var saved = 0
    private let directory: URL
    private let diskBytes: Int
    private let diskAge: TimeInterval
    private let session: URLSession
    private let reach: Reach

    /// The largest cover read: an MP4's are a few hundred kilobytes, and
    /// its range is another device's word.
    public static let largest = 32 << 20
    /// The most pixels a cover decoded may have (100 megapixels, 400 MB
    /// decoded): a few kilobytes of PNG can say gigapixels, and decoding
    /// them would end the app on every launch.
    static let largestPixels = 100_000_000
    /// How long a cover that failed isn't asked for again.
    static let retry: Duration = .seconds(30)
    /// The most places a cover is tried at, its own included: its others
    /// are other devices' word.
    static let mostPlaces = 4
    /// Covers saved between prunings of the disk, besides the launch's.
    static let pruneEvery = 64

    /// Caches covers in `directory` (in the caches folder, as
    /// `com.example.hal/covers`), `memoryBytes` of decoded images in
    /// memory; on disk, files unused for `diskAge` go, then the oldest
    /// while they're over `diskBytes`, as it opens and every `pruneEvery`
    /// covers saved.
    public init(directory name: String, memoryBytes: Int, diskBytes: Int, diskAge: TimeInterval = 60 * 24 * 3600, reach: Reach = .shared) {
        memory.totalCostLimit = memoryBytes
        directory = URL.cachesDirectory.appending(path: name, directoryHint: .isDirectory)
        self.diskBytes = diskBytes
        self.diskAge = diskAge
        self.reach = reach
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        Task.detached(priority: .background) { [directory] in Self.prune(directory, age: diskAge, bytes: diskBytes) }
        session = Fetching.session
    }

    /// The cover, no larger than `pixels` on its longer side, from memory
    /// if it's there.
    public nonisolated func cached(_ cover: Cover, pixels: Int) -> CGImage? {
        memory.object(forKey: Self.name(cover, pixels) as NSString)?.image
    }

    /// The cover, no larger than `pixels` on its longer side: from memory,
    /// else disk, else its source; nil if it can't be had.
    public func image(_ cover: Cover, pixels: Int) async -> CGImage? {
        let name = Self.name(cover, pixels)
        if let box = memory.object(forKey: name as NSString) { return box.image }
        if let task = loading[name] { return await task.value?.0 }
        if let when = failed[name], ContinuousClock.now - when < Self.retry { return nil }
        let task = Task.detached(priority: pixels <= 480 ? .utility : .userInitiated) { [directory, session, reach] () -> (CGImage, saved: Bool)? in
            let file = directory.appending(path: name + ".jpg")
            if let image = Self.decode(try? Data(contentsOf: file), pixels) {
                // Used now, for pruning by age.
                try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
                return (image, false)
            }
            guard let data = await Self.fetch(cover, session: session, reach: reach), let image = Self.decode(data, pixels) else { return nil }
            Self.save(image, to: file)
            return (image, true)
        }
        loading[name] = task
        let got = await task.value
        loading[name] = nil
        if let (image, wasSaved) = got {
            failed[name] = nil
            memory.setObject(CGImageBox(image), forKey: name as NSString, cost: image.bytesPerRow * image.height)
            if wasSaved { noteSaved() }
            return image
        }
        if !Task.isCancelled { noteFailed(name) }
        return nil
    }

    /// A cover saved: the disk pruned again every `pruneEvery`, as a long
    /// session's covers (one a size shown) would grow past `diskBytes`.
    private func noteSaved() {
        saved += 1
        guard saved >= Self.pruneEvery else { return }
        saved = 0
        Task.detached(priority: .background) { [directory, diskAge, diskBytes] in Self.prune(directory, age: diskAge, bytes: diskBytes) }
    }

    /// A cover failed: noted, and those that failed longer ago than
    /// `retry`, asked again anyway, forgotten.
    private func noteFailed(_ name: String) {
        let now = ContinuousClock.now
        failed = failed.filter { now - $0.value < Self.retry }
        failed[name] = now
    }

    /// The cover's bytes, from its first place that gives them (its `url`,
    /// then its `others`, `mostPlaces` in all), as a copy this device may
    /// not fetch, or can't reach, may be held by another source.
    static func fetch(_ cover: Cover, session: URLSession, reach: Reach, step: Duration = Fetching.step) async -> Data? {
        for place in ([cover.url] + cover.others).prefix(mostPlaces) {
            if Task.isCancelled { return nil }
            if let data = await fetch(cover, at: place, session: session, reach: reach, step: step) { return data }
        }
        return nil
    }

    /// The cover's bytes at `place`, from where `reach` allows alone (a
    /// redirect followed only within its origin, by `Fetching`'s session),
    /// and no more than the cover, whatever a server sends: its address and
    /// range are other devices' word. Paced as `FileCache`'s fetches are, a
    /// step (`Fetching.step`) to answer and one for each mebibyte after.
    private static func fetch(_ cover: Cover, at place: String, session: URLSession, reach: Reach, step: Duration) async -> Data? {
        guard let range = range(cover), let url = URL(string: place), await reach.allows(url) else { return nil }
        var asked = URLRequest(url: url)
        asked.setValue("bytes=\(range.lowerBound)-\(range.upperBound)", forHTTPHeaderField: "Range")
        let request = asked
        let length = cover.length
        let offset = cover.offset
        return try? await Fetching.paced(step: step) { pace -> Data? in
            let (bytes, response) = try await session.bytes(for: request)
            pace.beat()
            guard (response as? HTTPURLResponse)?.statusCode == 206 || offset == 0 else { return nil }
            var data = Data(capacity: length)
            for try await byte in bytes {
                data.append(byte)
                if data.count & ((1 << 20) - 1) == 0 { pace.beat() }
                if data.count == length { break }
            }
            return data.count == length ? data : nil
        }
    }

    /// The bytes a cover names, first to last; none if its range is empty,
    /// negative, past `largest`, or past the end of any file.
    static func range(_ cover: Cover) -> ClosedRange<Int>? {
        guard cover.offset >= 0, cover.length > 0, cover.length <= largest else { return nil }
        let (last, overflow) = cover.offset.addingReportingOverflow(cover.length - 1)
        return overflow ? nil : cover.offset...last
    }

    /// Deletes cached covers unused for `age` (those of old stamps among
    /// them), then the least recently used while over `bytes`.
    static func prune(_ directory: URL, age: TimeInterval, bytes: Int) {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys) else { return }
        var kept: [(url: URL, date: Date, size: Int)] = []
        let cutoff = Date(timeIntervalSinceNow: -age)
        for url in files {
            let values = try? url.resourceValues(forKeys: Set(keys))
            let date = values?.contentModificationDate ?? .distantPast
            if date < cutoff {
                try? FileManager.default.removeItem(at: url)
            } else {
                kept.append((url, date, values?.fileSize ?? 0))
            }
        }
        var total = kept.reduce(0) { $0 + $1.size }
        for file in kept.sorted(by: { $0.date < $1.date }) where total > bytes {
            try? FileManager.default.removeItem(at: file.url)
            total -= file.size
        }
    }

    private static func name(_ cover: Cover, _ pixels: Int) -> String {
        let digest = SHA256.hash(data: Data("\(cover.url)|\(cover.offset)|\(cover.length)|\(cover.stamp)".utf8))
        return digest.prefix(16).map { String(format: "%02x", $0) }.joined() + "-\(pixels)"
    }

    /// Decodes and scales an image, no larger than `pixels` on its longer
    /// side; none whose header doesn't say its size, or says more than
    /// `largestPixels`, as ImageIO may decode it whole before scaling it.
    static func decode(_ data: Data?, _ pixels: Int) -> CGImage? {
        guard let data, let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0, width <= largestPixels / height else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: pixels,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    private static func save(_ image: CGImage, to file: URL) {
        guard let destination = CGImageDestinationCreateWithURL(file as CFURL, "public.jpeg" as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        CGImageDestinationFinalize(destination)
    }
}

final class CGImageBox: Sendable {
    let image: CGImage
    init(_ image: CGImage) { self.image = image }
}
