#if os(macOS)
import AppKit
import FerryKit
import SwiftUI
import UniformTypeIdentifiers

/// Settings' Sources: the library's sources (devices' downloads aside,
/// theirs to manage) as System Settings' Login Items lists, each opening
/// its sheet; Add Folder, Add Server, and − at its foot; the app's own
/// sections before it (`above`: sharing this Mac's folders, its switch
/// above them as System Settings' File Sharing has it) and after (`more`:
/// when it looks, and looking now).
public struct SourcesPane<Model: SourcesModel, Above: View, More: View>: View {
    let model: Model
    let above: Above
    let more: More
    @State private var selection: Model.Source.ID?
    @State private var editing: Model.Source?
    /// Whether a server's being added, in the sheet its row's ⓘ opens.
    @State private var addingServer = false
    @State private var choosingFolder = false

    public init(_ model: Model, @ViewBuilder above: () -> Above, @ViewBuilder more: () -> More) {
        self.model = model
        self.above = above()
        self.more = more()
    }

    public var body: some View {
        // Devices' downloads are theirs to manage (see Downloads).
        let shown = model.sources.filter { !$0.isDownloads }
        let words = model.sourceWords
        Form {
            above
            // The list, and at its foot Add Folder, Add Server, and −, as
            // System Settings' Login Items has.
            Section {
                // Over the count, clear of the info button beside it.
                ListBox(heading: ListHeading(leading: "Source", trailing: words.counted, inset: Self.infoWidth + 8)) {
                    if shown.isEmpty {
                        ListEmpty(text: "No Sources", detail: "Add a folder on this Mac or a server, such as a NAS, with the buttons below.")
                    } else {
                        SelectableList(selection: $selection, order: shown.map(\.id), delete: remove, open: { id in editing = shown.first { $0.id == id } }) {
                            ForEach(shown) { source in
                                row(source)
                                    .selectableRow(source.id) { editing = source }
                                    .contextMenu { menu(source) }
                            }
                        }
                    }
                } footer: {
                    ListFooter {
                        FooterButton(title: "Add Folder…", systemImage: "folder.badge.plus", help: "Add a folder on this Mac") { choosingFolder = true }
                        // No server rack with a badge: a drive's, as a NAS is one.
                        FooterButton(title: "Add Server", systemImage: "externaldrive.badge.plus", help: "Add a server, such as a NAS") { addingServer = true }
                        FooterSeparator()
                        FooterButton(title: "Remove", systemImage: "minus", help: selected == nil ? "Select a source to remove it" : "Remove this source and its \(words.items), on every device") {
                            if let selection { remove(selection) }
                        }
                        .disabled(selected == nil)
                    }
                }
            } footer: {
                Text("The folders and servers that hold your \(words.items), such as a NAS. Every device in the library plays from them.")
            }
            more
        }
        .formStyle(.grouped)
        // A folder to serve from this Mac: a local one, or a mounted
        // share's (e.g., /Volumes/Shared).
        .fileImporter(isPresented: $choosingFolder, allowedContentTypes: [.folder]) { result in
            guard case .success(let url) = result else { return }
            Task { await model.addFolder(url.path) }
        }
        .fileDialogMessage("Choose a folder of \(words.items) to share with your devices.")
        .fileDialogConfirmationLabel("Add")
        .sheet(item: $editing) { SourceSheet(model: model, source: $0) }
        // Its address and settings, before its first look.
        .sheet(isPresented: $addingServer) { SourceSheet(model: model, source: nil) }
    }

    /// The width of each row's info button, its symbol's column.
    private static var infoWidth: CGFloat { 18 }

    /// A source's actions, as its context menu has them: Show in Finder or
    /// Open in Browser only where it can, as a context menu hides what it
    /// can't do (the row says a folder's unavailable).
    @ViewBuilder private func menu(_ source: Model.Source) -> some View {
        if canOpen(source) {
            Button(model.servedFolder(of: source) == nil ? "Open in Browser" : "Show in Finder") { open(source) }
            Divider()
        }
        Button("Settings…") { editing = source }
        Button("Remove", role: .destructive) { model.remove(source) }
    }

