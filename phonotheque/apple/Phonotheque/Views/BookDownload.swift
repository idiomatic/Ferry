// A book's download on its page, as Cinematheque's inspector has it:
// FreightKit's round `PageDownload` among its name's marks (an arrow to
// download, dimmed for a book in this Mac's own folders; a ring as it
// waits and comes, stopping it; a filled arrow once it's here, opening
// Delete Download); what went wrong beneath its details
// (`BookDownloadProblem`); and in its ⋯ the Mac's Show in Finder (its
// tracks' files selected; `BookDownloadItems`). Deleting a book's download,
// or canceling one
// partly here, asks first only where it holds an only copy
// (`Book.onlyCopy`), as Settings › Downloads does: anything else downloads
// again. The page asks, as a menu's items are gone once it closes.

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
    /// Whether its download holds an only copy (`Book.onlyCopy`), asked
    /// about first, as a value of its own for the same reason: a crawl
    /// finding its sources' copies gone changes it alone.
    let onlyCopy: Bool
    /// Its variant's size, as the book's page read it.
    let bytes: Int64?
    /// The book whose download, an only copy, is asked to be deleted.
    @Binding var deleting: Book?

    var body: some View {
        if let sharing = model.sharing, sharing.hasLibrary {
            PageDownload(status: status(sharing),
                         download: { sharing.want(book.key) },
                         cancel: { delete(sharing) },
                         delete: DownloadAction(onlyCopy ? "Delete Only Copy…" : "Delete Download") { delete(sharing) })
        }
    }

    /// Deletes its download, or stops it coming, asking first, by
    /// `deleting`, if it holds an only copy.
    private func delete(_ sharing: Sharing) {
        if onlyCopy { return deleting = book }
        sharing.unwant(book.key)
    }

    private func status(_ sharing: Sharing) -> DownloadStatus {
        state == .none ? (onDisk ? .onDisk : .available) : book.downloadStatus(state, sharing.downloads, bytes: bytes)
    }
}

/// Why a book's download isn't coming, if it isn't, in orange beneath its
/// page's details: a failure, or no room.
struct BookDownloadProblem: View {
    @Environment(Model.self) private var model
    let book: Book
    let state: DownloadState

    var body: some View {
        if state == .wanted, let sharing = model.sharing, sharing.hasLibrary {
            let w = sharing.downloads?.of(book.key)
            let done = book.downloaded(w, sharing.downloads)
            // Downloading's failure, if it's this book's, or no book's.
            if let failure = sharing.downloadFailure, failure.book == nil || failure.book == book.key, done < (w?.bytes ?? 1) {
                DownloadProblem(failure.whole(failure.book == nil ? nil : book.name))
            } else if sharing.noRoom, done == 0 {
                DownloadProblem("Not enough space: downloads leave \(ByteCount.string(Platform.floorBytes)) free")
            }
        }
    }
}

/// A book's download's items in its page's ⋯, each only where it can act,
/// as a context menu's: the Mac's Show in Finder, its tracks' files
/// selected, once it's here.
struct BookDownloadItems: View {
    @Environment(Model.self) private var model
    let book: Book
    let state: DownloadState
    /// Its tracks' files here, as the book's page read them.
    let files: [URL]

    /// Whether it has any item, so a divider after it is wanted.
    static func shows(_ state: DownloadState, files: [URL]) -> Bool {
        #if os(macOS)
        state == .held && !files.isEmpty
        #else
        false
        #endif
    }

    var body: some View {
        #if os(macOS)
        if Self.shows(state, files: files), let sharing = model.sharing, sharing.hasLibrary {
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(files) }
        }
        #endif
    }
}

extension View {
    /// Confirms deleting the download of `book`, an only copy, while it's
    /// set.
    func confirmingDeletingDownload(_ book: Binding<Book?>, _ model: Model) -> some View {
        confirming(book, title: { "Delete the Download of “\($0.name)”?" },
                   message: { "\($0.name) is only on this \(ThisDevice.kind): deleting its download loses it for good." },
                   action: "Delete Download") { model.sharing?.unwant($0.key) }
    }
}

@MainActor extension Book {
    /// Deletes its download, or stops it coming, asking first, by
    /// `asking`, if it holds an only copy.
    func deleteDownload(_ sharing: Sharing, asking: Binding<Book?>) {
        if onlyCopy { return asking.wrappedValue = self }
        sharing.unwant(key)
    }
}

extension Book {
    /// Its download's status, as `state` says and `d` has it come: coming,
    /// by its bytes here of its variant's (`bytes` if `d` hasn't it yet);
    /// held; or available (one in this device's own folders is the page's
    /// to say).
    func downloadStatus(_ state: DownloadState, _ d: Downloads?, bytes: Int64? = nil) -> DownloadStatus {
        switch state {
        case .none: return .available
        case .wanted:
            let w = d?.of(key)
            let done = downloaded(w, d)
            return .coming(progress: Double(done) / Double(max(1, w?.bytes ?? bytes ?? 1)), here: w != nil ? done : nil)
        case .held: return .held
        }
    }

    /// Its bytes here, and those of the track under way, if it's this
    /// book's.
    func downloaded(_ w: Downloads.Wanted?, _ d: Downloads?) -> Int64 {
        guard let w else { return 0 }
        guard let f = d?.fetching, f.book == key else { return w.held }
        return min(w.bytes, w.held + f.done)
    }
}
