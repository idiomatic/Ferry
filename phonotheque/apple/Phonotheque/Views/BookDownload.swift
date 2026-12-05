// A book's download, in one row whose parts change in place: Download with
// its size (dimmed, saying so, for a book already in this Mac's own
// folders, as Cinematheque's inspector does); its progress as it comes,
// with a button to cancel; or Downloaded, with a button to delete it (and
// the Mac's to show its files in Finder). Deleting a book's download, or
// canceling one partly here, asks first only where it holds an only copy
// (`Book.onlyCopy`), as Settings › Downloads does: anything else downloads
// again.

import SwiftUI
import FerryKit
#if os(macOS)
import AppKit
#endif

struct DownloadRow: View {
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
            HStack(spacing: 10) {
                switch state {
                case .none:
                    Button { sharing.want(book.key) } label: {
                        Label(bytes.map { "Download · \(ByteCount.string($0))" } ?? "Download", systemImage: "arrow.down.circle")
                    }
                    .disabled(onDisk)
                    .help(onDisk ? "Already on this \(ThisDevice.kind), in its folders" : "")
                    if onDisk {
                        Text("Already on this \(ThisDevice.kind)").font(.caption).foregroundStyle(.secondary)
                    }
                case .wanted:
                    let w = sharing.downloads?.of(book.key)
                    let done = coming(w, sharing.downloads)
                    Image(systemName: "arrow.down.circle").foregroundStyle(.blue)
                    VStack(alignment: .leading, spacing: 2) {
                        ProgressView(value: Double(done), total: Double(max(1, w?.bytes ?? bytes ?? 1)))
                            .frame(maxWidth: 220)
                        Group {
                            if let failure = sharing.downloadFailure, done < (w?.bytes ?? 1) {
                                Text("Couldn't download: \(failure)").foregroundStyle(.orange)
                            } else if sharing.noRoom, done == 0 {
                                Text("Not enough space: downloads leave \(ByteCount.string(Platform.floorBytes)) free")
                                    .foregroundStyle(.orange)
                            } else {
                                Text(w.map { "\(ByteCount.string(done)) of \(ByteCount.string($0.bytes))" } ?? "Waiting to download")
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .font(.caption).monospacedDigit()
                    }
                    Button { delete(sharing) } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.borderless)
                        .help("Stop downloading")
                case .held:
                    Label(bytes.map { "Downloaded · \(ByteCount.string($0))" } ?? "Downloaded", systemImage: "arrow.down.circle.fill")
                        .foregroundStyle(.blue)
                    #if os(macOS)
                    Button { NSWorkspace.shared.activateFileViewerSelecting(files) } label: { Image(systemName: "folder") }
                        .buttonStyle(.borderless)
                        .disabled(files.isEmpty)
                        .help(files.isEmpty ? "Its files are being looked for" : "Show in Finder")
                        .accessibilityLabel("Show in Finder")
                    #endif
                    Button { delete(sharing) } label: { Image(systemName: "trash") }
                        .buttonStyle(.borderless)
                        .help("Delete the download")
                }
            }
            .confirming($deleting, title: { "Delete the Download of “\($0.name)”?" },
                        message: { "\($0.name) is only on this \(ThisDevice.kind): deleting its download loses it for good." },
                        action: "Delete Download") { sharing.unwant($0.key) }
        }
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
