// The iPhone's Settings: a sheet of grouped sections (People, Devices,
// Sources, Downloads); the Mac's are its Settings window's panes
// (Settings/ManageView.swift). Names are typed in place; only what's hard
// to undo is confirmed. What an action came to (`SaidBar`), confirming
// (`confirming`), removing a source, and folders to skip as typed are
// both's; leaving and removing someone are confirmed as FerryKit does.

import CFerry
import FerryKit
import FreightKit
import SwiftUI

#if os(iOS)
/// The iPhone's Settings: a sheet of grouped sections.
struct SettingsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(Model.self) private var model

    var body: some View {
        NavigationStack {
            Form {
                PeopleSection()
                DevicesSection()
                SourcesSection()
                LeavingNowRows(header: "Downloads")
                DownloadsSection()
                TranscriptsSection()
            }
            .safeAreaInset(edge: .bottom) { SaidBar() }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .onAppear { model.sharing?.settingsAppeared() }
        .onDisappear { model.sharing?.settingsDisappeared() }
    }
}
#endif

/// What an action came to, if it failed, along the foot, for a few seconds.
struct SaidBar: View {
    @Environment(Model.self) private var model

    var body: some View {
        if let said = model.sharing?.said {
            Text(said)
                .font(.callout)
                .foregroundStyle(.red)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20).padding(.vertical, 8)
                .background(.bar)
        }
    }
}

extension View {
    /// Confirms what's hard to undo with an alert, while `item` is set: its
    /// title naming it, its message saying what's lost, Cancel and the
    /// action (destructive, in red).
    func confirming<Item>(_ item: Binding<Item?>, title: @escaping (Item) -> String, message: @escaping (Item) -> String, action: String, perform: @escaping (Item) -> Void) -> some View {
        alert(
            item.wrappedValue.map(title) ?? "",
            isPresented: Binding(get: { item.wrappedValue != nil }, set: { if !$0 { item.wrappedValue = nil } }),
            presenting: item.wrappedValue
        ) { v in
            Button(action, role: .destructive) { perform(v) }
            Button("Cancel", role: .cancel) {}
        } message: { v in
            Text(message(v))
        }
    }
}

#if os(iOS)
/// A name typed in place, beside what it names ("You", "This iPhone"), as
/// iOS's Settings has one: saved on Return, on leaving the field, and on
/// closing Settings.
private struct NameField: View {
    let label: String
    let name: String
    var prompt = "Name"
    /// A name to start with if it has none, saved unless changed or
    /// cleared.
    var suggested: String?
    let save: (String) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        LabeledContent(label) {
            TextField(label, text: $text, prompt: Text(prompt))
                .labelsHidden()
                .multilineTextAlignment(.trailing)
                .submitLabel(.done)
                .focused($focused)
        }
        .onAppear { text = name.isEmpty ? suggested ?? "" : name }
        .onChange(of: name) { _, now in if !focused { text = now } }
        .onSubmit(commit)
        .onChange(of: focused) { _, now in if !now { commit() } }
        .onDisappear(perform: commit)
    }

    private func commit() {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return text = name }
        if trimmed != name { save(trimmed) }
    }
}

// People.

private struct PeopleSection: View {
    @Environment(Model.self) private var model
    @State private var removing: Member?
    @State private var leaving = Leaving()

    var body: some View {
        if let sharing = model.sharing {
            Section {
                ForEach(sharing.members.sorted { $0.you && !$1.you }) { m in
                    if m.you {
                        NameField(label: "You", name: m.name ?? "", prompt: "Your Name", suggested: Platform.personName) { name in
                            sharing.change("rename you") { try sharing.library.namePerson(m.id, name) }
                        }
                    } else {
                        HStack {
                            Label(m.name ?? "Someone", systemImage: "person")
                            Spacer()
                            Button { removing = m } label: { Image(systemName: "minus.circle") }
                                .buttonStyle(.borderless)
                        }
                    }
                }
            } header: {
                Text("People")
            } footer: {
                Text("Share the library with the people you listen with. Each keeps their own places and lists.")
            }
            .confirmsRemoving(member: $removing, sharing)
            NewDevicesSection(whose: .someoneNew)
            Section {
                if leaving.underWay {
                    HStack {
                        ProgressView()
                        Text("Leaving…").foregroundStyle(.secondary)
                    }
                } else {
                    Button("Leave This Library…", role: .destructive, action: leaving.ask)
                }
            } footer: {
                if let problem = leaving.problem { Text(problem).foregroundStyle(.red) }
            }
            .confirmsLeaving(leaving, sharing)
        }
    }
}

