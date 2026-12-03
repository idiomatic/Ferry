#if os(macOS)
import AppKit
import FerryKit
import SwiftUI

/// A folder setting's row, as a folder source's row in Sources shows one
/// (the folder symbol, its name, where it is after it), shown in Finder by
/// a click on it (or its context menu), and Change… at its end, which
/// `change` answers (a folder chooser). No pop-up: each is one click.
struct FolderRow: View {
    let path: String
    let change: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Button(action: show) {
                Label {
                    Text(FileManager.default.displayName(atPath: path)) + Text("  in \(Self.parent(path))").foregroundStyle(.secondary)
                } icon: {
                    Image(systemName: "folder").listSymbol()
                }
                .lineLimit(1)
                .truncationMode(.middle)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Show \((path as NSString).abbreviatingWithTildeInPath) in Finder")
            .contextMenu { Button("Show in Finder", action: show) }
            Spacer(minLength: 8)
            Button("Change…", action: change)
        }
    }

    /// Where a folder is: the folder it's in, as Finder abbreviates a path
    /// (`~/Movies`).
    static func parent(_ path: String) -> String {
        ((path as NSString).deletingLastPathComponent as NSString).abbreviatingWithTildeInPath
    }

    private func show() {
        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: path)
    }
}
#endif
