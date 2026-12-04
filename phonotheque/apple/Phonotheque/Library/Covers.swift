// Covers: each a byte range of one of its book's tracks, as its `art`
// says, fetched and kept by FreightKit's `ArtCache` (in the caches folder,
// `com.rbrian.phonotheque/Covers`, 64 MB in memory and 200 MB on disk):
// whole for a book's page and Now Playing, small for rows. A cover's key
// in the cache takes its `art`'s stamp, new as its book is described
// again, so a refreshed book's is fetched afresh, here at once and on other
// devices as they sync.

import Foundation
import FreightKit
import Observation
import SwiftUI

@MainActor
@Observable
final class Covers {
    @ObservationIgnored private static let cache = ArtCache(directory: "com.rbrian.phonotheque/Covers", memoryBytes: 64 << 20, diskBytes: 200 << 20)
    @ObservationIgnored private weak var library: Library?
    /// How many times each book's cover changed here (a refresh), so what
    /// shows it reads it again.
    private var revisions: [String: Int] = [:]

    /// A cover's longer side, in pixels: a book's page's, and a row's,
    /// twice its 40 points.
    private static let whole = 1200
    private static let thumbnailPixels = 160

    init(library: Library) {
        self.library = library
    }

    /// How many times a book's cover changed here, for what shows it to
    /// read it again as it does.
    func revision(_ key: String) -> Int { revisions[key, default: 0] }

    /// A book's cover changed (it was refreshed): read again where it shows.
    func changed(_ key: String) { revisions[key, default: 0] += 1 }

    func cached(_ key: String) -> PlatformImage? { cached(key, pixels: Self.whole) }
    func cachedThumbnail(_ key: String) -> PlatformImage? { cached(key, pixels: Self.thumbnailPixels) }

    /// A book's cover, fetched if it isn't kept; nil if it has none.
    func image(_ key: String) async -> PlatformImage? { await image(key, pixels: Self.whole) }

    /// A book's cover, small.
    func thumbnail(_ key: String) async -> PlatformImage? { await image(key, pixels: Self.thumbnailPixels) }

    private func cached(_ key: String, pixels: Int) -> PlatformImage? {
        library?.cover(key).flatMap { Self.cache.cached($0, pixels: pixels) }.map(PlatformImage.init(cover:))
    }

    private func image(_ key: String, pixels: Int) async -> PlatformImage? {
        guard let cover = library?.cover(key) else { return nil }
        return await Self.cache.image(cover, pixels: pixels).map(PlatformImage.init(cover:))
    }
}

extension PlatformImage {
    /// A decoded cover, its points its pixels.
    convenience init(cover: CGImage) {
        #if os(macOS)
        self.init(cgImage: cover, size: .zero)
        #else
        self.init(cgImage: cover)
        #endif
    }
}
