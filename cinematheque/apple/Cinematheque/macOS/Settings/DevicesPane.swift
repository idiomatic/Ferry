#if os(macOS)
import AppKit
import SwiftUI

struct DevicesPane: View {
    @Environment(Library.self) private var library
    @State private var nearby: [NearbyDevice] = []

    var body: some View {
        Form {
            Section {
                ForEach(library.devices) { device in DeviceRow(device: device) }
            } header: {
                Text("Your Devices")
            } footer: {
                Text("Names tell your devices apart wherever they're listed. Remove one you've given away or no longer use: it leaves the library the next time it catches up, and comes back only by joining again.")
            }
            Section {
                Toggle("Share this library on your network", isOn: Bindable(library).sharing)
            } footer: {
                Text(library.servingPort != nil
                    ? "Lets your other devices, and the people you share the library with, catch up with this Mac (such as where you stopped watching), and play from its folders and downloads, while Cinematheque is open."
                    : "Share so your other devices get your changes and can play from this Mac; until then, they get your changes only when this Mac catches up with them.")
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
        }
        .formStyle(.grouped)
        .modifier(Nearby(devices: $nearby))
    }
}

/// One of your devices, its name editable here: an Apple TV can't learn
/// the name it's given in its settings, so it names itself "Apple TV".
private struct DeviceRow: View {
    let device: Device
    @Environment(Library.self) private var library
    @State private var name = ""

    var body: some View {
        LabeledContent {
            if device.you {
                // Its words where the others' are; removed only by leaving.
                HStack {
                    Text("This Mac")
                    RemoveButton(help: "To remove this Mac, leave the library, in People") {}
                        .disabled(true)
                }
            } else {
                HStack {
                    Text(device.seenText).foregroundStyle(.secondary)
                    RemoveButton(help: "Remove from your devices") {
                        withAnimation { library.removeDevice(device.id) }
                    }
                }
            }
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
