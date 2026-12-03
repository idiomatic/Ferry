#if os(macOS)
import AppKit
import SwiftUI

struct DevicesPane: View {
    @Environment(Library.self) private var library
    @State private var nearby: [NearbyDevice] = []
    @State private var selection: Device.ID?
    /// The device whose name is being edited in its row, if any.
    @State private var renaming: Device.ID?
    /// This Mac's leaving, as − on it or Leave This Library… asks.
    @State private var leaving = Leaving()
    /// Closes Settings once this Mac has left: there's nothing to set.
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            // The list, and at its foot − (adding is New Devices'), as System
            // Settings' Login Items has.
            Section {
                ListBox(heading: ListHeading(leading: "Device", trailing: "Last Seen")) {
                    SelectableList(selection: $selection, order: library.devices.map(\.id), delete: remove, open: { renaming = $0 }) {
                        ForEach(library.devices) { device in
                            DeviceRow(device: device, renaming: $renaming)
                                .selectableRow(device.id) { renaming = device.id }
                                .contextMenu {
                                    Button("Rename") { renaming = device.id }
                                    Button(device.you ? "Leave This Library…" : "Remove", role: .destructive) { remove(device.id) }
                                        .disabled(device.you && leaving.underWay)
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
                Text("Names tell your devices apart wherever they're listed. Remove one you've given away or no longer use: it leaves the library the next time it catches up, and comes back only by joining again.")
            }
            Section {
                ForEach(nearby.filter(\.isOffering)) { device in
                    PairRow(device: device, own: true) { done in nearby.removeAll { $0.id == done.id } }
                }
                if !nearby.contains(where: \.isOffering) { Looking() }
            } header: {
                Text("New Devices")
            } footer: {
                Text("To add one of your devices, choose Join a Library on it, and enter the code it shows here. Add only your own: it can act as you, sharing your progress and watchlist. To add someone else's, use People.")
            }
            Section {
                Toggle("Share this library on your network", isOn: Bindable(library).sharing)
            } footer: {
                Text(library.servingPort != nil
                    ? "Lets your other devices, and the people you share the library with, catch up with this Mac (such as where you stopped watching), and play from its folders and downloads, while Cinematheque is open."
                    : "Share so your other devices get your changes and can play from this Mac; until then, they get your changes only when this Mac catches up with them.")
            }
            // At the pane's foot, as System Settings' Sign Out is its
            // account's: this Mac's own leaving.
            Section {
                Button("Leave This Library…", action: leaving.ask)
                    .disabled(leaving.underWay)
            } footer: {
                Text(leaving.underWay ? "Leaving…" : leaving.problem ?? "This Mac leaves the library and returns to its welcome window, to join a library again or create another. Your other devices stay in it.")
            }
        }
        .formStyle(.grouped)
        .modifier(Nearby(devices: $nearby))
        .confirmsLeaving(leaving) { if !library.hasLibrary { dismiss() } }
    }

    private var selected: Device? { library.devices.first { $0.id == selection } }

    /// What − does, or why it can't.
    private var removeHelp: String {
        guard let selected else { return "Select a device to remove it" }
        return selected.you ? "Leave This Library" : "Remove from your devices"
    }

    /// Removes one of your devices, unconfirmed; this Mac, by leaving the
    /// library, confirmed, as Leave This Library… does.
    private func remove(_ id: Device.ID) {
        guard let device = library.devices.first(where: { $0.id == id }) else { return }
        if device.you { return leaving.ask() }
        withAnimation { library.removeDevice(id) }
    }
}

/// One of your devices, renamed here as Finder renames (Return, a double
/// click, or its menu's Rename making its name a field; Return or
/// clicking away saving it, Escape keeping the old): an Apple TV can't learn the
/// name it's given in its settings, so it names itself "Apple TV".
private struct DeviceRow: View {
    let device: Device
    @Binding var renaming: Device.ID?
    @Environment(Library.self) private var library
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
            // Its words where the others' are.
            // Under Last Seen: when, else not yet; this one, This Mac.
            if device.you { Text("This Mac") } else { Text(Self.seen(device)).foregroundStyle(.listSecondary) }
        } label: {
            Label {
                if renaming == device.id {
                    // This Mac's own name, until it names itself.
                    TextField("Name", text: $name, prompt: Text(device.you ? Platform.deviceName : "Name"))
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
                    Text(device.name ?? (device.you ? Platform.deviceName : device.shownName))
                }
            } icon: {
                // Its kind's symbol, as Apple's own lists of devices show it.
                Image(systemName: device.symbol).foregroundStyle(.listSecondary)
                    .listSymbol()
            }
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

    /// This Mac's name, as this device's own; another's, under this person.
    private func rename() {
        guard name != (device.name ?? "") else { return }
        if device.you { library.setDeviceName(name) } else { library.renameDevice(device.id, name) }
    }
}
#endif
