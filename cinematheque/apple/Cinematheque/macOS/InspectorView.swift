#if os(macOS)
import FerryKit
import FreightKit
import SwiftUI

/// A tile's details: a larger cover, its metadata, playing it, and its
/// place in this person's lists.
struct InspectorView: View {
    let tile: Tile
    @Environment(Library.self) private var library
    @Environment(\.play) private var play
    @State private var detail: TitleDetail?
    @State private var quality: String?
    /// What a movie's download comes to, of the quality picked, as of the
    /// last change to the library or its downloads.
    @State private var movieSize: Library.DownloadSize?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // No taller than leaves room for the details below it.
                CoverImage(cover: tile.cover, aspect: tile.aspect, title: tile.name, size: .large, fit: tile.isSeries)
                    .pageCover(aspect: tile.isSeries ? 1 : 2.0 / 3.0)
                heading(detail)
                if let detail {
                    controls(detail)
                    metadata(detail)
                    if tile.season != nil || detail.items.count > 1 { itemList(detail) }
                }
            }
            .padding(16)
        }
        .task(id: library.detailsRevision) {
            // Replaced only if it differs, so what shows it (an open menu) isn't
            // redrawn by a change elsewhere.
            let read = await library.loadDetail(tile.key)
            guard !Task.isCancelled else { return }
            if read != detail { detail = read }
            // At first, the best of what Play plays, so it needs no stand-in.
            if quality == nil { quality = detail.flatMap { d in Playback.nextItem(d, season: tile.season).flatMap { QualityChoice.best([$0]) } ?? QualityChoice.best(Playback.items(d, season: tile.season)) } }
        }
        .task(id: tile.id) { await library.describeItems(of: tile.key, season: tile.season) }
        .task(id: "\(library.revision) \(library.downloadedBytes) \(detail?.key ?? "") \(quality ?? "")") {
            let target = tile.season == nil ? detail?.downloadTarget : nil
            movieSize = target.flatMap { library.downloadSizes($0.key, choices: [.own], quality: quality)[.own] }
        }
        // Asked for by deleting an only copy, here or in an episode's menu.
        .confirmsDeletingDownloads()
    }

    /// Its name, and its marks (lists, watched, and a movie's download) at
    /// the line's end, as a tile's are, quieter than Play: there, beside
    /// Play, their words set the inspector's least width, which grew beyond
    /// the person's say.
    private func heading(_ detail: TitleDetail?) -> some View {
        PageHeading(tile.name, lines: [[tile.seasonName, tile.year.map(String.init)].compactMap { $0 }.joined(separator: " · ")]) {
            if let detail {
                Marks(detail: detail, items: Playback.items(detail, season: tile.season), season: tile.season)
                if tile.season == nil, let target = detail.downloadTarget {
                    MovieDownload(detail: detail, target: target, quality: quality, size: movieSize)
                }
            }
        }
    }

    @ViewBuilder
    private func controls(_ detail: TitleDetail) -> some View {
        let items = Playback.items(detail, season: tile.season)
        VStack(alignment: .leading, spacing: 10) {
            // The quality first, so choosing it changes only what's below.
            qualityPicker(items)
            HStack(spacing: 12) { PlayButtons(detail: detail, season: tile.season, quality: quality) { play($0) } }
                .controlSize(.large)
            if tile.season == nil, let item = items.first, item.inProgress, item.duration > 0 {
                progress(item, key: "\(detail.key)/\(item.key)")
            }
            if let season = tile.season {
                DownloadControls(detail: detail, items: items, season: season)
            }
        }
    }

    private func progress(_ item: TitleDetail.Item, key: String) -> some View {
        HStack {
            ProgressView(value: Double(item.position), total: Double(item.duration))
            Text((Runtime.format(item.duration - item.position) ?? "") + " left")
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
    }

    /// Its facts; a movie's, its download's size last (what downloading
    /// fetches, or has), its ⋯ at their right edge, and why it can't
    /// download beneath.
    @ViewBuilder
    private func metadata(_ detail: TitleDetail) -> some View {
        let facts = detail.facts(season: tile.season)
        if tile.season == nil {
            HStack {
                Text([facts, movieSize.map { bytes($0.size) }].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                    .foregroundStyle(.secondary)
                Spacer()
                MovieMenu(detail: detail, items: Playback.items(detail, season: nil))
            }
            if let target = detail.downloadTarget, let size = movieSize, let space = library.availableForDownloads, size.needed > space,
               !target.items.allSatisfy(library.onDisk), !target.items.map({ "\(detail.key)/\($0.key)" }).contains(where: library.isWanted) {
                DownloadProblem("Not enough space to download: \(bytes(space)) available for downloads")
            }
        } else if !facts.isEmpty {
            Text(facts).foregroundStyle(.secondary)
        }
        if tile.season == nil, let description = detail.summary {
            Text(description).textSelection(.enabled)
        }
    }

    /// A season's episodes, each playing on through the season, or a
    /// movie's versions (e.g., a director's cut), each alone.
    private func itemList(_ detail: TitleDetail) -> some View {
        let items = Playback.items(detail, season: tile.season)
        let episodes = tile.season != nil
        return VStack(alignment: .leading, spacing: 0) {
            Text(episodes ? "Episodes" : "Versions").font(.headline)
                .padding(.bottom, 6)
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                ItemRow(item: item, detail: detail, quality: quality, widest: items.widestRuntime) {
                    if let request = Playback.request(detail, items: episodes ? items : [item], from: episodes ? index : 0, quality: quality) { play(request) }
                }
                Divider()
            }
        }
    }

    /// The quality to play and download, by its short name, in a row of its
    /// own above Play; its full name, as its sources give it, is its help.
    /// Of one quality, it's said, not offered, so a title still says what
    /// it plays in. Where the inspector's narrow, the picker gives up its
    /// label.
    @ViewBuilder
    private func qualityPicker(_ items: [TitleDetail.Item]) -> some View {
        let labels = QualityChoice.labels(items)
        if labels.count == 1, let label = labels.first {
            LabeledContent("Quality", value: QualityChoice.shortNames(labels, in: items)[label] ?? label)
                .fixedSize()
                .help(QualityChoice.name(label, in: items))
        } else if labels.count > 1 {
            let short = QualityChoice.shortNames(labels, in: items)
            let picker = Picker("Quality", selection: $quality) {
                ForEach(labels, id: \.self) { label in
                    Text(short[label] ?? label).tag(Optional(label))
                }
            }
            .help(quality.map { QualityChoice.name($0, in: items) } ?? "The quality to play")
            ViewThatFits(in: .horizontal) {
                picker.fixedSize()
                picker.labelsHidden().fixedSize()
            }
        }
    }
}

