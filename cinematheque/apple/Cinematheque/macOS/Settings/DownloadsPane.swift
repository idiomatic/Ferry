#if os(macOS)
import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Where this Mac keeps downloads, and how much they hold.
struct DownloadsPane: View {
    @Environment(Library.self) private var library
    @State private var choosing = false

    var body: some View {
        Form {
            Section {
                // A pop-up of the folder, as Safari's download location is:
                // its icon and name, its path as help; Other… chooses another.
                LabeledContent("Folder") {
                    Menu {
                        Button("Show in Finder") {
                            NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: library.downloadsDir)
                        }
                        Divider()
                        Button("Other…") { choosing = true }
                    } label: {
                        Label {
                            Text(FileManager.default.displayName(atPath: library.downloadsDir))
                        } icon: {
                            Image(nsImage: Self.icon(library.downloadsDir))
                        }
                    }
                    .fixedSize()
                    .help((library.downloadsDir as NSString).abbreviatingWithTildeInPath)
                }
                LabeledContent("Downloaded", value: downloaded)
                if let d = library.downloads, d.running, d.total_mb > 0 {
                    LabeledContent("Downloading") {
                        ProgressView(value: Double(min(d.done_mb, d.total_mb)), total: Double(d.total_mb)) {
                            Text("\(megabytes(d.done_mb)) of \(megabytes(d.total_mb))").monospacedDigit()
                        }
                    }
                }
            } footer: {
                Text("Downloads play when a server's asleep or out of reach, and on your other devices while Cinematheque is open. They stay until you delete them, but a series' watched episodes go (not with All, nor an only copy), leaving \(floor) free. In another folder, they download again; the old one's files stay.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result { library.setDownloads(dir: url.path) }
        }
        .fileDialogMessage("Choose where to keep downloads.")
        .fileDialogConfirmationLabel("Choose")
    }

    private var downloaded: String {
        let held = library.downloads?.held.count ?? 0
        let size = library.downloadedBytes.formatted(.byteCount(style: .file))
        // The disk's free space, short; what of it downloads may take is
        // in the Download menus, and what's kept free in the footer.
        let free = library.downloads?.free.map { "; \($0.formatted(.byteCount(style: .file))) free" } ?? ""
        return "\(held == 1 ? "1 video" : "\(held.formatted()) videos"), \(size)\(free)"
    }

    /// A folder's icon at a menu's size, 16 points, as Safari's download
    /// location shows it (Workspace gives 32, which a menu's label keeps).
    private static func icon(_ path: String) -> NSImage {
        let icon = NSWorkspace.shared.icon(forFile: path)
        icon.size = NSSize(width: 16, height: 16)
        return icon
    }

    private var floor: String { (library.downloads?.floor ?? 0).formatted(.byteCount(style: .file)) }

    private func megabytes(_ mb: Int) -> String { (mb * 1_000_000).formatted(.byteCount(style: .file)) }
}
#endif
