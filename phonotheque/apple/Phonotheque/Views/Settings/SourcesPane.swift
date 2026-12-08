#if os(macOS)
import AppKit
import CFerry
import FreightKit
import SwiftUI

// Sources, as FreightKit's pane lists them, with Phonotheque's own: folders
// to skip, in a source's sheet (no quality, which its files say, nor
// unavailable folders, not yet noted); and Look for New Books in place of
// Cinematheque's schedule and Refresh Library.

extension Source: ListedSource {
    var shownName: String { shown }
    /// Where it's reached now: a server's URL, a device's folder's where
    /// it says it serves, else its URL.
    var reached: String { address ?? url }
    var unavailableCount: Int { 0 }

    /// How its last look here went; declined only by apps that decline a
    /// source, which Phonotheque doesn't, but shown alike.
    var lastCrawl: LastCrawlKind? {
        switch last {
        case FREIGHT_LAST_CRAWLED: .crawled
        case FREIGHT_LAST_AWAY: .away
        case FREIGHT_LAST_FAILED: .failed
        case FREIGHT_LAST_DECLINED: .declined
        default: nil
        }
    }

    /// Its row's status: "Couldn't be reached", "Not looked through",
    /// "Away", else none.
    var status: String? {
        switch last {
        case FREIGHT_LAST_FAILED: "Couldn't be reached"
        case FREIGHT_LAST_DECLINED: "Not looked through"
        case FREIGHT_LAST_AWAY: "Away"
        default: nil
        }
    }

    /// What its status means, said whole: the failure, why it wasn't
    /// looked through, or away's.
    var statusText: String? {
        switch last {
        case FREIGHT_LAST_FAILED: "Couldn't be reached" + (lastCause.map { ": \($0)" } ?? "")
        case FREIGHT_LAST_DECLINED: "Not looked through" + (lastCause.map { ": \($0)" } ?? "")
        case FREIGHT_LAST_AWAY: "Its device hasn't said where it serves it, or didn't answer: it's looked through again once it's back"
        default: nil
        }
    }
}

extension Sharing: SourcesModel {
    var sourceWords: SourceWords {
        SourceWords(items: "audiobooks", counted: "Files", example: "nas.local/Audiobooks/")
    }

    func servedFolder(of source: Source) -> ServedFolder? {
        folder(of: source).map { ServedFolder(path: $0.path, unavailable: false) }
    }

    /// Folders to skip, as typed: comma-separated.
    func settings(of source: Source?) -> String { source?.skips.joined(separator: ", ") ?? "" }

    func canSave(_ settings: String) -> Bool { true }

    @ViewBuilder func settingsForm(_ source: Source?, _ settings: Binding<String>) -> some View {
        Section {
            TextField("Skip Folders", text: settings, prompt: Text("None"))
        } footer: {
            Text("Folders to leave out, by name, comma-separated, such as one of duplicates or rips in progress, whose books would otherwise meet the good ones'.")
                .foregroundStyle(.secondary)
        }
    }

    func addServer(_ address: String, _ settings: String) {
        let skips = Source.skips(typed: settings)
        Task { await addServer(address, skips: skips) }
    }

    func moveServer(_ source: Source, to address: String, _ settings: String) async {
        await moveServer(source, to: address, skips: Source.skips(typed: settings))
    }

    func setSettings(_ source: Source, _ settings: String) {
        let skips = Source.skips(typed: settings)
        guard skips != source.skips else { return }
        change("change what it skips") { try library.setSkips(source.id, skips) }
    }

    func changeFolder(_ source: Source, to path: String) async {
        if let folder = folder(of: source) { await changeFolder(folder, to: path) }
    }

    func remove(_ source: Source) {
        removeSource(source)
        changed?()
    }
}

/// Sources' first section: this Mac's folders, downloads, and transcripts
/// shared on its network, as a NAS's are, or kept to this Mac, above the
/// folders it shares, as System Settings' File Sharing has its switch above
/// its shared folders.
struct FolderSharingSection: View {
    @Environment(Model.self) private var model

    var body: some View {
        if let sharing = model.sharing {
            Section {
                Toggle("Share this Mac’s folders, downloads, and transcripts on your network", isOn: Bindable(sharing).sharingFolders)
            } footer: {
                // One note, on or off, so nothing shifts as it's switched.
                Text("Lets your other devices and the library’s people listen to them while Phonotheque is open; off, only this Mac can. Anyone on this network can listen to them, as from a NAS. Either way, your other devices and the library’s people catch up with this Mac whenever Phonotheque is open.")
            }
        }
    }
}

/// Sources' last section: Look for New Books, as File › Look for New
/// Books does, at the row's end, as System Settings' buttons of a section
/// are; when it last did (or that it's looking) at its start, as Mail says
/// it.
struct LookingSection: View {
    @Environment(Model.self) private var model

    var body: some View {
        if let sharing = model.sharing {
            Section {
                HStack {
                    RefreshStatus()
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()
                    Button("Look for New Books") { Task { await sharing.refresh() } }
                        .disabled(sharing.crawling)
                        .help(sharing.crawling ? "Already under way" : "Catch up with your devices, then look through every source")
                }
            } footer: {
                Text("Looking reads only the tracks that are new or changed since the last look. Phonotheque looks only when asked.")
            }
        }
    }
}

/// What Look for New Books' section says: that it's looking while it
/// does, else when this Mac last looked, and how many sources couldn't be
/// reached (kept current each minute), as Cinematheque's says when it
/// last updated.
struct RefreshStatus: View {
    @Environment(Model.self) private var model

    var body: some View {
        TimelineView(.everyMinute) { context in
            Text(text(at: context.date))
        }
    }

    private func text(at now: Date) -> String {
        guard let sharing = model.sharing else { return "" }
        if sharing.crawling { return "Looking for new books…" }
        let when = sharing.crawled.map { now.timeIntervalSince($0.at) < 60 ? "Looked just now" : "Looked \(Self.ago.localizedString(for: $0.at, relativeTo: now))" } ?? "Not looked yet since Phonotheque opened"
        let failed = sharing.sources.filter { !$0.isDownloads && $0.last == FREIGHT_LAST_FAILED }.count
        return failed == 0 ? when : "\(when) · \(failed == 1 ? "1 source" : "\(failed) sources") couldn't be reached"
    }

    private static let ago = RelativeDateTimeFormatter()
}
#endif
