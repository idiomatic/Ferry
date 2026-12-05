// A book's download on its page, FreightKit's `PageDownload`, as
// Cinematheque's inspector has it: Download with its size (dimmed, Already
// on this Mac, for a book in this Mac's own folders); its progress as it
// comes, stopping it; or Downloaded; then the Mac's Show in Finder (its
// tracks' files selected) and Delete. Deleting a book's download, or
// canceling one partly here, asks first only where it holds an only copy
// (`Book.onlyCopy`), as Settings › Downloads does: anything else downloads
// again.

import SwiftUI
import FerryKit
import FreightKit
#if os(macOS)
import AppKit
#endif

struct BookDownload: View {
    @Environment(Model.self) private var model
    let book: Book
    /// What this device keeps of it, apart from `book`, whose equality is
    /// its key's alone (a selection holding as its place moves), so a change
    /// of state alone redraws the row.
    let state: DownloadState
    /// Whether it's in this device's own folders on its own disks, nothing
    /// to download (the core plans none), as a value of its own for the
    /// same reason.
    let onDisk: Bool
    /// Its variant's size, as the book's page read it.
    let bytes: Int64?
    /// Its tracks' files here, as the book's page read them.
    let files: [URL]
    /// The book whose download, an only copy, is asked to be deleted.
    @State private var deleting: Book?

    var body: some View {
        if let sharing = model.sharing, sharing.hasLibrary {
            let w = state == .wanted ? sharing.downloads?.of(book.key) : nil
            let done = coming(w, sharing.downloads)
            let total = w?.bytes ?? bytes
            PageDownload(status: status(done: done, total: total, known: w != nil), size: total,
                         problem: state == .wanted ? problem(sharing, done: done, total: w?.bytes) : nil,
                         deleteHelp: book.onlyCopy ? "Delete the download: the only copy" : "Delete the download",
                         reveal: reveal,
                         download: { sharing.want(book.key) },
                         cancel: { delete(sharing) },
                         delete: { delete(sharing) })
                .confirming($deleting, title: { "Delete the Download of “\($0.name)”?" },
                            message: { "\($0.name) is only on this \(ThisDevice.kind): deleting its download loses it for good." },
                            action: "Delete Download") { sharing.unwant($0.key) }
        }
    }

    private func status(done: Int64, total: Int64?, known: Bool) -> DownloadStatus {
        switch state {
        case .none: onDisk ? .onDisk : .available
        case .wanted: .coming(progress: Double(done) / Double(max(1, total ?? 1)), here: known ? done : nil)
        case .held: .held
        }
    }

    /// Why it isn't coming, if it isn't: a failure, or no room.
    private func problem(_ sharing: Sharing, done: Int64, total: Int64?) -> String? {
        if let failure = sharing.downloadFailure, done < (total ?? 1) { return "Couldn't download: \(failure)" }
        if sharing.noRoom, done == 0 { return "Not enough space: downloads leave \(ByteCount.string(Platform.floorBytes)) free" }
        return nil
    }

    /// The Mac's Show in Finder, its tracks' files selected.
    private var reveal: DownloadReveal? {
        #if os(macOS)
        DownloadReveal(unavailable: state == .held ? "Its files are being looked for" : "Nothing downloaded",
                       action: state == .held && !files.isEmpty ? { NSWorkspace.shared.activateFileViewerSelecting(files) } : nil)
        #else
        nil
        #endif
    }

    /// Deletes its download, or stops it coming, asking first if it holds
    /// an only copy.
    private func delete(_ sharing: Sharing) {
        if book.onlyCopy { return deleting = book }
        sharing.unwant(book.key)
    }

    /// Its bytes here, and those of the track under way, if it's this
    /// book's.
    private func coming(_ w: Downloads.Wanted?, _ d: Downloads?) -> Int64 {
        guard let w else { return 0 }
        guard let f = d?.fetching, f.book == book.key else { return w.held }
        return min(w.bytes, w.held + f.done)
    }
}