    /// A source's row: its symbol, name, and status under it; its count,
    /// and ⓘ, opening its settings, as System Settings' Bluetooth devices
    /// have, at its end.
    @ViewBuilder private func row(_ source: Model.Source) -> some View {
        HStack {
            if let folder = model.servedFolder(of: source) {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        // Where it is, as Downloads' folder says it (`FolderRow`).
                        Text(folder.name) + Text("  in \(FolderRow.parent(folder.path))").foregroundStyle(.listSecondary)
                        if folder.unavailable && source.status == nil {
                            Text("Unavailable").font(.callout).foregroundStyle(.listSecondary)
                        } else {
                            status(source)
                        }
                    }
                } icon: {
                    Image(systemName: folder.unavailable ? "folder.badge.questionmark" : "folder")
                        .listSymbol()
                }
                .labelStyle(.listRow)
                .help(source.statusText ?? (folder.unavailable ? "\(folder.path) isn't there; its \(model.sourceWords.items) are dimmed until it's back" : folder.path))
            } else {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        // Folders of it on drives that aren't there.
                        let unavailable = source.unavailableCount
                        Text(source.shownName) + Text(unavailable == 0 ? "" : "  \(unavailable == 1 ? "a folder" : "\(unavailable) folders") unavailable").foregroundStyle(.listSecondary)
                        status(source)
                    }
                } icon: {
                    Image(systemName: "server.rack")
                        .listSymbol()
                }
                .labelStyle(.listRow)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(source.statusText ?? source.reached.removingPercentEncoding ?? source.reached)
            }
            Spacer()
            Text(source.copies.formatted())
                .monospacedDigit()
                .foregroundStyle(.listSecondary)
                .fixedSize()
            Button("Settings…", systemImage: "info.circle") { editing = source }
                // Its glyph at the row's end, on the edge the heading and the
                // foot's words end on.
                .frame(width: Self.infoWidth, alignment: .trailing)
                .help("Settings")
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .foregroundStyle(.listSecondary)
        }
    }

    /// The source selected, if any.
    private var selected: Model.Source? { model.sources.first { $0.id == selection } }

    /// Removes a source, unconfirmed, as its files stay and it's added
    /// again as easily.
    private func remove(_ id: Model.Source.ID) {
        if let source = model.sources.first(where: { $0.id == id }) { model.remove(source) }
    }

    /// How its last look here went, under its name, as Mail shows an
    /// account's: the warning and "Couldn't be reached" (the reason its
    /// help), or the app's words for declining it; or "Away", dimmed;
    /// nothing once it's crawled.
    @ViewBuilder private func status(_ source: Model.Source) -> some View {
        if let status = source.status {
            let warns = source.lastCrawl?.warns == true
            HStack(spacing: 4) {
                if warns { WarningSymbol() }
                Text(status)
            }
            .font(.callout)
            .foregroundStyle(warns ? .listSecondary : .listTertiary)
        }
    }

    /// A folder on this Mac opens in the Finder, while it's there; a
    /// server, in the browser, which shows its listing, if it's a web
    /// address.
    private func canOpen(_ source: Model.Source) -> Bool {
        guard let folder = model.servedFolder(of: source) else { return URL(web: source.reached) != nil }
        return !folder.unavailable
    }

    private func open(_ source: Model.Source) {
        if let folder = model.servedFolder(of: source) {
            NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: folder.path)
        } else if let url = URL(web: source.reached) {
            NSWorkspace.shared.open(url)
        }
    }
}

/// A source's settings, as its row's ⓘ opens them, or a server's being
/// added (`source` nil), alike, so they're set before its first look: its
/// address (or a folder of this Mac), and its app's settings.
private struct SourceSheet<Model: SourcesModel>: View {
    let model: Model
    let source: Model.Source?
    @Environment(\.dismiss) private var dismiss
    @State private var settings: Model.Settings
    /// For a folder of this Mac, the folder it's served from, which
    /// Change… changes.
    @State private var path: String?
    @State private var choosing = false
    /// A server's address, as shown and typed: changed, it moves there
    /// (`moveServer`).
    @State private var address = ""
    @FocusState private var typingAddress: Bool

