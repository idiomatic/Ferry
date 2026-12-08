#if os(macOS)
import AppKit
import FerryKit
import FreightKit
import SwiftUI

/// Settings: the people who share the library, your devices, where books
/// come from, where downloads go, and transcripts; nothing behind a
/// toggle. Its panes but Transcripts are FerryKit's and FreightKit's,
/// given the library and Phonotheque's own sections.
struct ManageView: View {
    @Environment(Model.self) private var model

    var body: some View {
        TabView {
            Tab("People", systemImage: "person.2") { pane { PeoplePane($0) } }
            Tab("Devices", systemImage: "laptopcomputer.and.iphone") { pane { DevicesPane($0) } }
            Tab("Sources", systemImage: "externaldrive.connected.to.line.below") { pane { SourcesPane($0) { FolderSharingSection() } more: { LookingSection() } } }
            Tab("Downloads", systemImage: "arrow.down.circle") { pane { _ in DownloadsSettings() } }
            Tab("Transcripts", systemImage: "text.quote") { TranscriptsPane() }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { SaidBar() }
        .frame(width: 640, height: 480)
        .onAppear { model.sharing?.settingsAppeared() }
        .onDisappear { model.sharing?.settingsDisappeared() }
    }

    /// A pane of the library's, or why there's none.
    @ViewBuilder private func pane(@ViewBuilder _ content: (Sharing) -> some View) -> some View {
        if let sharing = model.sharing, sharing.hasLibrary {
            content(sharing)
        } else {
            ContentUnavailableView("No Library", systemImage: "books.vertical", description: Text("Create or join a library first."))
        }
    }
}
#endif