/// A placeholder's details: a title not in the library yet, put on a list
/// by name, which its file's tile takes the place of when it comes.
struct WantedInspectorView: View {
    let wanted: UserList.Wanted

    var body: some View {
        let tile = Tile(wanted: wanted)
        VStack(alignment: .leading, spacing: 12) {
            // Set as a title's heading is.
            PageHeading(wanted.name, lines: [[tile.seasonName, tile.year.map(String.init), tile.isSeries ? "Series" : "Movie"].compactMap { $0 }.joined(separator: " · ")])
            Text("Not in the library yet. It takes this place on its list as it comes, if its file is named as this is.")
                .foregroundStyle(.secondary)
            if !wanted.note.isEmpty {
                // An article's address, opened in the browser; else the note.
                if let url = URL(web: wanted.note) {
                    Link(wanted.note, destination: url).lineLimit(2)
                } else {
                    Text(wanted.note).textSelection(.enabled)
                }
            }
            Spacer()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A series' details, selected as a whole on the Series shelf: its
/// cover, the whole series' watched mark, Start Over and Play or Resume
/// for the season to watch, named, its description, and its seasons, each
/// selected by clicking it.
struct SeriesInspectorView: View {
    let series: Tile
    /// Selects one of its seasons, by its tile's ID.
    let select: (String) -> Void
    @Environment(Library.self) private var library
    @Environment(\.play) private var play
    @State private var detail: TitleDetail?

    var body: some View {
        let seasons = library.seasons(of: series.key)
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                CoverImage(cover: series.cover, aspect: series.aspect, title: series.name, size: .large, fit: true)
                    .pageCover(aspect: 1)
                // The whole series' watched mark at its name's line's end, as
                // a season's marks are: a status that pressing toggles.
                PageHeading(series.name, lines: [[Library.seasonsCaption(seasons), series.year.map(String.init)].filter { $0?.isEmpty == false }.compactMap { $0 }.joined(separator: " · ")]) {
                    WatchedToggle(watched: series.watched) { library.markSeriesWatched(series, !series.watched) }
                        .help(series.watched ? "Mark the series as unwatched" : "Mark the series as watched")
                }
                if let detail {
                    HStack(spacing: 12) { SeriesPlayButtons(detail: detail, seasons: seasons) { play($0) } }
                        .controlSize(.large)
                    // A series' (no runtime, which a movie's facts give as
                    // its first item's).
                    let facts = detail.facts(season: 0)
                    if !facts.isEmpty { Text(facts).foregroundStyle(.secondary) }
                    if let description = detail.fields["description"] {
                        Text(description).textSelection(.enabled)
                    }
                }
                VStack(alignment: .leading, spacing: 0) {
                    Text("Seasons").font(.headline)
                        .padding(.bottom, 6)
                    ForEach(seasons) { season in
                        Button { select(season.id) } label: {
                            // Marked as its tile is: downloaded, on a list,
                            // and watched at its line's end, partway by a
                            // thin bar.
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(season.seasonName ?? "")
                                    Spacer()
                                    if library.downloadedTiles.contains(season.id) { DownloadedMark() }
                                    if library.isListed(season) { ListedMark() }
                                    if season.watched { WatchedMark() }
                                    Text("\(season.items) \(season.items == 1 ? "episode" : "episodes")")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                if season.started, !season.watched {
                                    ProgressView(value: season.progress).controlSize(.mini)
                                }
                            }
                            .padding(.vertical, 6)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        Divider()
                    }
                }
            }
            .padding(16)
        }
        .task(id: library.detailsRevision) {
            let read = await library.loadDetail(series.key)
            if !Task.isCancelled, read != detail { detail = read }
        }
    }
}

/// A version, part, or episode: played by its button, with its download's
/// mark, and its downloading and watched mark in its context menu.
private struct ItemRow: View {
    let item: TitleDetail.Item
    let detail: TitleDetail
    let quality: String?
    /// Its list's widest runtime, the width its own keeps, so the marks
    /// line up.
    let widest: String?
    let play: () -> Void
    @Environment(Library.self) private var library

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Button(action: play) {
                Image(systemName: "play.circle")
                    .font(.title3)
            }
            .buttonStyle(.borderless)
            .help("Play")
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    StandIn(text: item.name, item: item, quality: quality, detail: detail)
                        .lineLimit(item.season == nil ? nil : 1)
                    Spacer()
                    DownloadMark(key: "\(detail.key)/\(item.key)")
                    if item.watched { WatchedMark() }
                    RuntimeText(runtime: item.runtime, widest: widest).font(.caption).foregroundStyle(.secondary)
                }
                if item.inProgress, item.duration > 0 {
                    ProgressView(value: Double(item.position), total: Double(item.duration)).controlSize(.mini)
                }
                if let description = item.fields["description"] {
                    Text(description).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                }
            }
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .contextMenu {
            if DownloadMenuItems.shows([item], title: detail.key, library) {
                DownloadMenuItems(key: "\(detail.key)/\(item.key)", items: [item], title: detail.key)
                Divider()
            }
            Button(item.watched ? "Mark as Unwatched" : "Mark as Watched") {
                let key = "\(detail.key)/\(item.key)"
                if item.watched { library.markUnwatched([key]) } else { library.markWatched([key]) }
            }
        }
    }
}

