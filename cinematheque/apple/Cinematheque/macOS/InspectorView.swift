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
    /// What a season's choices come to, and what its episodes asked for do,
    /// as of the last change to the library or its downloads.
    @State private var seasonSizes = SeasonSizes()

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
                    if let season = tile.season, let summary = detail.seasonSummaries[season] { SummaryRows(summary: summary) }
                }
            }
            .padding(16)
        }
        .pageCoverWidth(inset: 32)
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
            if let detail, let season = tile.season { seasonSizes = SeasonSizes(library, detail: detail, items: Playback.items(detail, season: season)) }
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
                } else if tile.season != nil {
                    SeasonDownload(detail: detail, items: Playback.items(detail, season: tile.season), season: tile.season ?? 0, sizes: seasonSizes)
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
        }
    }

    private func progress(_ item: TitleDetail.Item, key: String) -> some View {
        HStack {
            ProgressView(value: Double(item.position), total: Double(item.duration))
            Text((Runtime.format(item.duration - item.position) ?? "") + " left")
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .fixedSize()
        }
    }

    /// Its facts; a movie's, its download's size last (what downloading
    /// fetches, or has); a season's, its series' choice of episodes, in
    /// words, and what it comes to; its ⋯ at their right edge, and why it
    /// can't download beneath.
    @ViewBuilder
    private func metadata(_ detail: TitleDetail) -> some View {
        let facts = detail.factList(season: tile.season)
        let items = Playback.items(detail, season: tile.season)
        if tile.season != nil {
            let chosen = library.downloadChoice(detail.key)
            let size = seasonSizes.choices[chosen]
            HStack {
                FactsLine(facts: facts, more: [SeasonDownload.said(chosen), chosen == .nothing ? nil : size.map { bytes($0.size) }])
                if let rating = detail.rating { RatingBadge(rating) }
                Spacer()
                FactsMenu(items: items, title: detail.key)
            }
            if chosen != .nothing, let size, let space = library.availableForDownloads, size.needed > space {
                DownloadProblem("Not enough space to download: \(bytes(space)) available for downloads")
            }
        } else {
            HStack {
                FactsLine(facts: facts, more: [movieSize.map { bytes($0.size) }])
                if let rating = detail.rating { RatingBadge(rating) }
                Spacer()
                FactsMenu(items: items, title: detail.key)
            }
            if let target = detail.downloadTarget, let size = movieSize, let space = library.availableForDownloads, size.needed > space,
               !target.items.allSatisfy(library.onDisk), !target.items.map({ "\(detail.key)/\($0.key)" }).contains(where: library.isWanted) {
                DownloadProblem("Not enough space to download: \(bytes(space)) available for downloads")
            }
        }
        if tile.season == nil, let description = detail.summary {
            Text(description).textSelection(.enabled)
        }
        if tile.season == nil { CreditRows(credits: detail.credits + detail.tracks) }
    }

    /// A season's episodes, each playing on through the series, or a
    /// movie's versions (e.g., a director's cut), each alone.
    private func itemList(_ detail: TitleDetail) -> some View {
        let items = Playback.items(detail, season: tile.season)
        let episodes = tile.season != nil
        return VStack(alignment: .leading, spacing: 0) {
            Text(episodes ? "Episodes" : "Versions").font(.headline)
                .padding(.bottom, 6)
            ForEach(items) { item in
                ItemRow(item: item, detail: detail, quality: quality, widest: items.widestRuntime) {
                    if let request = Playback.request(detail, item: item, quality: quality) { play(request) }
                }
                Divider()
            }
        }
    }

    /// The quality to play and download, by its short name, in a row of its
    /// own above Play; its full name, as its sources give it, is its help.
    /// Of one quality, it's said, not offered, so a title still says what
    /// it plays in. Where the inspector's narrow, the picker gives up its
    /// label, then its name is cut short.
    @ViewBuilder
    private func qualityPicker(_ items: [TitleDetail.Item]) -> some View {
        let labels = QualityChoice.labels(items)
        if labels.count == 1, let label = labels.first {
            let short = QualityChoice.shortNames(labels, in: items)[label] ?? label
            ViewThatFits(in: .horizontal) {
                LabeledContent("Quality", value: short).fixedSize()
                Text(short).lineLimit(1)
            }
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
                picker.labelsHidden()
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
                    let facts = detail.factList(season: 0)
                    if !facts.isEmpty || detail.rating != nil {
                        HStack {
                            FactsLine(facts: facts)
                            if let rating = detail.rating { RatingBadge(rating) }
                        }
                    }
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
                            // thin bar; its name cut short before its
                            // count.
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    OneLine(season.seasonName ?? "")
                                    Spacer()
                                    if library.downloadedTiles.contains(season.id) { DownloadedMark() }
                                    if library.isListed(season) { ListedMark() }
                                    if season.watched { WatchedMark() }
                                    Text("\(season.items) \(season.items == 1 ? "episode" : "episodes")")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .fixedSize()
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
                if let summary = detail?.seriesSummary { SummaryRows(summary: summary) }
            }
            .padding(16)
        }
        .pageCoverWidth(inset: 32)
        .task(id: library.detailsRevision) {
            let read = await library.loadDetail(series.key)
            if !Task.isCancelled, read != detail { detail = read }
        }
    }
}

