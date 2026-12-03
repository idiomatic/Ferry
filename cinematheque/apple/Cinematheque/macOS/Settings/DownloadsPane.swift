#if os(macOS)
import AppKit
import FerryKit
import SwiftUI
import UniformTypeIdentifiers

/// Where this Mac keeps downloads, and what they are: a list of each movie
/// and season with anything downloaded or coming, as Settings' other lists
/// (Login Items'), and what they hold and the space free at its foot.
struct DownloadsPane: View {
    @Environment(Library.self) private var library
    @State private var choosing = false
    @State private var selection: String?

    var body: some View {
        let rows = DownloadRow.all(library)
        Form {
            Section {
                FolderRow(path: library.downloadsDir) { choosing = true }
            } footer: {
                Text("Downloads play when a server's asleep or out of reach, and on your other devices while Cinematheque is open. They stay until you delete them, but a series' watched episodes go (not with All, nor an only copy), leaving \(floor) free. In another folder, they download again; the old one's files stay.")
                    .foregroundStyle(.secondary)
            }
            Section {
                // One unit and precision down the column, named in its heading.
                let column = ByteColumn(largest: Int64(rows.map { max($0.here, $0.total) }.max() ?? 0))
                ListBox(heading: ListHeading(leading: "Title", trailing: column.heading)) {
                    if rows.isEmpty {
                        ListEmpty(text: "Nothing Downloaded")
                    } else {
                        SelectableList(selection: $selection, order: rows.map(\.id), delete: { id in rows.first { $0.id == id }.map(delete) }, open: reveal) {
                            ForEach(rows) { row in
                                DownloadRowView(row: row, column: column)
                                    .selectableRow(row.id) { reveal(row.id) }
                                    .contextMenu {
                                        Button("Show in Finder") { show(row) }
                                            .disabled(row.files.isEmpty)
                                        Divider()
                                        Button(row.only > 0 ? "Delete Downloads…" : "Delete Downloads") { delete(row) }
                                    }
                            }
                        }
                    }
                } footer: {
                    ListFooter {
                        let selected = rows.first { $0.id == selection }
                        FooterButton(title: "Delete Downloads", systemImage: "minus", help: selected == nil ? "Select a title to delete its downloads" : "Delete its downloads, and stop downloading it") {
                            if let selected { delete(selected) }
                        }
                        .disabled(selected == nil)
                    } trailing: {
                        Text(downloaded).monospacedDigit()
                    }
                }
            }
        }
        .formStyle(.grouped)
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result { library.setDownloads(dir: url.path) }
        }
        .fileDialogMessage("Choose where to keep downloads.")
        .fileDialogConfirmationLabel("Choose")
        .confirmsDeletingDownloads()
    }

    /// What the downloads hold, and the disk's free space, short: what of
    /// it downloads may take is in the Download menus, and what's kept
    /// free in the note.
    private var downloaded: String {
        let held = library.downloads?.held.count ?? 0
        let size = DownloadRowView.size(library.downloadedBytes)
        let free = library.downloads?.free.map { " · \(DownloadRowView.size($0)) free" } ?? ""
        return "\(held == 1 ? "1 video" : "\(held.formatted()) videos"), \(size)\(free)"
    }

    private var floor: String { (library.downloads?.floor ?? 0).formatted(.byteCount(style: .file)) }

    /// Deletes a movie's or season's downloads and stops wanting them,
    /// asking first if any is an only copy.
    private func delete(_ row: DownloadRow) {
        library.deleteDownload(row.key)
    }

    /// Its files, selected in Finder.
    private func show(_ row: DownloadRow) {
        NSWorkspace.shared.activateFileViewerSelecting(row.files)
    }

    /// Its tile, selected in the library's window, as the inspector shows
    /// it.
    private func reveal(_ id: String) {
        library.revealing = id
    }
}

/// A movie or season with anything downloaded or coming, as Settings ›
/// Downloads lists it.
struct DownloadRow: Identifiable {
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
    let here: Int
    let total: Int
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
            let key = season.map { title + String(format: "/e/s%02d", $0) } ?? title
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
                               here: here, total: total, progress: progress, only: library.onlyCopies(key), files: files[id] ?? [])
        }
        .sorted { a, b in
            let order = a.name.localizedStandardCompare(b.name)
            return order == .orderedSame ? a.id < b.id : order == .orderedAscending
        }
    }
}

/// A download's row: its symbol, its name and under it its quality (and a
/// season's episodes); at its end, a gauge while it comes, and its size.
struct DownloadRowView: View {
    let row: DownloadRow
    /// Its size's unit and precision, the list's.
    let column: ByteColumn
    /// Increased on a selected row's accent, where the gauge is white.
    @Environment(\.backgroundProminence) private var prominence

    var body: some View {
        HStack {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.name).lineLimit(1).truncationMode(.middle)
                    let episodes = row.season ? [row.episodes == 1 ? "1 episode" : "\(row.episodes) episodes"] : []
                    let detail = (row.qualities + episodes).joined(separator: " · ")
                    if !detail.isEmpty {
                        Text(detail).font(.callout).foregroundStyle(.listSecondary)
                    }
                }
            } icon: {
                // As the sidebar shows movies and series.
                Image(systemName: row.season ? Shelf.series.symbol : Shelf.movies.symbol).listSymbol()
            }
            Spacer()
            if let progress = row.progress {
                DownloadGauge(value: progress)
                    .tint(prominence == .increased ? .white : nil)
            }
            // A column of its own, so the gauges beside it line up.
            Text(row.progress == nil ? column.shown(Int64(row.here)) : column.shown(Int64(row.here), of: Int64(row.total)))
                .monospacedDigit()
                .foregroundStyle(.listSecondary)
                .frame(minWidth: 110, alignment: .trailing)
        }
    }

    /// Bytes as Finder says them, none as "0 KB", not "Zero KB".
    static func size(_ bytes: Int) -> String { bytes.formatted(.byteCount(style: .file, spellsOutZero: false)) }
}
#endif