/// Downloading a season to this Mac: which of its series' episodes
/// download as it's watched, a choice that changes only when a person picks
/// another; a gauge of how far they've come while any comes; and deleting
/// them (which sets the choice to Nothing, if it asks for any of them).
private struct DownloadControls: View {
    let detail: TitleDetail
    let items: [TitleDetail.Item]
    let season: Int
    @Environment(Library.self) private var library
    /// What each choice would come to, as of the last change to the library
    /// or its downloads.
    @State private var sizes: [Library.DownloadChoice: Library.DownloadSize] = [:]
    /// What the season's episodes asked for come to, for its gauge.
    @State private var requested: Library.DownloadSize?

    private static let counts = [1, 3, 10]

    var body: some View {
        seasonControls(season)
            .task(id: "\(library.revision) \(library.downloadedBytes) \(detail.key) \(season)") {
                sizes = library.downloadSizes(detail.key, choices: Self.counts.map(Library.DownloadChoice.next) + [.all])
                let asked = items.map { "\(detail.key)/\($0.key)" }.filter(library.isRequested)
                let each = asked.compactMap { library.downloadSizes($0, choices: [.own])[.own] }
                requested = .init(size: each.reduce(0) { $0 + $1.size }, needed: each.reduce(0) { $0 + $1.needed })
            }
    }

