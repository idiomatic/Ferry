#if os(macOS)
import AppKit
import FerryKit
import SwiftUI

/// A folder setting's row, as a folder source's row in Sources shows one
/// (the folder symbol, its name, where it is after it), shown in Finder by
/// a click on it (or its context menu), and Change… at its end, which
/// `change` answers (a folder chooser), if it can be changed. No pop-up:
/// each is one click.
public struct FolderRow: View {
    let path: String
    var change: (() -> Void)?

    public init(path: String, change: (() -> Void)? = nil) {
        self.path = path
        self.change = change
    }

    public var body: some View {
        HStack(spacing: 8) {
            Button(action: show) {
                Label {
                    Text(FileManager.default.displayName(atPath: path)) + Text("  in \(Self.parent(path))").foregroundStyle(.secondary)
                } icon: {
                    Image(systemName: "folder").listSymbol()
                }
                .labelStyle(.listRow)
                .lineLimit(1)
                .truncationMode(.middle)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Show \((path as NSString).abbreviatingWithTildeInPath) in Finder")
            .contextMenu { Button("Show in Finder", action: show) }
            Spacer(minLength: 8)
            if let change { Button("Change…", action: change) }
        }
    }

    /// Where a folder is: the folder it's in, as Finder abbreviates a path
    /// (`~/Movies`).
    public static func parent(_ path: String) -> String {
        ((path as NSString).deletingLastPathComponent as NSString).abbreviatingWithTildeInPath
    }

    private func show() {
        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: path)
    }
}

/// How far a download has come, small and round, as a list's row or a
/// menu shows it, its percent its help.
public struct DownloadGauge: View {
    let value: Double

    public init(value: Double) {
        self.value = value
    }

    public var body: some View {
        ProgressView(value: value)
            .progressViewStyle(.circular)
            .controlSize(.mini)
            .help("Downloading: \(value.formatted(.percent.precision(.fractionLength(0))))")
    }
}
#endif
