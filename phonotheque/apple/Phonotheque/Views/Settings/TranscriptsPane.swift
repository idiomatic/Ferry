#if os(macOS)
import FreightKit
import SwiftUI

/// Where this Mac's transcripts are, in Settings' grouped style, its
/// folder as Downloads' is (`FolderRow`), not yet to be chosen.
struct TranscriptsPane: View {
    var body: some View {
        Form {
            Section {
                FolderRow(path: Transcript.folder.path)
                    .onAppear { try? FileManager.default.createDirectory(at: Transcript.folder, withIntermediateDirectories: true) }
            } footer: {
                Text("A book's transcript, named <author>/<title>.vtt.gz here, shows as it plays. Without one, this Mac transcribes the book as it plays, and keeps that transcript to itself.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
#endif