    /// Whether what isn't here yet fits in the space available for
    /// downloads.
    private func fits(_ size: Library.DownloadSize?) -> Bool {
        guard let size, let space = library.availableForDownloads else { return true }
        return size.needed <= space
    }

    /// A choice in the pop-up, with its size (all its files'), a warning
    /// symbol if what isn't here yet wouldn't fit, as the other download
    /// menus have it.
    private func choice(_ choice: Library.DownloadChoice) -> some View {
        let size = sizes[choice]
        let title = size.map { "\(Self.title(choice)) — \(bytes($0.size))" } ?? Self.title(choice)
        return Group {
            if fits(size) { Text(title) } else { Label(title, systemImage: "exclamationmark.triangle").labelStyle(.titleAndIcon) }
        }
        // Optional, as the selection is: nil is the Available line's.
        .tag(Optional(choice))
    }

    /// The trash button's help, dimmed: why it can't act.
    private static let nothingHelp = "Nothing downloaded or coming"

    @ViewBuilder
    private func seasonControls(_ season: Int) -> some View {
        let key = detail.key + String(format: "/e/s%02d", season)
        let keys = items.map { "\(detail.key)/\($0.key)" }
        let held = keys.filter(library.isDownloaded).count
        let chosen = library.downloadChoice(detail.key)
        let allHere = detail.items.allSatisfy(library.onDisk)
        // Whether any of this season's episodes the choice (or a person, one
        // by one) asks for hasn't come yet.
        let pending = keys.contains { library.isRequested($0) && !library.isDownloaded($0) }
        // One row, nothing in it coming or going: the gauge's place kept
        // while nothing comes, the trash button dimmed while nothing's here.
        HStack {
            // A pop-up, so the choice opens under the pointer, each with its
            // size, then the space available, said, not offered (a disabled
            // item, as the other download menus show text), its tag no
            // choice. A count chosen elsewhere (the core takes any).
            let other: Bool = if case .next(let n) = chosen { n > 0 && !Self.counts.contains(n) } else { false }
            Picker("Download", selection: Binding<Library.DownloadChoice?>(get: { chosen }, set: { if let picked = $0 { library.chooseDownloads(detail.key, picked) } })) {
                choice(.nothing)
                ForEach(Self.counts, id: \.self) { choice(.next($0)) }
                if other { choice(chosen) }
                Divider()
                choice(.all)
                if let space = library.availableForDownloads {
                    Divider()
                    Text("Available — \(bytes(space))")
                        .tag(Library.DownloadChoice?.none)
                        .selectionDisabled()
                }
            }
            // Narrower than its longest choice, if the inspector is: as
            // wide as that choice, it set the inspector's least width, which
            // grew with sizes and warnings, beyond the person's say.
            .frame(minWidth: 90)
            .layoutPriority(1)
            // Every episode in this Mac's own folders: nothing to download
            // (a choice made already can still be put back to Nothing).
            .disabled(allHere && chosen == .nothing)
            .help(allHere ? "Every episode is already on this Mac, in its folders" : "Episodes to download as you watch")
            DownloadGauge(value: library.downloadProgress(keys, of: requested))
                .opacity(pending ? 1 : 0)
            Spacer()
            showInFinder
            // Canceling what's coming, as nothing's here yet (episodes
            // waiting for a drive, say); else deleting what's here, and
            // canceling the rest.
            let canceling = held == 0
            Button(canceling ? (season == 0 ? "Cancel Specials' Downloads" : "Cancel Season's Downloads") : (season == 0 ? "Delete Specials' Downloads" : "Delete Season's Downloads"), systemImage: "trash") {
                if canceling { library.removeDownload(key) } else { library.deleteDownload(key) }
            }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .disabled(held == 0 && !pending)
                .help(held == 0 && !pending ? Self.nothingHelp : canceling ? "Stop downloading the season's episodes" + (chosen == .nothing ? "" : "; Download becomes Nothing") : (library.onlyCopies(key) > 0 ? "Delete the season's downloads: some are the only copies" : "Delete the season's downloads") + (keys.contains { library.isRequested($0) && library.isDownloaded($0) } && chosen != .nothing ? "; Download becomes Nothing" : ""))
        }
    }