    init(model: Model, source: Model.Source?) {
        self.model = model
        self.source = source
        _settings = State(initialValue: model.settings(of: source))
    }

    var body: some View {
        form
        .frame(width: 480)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button(source == nil ? "Add" : "Save", action: save)
                    .disabled(!model.canSave(settings) || (path == nil && (webAddress(address) == nil || taken != nil)))
            }
        }
        .onAppear {
            guard let source else { return typingAddress = true }
            path = model.servedFolder(of: source)?.path
            address = shownAddress
        }
    }

    /// A server's address as shown, decoded; none while adding.
    private var shownAddress: String { source.map { $0.reached.removingPercentEncoding ?? $0.reached } ?? "" }

    /// The address typed, as compared (`sourceAddress`); nil if it isn't
    /// one.
    private var typed: String? { webAddress(address).flatMap(sourceAddress) }

    /// Whether the address typed is the source's own, however typed
    /// ("nas.local/Video" for "http://nas.local/Video/").
    private var unmoved: Bool {
        guard let source, let typed else { return false }
        return typed == sourceAddress(source.reached)
    }

    /// Another source at the address typed, which it can't be added or
    /// moved to.
    private var taken: Model.Source? {
        guard path == nil, let typed, !unmoved else { return nil }
        return model.sources.first { $0.id != source?.id && sourceAddress($0.reached) == typed }
    }

    private func save() {
        guard let source else {
            model.addServer(address, settings)
            return dismiss()
        }
        // Another address is another source, with these settings; the same
        // one, however typed, isn't.
        if path == nil, !unmoved {
            let (address, settings) = (address, settings)
            Task { await model.moveServer(source, to: address, settings) }
            return dismiss()
        }
        if settings != model.settings(of: source) { model.setSettings(source, settings) }
        if let folder = model.servedFolder(of: source), let path, path != folder.path {
            Task { await model.changeFolder(source, to: path) }
        }
        dismiss()
    }

    /// A server's address, which moves it, or a folder of this Mac, which
    /// Change… changes, as the Downloads pane's; and what can change, as
    /// Settings' forms are.
    private var form: some View {
        let words = model.sourceWords
        return Form {
            if let path {
                Section {
                    FolderRow(path: path) { choosing = true }
                } footer: {
                    Text("If you moved its \(words.items), such as to a new drive, choose where they are now. They stay in the library.")
                        .foregroundStyle(.secondary)
                }
            } else {
                Section {
                    HStack {
                        TextField("Address", text: $address, prompt: Text(verbatim: words.example))
                            .focused($typingAddress)
                        // As the list's context menu has it; the address
                        // saved, not as typed (none while adding).
                        if let source {
                            Button("Open in Browser", systemImage: "safari") {
                                if let url = URL(web: source.reached) { NSWorkspace.shared.open(url) }
                            }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.borderless)
                            .disabled(URL(web: source.reached) == nil)
                            .help("Open in Browser")
                        }
                    }
                } footer: {
                    if let taken {
                        Text("\(taken.shownName) has this address already. Change that source's settings instead, or remove it first.")
                            .foregroundStyle(.secondary)
                    } else if source == nil {
                        // Verbatim, so its example isn't made a link.
                        Text(verbatim: "The web address of a folder of \(words.items), such as http://\(words.example).")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            // As it is now, so one removed shows none of its own.
            model.settingsForm(model.sources.first { $0.id == source?.id }, $settings)
        }
        .formStyle(.grouped)
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result { path = url.path }
        }
        .fileDialogMessage("Choose where this folder's \(words.items) are now.")
        .fileDialogConfirmationLabel("Choose")
    }
}
#endif
