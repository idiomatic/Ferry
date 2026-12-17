// Adding a new device by the code it shows, on the iPhone: Add a Device
// (yours) and Add Someone, a device chosen taking its code on the number
// pad, its last digit adding it. The Mac's New Devices and New People, and
// what both share (the code's boxes, looking nearby, `AddingDevices`), are
// FerryKit's.

#if !os(macOS)
import FerryKit
import SwiftUI

/// Adding a device, as a section at the end of its page, as the Mac's
/// Devices pane has New Devices: those nearby offering to be added (as
/// they show Join a Library), with what kind each is; one chosen takes the
/// code it shows, in a field under it on the number pad, its last digit
/// adding it, as `whose`. Added, it's listed above, and leaves this section
/// as it stops offering.
struct NewDevicesSection: View {
    let whose: Whose
    @Environment(Model.self) private var model
    @State private var adding = AddingDevices()
    @FocusState private var typingCode: Bool

    var body: some View {
        if let sharing = model.sharing {
            Section {
                ForEach(adding.nearby) { device in
                    // Again, it closes.
                    Button { adding.choose(device) } label: { label(device) }
                        .disabled(adding.pairing != nil)
                        .foregroundStyle(.primary)
                    if adding.entering == device.url { codeField(device, sharing) }
                }
                if adding.nearby.isEmpty { Looking() }
            } header: {
                switch whose {
                case .yours: Text("Add a Device")
                case .someoneNew: Text("Add Someone")
                }
            } footer: {
                if let problem = adding.problem {
                    Text(problem).foregroundStyle(.red)
                } else {
                    Text(adding.note ?? about)
                }
            }
            .modifier(LookingNearby(sharing, devices: $adding.nearby))
        }
    }

    /// What to do, before anything's chosen.
    private var about: String {
        switch whose {
        case .yours: "On your other device, choose Join a Library. When it shows here, choose it and enter the code it shows. Add only your own devices, as they can act as you."
        case .someoneNew: "Have them choose Join a Library on their device. When it shows here, choose it and enter the code it shows. They keep their own places and lists."
        }
    }

    private func label(_ device: NearbyDevice) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(device.deviceName ?? "A New Device")
                if let model = device.model {
                    Text(model).font(.footnote).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if adding.pairing?.url == device.url { ProgressView() }
        }
    }

    /// Its code, typed in place on the number pad; the last digit adds it.
    private func codeField(_ device: NearbyDevice, _ sharing: Sharing) -> some View {
        @Bindable var adding = adding
        return TextField("Code", text: $adding.code, prompt: Text("The \(CodeBoxes.length)-digit code it shows"))
            .keyboardType(.numberPad)
            .textContentType(.oneTimeCode)
            .focused($typingCode)
            .disabled(adding.pairing != nil)
            .onAppear { typingCode = true }
            .onChange(of: adding.code) {
                let digits = CodeBoxes.digits(adding.code)
                if digits != adding.code { adding.code = digits }
                if digits.count == CodeBoxes.length { adding.pair(device, digits, to: sharing, as: whose) }
            }
    }
}
#endif
