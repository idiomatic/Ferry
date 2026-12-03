#if os(macOS)
import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct SourcesPane: View {
    @Environment(Library.self) private var library
    @State private var selection: Source.ID?
    @State private var editing: Source?
    /// A server being added, its address as typed so far, in a row at the
    /// list's end; nil while none is.
    @State private var newServer: String?
    @FocusState private var typingAddress: Bool
    @State private var choosingFolder = false

    var body: some View {
        // Devices' downloads are theirs to manage (see Downloads).
        let shown = library.sources.filter { !$0.managed }
        Form {
            // The list, and at its foot Add Folder, Add Server, and −, and
            // when it last updated, as System Settings' Login Items has.
            Section {
                // Over the count, clear of the info button beside it.
                ListBox(heading: ListHeading(leading: "Source", trailing: "Videos", inset: Self.infoWidth + 8)) {
                    if shown.isEmpty && newServer == nil {
                        ListEmpty(text: "No Sources")
                    } else {
                        SelectableList(selection: $selection, order: shown.map(\.id), delete: remove, open: { id in editing = shown.first { $0.id == id } }) {
                            ForEach(shown) { source in
                                row(source)
                                    .selectableRow(source.id) { editing = source }
                                    .contextMenu { menu(source) }
                            }
                            if newServer != nil { newServerRow }
                        }
                    }
                } footer: {
                    ListFooter {
                        FooterButton(title: "Add Folder…", systemImage: "folder.badge.plus", help: "Add a folder on this Mac") { choosingFolder = true }
                        // No server rack with a badge: a drive's, as a NAS is one.
                        FooterButton(title: "Add Server", systemImage: "externaldrive.badge.plus", help: "Add a server, such as a NAS") { newServer = "" }
                        FooterSeparator()
                        FooterButton(title: "Remove", systemImage: "minus", help: selected == nil ? "Select a source to remove it" : "Remove this source and its videos, on every device") {
                            if let selection { remove(selection) }
                        }
                        .disabled(selected == nil)
                    } trailing: {
                        RefreshStatus()
                    }
                }
            } footer: {
                Text("The folders and servers holding your videos, such as a NAS. Every device in the library plays from them.")
            }
            // For every device: a NAS's disks spin up for each look.
            Section {
                Picker("Look for videos", selection: Binding(get: { library.crawlEvery }, set: { library.setCrawlEvery($0) })) {
                    ForEach(Library.crawlChoices, id: \.hours) { Text($0.name).tag($0.hours) }
                }
                // Now, as File › Refresh Library does, at the row's end, as
                // System Settings' buttons of a section are.
                HStack {
                    Spacer()
                    Button("Refresh Library") { Task { await library.refresh() } }
                        .disabled(!library.hasLibrary || library.activity != nil)
                        .help(library.activity != nil ? "Already under way" : "Catch up with your devices, then look for new videos")
                }
            } footer: {
                Text("More often finds new videos sooner; less often lets a NAS's disks sleep, as each look wakes them. For everyone in the library.")
            }
        }
        .formStyle(.grouped)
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

    /// The width of each row's info button, its symbol's column.
    private static let infoWidth: CGFloat = 18

    /// A source's actions, as its context menu has them.
    @ViewBuilder private func menu(_ source: Source) -> some View {
        Button(openLabel(source)) { open(source) }
            .disabled(!canOpen(source))
        Divider()
        Button("Settings…") { editing = source }
        Button("Remove", role: .destructive) { library.remove(source) }
    }

    /// A source's row: its symbol, name, and status under it; its videos,
    /// and ⓘ, opening its settings, as System Settings' Bluetooth devices
    /// have, at its end.
    @ViewBuilder private func row(_ source: Source) -> some View {
        HStack {
            if let folder = library.folder(of: source) {
                let unavailable = library.unavailableFolders.contains(folder.prefix)
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(folder.name) + Text(unavailable ? "  unavailable on this Mac" : "  on this Mac").foregroundStyle(.secondary)
                        status(source)
                    }
                } icon: {
                    Image(systemName: unavailable ? "folder.badge.questionmark" : "folder")
                        .listSymbol()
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
                        .listSymbol()
                }
                .lineLimit(1)
                .truncationMode(.middle)
                .help(source.statusText ?? source.reached.removingPercentEncoding ?? source.reached)
            }
            Spacer()
            Text(source.copies.formatted())
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .fixedSize()
            Button("Settings…", systemImage: "info.circle") { editing = source }
                // Its glyph at the row's end, on the edge the heading and the
                // foot's words end on.
                .frame(width: Self.infoWidth, alignment: .trailing)
                .help("Settings")
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
        }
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
            Image(systemName: "server.rack").listSymbol()
        }
        // As a selectable row's.
        .padding(.horizontal, SelectableRow.inset)
        .padding(.vertical, 4)
        .onAppear { typingAddress = true }
        .onChange(of: typingAddress) { _, typing in
            if !typing, (newServer ?? "").isEmpty { newServer = nil }
        }
    }

    /// The source selected, if any.
    private var selected: Source? { library.sources.first { $0.id == selection } }

    /// Removes a source, unconfirmed, as its files stay and it's added
    /// again as easily.
    private func remove(_ id: Source.ID) {
        if let source = library.sources.first(where: { $0.id == id }) { library.remove(source) }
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
/// skip (a server's added by its address alone, in the list's row).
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
                    HStack {
                        TextField("Address", text: $address, prompt: Text(verbatim: "nas.local/Video/Movies/"))
                        // As the list's context menu has it; the address
                        // saved, not as typed.
                        Button("Open in Browser", systemImage: "safari") {
                            if let url = URL(web: source.reached) { NSWorkspace.shared.open(url) }
                        }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .disabled(URL(web: source.reached) == nil)
                        .help("Open in Browser")
                    }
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
