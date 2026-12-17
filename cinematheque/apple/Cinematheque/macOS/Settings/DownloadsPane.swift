#if os(macOS)
import AppKit
import FerryKit
import FreightKit
import SwiftUI

/// Where this Mac keeps downloads, and what they are: FreightKit's list,
/// a row each movie and season with anything downloaded or coming.
struct DownloadsSettings: View {
    @Environment(Library.self) private var library
    @Environment(WindowRequests.self) private var requests

    var body: some View {
        DownloadsPane(
            folder: library.downloadsDir,
            about: "Downloaded videos play even when their server is off or out of reach, here and on your other devices while Cinematheque is open. Downloads stay until you delete them. Episodes downloaded by a series' Next choice are deleted once watched, if a source still has them. Downloads always leave \(ByteCount.string(library.downloads?.floor ?? 0)) free. Changing the folder downloads them again; the old folder isn't emptied.",
            changeFolder: { library.setDownloads(dir: $0) },
            rows: DownloadRow.all(library),
            words: DownloadWords(heading: "Title", one: "video", many: "videos", deleteOne: "Delete Download", deleteMany: "Delete Downloads",
                                 select: "Select a title to delete its downloads", deleteHelpOne: "Delete its download, and stop downloading it",
                                 deleteHelpMany: "Delete its downloads, and stop downloading it"),
            held: library.downloads?.held.count ?? 0,
            used: Int64(library.downloadedBytes),
            free: library.downloads?.free.map(Int64.init),
            // Asking first if any is an only copy.
            delete: { library.deleteDownload($0.key, asking: requests) },
            show: { NSWorkspace.shared.activateFileViewerSelecting($0.files) },
            // Its tile, selected in the library's window, as the inspector
            // shows it.
            reveal: { library.revealing = $0 }
        ) {
            // Downloading's problem, whole, with the file in the way to
            // show, if one is.
            if let problem = library.downloadProblem {
                HStack(alignment: .firstTextBaseline) {
                    // As the problem bar says it, legible on either ground.
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
                    Text(problem.text).foregroundStyle(.primary).textSelection(.enabled)
                    if let file = problem.file {
                        Spacer()
                        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([file]) }
                            .help("Show the file in the way in Finder")
                    }
                }
            }
        }
        .confirmsDeletingDownloads()
    }
}

/// A movie or season with anything downloaded or coming, as Settings ›
/// Downloads lists it.
struct DownloadRow {
    /// Its tile's ID (`<title>`, or `<title>#<season>`).
    let id: String
    /// What deleting it deletes: its title's key, or its season's
    /// (`<title>/e/s01`).
    let key: String
    let name: String
    let season: Bool
    /// Its files' qualities, or those it's wanted in, in order.
    let qualities: [String]
    /// A season's episodes downloaded or coming.
    let episodes: Int
    /// Bytes here, and what all of it comes to (more while it comes).
    let here: Int64
    let total: Int64
    /// While any comes, how far it's come, 0 to 1.
    let progress: Double?
    /// How many of its downloads are the only copies.
    let only: Int
    /// Its files on disk.
    let files: [URL]

    /// Every movie and season with anything downloaded or coming, by name.
    @MainActor
    static func all(_ library: Library) -> [DownloadRow] {
        guard let d = library.downloads else { return [] }
        // Each item, by its tile: what's held (the shared records, else
        // this Mac's own), and what's coming.
        var sizes: [String: [String: Int]] = [:]
        var qualities: [String: [String]] = [:]
        var files: [String: [URL]] = [:]
        var coming: [String: Set<String>] = [:]
        for h in d.held { if let tile = ItemKey(h.item)?.tile { sizes[tile, default: [:]][h.item] = h.size } }
        for f in d.files {
            guard let tile = ItemKey(f.item)?.tile else { continue }
            if sizes[tile]?[f.item] == nil { sizes[tile, default: [:]][f.item] = f.size }
            if !f.quality.isEmpty, !(qualities[tile] ?? []).contains(f.quality) { qualities[tile, default: []].append(f.quality) }
            if let dir = d.dir, let url = URL(fileURLWithPath: dir).within(f.path) { files[tile, default: []].append(url) }
        }
        for w in d.wanted where !library.isDownloaded(w.key) {
            // A movie's title key is its tile; a season's or an item's
            // key, its own.
            let tile = ItemKey(w.key)?.tile ?? (w.key.hasPrefix("t/m/") ? w.key : nil)
            guard let tile else { continue }
            coming[tile, default: []].insert(w.key)
            if !w.quality.isEmpty, !(qualities[tile] ?? []).contains(w.quality) { qualities[tile, default: []].append(w.quality) }
        }
        for item in d.ahead where !library.isDownloaded(item) {
            if let tile = ItemKey(item)?.tile { coming[tile, default: []].insert(item) }
        }
        let tiles = Dictionary(library.tiles.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        // As the core names qualities ("4K", "1080p"), not as they're keyed.
        let short = library.shortNames(Array(Set(qualities.values.joined())))
        let ids = Set(sizes.keys).union(coming.keys)
        return ids.map { id in
            let title = String(id.split(separator: "#", maxSplits: 1)[0])
            let season = id.contains("#") ? Int(id.split(separator: "#")[1]) : nil
            let key = ItemKey.download(title: title, season: season)
            let tile = tiles[id]
            let name = tile.map { t in t.seasonName.map { "\(t.name) › \($0)" } ?? t.name } ?? title
            let here = (sizes[id] ?? [:]).values.reduce(0, +)
            // What's coming comes to what each wanted key's files not here
            // yet need.
            let keys = Array(coming[id] ?? [])
            let needed = keys.reduce(0) { $0 + (library.downloadSizes($1, choices: [.own])[.own]?.needed ?? 0) }
            let total = here + needed
            let progress = keys.isEmpty ? nil : library.downloadProgress(keys, of: .init(size: total, needed: needed))
            // Its episodes: each item's first two parts (`e/s01e02`),
            // whatever its versions and parts.
            let episodes = Set(((sizes[id] ?? [:]).keys + keys).compactMap { ItemKey($0)?.item.split(separator: "/").prefix(2).joined(separator: "/") }.filter { $0.hasPrefix("e/s") && $0.count > 6 }).count
            return DownloadRow(id: id, key: key, name: name, season: season != nil, qualities: (qualities[id] ?? []).map { short[$0] ?? $0 }, episodes: episodes,
                               here: Int64(here), total: Int64(total), progress: progress, only: library.onlyCopies(key), files: files[id] ?? [])
        }
        .sorted { a, b in
            let order = a.name.localizedStandardCompare(b.name)
            return order == .orderedSame ? a.id < b.id : order == .orderedAscending
        }
    }
}

extension DownloadRow: DownloadListing {
    /// Its qualities, and a season's episodes.
    var detail: String {
        let episodes = season ? [episodes == 1 ? "1 episode" : "\(episodes) episodes"] : []
        return (qualities + episodes).joined(separator: " · ")
    }

    /// As the sidebar shows movies and series.
    var symbol: String { season ? Shelf.series.symbol : Shelf.movies.symbol }
    var onlyCopy: Bool { only > 0 }
    var hasFiles: Bool { !files.isEmpty }
    /// A movie's one download; a season's, its episodes'.
    var downloads: Int { season ? episodes : 1 }
}
#endif
