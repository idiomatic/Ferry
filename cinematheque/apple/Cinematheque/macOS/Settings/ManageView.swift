#if os(macOS)
import AppKit
import FerryKit
import FreightKit
import SwiftUI

/// Settings: the people who share the library, your devices (this Mac's
/// sharing among them), named in place, where videos come from, and where
/// downloads go; nothing behind a toggle. Its panes are FerryKit's and
/// FreightKit's, given the library and video's own sections.
struct ManageView: View {
    @Environment(Library.self) private var library

    var body: some View {
        TabView {
            Tab("People", systemImage: "person.2") { PeoplePane(library) }
            Tab("Devices", systemImage: "laptopcomputer.and.iphone") {
                DevicesPane(library) { SharingSection() }
            }
            Tab("Sources", systemImage: "externaldrive.connected.to.line.below") {
                SourcesPane(library) { LookingSection() }
            }
            Tab("Downloads", systemImage: "arrow.down.circle") { DownloadsSettings() }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { ProblemBar() }
        .frame(width: 640, height: 480)
    }
}

/// Devices' sharing on the network, this Mac serving its folders and
/// downloads while the app's open.
private struct SharingSection: View {
    @Environment(Library.self) private var library

    var body: some View {
        Section {
            Toggle("Share this library on your network", isOn: Bindable(library).sharing)
        } footer: {
            Text(library.servingPort != nil
                ? "Lets your other devices, and the people you share the library with, catch up with this Mac (such as where you stopped watching), and play from its folders and downloads, while Cinematheque is open."
                : "Share so your other devices get your changes and can play from this Mac; until then, they get your changes only when this Mac catches up with them.")
        }
    }
}
#endif
