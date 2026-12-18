#if !os(tvOS)
import FerryKit
import FreightKit
import SwiftUI

// A movie's and a season's download controls, the Mac's inspector's and the
// iPhone's and iPad's page's alike (FreightKit's `PageDownload` and
// `PageDownloadChooser`), and confirming an only copy's deletion.

/// What a season's download choices come to (the series' choice of
/// episodes: next N or all), and what its episodes asked for do, for its
/// ring.
struct SeasonSizes: Equatable {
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
/// that's chosen is here; dimmed, every episode in this device's folders.
/// Pressing it opens the choices (Nothing, Next, Next 3, Next 10, All), each
/// with its size, the one chosen checked, a warning symbol on one that
/// wouldn't fit; then Delete Season's Downloads once any is here (deleting
/// what's coming too, and setting the series' choice to Nothing if it asks
/// for any; asking first for only copies), or Cancel Season's Downloads
/// while all that's asked for is still coming; then the space available.
/// Nothing stops what's coming and keeps what's here. The choice in words
/// and its size are the facts'; Show in Finder, the ⋯'s (`FactsMenu`).
struct SeasonDownload: View {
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
        // Every episode in this device's own folders: nothing to download (a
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
/// asking first); or Already on this Mac (a Mac's folders). Its size is the details line's;
/// Show in Finder, its ⋯'s (`FactsMenu`); keeping it, the tile's context
/// menu's.
struct MovieDownload: View {
    let detail: TitleDetail
    let target: (key: String, items: [TitleDetail.Item], name: String)
    let quality: String?
    let size: Library.DownloadSize?
    @Environment(Library.self) private var library
    @Environment(WindowRequests.self) private var requests

    var body: some View {
        let key = target.key
        let keys = target.items.map { "\(detail.key)/\($0.key)" }
        // In this device's own folders, on its own disks: nothing to download.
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
        let delete = DownloadAction(library.onlyCopies(key) > 0 ? "Delete Only Copy…" : "Delete Download") { library.deleteDownload(key, asking: requests) }
        let help = fits ? nil : library.availableForDownloads.map { "More than the \(bytes($0)) available for downloads" }
        #if os(macOS)
        PageDownload(status: status, fits: fits, name: name.isEmpty ? nil : name, help: help,
                     download: { library.download(key, quality: quality) }, cancel: { library.removeDownload(key) }, delete: delete) {
            DownloadSection(key: key, items: target.items)
        }
        #else
        // In this device's own quality (Settings › Downloads), as given none.
        PageDownload(status: status, fits: fits, name: name.isEmpty ? nil : name, help: help,
                     download: { library.download(key, quality: nil) }, cancel: { library.removeDownload(key) }, delete: delete)
        #endif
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
                    ? "This \(ThisDevice.kind) holds the only copy of “\(library.downloadName(key))”: no source has another, so once it's deleted, it's gone from the library, on every device."
                    : "This \(ThisDevice.kind) holds the only copies of \(library.onlyCopies(key)) videos of “\(library.downloadName(key))”: no source has others, so once they're deleted, they're gone from the library, on every device.")
            }
    }

    private var title: String {
        guard let key = requests.deletingDownloads else { return "" }
        let n = library.onlyCopies(key)
        return n == 1 ? "Delete the only copy?" : "Delete \(n) only copies?"
    }
}

/// A size, as Finder gives it ("4.2 GB").
private func bytes(_ n: Int) -> String { ByteCount.string(n) }
#if os(iOS)
/// Under an iPhone's page's controls, one line always there, so nothing
/// moves as a download begins: a movie's download (here, coming, or what it
/// would fetch, in this device's quality) or a season's choice and what it
/// comes to; and in orange, why it won't fit, saying what it needs and
/// what's available, as the Mac's facts and problem line say them.
struct DownloadLine: View {
    let detail: TitleDetail
    let items: [TitleDetail.Item]
    /// The season, if it's a season's page.
    let season: Int?
    let movieSize: Library.DownloadSize?
    let seasonSizes: SeasonSizes
    @Environment(Library.self) private var library

    var body: some View {
        let keys = items.map { "\(detail.key)/\($0.key)" }
        let (said, needed) = season != nil ? seasonLine(keys) : movieLine()
        VStack(alignment: .leading, spacing: 2) {
            Text(said).foregroundStyle(.secondary)
            if let needed, let space = library.availableForDownloads, needed > space {
                DownloadProblem(DownloadSpace.notEnough(needed: needed, available: space))
            }
        }
        .font(.footnote)
    }

    /// What a season's choice comes to, and what of it isn't here.
    private func seasonLine(_ keys: [String]) -> (String, Int?) {
        let chosen = library.downloadChoice(detail.key)
        if let said = SeasonDownload.said(chosen) {
            let size = seasonSizes.choices[chosen]
            return (["Downloads: \(said)", size.map { bytes($0.size) }].compactMap { $0 }.joined(separator: " · "), size?.needed)
        }
        let held = keys.filter(library.isDownloaded).count
        return (held > 0 ? "Downloads: \(held == 1 ? "1 episode" : "\(held) episodes")" : "Not downloaded", nil)
    }

    /// What a movie's download is, and what of it isn't here, unless it's
    /// coming already.
    private func movieLine() -> (String, Int?) {
        guard let target = detail.downloadTarget else { return ("", nil) }
        let keys = target.items.map { "\(detail.key)/\($0.key)" }
        let size = movieSize.map { bytes($0.size) }
        if keys.allSatisfy(library.isDownloaded) { return (["Downloaded", size].compactMap { $0 }.joined(separator: " · "), nil) }
        if keys.contains(where: library.isWanted) { return (["Downloading", size].compactMap { $0 }.joined(separator: " · "), nil) }
        return (size.map { "\($0) to download" } ?? "Not downloaded", movieSize?.needed)
    }
}
#endif
#endif
