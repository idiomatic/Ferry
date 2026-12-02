#if os(macOS)
import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct SourcesPane: View {
    @Environment(Library.self) private var library
    @State private var selection: Source.ID?
    @State private var editing: Source?
    /// A server being added, its address as typed so far, in a row at the
    /// table's end; nil while none is.
    @State private var newServer: String?
    @FocusState private var typingAddress: Bool
    @State private var choosingFolder = false

    var body: some View {
        VStack(alignment: .leading) {
            Text("The folders and servers holding your videos, such as a NAS. Every device in the library plays from them.")
                .foregroundStyle(.secondary)
            // Devices' downloads are theirs to manage (see Downloads).
            let shown = library.sources.filter { !$0.managed }
            // The table, and at its foot + and − (and when it last updated),
            // as Xcode's and System Settings' lists have them.
            VStack(spacing: 0) {
            Table(shown, selection: $selection) {
                TableColumn("Source") { source in
                    if let folder = library.folder(of: source) {
                        let unavailable = library.unavailableFolders.contains(folder.prefix)
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(folder.name) + Text(unavailable ? "  unavailable on this Mac" : "  on this Mac").foregroundStyle(.secondary)
                                status(source)
                            }
                        } icon: {
                            Image(systemName: unavailable ? "folder.badge.questionmark" : "folder")
                                .rowSymbol()
                        }
                        .help(source.statusText ?? (unavailable ? "\(folder.path) isn't there; its titles are dimmed until it's back" : folder.path))
                    } else {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                // Folders of it on drives that aren't there.
                                Text(source.displayName) + Text(source.unavailable.isEmpty ? "" : "  \(source.unavailable.count == 1 ? "a folder" : "\(source.unavailable.count) folders") unavailable").foregroundStyle(.secondary)
                                status(source)
                            }
                        } icon: {
                            Image(systemName: "server.rack")
                                .rowSymbol()
                        }
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(source.statusText ?? source.reached.removingPercentEncoding ?? source.reached)
                    }
                }
                TableColumn("Videos") { Text($0.copies.formatted()).monospacedDigit() }
                    .width(70)
                    .alignment(.trailing)
                // What opens a source, beside it; − at the foot removes.
                TableColumn("") { source in
                    // A fixed width, so the symbols (a folder's is wider than
                    // Safari's) line up down the column.
                    Button(openLabel(source), systemImage: library.folder(of: source) == nil ? "safari" : "folder") { open(source) }
                        .frame(width: 18)
                        .disabled(!canOpen(source))
                        .help(library.folder(of: source) == nil ? "Open in Browser" : "Show in Finder")
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)
                }
                .width(24)
            }
            .contextMenu(forSelectionType: Source.ID.self) { ids in
                if let source = library.sources.first(where: { $0.id == ids.first }) {
                    Button(openLabel(source)) { open(source) }
                        .disabled(!canOpen(source))
                    Divider()
                    Button("Edit…") { editing = source }
                    Button("Remove", role: .destructive) { library.remove(source) }
                }
            } primaryAction: { ids in
                editing = library.sources.first { $0.id == ids.first }
            }
            .onDeleteCommand { if let selected { library.remove(selected) } }
            .overlay {
                if shown.isEmpty && newServer == nil {
                    Text("No Sources").foregroundStyle(.secondary)
                }
            }
            if newServer != nil { newServerRow }
            Divider()
            sourcesBar
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.separator))
            // For every device: a NAS's disks spin up for each look.
            VStack(alignment: .leading) {
                HStack {
                    Picker("Look for videos", selection: Binding(get: { library.crawlEvery }, set: { library.setCrawlEvery($0) })) {
                        ForEach(Library.crawlChoices, id: \.hours) { Text($0.name).tag($0.hours) }
                    }
                    .pickerStyle(.menu)
                    .fixedSize()
                    Spacer()
                    // Now, as File › Refresh Library does, under when it
                    // last did.
                    Button("Refresh Library") { Task { await library.refresh() } }
                        .disabled(!library.hasLibrary || library.activity != nil)
                        .help(library.activity != nil ? "Already under way" : "Catch up with your devices, then look for new videos")
                }
                Text("More often finds new videos sooner; less often lets a NAS's disks sleep, as each look wakes them. For everyone in the library.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .padding(.top, 4)
        }
        .padding()
        // A folder to serve from this Mac: a local one, or a mounted
        // share's (e.g., /Volumes/Shared).
        .fileImporter(isPresented: $choosingFolder, allowedContentTypes: [.folder]) { result in
            guard case .success(let url) = result else { return }
            Task { await library.addFolder(url.path) }
        }
        .fileDialogMessage("Choose a folder of videos to share with your devices.")
        .fileDialogConfirmationLabel("Add")
        .sheet(item: $editing) { SourceSheet(source: $0) }
    }

    /// A server's row being added, as Xcode's lists add one: its address
    /// typed in place, Return adding it (a beep if it isn't one), Escape, or
    /// leaving it empty, giving it up. Its quality and names to skip are its
    /// sheet's, once it's there.
    private var newServerRow: some View {
        Label {
            TextField("Server Address", text: Binding(get: { newServer ?? "" }, set: { newServer = $0 }), prompt: Text(verbatim: "nas.local/Video/Movies/"))
                .labelsHidden()
                .textFieldStyle(.plain)
                .focused($typingAddress)
                .onSubmit {
                    if library.addServer(newServer ?? "") { newServer = nil } else { NSSound.beep() }
                }
                .onExitCommand { newServer = nil }
        } icon: {
            Image(systemName: "server.rack").rowSymbol()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .onAppear { typingAddress = true }
        .onChange(of: typingAddress) { _, typing in
            if !typing, (newServer ?? "").isEmpty { newServer = nil }
        }
    }

    /// The source selected, if any.
    private var selected: Source? { library.sources.first { $0.id == selection } }

    /// The table's foot: Add Folder and Add Server, − (the selected, as
    /// Delete does; confirmed), and when it last updated at its end, as Mail
    /// says at its mailboxes' foot (refreshing is File › Refresh Library's).
    private var sourcesBar: some View {
        HStack(spacing: 0) {
            Button { choosingFolder = true } label: {
                Image(systemName: "folder.badge.plus").frame(width: 28, height: 22)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Add Folder…")
            .help("Add a folder on this Mac")
            // No server rack with a badge: a drive's, as a NAS is one.
            Button { newServer = "" } label: {
                Image(systemName: "externaldrive.badge.plus").frame(width: 28, height: 22)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Add Server")
            .help("Add a server, such as a NAS")
            Divider().frame(height: 14)
            Button { if let selected { library.remove(selected) } } label: {
                Image(systemName: "minus").frame(width: 24, height: 22)
            }
            .buttonStyle(.borderless)
            .disabled(selected == nil)
            .accessibilityLabel("Remove")
            .help(selected == nil ? "Select a source to remove it" : "Remove this source and its videos, on every device")
            Spacer()
            RefreshStatus()
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .padding(.trailing, 8)
        }
        .padding(.leading, 4)
        .background(.quinary)
    }

    /// How its last look here went, under its name, as Mail shows an
    /// account's: the warning and "Couldn't be reached" (the reason its
    /// help), or "Away", dimmed; nothing once it's crawled.
    @ViewBuilder private func status(_ source: Source) -> some View {
        if let status = source.status {
            HStack(spacing: 4) {
                if source.failure != nil { WarningSymbol() }
                Text(status)
            }
            .font(.callout)
            .foregroundStyle(source.failure != nil ? .secondary : .tertiary)
        }
    }

    /// A folder on this Mac opens in the Finder; a server, in the browser,
    /// which shows its listing.
    private func openLabel(_ source: Source) -> String {
        library.folder(of: source) == nil ? "Open in Browser" : "Show in Finder"
    }

    private func canOpen(_ source: Source) -> Bool {
        guard let folder = library.folder(of: source) else { return URL(web: source.reached) != nil }
        return !library.unavailableFolders.contains(folder.prefix)
    }

    private func open(_ source: Source) {
        if let folder = library.folder(of: source) {
            NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: folder.path)
        } else if let url = URL(web: source.reached) {
            NSWorkspace.shared.open(url)
        }
    }
}

/// Editing a source: where its files' quality comes from, and names to
/// skip (a server's added by its address alone, in the table's row).
private struct SourceSheet: View {
    let source: Source
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var quality = ""
    @State private var from = Source.QualityFrom.path
    /// The prefix of names to skip, none if empty.
    @State private var skip = ""
    /// For a folder of this Mac, the folder it's served from, which
    /// Choose… changes.
    @State private var path: String?
    @State private var choosing = false
    /// A server's address, as shown and typed: changed, it moves there
    /// (`moveServer`).
    @State private var address = ""

    var body: some View {
        form
        .frame(width: 480)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    let chosen = Source.Quality(from: from, name: quality)
                    // Another address is another source, with these settings.
                    if path == nil, address != shownAddress {
                        let (source, skip) = (source, skip)
                        Task { await library.moveServer(source, to: address, quality: chosen, skip: skip) }
                        return dismiss()
                    }
                    if chosen != source.qualitySetting { library.setQuality(source.id, chosen) }
                    if skip != source.skip { library.setSkip(source.id, skip) }
                    if let folder = library.folder(of: source), let path, path != folder.path {
                        Task { await library.changeFolder(folder, to: path) }
                    }
                    dismiss()
                }
                .disabled((from == .named && quality.isEmpty) || (path == nil && Library.webAddress(address) == nil))
            }
        }
        .onAppear {
            quality = source.quality
            from = source.quality_from
            skip = source.skip
            path = library.folder(of: source)?.path
            address = shownAddress
        }
    }

    /// A server's address as shown, decoded.
    private var shownAddress: String { source.reached.removingPercentEncoding ?? source.reached }

    /// A server's address, which moves it, or a folder of
    /// this Mac, which Choose… changes, as the Downloads pane's; and what
    /// can change, as Settings' forms are.
    private var form: some View {
        Form {
            if let path {
                Section {
                    LabeledContent("Folder") {
                        HStack {
                            Text((path as NSString).abbreviatingWithTildeInPath)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .help(path)
                            Button("Show in Finder", systemImage: "folder") {
                                NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: path)
                            }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.borderless)
                            .help("Show in Finder")
                            Button("Choose…") { choosing = true }
                        }
                    }
                } footer: {
                    Text("Moved its videos (to a new drive, say)? Choose where they are now; they stay in the library.")
                        .foregroundStyle(.secondary)
                }
            } else {
                Section {
                    TextField("Address", text: $address, prompt: Text(verbatim: "nas.local/Video/Movies/"))
                }
            }
            Section {
                SourceQualityPicker(from: $from, name: $quality)
                TextField("Skip Names Starting With", text: $skip, prompt: Text("None"))
            } footer: {
                Text("Quality, for choosing which copy plays, comes from each video's name, else the nearest folder naming one (TV Shows/1080p/…). If neither does, name one here. Skip leaves out folders and titles whose names start with it.")
                    .foregroundStyle(.secondary)
            }
            // As it is now, so one removed leaves the list.
            if let current = library.sources.first(where: { $0.id == source.id }) {
                UnavailableFolders(source: current)
            }
        }
        .formStyle(.grouped)
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result { path = url.path }
        }
        .fileDialogMessage("Choose where this folder's videos are now.")
        .fileDialogConfirmationLabel("Choose")
    }
}
#endif
