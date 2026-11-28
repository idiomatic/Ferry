#if os(tvOS)
import CryptoKit
import ImageIO
import OSLog
import SwiftUI
import TVServices
import UniformTypeIdentifiers

/// What the Top Shelf extension shows, written where it can read it (the
/// app group's container): Continue Watching, then each list, as
/// Home's rows, each title with its cover as a JPEG beside the list. The
/// extension reads `CinemathequeTopShelf/ContentProvider.swift`'s copy of this shape.
enum TopShelfPublisher {
    static let group = "group.com.rbrian.cinematheque"
    /// Where in the group's container: its caches, the only place a tvOS
    /// device lets an app write (the simulator lets it write anywhere).
    /// The extension's `ContentProvider` reads the same.
    static let path = "Library/Caches/CinemathequeTopShelf"
    /// Its directory before the extension was renamed, read by nothing now,
    /// removed wherever `path` is written or cleared.
    private nonisolated static let oldPath = "Library/Caches/TopShelf"
    private nonisolated static let log = Logger(subsystem: "com.rbrian.cinematheque", category: "topshelf")
    /// The most of each section the Top Shelf shows.
    private static let most = 12

    nonisolated struct Content: Codable, Equatable {
        struct Section: Codable, Equatable {
            let title: String
            let items: [Item]
        }

        struct Item: Codable, Equatable {
            let id: String
            let title: String
            /// The cover's file, in the container's `CinemathequeTopShelf` directory.
            let image: String?
            /// A movie's poster, or a season's square.
            let square: Bool
            /// Its page's link (select), and the link that plays it at once
            /// (Play/Pause).
            let url: String
            var play: String?
        }

        let sections: [Section]
    }

    /// The link that opens a tile's page, by its ID.
    static func url(tile: String) -> URL? {
        var parts = URLComponents()
        parts.scheme = "cinematheque"
        parts.host = "title"
        parts.queryItems = [URLQueryItem(name: "tile", value: tile)]
        return parts.url
    }

    /// The link that plays a tile at once (its Top Shelf item's Play/Pause).
    static func playURL(_ tile: Tile) -> URL? {
        guard var parts = url(tile: tile.id).flatMap({ URLComponents(url: $0, resolvingAgainstBaseURL: false) }) else { return nil }
        parts.queryItems?.append(URLQueryItem(name: "play", value: "1"))
        return parts.url
    }

    /// How a link opens its tile: playing it at once (`play=1`, the Top
    /// Shelf's Play/Pause), else showing its page.
    static func opening(_ url: URL) -> Opening {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.contains { $0.name == "play" && $0.value == "1" } == true ? .play : .show
    }

