#if os(macOS)
import AppKit
import SwiftUI

/// The Mac's New Devices (in Devices, as yours) or New People (in People,
/// as someone new's): those nearby offering to be added, each a `PairRow`,
/// else `Looking`.
public struct NewDevicesSection<Library: LibraryModel>: View {
    let library: Library
    let whose: Whose
    @State private var nearby: [NearbyDevice] = []

    public init(_ library: Library, whose: Whose) {
        self.library = library
        self.whose = whose
    }

    public var body: some View {
        Section {
            ForEach(nearby) { device in
                PairRow(library: library, device: device, whose: whose) { done in nearby.removeAll { $0.id == done.id } }
            }
            if nearby.isEmpty { Looking() }
        } header: {
            switch whose {
            case .yours: Text("New Devices")
            case .someoneNew: Text("New People")
            }
        } footer: {
            switch whose {
            case .yours: Text("To add one of your devices, choose Join a Library on it, and enter the code it shows here. Add only your own: it can act as you, sharing your \(library.words.own). To add someone else's, use People.")
            case .someoneNew: Text("To add someone, have them choose Join a Library on their device, and enter the code it shows here. They join with their own \(library.words.own).")
            }
        }
        .modifier(LookingNearby(library, devices: $nearby))
    }
}

/// A new device nearby offering to be added: the code it shows, entered
/// here, then Add (Return in the code pressing it, once it's in) pairs it,
/// as `whose`, and `paired` moves it on.
private struct PairRow<Library: LibraryModel>: View {
    let library: Library
    let device: NearbyDevice
    let whose: Whose
    let paired: (NearbyDevice) -> Void
    @State private var code = ""
    @State private var pairing = false
    @State private var failure: String?
    /// Counts wrong codes, each shaking the field.
    @State private var shakes = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                // Its name, and under it what kind of device it is.
                Label {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(device.deviceName ?? "A new device")
                        if let model = device.model {
                            Text(model).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                } icon: {
                    Image(systemName: "plus.circle")
                }
                Spacer()
                // Before the boxes, in the row's slack: appearing, it moves
                // nothing, the row being right-aligned.
                if pairing {
                    ProgressView().controlSize(.small)
                }
                CodeField(code: $code, shakes: shakes) { add() }
                    .disabled(pairing)
                // The default, drawn so only once it can act.
                Group {
                    if code.count == CodeBoxes.length {
                        Button("Add") { add() }.buttonStyle(.borderedProminent)
                    } else {
                        Button("Add") { add() }
                    }
                }
                .disabled(code.count != CodeBoxes.length || pairing)
            }
            if let failure {
                Text(failure).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    /// Adds it as another of this person's devices, or a new member's.
    private func add() {
        guard code.count == CodeBoxes.length, !pairing else { return }
        pairing = true
        Task {
            failure = await library.pair(device, code: code, as: whose)
            // A wrong code: shaken off, to type again. Paired, it stays
            // pairing (its buttons dimmed) until it leaves New Devices, as
            // the device stops offering.
            if failure != nil {
                pairing = false
                withAnimation(.linear(duration: 0.4)) { shakes += 1 }
                code = ""
            } else {
                // Out of New Devices, and into Devices (or People).
                withAnimation { paired(device) }
            }
        }
    }
}

/// Where a pairing code is typed: six boxes, showing its length before
/// it's typed, over a field that's invisible but takes focus, typing, and
/// pasting ("123 456" as well as "123456"), keeping digits alone, six at
/// most. Return submits it, once whole; a wrong code shakes it, as the
/// login window shakes off a wrong password.
private struct CodeField: View {
    @Binding var code: String
    let shakes: Int
    let submit: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        CodeBoxes(digits: code, size: 17, caret: focused)
            .accessibilityHidden(true)
            .overlay {
                TextField("Pairing code, 6 digits", text: $code)
                    .textFieldStyle(.plain)
                    .labelsHidden()
                    .focused($focused)
                    .onSubmit(submit)
                    // Not hidden, which would stop it taking focus.
                    .opacity(0.011)
                    .accessibilityLabel("Pairing code, 6 digits")
            }
            .contentShape(Rectangle())
            .onTapGesture { focused = true }
            .modifier(Shake(phase: CGFloat(shakes)))
            // Disabled while pairing, it lost focus: back, to type again.
            .onChange(of: shakes) { focused = true }
            .onChange(of: code) { _, typed in
                let digits = CodeBoxes.digits(typed)
                if digits != typed { code = digits }
            }
    }
}

/// Side to side, three times over, as `phase` goes up by one.
private struct Shake: GeometryEffect {
    var phase: CGFloat
    var animatableData: CGFloat {
        get { phase }
        set { phase = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 6 * sin(phase * .pi * 6), y: 0))
    }
}
#endif