// Devices.

private struct DevicesSection: View {
    @Environment(Model.self) private var model
    @State private var removing: Device?

    var body: some View {
        if let sharing = model.sharing {
            Section {
                ForEach(sharing.devices.sorted { $0.you && !$1.you }) { d in
                    HStack {
                        Image(systemName: d.symbol).frame(width: 24).foregroundStyle(.secondary)
                        if d.you {
                            NameField(label: "This \(ThisDevice.kind)", name: d.name ?? "") { name in
                                sharing.change("rename this \(ThisDevice.kind)") { try sharing.library.nameDevice(d.id, name) }
                            }
                        } else {
                            VStack(alignment: .leading) {
                                Text(d.name ?? d.model ?? "Device")
                                Text(d.seenText).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button { removing = d } label: { Image(systemName: "minus.circle") }
                                .buttonStyle(.borderless)
                        }
                    }
                }
            } header: {
                Text("Your Devices")
            } footer: {
                Text("Your devices share your places and lists. Remove one you've given away or no longer use. It leaves the library the next time it catches up, and can come back only by joining again.")
            }
            .confirming($removing, title: { "Remove “\($0.name ?? $0.model ?? "This Device")”?" },
                        message: { "\($0.name ?? "It") leaves the library the next time it catches up, and its downloads are forgotten. To come back, it joins again." },
                        action: "Remove") { d in
                sharing.change("remove it") { try sharing.library.removeDevice(d.id) }
            }
            NewDevicesSection(whose: .yours)
        }
    }
}

// Sources.

private struct SourcesSection: View {
    @Environment(Model.self) private var model
    @State private var address = ""
    @State private var skips = ""
    @State private var removing: Source?

    var body: some View {
        if let sharing = model.sharing {
            Section {
                ForEach(sharing.sources.filter { !$0.isDownloads }) { s in
                    let folder = sharing.folder(of: s)
                    HStack {
                        if s.last == FREIGHT_LAST_FAILED || s.last == FREIGHT_LAST_DECLINED {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
                                .help(s.lastCause ?? "Couldn't be reached")
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            if let folder {
                                (Text(folder.name) + Text("  on this Mac").foregroundStyle(.secondary)).lineLimit(1)
                                    .help(folder.path)
                            } else {
                                Text(s.shown).lineLimit(1).truncationMode(.middle)
                            }
                            Text(detail(s)).font(.caption).foregroundStyle(.secondary)
                        }
                        .opacity(s.last == FREIGHT_LAST_AWAY ? 0.5 : 1)
                        Spacer()
                        Button { removing = s } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless)
                    }
                }
                HStack {
                    if sharing.crawling {
                        ProgressView().controlSize(.small)
                        Text("Looking for new books…").foregroundStyle(.secondary)
                    } else {
                        Button("Look for New Books") { Task { await sharing.refresh() } }
                        if let c = sharing.crawled {
                            Text(c.failure.map { "Failed: \($0)" } ?? "Looked \(c.at.formatted(.relative(presentation: .named)))")
                                .font(.caption).foregroundStyle(c.failure == nil ? Color.secondary : Color.red)
                        }
                    }
                }
            } header: {
                Text("Sources")
            }
            .confirming($removing, title: { sharing.folder(of: $0).map { "Remove “\($0.name)”?" } ?? "Remove “\($0.shown)”?" },
                        message: { "Its \($0.copies == 1 ? "one file goes" : "\($0.copies.formatted()) files go") from the library, on every device, though the files themselves stay where they are. You can add it again." },
                        action: "Remove") { s in
                sharing.removeSource(s)
                model.reload()
            }
            Section {
                TextField("Address", text: $address, prompt: Text("http://nas/Audiobooks/"))
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                TextField("Skip", text: $skips, prompt: Text("Folders to skip, comma-separated"))
                    .autocorrectionDisabled()
                Button("Add Server") {
                    let prefixes = Source.skips(typed: skips)
                    sharing.change("add that server") { try sharing.library.addServer(address, skips: prefixes) }
                    address = ""
                    skips = ""
                }
                .disabled(address.trimmingCharacters(in: .whitespaces).isEmpty)
            } header: {
                Text("Add a Server")
            } footer: {
                Text("The web address of a folder of audiobooks on a server, such as a NAS. Skip folders holding duplicates or rips in progress.")
            }
        }
    }

