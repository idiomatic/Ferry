// The app, for the Mac and the iPhone: shelves of books, a book's page, and
// a player along the window's foot.

import Foundation
import SwiftUI
#if os(macOS)
import AppKit
#endif

@main
struct PhonothequeApp: App {
    @State private var model = Model()
    @Environment(\.scenePhase) private var phase

    init() {
        // A write to a socket the system took back (iOS reclaims a
        // suspended app's, as the phone sleeps; Ferry's sessions and server
        // write to them as it wakes) fails with an error Ferry handles,
        // rather than raising SIGPIPE, which would end the app.
        signal(SIGPIPE, SIG_IGN)
        #if os(macOS)
        // `--check`: what it would show, printed, without a window.
        if CommandLine.arguments.contains("--check") { MainActor.assumeIsolated { check() }; exit(0) }
        #endif
    }

    var body: some Scene {
        WindowGroup("Phonotheque") {
            root
                .environment(model)
                #if os(macOS)
                // Down to a player's: under 600 by 400 it's the player alone
                // (CompactPlayer.swift).
                .frame(minWidth: 320, minHeight: 240)
                .onAppear { PlayerKeys.install(model) }
                // Quitting, which the scene's phase may not see.
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    model.player?.save()
                }
                #endif
        }
        #if os(macOS)
        // Opened, setup's window too (the library following in it), at a
        // size the library's columns and the player bar fit, rather than
        // setup's content's own (900 by 450), which the library would then
        // be restored into.
        .defaultSize(width: 1100, height: 700)
        #endif
        // The place saved as the app leaves the front (as it quits, too);
        // links made again as it comes back.
        .onChange(of: phase) { _, now in
            if now != .active { model.player?.save() }
            model.inBackground = now == .background
            // In the background, the app runs on only while it plays.
            if now == .background, model.player?.playing != true { model.sharing?.suspending() }
            if now == .active { model.sharing?.becameActive() }
        }
        #if os(macOS)
        .commands {
            CommandGroup(after: .newItem) {
                LookForBooksItem(model: model)
                Divider()
                SaveTranscriptItem(model: model)
            }
            CommandGroup(after: .sidebar) {
                InspectorCommand()
                ConfidenceCommand()
            }
            CommandGroup(after: .pasteboard) {
                Divider()
                Button("Find") { model.findAsked += 1 }
                    .keyboardShortcut("f")
            }
            ControlsMenu(model: model)
        }
        #endif
        #if os(macOS)
        Settings {
            ManageView().environment(model)
        }
        #endif
    }

    /// Setup until there's a library, then its shelves.
    @ViewBuilder private var root: some View {
        if model.sharing?.hasLibrary == false {
            SetupView()
        } else {
            ContentView()
        }
    }
}

#if os(macOS)
/// The menu bar's Controls: playing, skipping, chapters, and the
/// transcript, each with its keys (the skips' plain ← and → too, where
/// nothing's typed: PlayerKeys.swift). Its items a view's, as a view
/// follows the player (`Commands` aren't redrawn as what they read
/// changes, so items disabled at launch, nothing loaded yet, would stay
/// so, their keys with them).
struct ControlsMenu: Commands {
    let model: Model

    var body: some Commands {
        CommandMenu("Controls") { ControlsMenuItems(model: model) }
    }
}

/// File › Look for New Books (⌘R), off with no library or while it looks:
/// a view's, so it follows them.
struct LookForBooksItem: View {
    let model: Model

    var body: some View {
        Button("Look for New Books") { Task { await model.sharing?.refresh() } }
            .keyboardShortcut("r")
            .disabled(model.sharing?.hasLibrary != true || model.sharing?.crawling == true)
    }
}

struct ControlsMenuItems: View {
    let model: Model

    var body: some View {
        let player = model.player
        let loaded = player?.playable != nil
        Button(player?.playing == true ? "Pause" : "Play") { player?.toggle() }
            .keyboardShortcut(.space, modifiers: [])
            .disabled(!loaded)
        Divider()
        Button("Back 15 Seconds") { player?.skip(-15) }
            .keyboardShortcut(.leftArrow, modifiers: .command)
            .disabled(!loaded)
        Button("Ahead 30 Seconds") { player?.skip(30) }
            .keyboardShortcut(.rightArrow, modifiers: .command)
            .disabled(!loaded)
        Divider()
        Button("Previous Chapter") { player?.previousChapter() }
            .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
            .disabled(!loaded)
        Button("Next Chapter") { player?.nextChapter() }
            .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
            .disabled(!loaded)
        Divider()
        Button(model.showingTranscript ? "Hide Transcript" : "Show Transcript") { model.toggleTranscript() }
            .keyboardShortcut("t")
            .disabled(!model.hasTranscript)
    }
}
#endif
