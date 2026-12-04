// First run, with no library: Create a Library, or Join a Library, showing
// a code for one of its person's devices to add this one by (Settings ›
// Devices there), a digit to a box in two groups of three.

import CFerry
import FerryKit
import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

struct SetupView: View {
    @Environment(Model.self) private var model
    @State private var joining = false

    var body: some View {
        VStack(spacing: 24) {
            Image(systemName: "headphones")
                .font(.system(size: 56))
                .foregroundStyle(.tint)
            Text("Welcome to Phonotheque").font(.largeTitle.bold()).multilineTextAlignment(.center)
            if joining {
                OfferedCode()
                Button("Back") { joining = false }
            } else {
                Text("Audiobooks from your NAS and your devices, your place in each shared among them.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: 420)
                VStack(spacing: 12) {
                    Button { model.sharing?.found() } label: {
                        Label("Create a Library", systemImage: "plus.rectangle.on.rectangle").frame(maxWidth: 260)
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    Button { joining = true } label: {
                        Label("Join a Library", systemImage: "person.2").frame(maxWidth: 260)
                    }
                    .buttonStyle(.bordered)
                }
                .controlSize(.large)
                if let said = model.sharing?.said { Text(said).foregroundStyle(.red).font(.callout) }
            }
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// This device's offer to be added, its code shown until a member's device
/// takes it (polled each second), or a new one after too many wrong codes.
private struct OfferedCode: View {
    @Environment(Model.self) private var model
    @State private var pairing: Pairing?

    var body: some View {
        VStack(spacing: 16) {
            Text("On a device already in the library, open Settings › Devices (on an iPhone, Add a Device), or for someone else's, Settings › People (Add Someone), and add this \(ThisDevice.kind) with this code:")
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
            if let code = pairing?.code {
                // As the other device's field takes it, a digit a box.
                CodeBoxes(digits: code, size: 40)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Pairing code \(code.map(String.init).joined(separator: " "))")
                CopyCodeButton(code: code)
                HStack {
                    ProgressView()
                        #if os(macOS)
                        .controlSize(.small)
                        #endif
                    Text("Waiting to be added…").foregroundStyle(.secondary)
                }
            } else if pairing?.status == FERRY_PAIR_CLOSED {
                Text("Too many wrong codes were tried.").foregroundStyle(.red)
                Button("Show a New Code") { pairing = model.sharing?.offerPairing() }
            } else {
                ProgressView()
            }
        }
        .task {
            pairing = model.sharing?.offerPairing()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let state = model.sharing?.pairState() else { continue }
                pairing = state
                if state.status == FERRY_PAIR_PAIRED { return }
            }
        }
        .onDisappear {
            if model.sharing?.hasLibrary == false { model.sharing?.stopPairing() }
        }
    }
}

/// Copies a code shown, below it, to paste on the device that takes it (in
/// a message to someone, or into the command line), saying so a moment.
private struct CopyCodeButton: View {
    let code: String
    @State private var copied = false

    var body: some View {
        Button {
            #if os(macOS)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(code, forType: .string)
            #else
            UIPasteboard.general.string = code
            #endif
            copied = true
            Task {
                try? await Task.sleep(for: .seconds(1.5))
                copied = false
            }
        } label: {
            Label(copied ? "Copied" : "Copy Code", systemImage: copied ? "checkmark" : "doc.on.doc")
        }
        .accessibilityLabel(copied ? "Copied" : "Copy the code")
    }
}
