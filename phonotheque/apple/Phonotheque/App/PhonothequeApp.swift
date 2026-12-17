// The app, for the Mac and the iPhone: shelves of books, a book's page, and
// a player (the iPhone's along the window's foot; the Mac's a window of its
// own).

import Foundation
import SwiftUI
#if os(macOS)
import AppKit
import CPhonotheque
import FerryKit
#endif

@main
struct PhonothequeApp: App {
    @State private var model = Model()
    @Environment(\.scenePhase) private var phase
    #if os(macOS)
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    #endif

    init() {
        // A write to a socket the system took back (iOS reclaims a
        // suspended app's, as the phone sleeps; Ferry's sessions and server
        // write to them as it wakes) fails with an error Ferry handles,
        // rather than raising SIGPIPE, which would end the app.
        signal(SIGPIPE, SIG_IGN)
        #if os(macOS)
        // `--check`: what it would show, printed, without a window.
        if CommandLine.arguments.contains("--check") { MainActor.assumeIsolated { check() }; exit(0) }
        // No window tabs, nor the View menu's Show Tab Bar and Show All
        // Tabs: its two windows are one of each.
        MainActor.assumeIsolated { NSWindow.allowsAutomaticWindowTabbing = false }
        #if DEBUG
        // `PHONOTHEQUE_APPEARANCE`: `dark` or `light`, the app's whatever
        // the system's, for screenshots in each.
        switch ProcessInfo.processInfo.environment["PHONOTHEQUE_APPEARANCE"] {
        case "dark": MainActor.assumeIsolated { NSApplication.shared.appearance = NSAppearance(named: .darkAqua) }
        case "light": MainActor.assumeIsolated { NSApplication.shared.appearance = NSAppearance(named: .aqua) }
        default: break
        }
        #endif
        #endif
    }

    var body: some Scene {
        library
            // The place saved as the app leaves the front (as it quits,
            // too); links made again as it comes back.
            .onChange(of: phase) { _, now in
                if now != .active { model.player?.save() }
                model.inBackground = now == .background
                // In the background, the app runs on only while it plays.
                if now == .background, model.player?.playing != true { model.sharing?.suspending() }
                if now == .active { model.sharing?.becameActive() }
            }
            #if os(macOS)
            .commands {
                // Its version, and in parentheses the build the core was
                // made from; its storefront and license.
                AboutCommand(name: "Phonotheque", info: Self.about)
                CommandGroup(after: .newItem) {
                    NewListItem(model: model)
                    LookForBooksItem(model: model)
                    Divider()
                    SaveTranscriptItem(model: model)
                }
                // Show Status Bar (⌘/), as Finder's: the key window's.
                CommandGroup(before: .toolbar) { PlayerStatusBarCommand(model: model) }
                CommandGroup(after: .sidebar) {
                    TranscriptCommand(model: model)
                    ConfidenceCommand()
                    KeepPlayerOnTopCommand(model: model)
                }
                CommandGroup(after: .pasteboard) {
                    Divider()
                    Button("Find") { model.findAsked += 1 }
                        .keyboardShortcut("f")
                }
                CommandGroup(before: .singleWindowList) {
                    PlayerWindowItem(model: model)
                    LibraryWindowItem()
                }
                ControlsMenu(model: model)
                // Each topic a section of the guide, in the browser.
                HelpCommands(guide: .phonotheque, topics: HelpTopic.phonotheque)
            }
            #endif
        #if os(macOS)
        Settings {
            ManageView().environment(model)
        }
        #endif
    }

    #if os(macOS)
    /// What the About panel says: what the core was built from, and how
    /// (`pq_version`), and the storefront.
    private static var about: AboutInfo {
        let v = pq_version().pointee
        return AboutInfo(revision: String(cString: v.revision), mode: String(cString: v.mode), storefront: URL(string: "https://github.com/idiomatic/Phonotheque")!)
    }

    /// The library's window, one (the player's is PlayerWindow.swift's):
    /// opened at launch unless the model's chosen the player's
    /// (`launchWindow`: a book's to load); Window › Library (⌘2,
    /// LibraryWindowItem) opening it again.
    private var library: some Scene {
        Window(LibraryWindow.title, id: LibraryWindow.id) {
            root
                .environment(model)
                .frame(minWidth: 320, minHeight: 240)
        }
        // Opened, setup's window too (the library following in it), at a
        // size the library's columns fit, rather than setup's content's own
        // (900 by 450), which the library would then be restored into.
        .defaultSize(width: 1100, height: 700)
        .defaultLaunchBehavior(model.launchWindow == .player ? .suppressed : .presented)
    }
    #else
    private var library: some Scene {
        WindowGroup("Phonotheque") {
            root.environment(model)
        }
    }
    #endif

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
/// The app's delegate, for what SwiftUI's scenes don't say: closing every
/// window leaves the app running, as a player's does; reopened from the
/// Dock with none shown, the player's window if a book's loaded, else the
/// library's; the player's keys watched from launch; the place saved as it
/// quits, which the scene's phase may not see.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// The app's model, as it's made (before launching finishes).
    static weak var model: Model?

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let model = Self.model { PlayerKeys.install(model) }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        guard !hasVisibleWindows, let model = Self.model else { return true }
        model.reopen()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        Self.model?.player?.save()
    }
}

/// The menu bar's Controls: playing, skipping, chapters, and the
/// transcript (the player window's), each with its keys (the skips' plain ← and → too, where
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
/// File › New List (⇧⌘N, as Cinematheque's and Notes' New Folder): the
/// library's window brought forward, opened if closed, and a list named in
/// place in its sidebar, as Lists' ⊕ makes one.
struct NewListItem: View {
    let model: Model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("New List") {
            openWindow(id: LibraryWindow.id)
            model.newListAsked = true
        }
        .keyboardShortcut("n", modifiers: [.command, .shift])
        .disabled(model.sharing?.hasLibrary != true)
    }
}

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
    }
}

/// View › Show Transcript or Hide Transcript (⌘T): a part of the player's
/// window shown or hidden, as the View menu shows a sidebar or toolbar. A
/// view's, so its title follows the model.
struct TranscriptCommand: View {
    let model: Model

    var body: some View {
        Button(model.showingTranscript ? "Hide Transcript" : "Show Transcript") { model.toggleTranscript() }
            .keyboardShortcut("t")
            .disabled(!model.hasTranscript)
    }
}
#endif