    /// Beside the season's trash button: Show in Finder, what of it is on
    /// this Mac (downloaded, or in its folders), else Open in Browser, a
    /// server's listing of it; dimmed while nothing holds it. Its context
    /// menu, every place that does.
    private var showInFinder: some View {
        let files = items.compactMap(library.fileHere)
        let server = library.places(items).first { !$0.inFinder }
        let title = files.isEmpty && server != nil ? "Open in Browser" : "Show in Finder"
        return Button(title, systemImage: files.isEmpty && server != nil ? "safari" : "folder") {
            if files.isEmpty { server?.open() } else { NSWorkspace.shared.activateFileViewerSelecting(files) }
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .disabled(files.isEmpty && server == nil)
        .help(title)
        .contextMenu { PlaceItems(items: items) }
    }

    /// A choice of episodes, as the menu says it: short, read after its
    /// label ("Download Next 3").
    private static func title(_ choice: Library.DownloadChoice) -> String {
        switch choice {
        case .own, .next(0): "Nothing"
        case .next(1): "Next"
        case .next(let n): "Next \(n)"
        case .all: "All"
        }
    }
}

/// A movie's download (the version Play plays, all its parts; see
/// `TitleDetail.downloadTarget`), FreightKit's round `PageDownload` among
/// its name's marks: Download (orange if what isn't here yet wouldn't fit,
/// its help naming the version and the quality, if not the one picked),
/// another quality by Control-click; a ring as it waits and comes,
/// stopping it; Downloaded; or Already on this Mac. Its size is the
/// details line's; Show in Finder and Delete Download, its ⋯'s
/// (`MovieMenu`); keeping it, the tile's context menu's.
private struct MovieDownload: View {
    let detail: TitleDetail
    let target: (key: String, items: [TitleDetail.Item], name: String)
    let quality: String?
    let size: Library.DownloadSize?
    @Environment(Library.self) private var library

