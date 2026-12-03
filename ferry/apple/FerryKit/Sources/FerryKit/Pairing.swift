import SwiftUI

// Adding a device by the code it shows, as every app's Settings do: devices
// nearby offering to be added, looked for every 2 seconds, and the code's
// boxes, as the device offering shows them and its adder types them.

/// A pairing code's six digits, a squircle each, in two groups of three
/// (as codes are read): filled as far as `digits` goes, the rest empty,
/// so the boxes show how long a code is before it's typed. The box the
/// next digit goes in is ringed if `caret`; none, once the code is whole.
public struct CodeBoxes: View {
    public static let length = 6
    let digits: String
    /// The digits' point size; the boxes scale with it.
    var size: CGFloat
    var caret: Bool

    public init(digits: String, size: CGFloat, caret: Bool = false) {
        self.digits = digits
        self.size = size
        self.caret = caret
    }

    /// What's typed or pasted as a code: its digits alone ("123 456" as
    /// "123456"), `length` at most.
    public static func digits(_ typed: String) -> String {
        String(typed.filter(\.isNumber).prefix(length))
    }

    public var body: some View {
        HStack(spacing: size * 0.4) {
            group(0..<3)
            group(3..<6)
        }
    }

    private func group(_ range: Range<Int>) -> some View {
        HStack(spacing: size * 0.14) {
            ForEach(range, id: \.self) { box($0) }
        }
    }

    private func box(_ i: Int) -> some View {
        let digit = i < digits.count ? String(digits[digits.index(digits.startIndex, offsetBy: i)]) : ""
        let shape = RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
        return Text(digit)
            .font(.system(size: size, weight: .semibold, design: .rounded).monospacedDigit())
            .frame(width: size * 1.1, height: size * 1.45)
            .background(.quaternary, in: shape)
            .overlay {
                if caret, i == digits.count {
                    shape.strokeBorder(Color.accentColor, lineWidth: max(2, size / 12))
                }
            }
    }
}

/// Who's nearby offering to be added, often, so a new device shows soon
/// after it offers.
public struct LookingNearby<Library: LibraryModel>: ViewModifier {
    let library: Library
    @Binding var devices: [NearbyDevice]

    public init(_ library: Library, devices: Binding<[NearbyDevice]>) {
        self.library = library
        _devices = devices
    }

    public func body(content: Content) -> some View {
        content.task {
            while !Task.isCancelled {
                devices = await library.nearby().filter(\.isOffering)
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }
}

/// While looking for new devices nearby, and none is found yet.
public struct Looking: View {
    public init() {}

    public var body: some View {
        HStack(spacing: Self.spacing) {
            ProgressView()
                #if os(macOS)
                .controlSize(.small)
                #endif
            Text("Looking for new devices nearby…").foregroundStyle(.secondary)
        }
    }

    #if os(tvOS)
    private static let spacing: CGFloat? = 20
    #elseif os(iOS)
    private static let spacing: CGFloat? = 12
    #else
    private static let spacing: CGFloat? = nil
    #endif
}

#if !os(macOS)
/// Adding a device nearby by the code it shows, as the iPhone's and Apple
/// TV's Settings list them: which is chosen, which is being added, and what
/// adding last said (a wrong code, a device added).
@MainActor @Observable
public final class AddingDevices {
    /// Those offering, as `LookingNearby` finds them.
    public var nearby: [NearbyDevice] = []
    /// The device whose code is asked for, by URL.
    public var entering: String?
    public var code = ""
    public private(set) var pairing: NearbyDevice?
    public private(set) var problem: String?
    public private(set) var note: String?
    /// What it last said, if anything.
    public var said: String? { problem ?? note }

    public init() {}

    /// Asks for a device's code, or with it asked for already, stops.
    public func choose(_ device: NearbyDevice) {
        problem = nil
        note = nil
        code = ""
        entering = entering == device.url ? nil : device.url
    }

    /// Adds a device by the code typed, as `whose`; once added, it's listed
    /// with the rest, not here. One at a time: a code pasted, setting the
    /// field twice, adds once.
    public func pair(_ device: NearbyDevice, _ typed: String, to library: some LibraryModel, as whose: Whose) {
        guard pairing == nil else { return }
        let code = CodeBoxes.digits(typed)
        let name = device.deviceName ?? "the device"
        guard code.count == CodeBoxes.length else {
            problem = "The code is \(CodeBoxes.length) digits, as \(name) shows it. Choose it again to enter it."
            return
        }
        pairing = device
        problem = nil
        note = "Adding \(name)…"
        Task {
            problem = await library.pair(device, code: code, as: whose)
            pairing = nil
            // Cleared, to type again.
            guard problem == nil else { return self.code = "" }
            entering = nil
            nearby.removeAll { $0.id == device.id }
            note = "Added \(device.deviceName ?? "it")."
        }
    }
}
#endif
