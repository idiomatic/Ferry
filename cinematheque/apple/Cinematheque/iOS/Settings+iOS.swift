#if os(iOS)
import SwiftUI

/// The iPhone's Settings, from Home's corner, as iOS's own apps' are: the
/// shared pages (`SettingsView`), grouped lists in a sheet.
struct SettingsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var path = NavigationPath()

    var body: some View {
        NavigationStack(path: $path) {
            SettingsView()
                #if DEBUG
                .navigationDestination(for: String.self) { _ in DownloadsSettingsPage() }
                .onAppear { if Launch.tab == "downloads", Launch.takeSelection() { path.append("downloads") } }
                #endif
                .navigationTitle("Settings")
                .toolbar { Button("Done") { dismiss() } }
        }
    }
}
#endif
