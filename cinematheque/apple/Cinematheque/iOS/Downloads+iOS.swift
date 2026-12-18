#if os(iOS)
import FerryKit
import FreightKit
import SwiftUI

/// The Downloaded shelf, from Home's top beside Watched: every movie and
/// season here or coming (the core's, as the Mac's sidebar has it), a row
/// apiece, as the TV app's Downloads list them, each opening its page;
/// swiping deletes one (an only copy confirmed, naming what's lost); Leaving
/// Now atop it.
struct DownloadedPage: View {
    @Environment(Library.self) private var library

    var body: some View {
        let tiles = Shelf.downloaded.tiles(in: library)
        List {
            LeavingNowRows()
            Section {
                ForEach(tiles) { tile in
                    NavigationLink(value: tile) { DownloadRow(tile: tile) }
                        .swipeActions {
                            DeleteDownloadButton(tile: tile)
                        }
                }
            }
        }
        .overlay {
            if tiles.isEmpty { ContentUnavailableView("Nothing Downloaded", systemImage: Shelf.downloaded.symbol, description: Text(Shelf.downloaded.empty)) }
        }
        .navigationTitle(Shelf.downloaded.title)
        .confirmsDeletingDownloads()
    }
}

/// A row's swipe action: deletes its download, or asks first for an only
/// copy; not `.destructive`, whose full swipe would take the row away
/// before the answer, as the row goes once the download does.
private struct DeleteDownloadButton: View {
    let tile: Tile
    @Environment(Library.self) private var library
    @Environment(WindowRequests.self) private var requests

    var body: some View {
        Button("Delete", systemImage: "trash") { library.deleteDownload(ItemKey.download(tile: tile.id), asking: requests) }
            .tint(.red)
    }
}

/// A download's row: its cover, its name (a season's under it), and its
/// size, or a ring as it comes.
private struct DownloadRow: View {
    let tile: Tile
    @Environment(Library.self) private var library

    var body: some View {
        HStack(spacing: 12) {
            CoverImage(cover: tile.cover, aspect: tile.aspect, title: tile.name, shaped: true)
                .frame(width: 48, height: 72)
                .clipShape(.rect(cornerRadius: 4))
            VStack(alignment: .leading, spacing: 2) {
                Text(tile.name).lineLimit(2)
                if let season = tile.seasonName { Text(season).font(.subheadline).foregroundStyle(.secondary) }
                Text(library.downloadState(tile.id)).font(.footnote).foregroundStyle(.secondary).monospacedDigit()
            }
            Spacer(minLength: 0)
            if let coming = library.comingTiles[tile.id] {
                DownloadRing(progress: coming.here > 0 ? Double(coming.here) / Double(max(1, coming.size)) : nil)
                    .frame(width: 24, height: 24)
            }
        }
    }
}

/// An episode's or version's mark on its page, before its runtime, as
/// Music marks a song downloaded: the Mac's downloaded mark; a ring filling
/// as it comes, empty (still, not spinning) while it waits its turn; nothing
/// if it isn't asked for. As large as the mark, so nothing moves as it comes.
struct ItemDownloadMark: View {
    let key: String
    @Environment(Library.self) private var library

    var body: some View {
        if library.isDownloaded(key) {
            DownloadedMark()
        } else if library.isRequested(key) {
            let coming = library.downloads?.fetching?.item == key
            let progress = library.downloadProgress(key)
            Image(systemName: "arrow.down.circle.fill")
                .hidden()
                .overlay { DownloadRing(progress: coming ? progress : 0) }
                .accessibilityElement()
                .accessibilityLabel(coming ? "Downloading, \(progress.formatted(.percent.precision(.fractionLength(0))))" : "Waiting to download")
        }
    }
}

/// Leaving Now (FreightKit's), atop the Downloaded shelf and Settings ›
/// Downloads: the screen kept on until what's asked for is here, saying what
/// it waits on.
private struct LeavingNowRows: View {
    @Environment(Library.self) private var library

    var body: some View {
        let d = library.downloads
        LeavingNowSection(library.leaving, app: "Cinematheque", coming: library.downloadsComing,
                          done: Int64(d?.done_mb ?? 0) * 1_000_000, total: Int64(d?.total_mb ?? 0) * 1_000_000,
                          problem: library.downloadProblem?.text)
    }
}

