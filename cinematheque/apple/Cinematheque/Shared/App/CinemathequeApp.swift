import CCinematheque
import FerryKit
import SwiftUI

@main
struct CinemathequeApp: App {
    @State private var library: Library

    init() {
        Perf.start()
        // A write to a socket the system took back (iOS and tvOS reclaim a
        // suspended app's) fails with an error Ferry handles, rather than
        // raising SIGPIPE, which would end the app.
        signal(SIGPIPE, SIG_IGN)
        #if os(macOS)
        // Paging by the scroll bar's track jumps rather than animating: the
        // grid's rows coming into view, and their covers, mid-animation had
        // SwiftUI set the scroll position from its own, behind AppKit's,
        // pulling it back as the track was held, and jumping it as it was
        // let go. Stored, as AppKit reads it past registered defaults, and
        // only if unset, so `defaults write` can turn it back on.
        if UserDefaults.standard.object(forKey: "NSScrollAnimationEnabled") == nil {
            UserDefaults.standard.set(false, forKey: "NSScrollAnimationEnabled")
        }
        #if DEBUG
        // Temporary trace (the Mac's submenu closing): to be removed.
        for n in [NSMenu.didBeginTrackingNotification, NSMenu.didEndTrackingNotification, NSMenu.didAddItemNotification, NSMenu.didRemoveItemNotification, NSMenu.didChangeItemNotification] {
            NotificationCenter.default.addObserver(forName: n, object: nil, queue: nil) { note in
                Library.trace("\(note.name.rawValue) \((note.object as? NSMenu)?.title ?? "")")
            }
        }
        #endif
        #if DEBUG
        if let appearance = Launch.appearance { NSApplication.shared.appearance = appearance }
        #endif
        #endif
        #if os(iOS)
        Library.readFreeSpace()
        #endif
        let dataDir = Platform.prepareDataDir()
        _library = State(initialValue: Library(dataDir: dataDir))
    }

    var body: some Scene {
        WindowGroup("Cinematheque") {
            RootView()
                .environment(library)
                #if DEBUG && !os(macOS)
                .preferredColorScheme(Launch.colorScheme)
                #endif
        }
        #if os(macOS)
        // Sized by what it shows: the welcome window fixed, the library's
        // from its minimum up.
        .windowResizability(.contentSize)
        .commands {
            // Its version, and in parentheses the build the core was made
            // from, as `/version` serves it; its storefront and license.
            AboutCommand(name: "Cinematheque", info: Self.about)
            // Show Sidebar (⌃⌘S), the system's; the inspector always shows.
            SidebarCommands()
            CommandGroup(after: .textEditing) { FindCommand() }
            CommandGroup(before: .toolbar) {
                HistoryCommands()
                Divider()
                GroupCommand()
                SortCommand()
                Divider()
                // Show Status Bar (⌘/), as Finder's.
                StatusBarCommand()
            }
            CommandGroup(after: .newItem) {
                NewListCommand()
                ListCommands()
                    .environment(library)
                Divider()
                // Listing every folder afresh, as a folder's time doesn't
                // change as a file in it is retagged in place.
                Button("Refresh Library") { Task { await library.refresh() } }
                    .keyboardShortcut("r")
                    .disabled(!library.hasLibrary || library.activity != nil)
                // Reading every episode's details, until done or stopped: an
                // action, its title saying what choosing it does, as Safari's
                // Reload Page becomes Stop Loading (a checkmark is a setting's).
                if library.describingEpisodes {
                    Button("Stop Getting Episode Details") { library.stopDescribing() }
                } else {
                    Button("Get Episode Details") { library.describeEpisodes() }
                        .disabled(!library.hasLibrary)
                }
            }
            // Each topic a section of the guide, in the browser.
            HelpCommands(guide: .cinematheque, topics: HelpTopic.cinematheque)
        }
        #endif
        #if os(macOS)
        WindowGroup("Player", for: PlayRequest.self) { $request in
            if let request {
                PlayerView(request: request)
                    .environment(library)
                    .windowRequests()
            }
        }
        // A player isn't reopened at launch, playing on its own (and, with
        // a debug launch option, beside another).
        .restorationBehavior(.disabled)
        // No File › New Player Window, which SwiftUI adds for a window group:
        // a player opens only for something to play (⌘ with Play).
        .commandsRemoved()
        Settings {
            ManageView()
                .environment(library)
                .windowRequests()
        }
        #endif
    }

    #if os(macOS)
    /// What the About panel says: what the core was built from, and how
    /// (`cq_version`), and the storefront.
    private static var about: AboutInfo {
        let v = cq_version().pointee
        return AboutInfo(revision: String(cString: v.revision), mode: String(cString: v.mode), storefront: URL(string: "https://github.com/idiomatic/Cinematheque")!)
    }
    #endif
}

/// Setting up, until there's a library; then browsing it, once it's
/// served and refreshed (by syncing, then crawling) once a launch.
struct RootView: View {
    @Environment(Library.self) private var library

    var body: some View {
        Group {
            if library.status == nil {
                ContentUnavailableView("Can't Open the Library", systemImage: "exclamationmark.triangle", description: Text(library.problem ?? ""))
                    .browsingSize()
            } else if !library.hasLibrary {
                SetupView()
            } else {
                Browser()
                    .browsingSize()
            }
        }
        // Again once set up.
        .task(id: library.hasLibrary) {
            Platform.keep()
            await library.startAtLaunch()
            await withTaskGroup(of: Void.self) { group in
                group.addTask { await library.keepInSync() }
                #if os(macOS)
                group.addTask { await library.watchFolders() }
                #endif
            }
        }
        .background { PhaseWatcher() }
        .modifier(ListRequests())
        // Outermost, so `ListRequests` and every view in the window read
        // the window's own.
        .windowRequests()
    }
}

/// The scene's phase, watched beside the views rather than by their root,
/// whose every phase change would otherwise redraw them all (the tab bar's
/// glass, too) while the system snapshots the app going to the background.
private struct PhaseWatcher: View {
    @Environment(Library.self) private var library
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Color.clear
            // Back at the front (as an Apple TV app returns from the home
            // screen, never relaunched), what other devices changed meanwhile.
            .onChange(of: phase) {
                #if !os(macOS)
                // The Mac keeps syncing behind other apps; an iPhone's or
                // Apple TV's app in the background is about to be suspended,
                // its port closed though its advertisement stayed, so
                // devices kept trying it, and its sockets taken back, which
                // its server's `accept` found on waking (a Debug build's
                // core aborting): it stops serving, withdrawing them, and
                // serves again (on its port) at the front.
                library.active = phase == .active
                if phase == .background {
                    library.stopServing()
                } else if phase == .active, library.servingPort == nil {
                    library.serve()
                }
                #endif
                #if os(iOS)
                // Downloads run only at the front: stopped as the app's about
                // to be suspended (no background transfers), going on as
                // it's back.
                if phase == .background { library.stopReconciling() } else if phase == .active { library.reconcileSoon() }
                #endif
                if phase == .active {
                    Perf.span("connectNow") { library.connectNow() }
                    Task { await library.syncQuietly() }
                }
            }
    }
}

extension View {
    /// The library window's least size, on the Mac (setup's is its own):
    /// Browser's `leastWidth`, so the grid's columns are whole at it.
    func browsingSize() -> some View {
        #if os(macOS)
        frame(minWidth: Browser.leastWidth, minHeight: 560)
        #else
        self
        #endif
    }
}
