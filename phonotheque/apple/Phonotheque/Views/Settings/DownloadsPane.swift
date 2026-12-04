#if os(macOS)
import AppKit
import FerryKit
import FreightKit
import SwiftUI

/// Where this Mac keeps downloads, and what they are: FreightKit's list,
/// a row each book downloaded or coming, as Phonotheque downloads books
/// whole.
struct DownloadsSettings: View {
    @Environment(Model.self) private var model
    /// A book whose download is the only copy anywhere, its deletion being
    /// confirmed.
    @State private var deleting: DownloadItem?

    var body: some View {
        if let sharing = model.sharing {
            let rows = DownloadItem.all(sharing.downloads, books: model.books)
            DownloadsPane(
                folder: sharing.downloads?.dir,
                about: "Downloads play when a source is asleep or out of reach, and on your other devices while Phonotheque is open: the book you're listening to and the next in its series, and any you download, kept until you delete them. A finished book's download goes once another source holds it alike (never an only copy), leaving \(ByteCount.string(Platform.floorBytes)) free. In another folder, they download again; the old one's files stay.",
                changeFolder: { sharing.setDownloadsFolder($0) },
                rows: rows,
                words: DownloadWords(heading: "Book", one: "book", many: "books", delete: "Delete Download",
                                     select: "Select a book to delete its download", deleteHelp: "Delete its download, and stop downloading it",
                                     empty: "A book's page downloads it."),
                held: rows.filter { $0.here > 0 }.count,
                used: sharing.downloads?.used ?? 0,
                free: sharing.downloads?.free,
                // Asking first if it's an only copy.
                delete: { row in
                    if row.onlyCopy { return deleting = row }
                    sharing.unwant(row.id)
                },
                show: show,
                // Its book, selected on Downloaded in the library's window.
                reveal: { model.revealing = .downloaded($0) }
            ) {
                if sharing.noRoom {
                    Text("Some downloads are waiting for space: downloads leave \(ByteCount.string(Platform.floorBytes)) free.").foregroundStyle(.orange)
                } else if let failure = sharing.downloadFailure {
                    Text("Couldn't download: \(failure).").foregroundStyle(.orange)
                }
            }
            .confirming($deleting, title: { "Delete the Download of “\($0.name)”?" },
                        message: { "\($0.name) is only on this Mac: deleting its download loses it for good." },
                        action: "Delete Download") { row in
                sharing.unwant(row.id)
            }
        }
    }

    /// Its tracks' files, selected in Finder.
    private func show(_ row: DownloadItem) {
        guard let playable = try? model.library?.playable(row.id) else { return }
        let files = playable.tracks.map(\.url).filter(\.isFileURL)
        NSWorkspace.shared.activateFileViewerSelecting(files)
    }
}

/// A book downloaded or coming, as Settings › Downloads lists it.
struct DownloadItem: DownloadListing {
    /// Its book's key.
    let id: String
    let name: String
    let authors: String
    let encoding: String
    /// Bytes here (with the track under way's), and what it comes to.
    let here: Int64
    let total: Int64
    /// Whether some file of it here is the only copy anywhere.
    let onlyCopy: Bool

    /// Its authors and variant.
    var detail: String { [authors, Encoding.shown(encoding)].filter { !$0.isEmpty }.joined(separator: " · ") }
    var symbol: String { "book.closed" }
    var hasFiles: Bool { here > 0 }

    /// While it comes, how far it's come, 0 to 1.
    var progress: Double? { here < total ? Double(here) / Double(max(1, total)) : nil }

    /// Every book downloaded or coming, by name.
    static func all(_ d: Downloads?, books: [Book]) -> [DownloadItem] {
        guard let d else { return [] }
        let byKey = Dictionary(books.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        return d.wanted.map { w in
            let book = byKey[w.book]
            let fetched = d.fetching.flatMap { $0.book == w.book ? $0.done : nil } ?? 0
            return DownloadItem(id: w.book, name: book?.name ?? w.book, authors: book?.authors ?? "", encoding: w.encoding,
                                here: min(w.bytes, w.held + fetched), total: w.bytes, onlyCopy: book?.onlyCopy ?? false)
        }
        .sorted { a, b in
            let order = (byKey[a.id]?.nameSort ?? a.name).localizedStandardCompare(byKey[b.id]?.nameSort ?? b.name)
            return order == .orderedSame ? a.id < b.id : order == .orderedAscending
        }
    }
}

#endif