/// Settings › Downloads: this device's settings (quality, deleting what's
/// watched), Leaving Now, then each movie and season downloaded or coming,
/// its size in a column of gigabytes, swiped to delete (an only copy
/// confirmed), then the space used and available.
struct DownloadsSettingsPage: View {
    @Environment(Library.self) private var library

    var body: some View {
        let tiles = Shelf.downloaded.tiles(in: library)
        Form {
            if let problem = library.problem ?? library.said {
                Section { Text(problem).foregroundStyle(.red) }
            }
            Section {
                Picker("Quality", selection: Binding(get: { library.downloadSettings.quality }, set: { library.downloadSettings.quality = $0 })) {
                    ForEach(DownloadSettings.Quality.allCases) { Text($0.title).tag($0) }
                }
            } footer: {
                Text("Smaller: the smallest at 720p or above, so more fits. Same as Playing: the quality Play chooses.")
            }
            Section {
                Toggle("Delete Watched Downloads", isOn: Binding(get: { library.downloadSettings.deleteWatched }, set: { library.downloadSettings.deleteWatched = $0 }))
            } footer: {
                Text(["An episode or movie you watch to the end is deleted from this \(ThisDevice.kind), making room; with Download Next, the next comes. An only copy is kept.",
                      library.downloadSettings.deleteWatched ? DownloadSettings.keptNote(library.downloads?.kept_watched.count ?? 0) : nil].compactMap { $0 }.joined(separator: " "))
            }
            LeavingNowRows()
            Section {
                if tiles.isEmpty {
                    Text("Nothing downloaded. Download a movie or a season from its page.").foregroundStyle(.secondary)
                }
                ForEach(tiles) { tile in
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(tile.name)
                            if let season = tile.seasonName { Text(season).font(.footnote).foregroundStyle(.secondary) }
                            if library.comingTiles[tile.id] != nil { Text(library.downloadState(tile.id)).font(.footnote).foregroundStyle(.secondary).monospacedDigit() }
                        }
                        Spacer()
                        Text(DownloadSpace.gigabytes(library.downloadBytes(tile.id))).monospacedDigit()
                    }
                    .accessibilityElement(children: .combine)
                    .swipeActions {
                        DeleteDownloadButton(tile: tile)
                    }
                }
            } header: {
                HStack {
                    Text("Title")
                    Spacer()
                    Text("Size (GB)")
                }
            } footer: {
                Text(spaceNote)
            }
        }
        .navigationTitle("Downloads")
        .navigationBarTitleDisplayMode(.inline)
        .confirmsDeletingDownloads()
    }

    /// The space downloads use, what's available for more, and the floor
    /// they leave.
    private var spaceNote: String {
        let used = "Used: \(DownloadSpace.gigabytesUnit(library.downloadedBytes))"
        let available = library.availableForDownloads.map { "Available: \(DownloadSpace.gigabytesUnit($0))" }
        let floor = library.downloads.map { "Downloads always leave \(DownloadSpace.gigabytesUnit($0.floor)) free." }
        return [[used, available].compactMap { $0 }.joined(separator: " · ") + ".", floor].compactMap { $0 }.joined(separator: " ")
    }
}

extension Library {
    /// The bytes of a tile's downloads here, by this device's own records
    /// (as it plays from them), else the shared ones.
    func downloadBytes(_ tile: String) -> Int {
        var sizes: [String: Int] = [:]
        for h in downloads?.held ?? [] where ItemKey(h.item)?.tile == tile { sizes[h.item] = h.size }
        for f in downloads?.files ?? [] where ItemKey(f.item)?.tile == tile { sizes[f.item] = f.size }
        return sizes.values.reduce(0, +)
    }

    /// Where a tile's download is, in words: here, with its size; or how
    /// far it's come.
    func downloadState(_ tile: String) -> String {
        if let coming = comingTiles[tile] {
            return coming.here > 0 ? "Downloading, \(ByteCount.string(coming.here)) of \(ByteCount.string(coming.size))" : "Waiting to download \(ByteCount.string(coming.size))"
        }
        return "Downloaded, \(ByteCount.string(downloadBytes(tile)))"
    }
}
#endif
