#if os(macOS)
import AppKit
import FreightKit
import SwiftUI

// Sources, as FreightKit's pane lists them, with video's own: where a
// source's files' quality comes from and names to skip, in its sheet; and
// when the library looks for new videos, and Refresh Library.

extension Source: ListedSource {
    var isDownloads: Bool { managed }
    var shownName: String { displayName }
    var failed: Bool { failure != nil }
    var unavailableCount: Int { unavailable.count }
}

/// A source's settings as its sheet edits them: where its files' quality
/// comes from, the name if named, and the prefix of names to skip, none if
/// empty.
nonisolated struct VideoSourceSettings: Equatable {
    var from = Source.QualityFrom.path
    var quality = ""
    var skip = ""

    var chosen: Source.Quality { Source.Quality(from: from, name: quality) }
}

extension Library: SourcesModel {
    var sourceWords: SourceWords {
        SourceWords(items: "videos", counted: "Videos", example: "nas.local/Video/Movies/")
    }

    func servedFolder(of source: Source) -> ServedFolder? {
        folder(of: source).map { ServedFolder(path: $0.path, unavailable: unavailableFolders.contains($0.prefix)) }
    }

    func settings(of source: Source?) -> VideoSourceSettings {
        guard let source else { return VideoSourceSettings() }
        return VideoSourceSettings(from: source.quality_from, quality: source.quality, skip: source.skip)
    }

    func canSave(_ settings: VideoSourceSettings) -> Bool { !(settings.from == .named && settings.quality.isEmpty) }

    @ViewBuilder func settingsForm(_ source: Source?, _ settings: Binding<VideoSourceSettings>) -> some View {
        Section {
            SourceQualityPicker(from: settings.from, name: settings.quality)
            TextField("Skip Names Starting With", text: settings.skip, prompt: Text("None"))
        } footer: {
            Text("Quality, for choosing which copy plays, comes from each video's name, else the nearest folder naming one (TV Shows/1080p/…). If neither does, name one here. Skip leaves out folders and titles whose names start with it.")
                .foregroundStyle(.secondary)
        }
        if let source { UnavailableFolders(source: source) }
    }

    func addServer(_ address: String, _ settings: VideoSourceSettings) {
        addServer(address, quality: settings.chosen, skip: settings.skip)
    }

    func moveServer(_ source: Source, to address: String, _ settings: VideoSourceSettings) async {
        await moveServer(source, to: address, quality: settings.chosen, skip: settings.skip)
    }

    func setSettings(_ source: Source, _ settings: VideoSourceSettings) {
        if settings.chosen != source.qualitySetting { setQuality(source.id, settings.chosen) }
        if settings.skip != source.skip { setSkip(source.id, settings.skip) }
    }

    func changeFolder(_ source: Source, to path: String) async {
        if let folder = folder(of: source) { await changeFolder(folder, to: path) }
    }
}

/// Sources' second section: how often the library looks for new videos,
/// for every device, as a NAS's disks spin up for each look; and Refresh
/// Library, at the row's end, as System Settings' buttons of a section
/// are, when it last did (or how far it's come) at its start, as Mail says
/// it.
struct LookingSection: View {
    @Environment(Library.self) private var library

    var body: some View {
        Section {
            Picker("Look for videos", selection: Binding(get: { library.crawlEvery }, set: { library.setCrawlEvery($0) })) {
                ForEach(Library.crawlChoices, id: \.hours) { Text($0.name).tag($0.hours) }
            }
            HStack {
                RefreshStatus()
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                Button("Refresh Library") { Task { await library.refresh() } }
                    .disabled(!library.hasLibrary || library.activity != nil)
                    .help(library.activity != nil ? "Already under way" : "Catch up with your devices, then look for new videos")
            }
        } footer: {
            Text("More often finds new videos sooner; less often lets a NAS's disks sleep, as each look wakes them. For everyone in the library.")
        }
    }
}
#endif
