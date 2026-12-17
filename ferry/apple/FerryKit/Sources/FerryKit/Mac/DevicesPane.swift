#if os(macOS)
import AppKit
import SwiftUI

/// Settings' Devices: this person's devices, named in place and removed at
/// the list's foot, as System Settings' Login Items; New Devices, adding
/// one by its code; the app's own sections (`more`, such as sharing on
/// the network); and this Mac's leaving at the pane's foot.
public struct DevicesPane<Library: LibraryModel, More: View>: View {
    let library: Library
    let more: More
    @State private var selection: Device.ID?
    /// The device whose name is being edited in its row, if any.
    @State private var renaming: Device.ID?
    /// This Mac's leaving, as − on it or Leave This Library… asks.
    @State private var leaving = Leaving()
    /// Another device of yours being removed, once confirmed.
    @State private var removing: Device?
    /// Closes Settings once this Mac has left: there's nothing to set.
    @Environment(\.dismiss) private var dismiss

    public init(_ library: Library, @ViewBuilder more: () -> More) {
        self.library = library
        self.more = more()
    }

    public var body: some View {
        let devices = library.devices.sorted { $0.you && !$1.you }
        Form {
            // The list, and at its foot − (adding is New Devices'), as System
            // Settings' Login Items has.
            Section {
                ListBox(heading: ListHeading(leading: "Device", trailing: "Last Seen")) {
                    SelectableList(selection: $selection, order: devices.map(\.id), delete: remove, open: { renaming = $0 }) {
                        ForEach(devices) { device in
                            DeviceRow(library: library, device: device, renaming: $renaming)
                                .selectableRow(device.id) { renaming = device.id }
                                .contextMenu {
                                    Button("Rename") { renaming = device.id }
                                    // Not while this Mac leaves, as a context menu hides
                                    // what it can't do (the pane's foot says it's leaving).
                                    if !(device.you && leaving.underWay) {
                                        Button(device.you ? "Leave This Library…" : "Remove…", role: .destructive) { remove(device.id) }
                                    }
                                }
                        }
                    }
                } footer: {
                    ListFooter {
                        FooterButton(title: "Remove", systemImage: "minus", help: removeHelp) {
                            if let selection { remove(selection) }
                        }
                        .disabled(selection == nil || (selected?.you == true && leaving.underWay))
                    }
                }
            } footer: {
                Text("Your devices share your \(library.words.own). Remove one you've given away or no longer use. It leaves the library the next time it catches up, and can come back only by joining again.")
            }
            NewDevicesSection(library, whose: .yours)
            more
            // At the pane's foot, as System Settings' Sign Out is its
            // account's: this Mac's own leaving.
            Section {
                Button("Leave This Library…", action: leaving.ask)
                    .disabled(leaving.underWay)
            } footer: {
                Text(leaving.underWay ? "Leaving…" : leaving.problem ?? "This Mac leaves the library and \(library.words.leaving). Your other devices stay in it.")
            }
        }
        .formStyle(.grouped)
        .confirmsLeaving(leaving, library) { if !library.hasLibrary { dismiss() } }
        .confirmsRemoving(device: $removing, library)
    }

    private var selected: Device? { library.devices.first { $0.id == selection } }

    /// What − does, or why it can't.
    private var removeHelp: String {
        guard let selected else { return "Select a device to remove it" }
        return selected.you ? "Leave This Library" : "Remove from your devices"
    }

    /// Removes one of your devices, once confirmed, as it comes back only
    /// by joining again; this Mac, by leaving the library, confirmed, as
    /// Leave This Library… does.
    private func remove(_ id: Device.ID) {
        guard let device = library.devices.first(where: { $0.id == id }) else { return }
        if device.you { return leaving.ask() }
        removing = device
    }
}

extension DevicesPane where More == EmptyView {
    public init(_ library: Library) {
        self.init(library) { EmptyView() }
    }
}

/// One of your devices, renamed here as Finder renames (Return, a double
/// click, or its menu's Rename making its name a field; Return or
/// clicking away saving it, Escape keeping the old): an Apple TV can't
/// learn the name it's given in its settings, so it names itself "Apple
/// TV".
private struct DeviceRow<Library: LibraryModel>: View {
    let library: Library
    let device: Device
    @Binding var renaming: Device.ID?
    @State private var name = ""
    @FocusState private var typing: Bool

    /// When it was last seen, as its column says it ("5 minutes ago",
    /// "Just now"), else "Not yet".
    private static func seen(_ device: Device) -> String {
        guard let ago = device.seenAgo else { return "Not yet" }
        return ago.prefix(1).uppercased() + ago.dropFirst()
    }

    var body: some View {
        LabeledContent {
            // Under Last Seen: when, else not yet; this one, This Mac.
            if device.you { Text("This Mac") } else { Text(Self.seen(device)).foregroundStyle(.listSecondary) }
        } label: {
            Label {
                if renaming == device.id {
                    // This Mac's own name, until it names itself.
                    TextField("Name", text: $name, prompt: Text(device.you ? ThisDevice.name : "Name"))
                        .labelsHidden()
                        // As Finder's rename field: plain, its box drawn
                        // around the text without growing the row.
                        .textFieldStyle(.plain)
                        .background {
                            RoundedRectangle(cornerRadius: 4)
                                .fill(Color(nsColor: .textBackgroundColor))
                                .padding(.horizontal, -3)
                                .padding(.vertical, -1)
                        }
                        .overlay {
                            RoundedRectangle(cornerRadius: 4)
                                .strokeBorder(Color(nsColor: .keyboardFocusIndicatorColor), lineWidth: 2)
                                .padding(.horizontal, -3)
                                .padding(.vertical, -1)
                        }
                        .focused($typing)
                        .onAppear { typing = true }
                        .onSubmit(save)
                        .onExitCommand(perform: keep)
                        .onChange(of: typing) { _, now in if !now { save() } }
                } else {
                    Text(device.name ?? (device.you ? ThisDevice.name : device.shownName))
                }
            } icon: {
                // Its kind's symbol, as Apple's own lists of devices show it.
                Image(systemName: device.symbol).foregroundStyle(.listSecondary)
                    .listSymbol()
            }
            .labelStyle(.listRow)
        }
        .onAppear { name = device.name ?? "" }
        .onChange(of: device.name) { name = device.name ?? "" }
    }

    /// Stops editing, saving the name typed.
    private func save() {
        guard renaming == device.id else { return }
        rename()
        renaming = nil
    }

    /// Stops editing, keeping the old name.
    private func keep() {
        name = device.name ?? ""
        renaming = nil
    }

    /// Its name, for every device; none typed keeps the old.
    private func rename() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != device.name else { return name = device.name ?? "" }
        library.nameDevice(device.id, trimmed)
    }
}
#endif