    var body: some View {
        let key = target.key
        let keys = target.items.map { "\(detail.key)/\($0.key)" }
        // In this Mac's own folders, on its own disks: nothing to download.
        let here = target.items.allSatisfy(library.onDisk)
        let held = keys.allSatisfy(library.isDownloaded)
        let coming = !held && keys.contains(where: library.isWanted)
        let progress = library.downloadProgress(keys, of: size)
        let status: DownloadStatus = held ? .held : here ? .onDisk : coming ? .coming(progress: progress, here: size.map { Int64(Double($0.size) * progress) }) : .available
        // Of several versions, the one it downloads, by name; the quality it
        // comes in, if not the one picked, as the rows say it.
        let standIn = target.items.first.flatMap { Playback.standIn($0, for: quality, in: detail) }.map { "(\($0.short))" }
        let name = [detail.items.count > 1 ? target.name : nil, standIn].compactMap { $0 }.joined(separator: " ")
        let fits = size.map { s in library.availableForDownloads.map { s.needed <= $0 } ?? true } ?? true
        PageDownload(status: status, fits: fits, name: name.isEmpty ? nil : name,
                     help: fits ? nil : library.availableForDownloads.map { "More than the \(bytes($0)) available for downloads" },
                     download: { library.download(key, quality: quality) }, cancel: { library.removeDownload(key) }) {
            DownloadSection(key: key, items: target.items)
        }
    }
}

/// A movie's ⋯, at its details' right edge, as Phonotheque's book page has
/// one: every place that holds it (its download, its folders in Finder, a
/// server's listing in the browser), then Delete Download once it's here
/// (Delete Only Copy…, asking first); each only where it can act, as a
/// context menu's. Dimmed, saying why, with nothing in it.
private struct MovieMenu: View {
    let detail: TitleDetail
    let items: [TitleDetail.Item]
    @Environment(Library.self) private var library