/// A movie's credits under its description, then its audio and subtitle
/// tracks, as the TV app's Information lists them: each role's label in
/// secondary text (none if empty), then its names (or tracks), every one,
/// a line each, labels and names on one leading edge, so a name has the
/// inspector's whole width, cut short with "…" only if wider; each name a
/// link searching for it (`SearchLink`); a fact (a series' or season's, a gap)
/// wrapped. A series' crew's episodes are a column at the trailing edge,
/// as a Finder list's Size: bare numbers, whole, its unit named once at
/// the label's line's end, each read aloud with the name ("Ken Okada, 107 episodes"). Under a `heading`, as a
/// series' and a season's blocks are, a `note` in secondary text under
/// it; nothing for a role it doesn't name.
private struct CreditRows: View {
    let credits: [Credit]
    var heading: String?
    var note: String?

    var body: some View {
        if !credits.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                if let heading { Text(heading).font(.headline) }
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(credits) { credit in
                        VStack(alignment: .leading, spacing: 2) {
                            if !credit.label.isEmpty {
                                HStack {
                                    Text(credit.label)
                                    Spacer()
                                    if !credit.counts.isEmpty { Text(SeriesSummary.countsHeading).fixedSize() }
                                }
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.secondary)
                            }
                            ForEach(Array(credit.names.enumerated()), id: \.offset) { i, name in
                                HStack(spacing: 8) {
                                    if let term = credit.terms.indices.contains(i) ? credit.terms[i] : nil {
                                        SearchLink(name, term: term)
                                    } else {
                                        // A fact, wrapped: cut, it hid "(from 9 of 15)".
                                        Text(name).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                                    }
                                    if let count = credit.counts.indices.contains(i) ? credit.counts[i] : nil {
                                        Spacer(minLength: 0)
                                        Text(count.formatted())
                                            .monospacedDigit()
                                            .foregroundStyle(.secondary)
                                            .fixedSize()
                                            .help(SeriesSummary.episodes(count))
                                            .accessibilityLabel(SeriesSummary.episodes(count))
                                    }
                                }
                                .accessibilityElement(children: .combine)
                            }
                        }
                    }
                }
                if let note { Text(note).foregroundStyle(.secondary) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// A series' whole below its seasons, or a season's below its episodes,
/// as the TV app's show page ends: its facts (years, counts, running
/// time), under no heading; its size in each quality;
/// Gaps, episodes missing by number, if any; and Cast & Crew
/// (`SeriesSummary`, worded as it's read).
private struct SummaryRows: View {
    let summary: SeriesSummary

    var body: some View {
        CreditRows(credits: summary.information)
        if !summary.sizes.isEmpty {
            // As the crew's rows: "Quality" leading and the size column's
            // heading, naming its unit, trailing; one unit and precision down
            // it, so sizes line up on the decimal point; a quality some
            // episodes lack says how many hold it.
            let column = ByteColumn(largest: summary.sizes.map(\.size).max() ?? 0)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text("Quality")
                    Spacer()
                    Text(column.heading).fixedSize()
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                ForEach(summary.sizes, id: \.label) { size in
                    let partial = size.episodes < summary.held
                    HStack(spacing: 8) {
                        OneLine(Text(size.short) + Text(partial ? " (\(size.episodes) of \(summary.held))" : "").foregroundStyle(.secondary),
                                whole: size.short)
                        Spacer(minLength: 0)
                        Text(column.shown(size.size)).monospacedDigit().fixedSize()
                    }
                    .help(partial ? "\(size.short): \(size.episodes) of \(summary.held) episodes" : size.short)
                    .accessibilityElement(children: .combine)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        if !summary.gaps.isEmpty {
            CreditRows(credits: [Credit(field: "gaps", names: summary.gaps, label: "")], heading: "Gaps")
        }
        CreditRows(credits: summary.castAndCrew, heading: "Cast & Crew", note: summary.castNote)
    }
}

/// A title's facts on one line, in secondary text ("Drama · 2013 · HBO ·
/// 1h 49m", then `more`, a download's choice and size), its genre and
/// network links (`SearchLink`); narrow, the links are cut short with "…"
/// first, then the rest.
private struct FactsLine: View {
    let facts: [(text: String, search: String?)]
    var more: [String?] = []

    var body: some View {
        let parts = facts + more.compactMap { $0 }.filter { !$0.isEmpty }.map { ($0, String?.none) }
        HStack(spacing: 0) {
            ForEach(Array(parts.enumerated()), id: \.offset) { i, part in
                if i > 0 { Text(" · ").foregroundStyle(.secondary).fixedSize() }
                if let term = part.1 {
                    SearchLink(part.0, term: term)
                } else {
                    Text(part.0).foregroundStyle(.secondary).lineLimit(1).layoutPriority(1)
                }
            }
        }
        .help(parts.map(\.0).joined(separator: " · "))
    }
}

/// A detail (a credit's name, a genre, a network) as a link searching the
/// library for it, as the window that shows it does (`searchLibrary`): in
/// the link color, underlined under the pointer, which points; reached by
/// Tab with keyboard navigation on; its context menu Search for “…” and
/// Copy. On one line, cut short with "…" where narrow.
struct SearchLink: View {
    let label: String
    /// What it searches for: its label, or a term (`year:1979`).
    let term: String
    @Environment(\.searchLibrary) private var search
    @State private var hovering = false

    init(_ label: String, term: String? = nil) {
        self.label = label
        self.term = term ?? label
    }

    var body: some View {
        Button { search?(term) } label: {
            Text(label).underline(hovering).lineLimit(1)
        }
        .buttonStyle(.link)
        .pointerStyle(.link)
        .onHover { hovering = $0 }
        .disabled(search == nil)
        .help("Search for \(term)")
        .contextMenu {
            Button("Search for “\(term)”") { search?(term) }
            Button("Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(label, forType: .string)
            }
        }
    }
}

/// Searches the library window for a detail, from its inspector: compared
/// by the window and shelf it's for, as a closure can't be, so the views
/// reading it aren't redrawn on every update (as `WindowAction`).
struct SearchAction: Equatable {
    let window: UUID
    let series: Bool
    let perform: (String) -> Void

    func callAsFunction(_ term: String) { perform(term) }

    static func == (a: SearchAction, b: SearchAction) -> Bool { a.window == b.window && a.series == b.series }
}

extension EnvironmentValues {
    @Entry var searchLibrary: SearchAction? = nil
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
                // Its name cut short before its runtime, whose column
                // stays whole.
                HStack {
                    StandIn(text: item.name, item: item, quality: quality, detail: detail)
                    Spacer()
                    DownloadMark(key: "\(detail.key)/\(item.key)")
                    if item.watched { WatchedMark() }
                    RuntimeText(runtime: item.runtime, widest: widest).font(.caption).foregroundStyle(.secondary).fixedSize()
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

/// What a season's download choices come to (the series' choice of
/// episodes: next N or all), and what its episodes asked for do, for its
/// ring.
private struct SeasonSizes: Equatable {
    var choices: [Library.DownloadChoice: Library.DownloadSize] = [:]
    var requested: Library.DownloadSize?

    init() {}

    @MainActor init(_ library: Library, detail: TitleDetail, items: [TitleDetail.Item]) {
        let chosen = library.downloadChoice(detail.key)
        choices = library.downloadSizes(detail.key, choices: SeasonDownload.choices(chosen).filter { $0 != .nothing })
        let each = items.map { "\(detail.key)/\($0.key)" }.filter(library.isRequested).compactMap { library.downloadSizes($0, choices: [.own])[.own] }
        requested = .init(size: each.reduce(0) { $0 + $1.size }, needed: each.reduce(0) { $0 + $1.needed })
    }
}

/// A season's download, FreightKit's `PageDownloadChooser` among its name's
/// marks: which of its series' episodes download as it's watched, a choice
/// that changes only when a person picks another. Its face an arrow while
/// nothing's chosen or here; a ring spinning while chosen episodes wait,
/// filling as they come (their bytes, all told); a filled arrow once all
/// that's chosen is here; dimmed, every episode in this Mac's folders.
/// Pressing it opens the choices (Nothing, Next, Next 3, Next 10, All), each
/// with its size, the one chosen checked, a warning symbol on one that
/// wouldn't fit; then Delete Season's Downloads once any is here (deleting
/// what's coming too, and setting the series' choice to Nothing if it asks
/// for any; asking first for only copies), or Cancel Season's Downloads
/// while all that's asked for is still coming; then the space available.
/// Nothing stops what's coming and keeps what's here. The choice in words
/// and its size are the facts'; Show in Finder, the ⋯'s (`FactsMenu`).
private struct SeasonDownload: View {
    let detail: TitleDetail
    let items: [TitleDetail.Item]
    let season: Int
    let sizes: SeasonSizes
    @Environment(Library.self) private var library
    @Environment(WindowRequests.self) private var requests

    private static let counts = [1, 3, 10]

    /// The choices offered, in order, with `chosen` if it's a count chosen
    /// elsewhere (the core takes any).
    static func choices(_ chosen: Library.DownloadChoice) -> [Library.DownloadChoice] {
        let other: Bool = if case .next(let n) = chosen { n > 0 && !counts.contains(n) } else { false }
        return [.nothing] + counts.map(Library.DownloadChoice.next) + (other ? [chosen] : []) + [.all]
    }

    var body: some View {
        let keys = items.map { "\(detail.key)/\($0.key)" }
        let chosen = library.downloadChoice(detail.key)
        // Whether any of its episodes the choice (or a person, one by one)
        // asks for hasn't come yet.
        let pending = keys.contains { library.isRequested($0) && !library.isDownloaded($0) }
        let progress = library.downloadProgress(keys, of: sizes.requested)
        let status: DownloadStatus = pending ? .coming(progress: progress, here: sizes.requested.map { Int64(Double($0.size) * progress) })
            : keys.contains(where: library.isDownloaded) ? .held : items.allSatisfy(library.onDisk) ? .onDisk : .available
        let space = library.availableForDownloads
        let key = ItemKey.download(title: detail.key, season: season)
        let whose = season == 0 ? "Specials'" : "Season's"
        let held = keys.contains(where: library.isDownloaded)
        let actions: [DownloadAction] = held ? [DownloadAction("Delete \(whose) Downloads" + (library.onlyCopies(key) > 0 ? "…" : "")) { library.deleteDownload(key, asking: requests) }]
            : pending ? [DownloadAction("Cancel \(whose) Downloads") { library.removeDownload(key) }] : []
        PageDownloadChooser(status: status, prompt: "Choose episodes to download", options: Self.choices(chosen).map { choice in
            let size = choice == .nothing ? nil : sizes.choices[choice]
            return DownloadOption(size.map { "\(Self.title(choice)) — \(bytes($0.size))" } ?? Self.title(choice), chosen: choice == chosen,
                                  fits: size.map { s in space.map { s.needed <= $0 } ?? true } ?? true, separated: choice == .all) {
                library.chooseDownloads(detail.key, choice)
            }
        }, actions: actions, note: space.map { "Available — \(bytes($0))" })
        // Every episode in this Mac's own folders: nothing to download (a
        // choice made already can still be put back to Nothing).
        .disabled(detail.items.allSatisfy(library.onDisk) && chosen == .nothing)
    }

    /// A choice, as the menu says it.
    private static func title(_ choice: Library.DownloadChoice) -> String {
        switch choice {
        case .own, .next(0): "Nothing"
        case .next(1): "Next"
        case .next(let n): "Next \(n)"
        case .all: "All"
        }
    }

    /// A choice, as the facts say it, as the menu does, short enough that
    /// they fit on one line at the inspector's least width ("Next 3");
    /// Nothing, unsaid.
    static func said(_ choice: Library.DownloadChoice) -> String? {
        switch choice {
        case .own, .next(0): nil
        default: title(choice)
        }
    }
}

/// A movie's download (the version Play plays, all its parts; see
/// `TitleDetail.downloadTarget`), FreightKit's round `PageDownload` among
/// its name's marks: Download (orange if what isn't here yet wouldn't fit,
/// its help naming the version and the quality, if not the one picked),
/// another quality by Control-click; a ring as it waits and comes,
/// stopping it; Downloaded, opening Delete Download (Delete Only Copy…,
/// asking first); or Already on this Mac. Its size is the details line's;
/// Show in Finder, its ⋯'s (`FactsMenu`); keeping it, the tile's context
/// menu's.
private struct MovieDownload: View {
    let detail: TitleDetail
    let target: (key: String, items: [TitleDetail.Item], name: String)
    let quality: String?
    let size: Library.DownloadSize?
    @Environment(Library.self) private var library
    @Environment(WindowRequests.self) private var requests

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
                     download: { library.download(key, quality: quality) }, cancel: { library.removeDownload(key) },
                     delete: DownloadAction(library.onlyCopies(key) > 0 ? "Delete Only Copy…" : "Delete Download") { library.deleteDownload(key, asking: requests) }) {
            DownloadSection(key: key, items: target.items)
        }
    }
}

/// A title's ⋯, at its facts' right edge: every place that holds it (its
/// download, its folders in Finder, a server's listing in the browser),
/// each only where it can act, as a context menu's. Dimmed, saying why,
/// with nothing in it.
private struct FactsMenu: View {
    let items: [TitleDetail.Item]
    let title: String
    @Environment(Library.self) private var library

    var body: some View {
        let places = !library.places(items, title: title).isEmpty
        Menu {
            PlaceItems(items: items, title: title)
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .foregroundStyle(.secondary)
        .disabled(!places)
        .help(places ? "More" : "Nothing holds it now")
        .accessibilityLabel("More")
    }
}

/// An item's name, and if it lacks the chosen quality, the one it plays
/// instead, dimmed: "Standard (720p Very Fast)"; on one line (`OneLine`).
private struct StandIn: View {
    let text: String
    let item: TitleDetail.Item
    let quality: String?
    let detail: TitleDetail

    var body: some View {
        if let q = Playback.standIn(item, for: quality, in: detail) {
            OneLine(Text(text) + Text(" (\(q.short))").foregroundStyle(.secondary), whole: "\(text) (\(q.short))")
        } else {
            OneLine(text)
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
    @Environment(WindowRequests.self) private var requests

    /// Whether it has any item, so a divider after it is wanted.
    static func shows(_ items: [TitleDetail.Item], title: String, _ library: Library) -> Bool {
        !library.places(items, title: title).isEmpty || downloaded(items, title: title, library) || library.offersDownload(items)
    }

    /// Whether every item's downloaded, so Delete Download is offered.
    private static func downloaded(_ items: [TitleDetail.Item], title: String, _ library: Library) -> Bool {
        items.map { "\(title)/\($0.key)" }.allSatisfy(library.isDownloaded)
    }

    var body: some View {
        // Every place that holds it, flat, under what opening it does.
        PlaceItems(items: items, title: title)
        let downloaded = Self.downloaded(items, title: title, library)
        if !library.places(items, title: title).isEmpty, downloaded || library.offersDownload(items) { Divider() }
        if downloaded {
            Button(library.onlyCopies(key) > 0 ? "Delete Only Copy…" : "Delete Download") { library.deleteDownload(key, asking: requests) }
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
    /// `items` of the title `title`.
    func places(_ items: [TitleDetail.Item], title: String) -> [Place] {
        var out: [Place] = []
        let copies = items.flatMap { $0.qualities.flatMap(\.copies) }
        // Its download by this Mac's own records, as it plays and marks
        // from them (read as a file comes, so here at once), then by the
        // shared record's copies; each file that's there, once.
        let keys = Set(items.map { "\(title)/\($0.key)" })
        let own = downloads.flatMap { d in d.dir.map { dir in d.files.filter { keys.contains($0.item) }.compactMap { URL(fileURLWithPath: dir).within($0.path) } } } ?? []
        var seen = Set<String>()
        let downloaded = (own + copies.compactMap(Playback.downloaded).compactMap { URL(string: $0.url) })
            .filter { FileManager.default.fileExists(atPath: $0.path) && seen.insert($0.standardizedFileURL.path).inserted }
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

    /// The folder's listing a copy's URL is in, without its query or
    /// fragment.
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
    let title: String
    @Environment(Library.self) private var library

    var body: some View {
        let places = library.places(items, title: title)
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
    /// Confirms deleting downloads that hold only copies, as the window
    /// asks (`WindowRequests.deletingDownloads`): in the library window's
    /// inspector, and in Settings › Downloads, each its window's.
    func confirmsDeletingDownloads() -> some View {
        modifier(ConfirmsDeletingDownloads())
    }
}

private struct ConfirmsDeletingDownloads: ViewModifier {
    @Environment(Library.self) private var library
    @Environment(WindowRequests.self) private var requests

    func body(content: Content) -> some View {
        content
            .confirmationDialog(
                title,
                isPresented: Binding(get: { requests.deletingDownloads != nil }, set: { if !$0 { requests.deletingDownloads = nil } }),
                presenting: requests.deletingDownloads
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
        guard let key = requests.deletingDownloads else { return "" }
        let n = library.onlyCopies(key)
        return n == 1 ? "Delete the only copy?" : "Delete \(n) only copies?"
    }
}
#endif
