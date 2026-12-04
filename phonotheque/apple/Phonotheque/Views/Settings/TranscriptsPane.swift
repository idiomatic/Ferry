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
                Text("A book's transcript (<author>/<title>.vtt.gz) shows as it plays. Without one, this Mac transcribes as it plays, keeping what it transcribes on this Mac alone.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
#endif