    var body: some View {
        let target = detail.downloadTarget
        let held = target.map { $0.items.map { "\(detail.key)/\($0.key)" }.allSatisfy(library.isDownloaded) } ?? false
        let places = !library.places(items).isEmpty
        Menu {
            PlaceItems(items: items)
            if let target, held {
                if places { Divider() }
                Button(library.onlyCopies(target.key) > 0 ? "Delete Only Copy…" : "Delete Download") { library.deleteDownload(target.key) }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .foregroundStyle(.secondary)
        .disabled(!places && !held)
        .help(!places && !held ? "Nothing holds it now" : "More")
        .accessibilityLabel("More")
    }
}

/// An item's name, and if it lacks the chosen quality, the one it plays
/// instead, dimmed: "Standard (720p Very Fast)".
private struct StandIn: View {
    let text: String
    let item: TitleDetail.Item
    let quality: String?
    let detail: TitleDetail

    var body: some View {
        if let q = Playback.standIn(item, for: quality, in: detail) {
            // Its spaces unbreaking, so it wraps whole, if at all.
            Text(text) + Text(" (\(q.short.replacingOccurrences(of: " ", with: "\u{00A0}")))").foregroundStyle(.secondary)
        } else {
            Text(text)
        }
    }
}

/// Beside an episode: downloaded, or downloading.
private struct DownloadMark: View {
    let key: String
    @Environment(Library.self) private var library

    var body: some View {
        if library.isDownloaded(key) {
            DownloadedMark()
        } else if library.isWanted(key) {
            DownloadGauge(value: library.downloadProgress(key))
        }
    }
}

/// A download, in a context menu (a row's, or a movie's tile's): `key`,
/// downloading `items` of the title `title`; only what can act now, as a
/// context menu hides the rest.
struct DownloadMenuItems: View {
    let key: String
    let items: [TitleDetail.Item]
    let title: String
    @Environment(Library.self) private var library

    /// Whether it has any item, so a divider after it is wanted.
    static func shows(_ items: [TitleDetail.Item], title: String, _ library: Library) -> Bool {
        !library.places(items).isEmpty || downloaded(items, title: title, library) || library.offersDownload(items)
    }

    /// Whether every item's downloaded, so Delete Download is offered.
    private static func downloaded(_ items: [TitleDetail.Item], title: String, _ library: Library) -> Bool {
        items.map { "\(title)/\($0.key)" }.allSatisfy(library.isDownloaded)
    }

    var body: some View {
        // Every place that holds it, flat, under what opening it does.
        PlaceItems(items: items)
        let downloaded = Self.downloaded(items, title: title, library)
        if !library.places(items).isEmpty, downloaded || library.offersDownload(items) { Divider() }
        if downloaded {
            Button(library.onlyCopies(key) > 0 ? "Delete Only Copy…" : "Delete Download") { library.deleteDownload(key) }
        } else {
            // A quality waiting is canceled where it was chosen.
            DownloadSection(key: key, items: items)
        }
    }
}

/// Downloading, in a menu: under a heading, each quality the items have,
/// by its short name, with what its files come to (a warning symbol for one
/// whose files not here yet wouldn't fit, as menus can't be colored), then
/// the space available. One whose copies are all unavailable (a drive
/// unplugged) may still be chosen, to come when it's back, as a clock says.
/// One chosen and still coming is, in its place, its Cancel; choosing
/// another (one that's there) takes its place. One in this Mac's own
/// folders isn't offered, as a context menu hides what it can't do; none
/// at all, nothing shows.
struct DownloadSection: View {
    let key: String
    let items: [TitleDetail.Item]
    @Environment(Library.self) private var library

    var body: some View {
        let space = library.availableForDownloads
        if library.offersDownload(items) {
        Section("Download") {
            ForEach(QualityChoice.labels(items).filter { !library.onDisk(items, quality: $0) }, id: \.self) { label in
                let qualities = items.compactMap { $0.qualities.first { $0.label == label } }
                let size = qualities.reduce(0) { $0 + ($1.copies.first?.size ?? 0) }
                let short = qualities.first?.short ?? label
                // What isn't here yet, as the inspector's Download weighs it.
                let needed = library.downloadSizes(key, choices: [.own], quality: label)[.own]?.needed ?? size
                let fits = space.map { needed <= $0 } ?? true
                // Every copy unavailable (a drive unplugged): still chosen,
                // to come when it's back, as said.
                let away = qualities.allSatisfy { $0.copies.allSatisfy(\.unavailable) } ? qualities.first?.copies.first.map { library.sourceName($0.source) } : nil
                if library.wantedQualities(key).contains(label) {
                    Button("Cancel \(short) Download" + (away.map { " (waiting for \($0))" } ?? ""), systemImage: "xmark.circle") {
                        library.removeDownload(key)
                    }
                } else {
                    let title = "\(short) — \(bytes(size))" + (away.map { ", when \($0) is back" } ?? "")
                    Button(title, systemImage: away != nil ? "clock" : fits ? "arrow.down.circle" : "exclamationmark.triangle") {
                        library.download(key, quality: label)
                    }
                }
            }
            // Said, not offered: a menu shows text as a dimmed item.
            if let space {
                Text("Available — \(bytes(space))")
            }
        }
        .labelStyle(.titleAndIcon)
        }
    }
}

extension Library {
    /// Whether every item of a quality is in this Mac's own folders, on its
    /// own disks: nothing to download (the core plans none).
    func onDisk(_ items: [TitleDetail.Item], quality label: String) -> Bool {
        let qualities = items.compactMap { $0.qualities.first { $0.label == label } }
        return qualities.count == items.count && qualities.allSatisfy { $0.copies.contains(where: onDisk) }
    }

    /// Whether any quality of `items` has something to download.
    func offersDownload(_ items: [TitleDetail.Item]) -> Bool {
        !QualityChoice.labels(items).allSatisfy { onDisk(items, quality: $0) }
    }
}

/// A size, as Finder gives it ("4.2 GB").
private func bytes(_ n: Int) -> String { ByteCount.string(n) }

/// Where a title's files are: its download, then each quality's sources,
/// a folder on this Mac (shown in Finder) or a server (its folder's
/// listing, in the browser), so none needs finding by hand.
struct Place: Identifiable {
    let id: String
    let title: String
    let symbol: String
    /// Shown in Finder, else opened in the browser.
    let inFinder: Bool
    let open: () -> Void
}

extension Library {
    func places(_ items: [TitleDetail.Item]) -> [Place] {
        var out: [Place] = []
        let copies = items.flatMap { $0.qualities.flatMap(\.copies) }
        let downloaded = copies.compactMap(Playback.downloaded).compactMap { URL(string: $0.url) }
        if !downloaded.isEmpty {
            out.append(.init(id: "download", title: "Download", symbol: "arrow.down.circle", inFinder: true) { NSWorkspace.shared.activateFileViewerSelecting(downloaded) })
        }
        // By quality, then source.
        var order: [String] = []
        var groups: [String: (short: String, source: Source, copies: [TitleDetail.Copy])] = [:]
        for item in items {
            for quality in item.qualities {
                for copy in quality.copies where !copy.unavailable {
                    guard let source = sources.first(where: { $0.id == copy.source }), !source.managed else { continue }
                    let key = "\(quality.label)|\(source.id)"
                    if groups[key] == nil {
                        order.append(key)
                        groups[key] = (quality.short, source, [])
                    }
                    groups[key]!.copies.append(copy)
                }
            }
        }
        // Highest resolution first, as the picker lists them.
        let ranked = QualityChoice.labels(items)
        let rank = { (key: String) in ranked.firstIndex(of: String(key.prefix { $0 != "|" })) ?? ranked.count }
        for key in order.enumerated().sorted(by: { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }).map(\.element) {
            guard let g = groups[key] else { continue }
            if let folder = folder(of: g.source) {
                guard !unavailableFolders.contains(folder.prefix) else { continue }
                let files = g.copies.compactMap { Library.file(of: $0, in: folder, at: g.source) }
                out.append(.init(id: key, title: "\(g.short) — \(folder.name)", symbol: "folder", inFinder: true) { NSWorkspace.shared.activateFileViewerSelecting(files) })
            } else if let listing = Self.listing(of: g.copies[0].url) {
                out.append(.init(id: key, title: "\(g.short) — \(g.source.displayName)", symbol: "safari", inFinder: false) { NSWorkspace.shared.open(listing) })
            }
        }
        return out
    }

    /// The folder's listing a copy's URL is in, without its query (a
    /// device's folder's token, `?ferry=`, not for a browser) or fragment.
    static func listing(of copy: String) -> URL? {
        guard let url = URL(web: copy)?.deletingLastPathComponent(),
              var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        parts.query = nil
        parts.fragment = nil
        return parts.url
    }
}

/// A menu's items for a title's places (see `Library.places`), under what
/// opening them does, so a server's isn't taken for a folder's.
struct PlaceItems: View {
    let items: [TitleDetail.Item]
    @Environment(Library.self) private var library

    var body: some View {
        let places = library.places(items)
        let here = places.filter(\.inFinder)
        let servers = places.filter { !$0.inFinder }
        if !here.isEmpty {
            Section("Show in Finder") { buttons(here) }
        }
        if !servers.isEmpty {
            Section("Open in Browser") { buttons(servers) }
        }
    }

    /// With their symbols, which macOS's menus leave out unless asked.
    private func buttons(_ places: [Place]) -> some View {
        ForEach(places) { place in
            Button(place.title, systemImage: place.symbol, action: place.open)
                .labelStyle(.titleAndIcon)
        }
    }
}
extension View {
    /// Confirms deleting downloads that hold only copies (`deleting`), in
    /// this window if it was the one in front when they were asked for, so
    /// the inspector and Settings › Downloads, each of which may ask, ask
    /// once between them.
    func confirmsDeletingDownloads() -> some View {
        modifier(ConfirmsDeletingDownloads())
    }
}

private struct ConfirmsDeletingDownloads: ViewModifier {
    @Environment(Library.self) private var library
    @Environment(\.appearsActive) private var active
    /// What this window asks about, of `deleting`.
    @State private var asking: String?

    func body(content: Content) -> some View {
        content
            .onChange(of: library.deleting) { _, key in
                if key == nil || active { asking = key }
            }
            .confirmationDialog(
                title,
                isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil; library.deleting = nil } }),
                presenting: asking
            ) { key in
                Button("Delete", role: .destructive) { library.removeDownload(key) }
                Button("Cancel", role: .cancel) {}
            } message: { key in
                Text(library.onlyCopies(key) == 1
                    ? "This Mac holds the only copy: no source has another, so once it's deleted, it's gone from the library, on every device."
                    : "This Mac holds the only copies of \(library.onlyCopies(key)) of them: no source has others, so once they're deleted, they're gone from the library, on every device.")
            }
    }

    private var title: String {
        guard let key = asking else { return "" }
        let n = library.onlyCopies(key)
        return n == 1 ? "Delete the only copy?" : "Delete \(n) only copies?"
    }
}
#endif
