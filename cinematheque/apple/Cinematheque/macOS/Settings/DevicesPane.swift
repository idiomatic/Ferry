#if os(macOS)
import AppKit
import SwiftUI

struct DevicesPane: View {
    @Environment(Library.self) private var library
    @State private var nearby: [NearbyDevice] = []
    @State private var selection: Device.ID?

    var body: some View {
        Form {
            // The list, and at its foot − (adding is New Devices'), as System
            // Settings' Login Items has.
            Section {
                ListHeading(leading: "Device", trailing: "Last Seen")
                SelectableList(selection: $selection, order: library.devices.map(\.id), delete: remove) {
                    ForEach(library.devices) { device in
                        DeviceRow(device: device)
                            .selectableRow(device.id)
                            .contextMenu {
                                Button("Remove", role: .destructive) { remove(device.id) }
                                    .disabled(device.you)
                            }
                    }
                }
                ListFooter {
                    FooterButton(title: "Remove", systemImage: "minus", help: removeHelp) {
                        if let selection { remove(selection) }
                    }
                    .disabled(selection == nil || selected?.you == true)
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
        }
        .formStyle(.grouped)
        .modifier(Nearby(devices: $nearby))
    }

    private var selected: Device? { library.devices.first { $0.id == selection } }

    /// What − does, or why it can't.
    private var removeHelp: String {
        guard let selected else { return "Select a device to remove it" }
        return selected.you ? "This Mac leaves only by Leave This Library" : "Remove from your devices"
    }

    /// Removes one of your devices, unconfirmed, but this Mac, which leaves
    /// by Leave This Library.
    private func remove(_ id: Device.ID) {
        guard library.devices.first(where: { $0.id == id })?.you == false else { return }
        withAnimation { library.removeDevice(id) }
    }
}

/// One of your devices, its name editable here: an Apple TV can't learn
/// the name it's given in its settings, so it names itself "Apple TV".
private struct DeviceRow: View {
    let device: Device
    @Environment(Library.self) private var library
    @State private var name = ""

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
            if device.you { Text("This Mac") } else { Text(Self.seen(device)).foregroundStyle(.secondary) }
        } label: {
            Label {
                // This Mac's own name, until it names itself.
                TextField("Name", text: $name, prompt: Text(device.you ? Platform.deviceName : "Name"))
                    .labelsHidden()
                    .textFieldStyle(.plain)
                    .onSubmit(rename)
                    .help("Rename")
            } icon: {
                // Its kind's symbol, as Apple's own lists of devices show it.
                Image(systemName: device.symbol).foregroundStyle(.secondary)
                    .rowSymbol()
            }
        }
        .onAppear { name = device.name ?? "" }
        .onChange(of: device.name) { name = device.name ?? "" }
        // A name typed but not submitted is kept on leaving the pane.
        .onDisappear { if name != (device.name ?? "") { rename() } }
    }

    /// This Mac's name, as this device's own; another's, under this person.
    private func rename() {
        if device.you { library.setDeviceName(name) } else { library.renameDevice(device.id, name) }
    }
}
#endif