    private func detail(_ s: Source) -> String {
        var parts = ["\(s.copies) files"]
        if !s.skips.isEmpty { parts.append("skipping \(s.skips.joined(separator: ", "))") }
        switch s.last {
        case FREIGHT_LAST_FAILED: parts.append("couldn't be reached")
        case FREIGHT_LAST_DECLINED: parts.append("not looked through")
        case FREIGHT_LAST_AWAY: parts.append("away")
        default: if let at = s.lastAt { parts.append("looked \(at.formatted(.relative(presentation: .named)))") }
        }
        return parts.joined(separator: " · ")
    }
}

// Downloads.

/// Transcripts: whether words the speech model was less sure of are
/// highlighted, as the Mac's View › Highlight Uncertain Words.
private struct TranscriptsSection: View {
    @AppStorage(TranscriptText.showsConfidenceKey) private var showsConfidence = TranscriptText.showsConfidenceByDefault

    var body: some View {
        Section {
            Toggle("Highlight Uncertain Words", isOn: $showsConfidence)
        } header: {
            Text("Transcripts")
        } footer: {
            Text("The less sure the speech model was of a word, the more it's highlighted.")
        }
    }
}

private struct DownloadsSection: View {
    @Environment(Model.self) private var model
    /// A book whose download is the only copy anywhere, its deletion being
    /// confirmed.
    @State private var deleting: Downloads.Wanted?

    var body: some View {
        if let sharing = model.sharing {
            let d = sharing.downloads
            Section {
                // The app's own folder, its space alone said.
                if let d {
                    LabeledContent("Used by Downloads", value: ByteCount.string(d.used))
                }
                if let free = d?.free {
                    LabeledContent("Available", value: ByteCount.string(free))
                }
                if let d, !d.wanted.isEmpty {
                    ForEach(d.wanted) { w in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(model.books.first { $0.key == w.book }?.name ?? w.book).lineLimit(1)
                                Text(w.held >= w.bytes ? "\(w.encoding) · \(ByteCount.string(w.bytes))" : "\(w.encoding) · \(ByteCount.string(w.held)) of \(ByteCount.string(w.bytes))")
                                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                            }
                            Spacer()
                            if w.held < w.bytes {
                                ProgressView(value: Double(w.held), total: Double(max(1, w.bytes))).frame(width: 80)
                            }
                            Button {
                                if model.books.first(where: { $0.key == w.book })?.onlyCopy == true { return deleting = w }
                                sharing.unwant(w.book)
                            } label: { Image(systemName: "trash") }
                                .buttonStyle(.borderless)
                                .help("Delete the download")
                        }
                    }
                } else {
                    Text("Nothing downloaded. Download a book from its page.").foregroundStyle(.secondary)
                }
            } footer: {
                if sharing.noRoom {
                    Text("Some downloads are waiting for space: downloads leave \(ByteCount.string(Platform.floorBytes)) free.").foregroundStyle(.orange)
                } else {
                    Text("Downloaded books play even when their source is off or out of reach. Downloads always leave \(ByteCount.string(Platform.floorBytes)) free.")
                }
            }
            .confirming($deleting, title: { w in "Delete the Download of “\(name(w))”?" },
                        message: { w in "\(name(w)) is only on this \(ThisDevice.kind): deleting its download loses it for good." },
                        action: "Delete Download") { sharing.unwant($0.book) }
        }
    }

    /// A book's name, else its key.
    private func name(_ w: Downloads.Wanted) -> String {
        model.books.first { $0.key == w.book }?.name ?? w.book
    }
}

/// Leaving Now (FreightKit's), as Cinematheque's iPhone has it: atop
/// Settings' downloads (under their heading, `header`) and the Downloaded
/// shelf; the screen kept on until what's asked for is here, saying what
/// it waits on.
struct LeavingNowRows: View {
    var header: String? = nil
    @Environment(Model.self) private var model

    var body: some View {
        if let sharing = model.sharing {
            let coming = sharing.downloads?.coming ?? []
            LeavingNowSection(sharing.leaving, header: header, app: "Phonotheque", coming: !coming.isEmpty,
                              done: coming.reduce(0) { $0 + $1.held }, total: coming.reduce(0) { $0 + $1.bytes },
                              problem: sharing.downloadFailure.map { $0.short(model.bookName($0.book)) }
                                  ?? (sharing.noRoom ? "Some downloads are waiting for space: downloads leave \(ByteCount.string(Platform.floorBytes)) free." : nil))
        }
    }
}
#endif