    /// The tile a link opens, if it's one of the library's.
    static func tile(_ url: URL, in library: Library) -> Tile? {
        guard url.scheme == "cinematheque", url.host == "title",
              let id = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "tile" })?.value
        else { return nil }
        return library.tiles.first { $0.id == id }
    }

    /// Bumped as what the Top Shelf shows is cleared, so a publishing
    /// under way then doesn't write it back.
    @MainActor private static var generation = 0
    /// What the last publishing whole (every cover found) showed, so the
    /// library's changing elsewhere (a sync's every few seconds) publishes
    /// nothing.
    @MainActor private static var published: [String]?

    /// Writes what Home shows, telling tvOS only if it changed: at once,
    /// with the covers already here (else what each title showed before,
    /// else placeholders), then again as the rest arrive, each kept as it
    /// comes, so a cover described afresh is written once. Covers fetched
    /// one by one from sources whose disks may be asleep took longer than
    /// the library stayed unchanged while it synced and crawled, and
    /// publishing began again each time, so nothing was ever written.
    /// Drawing, encoding, and files off the main thread.
    @MainActor static func publish(_ library: Library) async {
        guard let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) else {
            return log.error("No app group container: the Top Shelf can't be written")
        }
        let directory = container.appending(path: path, directoryHint: .isDirectory)
        let started = generation
        let rows = Perf.span("topShelfRows") { library.homeRows.map { ($0.title, Array($0.tiles.filter { !$0.isWanted }.prefix(most))) }.filter { !$0.1.isEmpty } }
        let shows = rows.flatMap { row in [row.0] + row.1.map { "\($0.id)\t\($0.name)\t\($0.seasonName ?? "")\t\($0.cover.map(coverName) ?? "")" } }
        guard shows != published else { return }
        let before: [String: String]
        do {
            before = try await Task.detached {
                try? FileManager.default.removeItem(at: container.appending(path: oldPath, directoryHint: .isDirectory))
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                return shown(in: directory)
            }.value
        } catch {
            return log.error("Top Shelf not written: \(error.localizedDescription, privacy: .public)")
        }
        var missing = false
        /// What it shows, each cover as `image` finds it, else `stand`'s.
        func content(_ image: (Tile) async -> String?, else stand: (Tile) async -> String?) async -> Content {
            var sections: [Content.Section] = []
            for (title, tiles) in rows {
                var items: [Content.Item] = []
                for tile in tiles {
                    guard let url = url(tile: tile.id) else { continue }
                    var found = await image(tile)
                    if found == nil {
                        missing = true
                        found = await stand(tile)
                    }
                    items.append(.init(id: tile.id, title: tile.seasonName.map { "\(tile.name) · \($0)" } ?? tile.name, image: found, square: tile.season != nil, url: url.absoluteString, play: playURL(tile)?.absoluteString))
                }
                sections.append(.init(title: title, items: items))
            }
            return Content(sections: sections)
        }
        // The covers already here first, then those fetched.
        let first = await content({ await cover($0, in: directory) }, else: { tile in
            if let shown = before[tile.id] { return shown }
            return await placeholder(tile, in: directory)
        })
        await write(first, in: directory, started: started)
        guard missing else { return published = shows }
        // The covers not here yet; a newer publishing, begun as the library
        // changed, takes over, with those already fetched.
        guard !Task.isCancelled else { return }
        missing = false
        let fetched = await content({ tile in
            if let image = await cover(tile, in: directory) { return image }
            return Task.isCancelled ? nil : await fetch(tile, in: directory)
        }, else: { await placeholder($0, in: directory) })
        guard !Task.isCancelled else { return }
        await write(fetched, in: directory, started: started)
        if !missing { published = shows }
    }

    /// What the Top Shelf shows now, each item's image by its ID.
    private nonisolated static func shown(in directory: URL) -> [String: String] {
        guard let data = try? Data(contentsOf: directory.appending(path: "content.json")),
              let content = try? JSONDecoder().decode(Content.self, from: data) else { return [:] }
        var images: [String: String] = [:]
        for item in content.sections.flatMap(\.items) { images[item.id] = item.image }
        return images
    }

    /// Writes what the Top Shelf shows, if it's changed and hasn't been
    /// cleared since publishing began, and covers no longer listed go.
    @MainActor private static func write(_ content: Content, in directory: URL, started: Int) async {
        guard generation == started else { return }
        let written = await Task.detached { save(content, in: directory) }.value
        guard written, generation == started else { return }
        let sections = content.sections
        log.notice("Top Shelf written: \(sections.count, privacy: .public) rows of \(sections.map { String($0.items.count) }.joined(separator: ", "), privacy: .public) titles")
        TVTopShelfContentProvider.topShelfContentDidChange()
    }

    /// Saves `content` unless it's there already; whether it saved it.
    private nonisolated static func save(_ content: Content, in directory: URL) -> Bool {
        let file = directory.appending(path: "content.json")
        if let old = try? Data(contentsOf: file), (try? JSONDecoder().decode(Content.self, from: old)) == content { return false }
        guard let data = try? JSONEncoder().encode(content) else { return false }
        do {
            try data.write(to: file, options: .atomic)
        } catch {
            log.error("Top Shelf not written: \(error.localizedDescription, privacy: .public)")
            return false
        }
        let kept = Set(content.sections.flatMap(\.items).compactMap(\.image))
        for name in (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? [] where name.hasSuffix(".jpg") && !kept.contains(name) {
            try? FileManager.default.removeItem(at: directory.appending(path: name))
        }
        return true
    }

    /// Forgets what the Top Shelf shows, as a device leaving its library
    /// does, so it lists none of its titles.
    @MainActor static func clear() {
        generation += 1
        published = nil
        guard let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) else { return }
        for p in [path, oldPath] { try? FileManager.default.removeItem(at: container.appending(path: p, directoryHint: .isDirectory)) }
        TVTopShelfContentProvider.topShelfContentDidChange()
    }

    /// A tile's cover as a JPEG in the directory, named for the cover, so
    /// it's written once: if it's here already, or in memory.
    private static func cover(_ tile: Tile, in directory: URL) async -> String? {
        guard let cover = tile.cover else { return nil }
        let name = coverName(cover)
        let file = directory.appending(path: name)
        let image = ArtCache.shared.cached(cover, .tile)
        return await Task.detached {
            if FileManager.default.fileExists(atPath: file.path) { return name }
            if let image, write(image, to: file) { return name }
            return nil
        }.value
    }

    /// A tile's cover, fetched (from the app's caches, or its source).
    private static func fetch(_ tile: Tile, in directory: URL) async -> String? {
        guard let cover = tile.cover else { return nil }
        let name = coverName(cover)
        let file = directory.appending(path: name)
        guard let image = await ArtCache.shared.image(cover, .tile) else { return nil }
        return await Task.detached { write(image, to: file) ? name : nil }.value
    }

    private nonisolated static func coverName(_ cover: Cover) -> String {
        name("\(cover.url) \(cover.offset) \(cover.length) \(cover.stamp)")
    }

    /// A tile's placeholder as the app draws it, rather than the Top
    /// Shelf's dots, for a title without a cover, or until it's fetched:
    /// laid out here, drawn and encoded off the main thread.
    @MainActor private static func placeholder(_ tile: Tile, in directory: URL) async -> String? {
        let name = name("placeholder \(tile.name) \(tile.season != nil)")
        let file = directory.appending(path: name)
        if await Task.detached(operation: { FileManager.default.fileExists(atPath: file.path) }).value { return name }
        let width = CGFloat(ArtCache.Size.tile.rawValue) * 2 / 3
        let renderer = ImageRenderer(content: CoverImage(cover: nil, title: tile.name)
            .frame(width: width, height: tile.season != nil ? width : width * 3 / 2))
        renderer.scale = 2
        guard let image = renderer.cgImage else { return nil }
        let box = CGImageBox(image)
        return await Task.detached { write(box.image, to: file) ? name : nil }.value
    }

    private nonisolated static func name(_ key: String) -> String {
        SHA256.hash(data: Data(key.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined() + ".jpg"
    }

    private nonisolated static func write(_ image: CGImage, to file: URL) -> Bool {
        guard let destination = CGImageDestinationCreateWithURL(file as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { return false }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        return CGImageDestinationFinalize(destination)
    }
}
#endif
