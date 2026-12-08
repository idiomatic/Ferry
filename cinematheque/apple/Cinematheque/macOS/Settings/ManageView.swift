#if os(macOS)
import AppKit
import FerryKit
import FreightKit
import SwiftUI

/// Settings: the people who share the library, your devices, named in
/// place, where videos come from (this Mac's folders shared or not), and
/// where downloads go; nothing behind a toggle. Its panes are FerryKit's
/// and FreightKit's, given the library and video's own sections.
struct ManageView: View {
    @Environment(Library.self) private var library

    var body: some View {
        TabView {
            Tab("People", systemImage: "person.2") { PeoplePane(library) }
            Tab("Devices", systemImage: "laptopcomputer.and.iphone") {
                DevicesPane(library) { EmptyView() }
            }
            Tab("Sources", systemImage: "externaldrive.connected.to.line.below") {
                SourcesPane(library) { FolderSharingSection() } more: { LookingSection() }
            }
            Tab("Downloads", systemImage: "arrow.down.circle") { DownloadsSettings() }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { ProblemBar() }
        .frame(width: 640, height: 480)
    }
}

/// Sources' first section: this Mac's folders and downloads shared on its
/// network, as a NAS's are, or kept to this Mac, above the folders it
/// shares, as System Settings' File Sharing has its switch above its
/// shared folders.
private struct FolderSharingSection: View {
    @Environment(Library.self) private var library

    var body: some View {
        Section {
            Toggle("Share this Mac’s folders and downloads on your network", isOn: Bindable(library).sharingFolders)
        } footer: {
            // One note, on or off, so nothing shifts as it's switched.
            Text("Lets your other devices and the library’s people play them while Cinematheque is open; off, only this Mac can. Anyone on this network can play them, as from a NAS. Either way, your other devices and the library’s people catch up with this Mac whenever Cinematheque is open.")
        }
    }
}
#endif
