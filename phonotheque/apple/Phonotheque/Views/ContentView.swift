// The library's window: shelves, the shelf's books, and the selected book's
// page; the iPhone's mini player below (the Mac's player is a window of its
// own, PlayerWindow.swift).

import SwiftUI
#if os(macOS)
import AppKit
import FerryKit
#endif

/// What has the library window's keys (the Mac's): the sidebar (a list's
/// name field in it too), the books' list showing a shelf or list (each
/// list its own, so a new one takes them from the old), or the search.
enum Pane: Hashable {
    case sidebar
    case books(SidebarItem)
    case search
}

struct ContentView: View {
    @Environment(Model.self) private var model
    /// The shelf or list shown, as last shown, across launches (a list by
    /// its ID, else the shelf).
    @AppStorage("shelf") private var shelf: Shelf = .books
    @AppStorage("list") private var list = ""
    @State private var search = ""
    /// A book revealed, to scroll to once its shelf shows it.
    @State private var scrollingTo: String?
    /// What the sidebar has selected: on the Mac, always what's shown; on
    /// the iPhone, nothing once Back leaves it, so choosing it again pushes
    /// it again (a selection kept would be no change, pushing nothing).
    @State private var picked: SidebarItem?
    /// What has the window's keys (the Mac's).
    @FocusState private var pane: Pane?
    #if os(iOS)
    @State private var settings = false
    /// Whether the iPad's Search is shown, in place of the shelf or list
    /// (not kept across launches).
    @State private var searching = false
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif
    #if os(macOS)
    /// SwiftUI's Settings window's identifier, so the library's window is
    /// told from it.
    private static let settingsWindow = "com_apple_SwiftUI_Settings_window"
    /// Whether this window's key, the app's, or neither: what went wrong is
    /// said in its status bar unless another of the app's windows is key.
    @Environment(\.controlActiveState) private var activeState
    #endif

    var body: some View {
        #if os(macOS)
        split
            .confirmingDeletingDownloads(model)
            // Save Transcript… failing: what, and why.
            .alert("Couldn't Save the Transcript", isPresented: Binding(get: { model.transcriptSaveFailure != nil }, set: { if !$0 { model.transcriptSaveFailure = nil } })) {
                Button("OK") {}
            } message: {
                Text(model.transcriptSaveFailure ?? "")
            }
        #else
        // The mini player below the split view, once a book's loaded.
        VStack(alignment: .leading, spacing: 0) {
            split
                .confirmingDeletingDownloads(model)
            if model.player?.playable != nil {
                Divider()
                MiniPlayer()
            }
        }
        .fullScreenCover(isPresented: Binding(get: { model.fullPlayer }, set: { model.fullPlayer = $0 })) {
            FullPlayer().environment(model)
        }
        #if DEBUG
        // A book revealed at launch (`PHONOTHEQUE_SELECT`): its page
        // pushed over Books (the iPad's beside it); or Downloaded
        // (`PHONOTHEQUE_LEAVE_NOW`).
        .onChange(of: model.revealing, initial: true) { _, reveal in
            guard let reveal else { return }
            model.revealing = nil
            switch reveal {
            case .downloaded: show(.shelf(.downloaded))
            case .whereShown: show(.shelf(.books))
            }
            model.selected = model.books.first { $0.key == reveal.key }
        }
        #endif
        #endif
    }

    private var split: some View {
        #if os(macOS)
        // The Mac's: shelves, then the books, the book's page an inspector
        // beside them, shown or hidden (as Cinematheque's).
        NavigationSplitView {
            sidebar
        } detail: {
            bookList
                // Fixed below the books, as Finder's (View › Show Status
                // Bar).
                .libraryStatusBar(.library(model, counts: Shelf.counts(model.opening ? [] : model.books, shelf: shelf, list: shownList, search: search), state: activeState))
                .toolbar {
                    ToolbarItem(placement: .primaryAction) { ShowInPlayerButton() }
                }
        }
        // Outside the split view, as Apple's own example and Cinematheque's
        // have it: full height, the toolbar the window's width; always
        // shown, never collapsed (not by its divider dragged past its
        // least either), so it has no toggle.
        .inspector(isPresented: .constant(true)) {
            // One container, so switching between pages isn't taken for
            // the inspector's content leaving.
            ZStack { detail }
                .unfocusesOnClick()
                .inspectorColumnWidth(min: 200, ideal: 380, max: 560)
                .interactiveDismissDisabled()
        }
        // A book revealed (a download's row in Settings › Downloads
        // opened, on Downloaded; the player's cover or title clicked, where
        // it shows, else on Books) selected, scrolled to, its page shown,
        // in front (the window opened for it, so asked as it appears too).
        .onChange(of: model.revealing, initial: true) { _, reveal in
            guard let reveal else { return }
            model.revealing = nil
            switch reveal {
            case .downloaded:
                show(.shelf(.downloaded))
            case .whereShown(let key):
                if !BookList.books(model.books, shelf: shelf, list: shownList, search: search).contains(where: { $0.key == key }) {
                    search = ""
                    show(.shelf(.books))
                }
            }
            model.selected = model.books.first { $0.key == reveal.key }
            scrollingTo = reveal.key
            NSApp.windows.first { $0.isVisible && $0.canBecomeMain && $0.identifier?.rawValue != Self.settingsWindow }?.makeKeyAndOrderFront(nil)
        }
        #else
        // The iPhone's collapsing to one column; an iPad's, at a regular
        // width, three: the sidebar (the shelves, Search, and Lists), the
        // books, and the book's page; in portrait the system lays the
        // sidebar over the books.
        NavigationSplitView {
            sidebar
        } content: {
            if searching {
                BookList(shelf: .books, list: nil, search: search, title: "Search", selection: Binding(get: { model.selected }, set: { model.selected = $0 }), showList: { show(.list($0)) }, scrollingTo: $scrollingTo, pane: $pane)
                    .bookSearch($search, focus: $pane)
                    .navigationSplitViewColumnWidth(min: 280, ideal: 340)
            } else {
                bookList
            }
        } detail: {
            // One container, so switching between the transcript and a page
            // isn't taken for the detail leaving.
            ZStack { detail }
        }
        #endif
    }

    #if os(iOS)
    /// The iPad's columns at a regular width; else the iPhone's stack. An
    /// iPhone at a regular width (a large one in landscape) keeps its own.
    private var layout: LibraryLayout {
        sizeClass == .regular && UIDevice.current.userInterfaceIdiom == .pad ? .columns : .stacked
    }
    #endif

    private var sidebar: some View {
        #if os(macOS)
        Sidebar(selection: Binding(get: { sidebarSelection }, set: { show($0) }), pane: $pane)
            .navigationSplitViewColumnWidth(min: 160, ideal: 200)
        #else
        Sidebar(selection: Binding(get: { sidebarSelection }, set: { show($0) }), pane: $pane, layout: layout)
            .navigationSplitViewColumnWidth(min: 160, ideal: 200)
            .navigationTitle("Phonotheque")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { settings = true } label: { Image(systemName: "gear") }
                        .accessibilityLabel("Settings")
                }
            }
            .sheet(isPresented: $settings) { SettingsSheet() }
        #endif
    }

    /// The shelf's or list's books: searched in place, but on the iPad,
    /// whose Search is the sidebar's.
    @ViewBuilder private var bookList: some View {
        #if os(iOS)
        if layout == .columns {
            BookList(shelf: shelf, list: shownList, search: "", selection: Binding(get: { model.selected }, set: { model.selected = $0 }), showList: { show(.list($0)) }, scrollingTo: $scrollingTo, pane: $pane)
                .navigationSplitViewColumnWidth(min: 280, ideal: 340)
        } else {
            searchedBookList
        }
        #else
        searchedBookList
        #endif
    }

    private var searchedBookList: some View {
        BookList(shelf: shelf, list: shownList, search: search, selection: Binding(get: { model.selected }, set: { model.selected = $0 }), showList: { show(.list($0)) }, scrollingTo: $scrollingTo, pane: $pane)
            .bookSearch($search, focus: $pane)
            .navigationSplitViewColumnWidth(min: 280, ideal: 340)
    }

    /// The selected book's page.
    @ViewBuilder private var detail: some View {
        if let selection = model.selected {
            BookPage(selected: selection)
        } else if let failure = model.failure {
            ContentUnavailableView("Couldn't Open the Library", systemImage: "exclamationmark.triangle", description: Text(failure))
        } else {
            ContentUnavailableView("No Book Selected", systemImage: "book")
        }
    }

    /// The list shown, if one is and it's there still.
    private var shownList: UserList? {
        guard !list.isEmpty else { return nil }
        return model.sharing?.lists.first { $0.id == list }
    }

    private var sidebarSelection: SidebarItem? {
        #if os(macOS)
        list.isEmpty ? .shelf(shelf) : .list(list)
        #else
        switch layout {
        case .columns: searching ? .search : list.isEmpty ? .shelf(shelf) : .list(list)
        case .stacked: picked
        }
        #endif
    }

    private func show(_ item: SidebarItem?) {
        picked = item
        #if os(iOS)
        searching = false
        #endif
        switch item {
        case .shelf(let s)?:
            shelf = s
            list = ""
        case .list(let id)?: list = id
        case .search?:
            #if os(iOS)
            searching = true
            #endif
            break
        case nil: break
        }
    }
}

#if os(iOS)
/// How the library's window lays out on iOS: the iPhone's split view
/// collapsed to one column (`stacked`), or the iPad's three columns at a
/// regular width (`columns`).
enum LibraryLayout {
    case stacked
    case columns
}
#endif

/// In the transcript's place while it's made and has no words yet: a
/// spinner, and what it's doing ("Transcribing 0:00–5:00…"), where it isn't
/// shown already (the iPhone's above the transcript).
struct TranscriptWaiting: View {
    /// How long the spinner takes to give way to the words, fading out as
    /// they fade in.
    static let fade = 2.0

    var status: String?
    /// How much of what's being made is done, 0 to 1, as a ring filling;
    /// nil, a spinner, while there's nothing to measure.
    var progress: Double?

    var body: some View {
        VStack(spacing: 8) {
            if let progress {
                ProgressView(value: progress).progressViewStyle(.circular)
            } else {
                ProgressView()
            }
            if let status {
                Text(status.isEmpty ? "Getting ready…" : status)
                    .font(.callout).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 360)
            }
        }
        .padding()
        .allowsHitTesting(false)
    }
}

extension View {
    /// The transcript's text hidden while it's made and has no words yet,
    /// a spinner (with `status`, where it isn't shown already) in its
    /// place, each fading as the other comes.
    func waitingForWords(_ waiting: Bool, status: String?, progress: Double?) -> some View {
        opacity(waiting ? 0 : 1)
            .overlay { if waiting { TranscriptWaiting(status: status, progress: progress).transition(.opacity) } }
            .animation(.easeInOut(duration: TranscriptWaiting.fade), value: waiting)
    }
}

#if os(macOS)
/// Show in Player, the library's toolbar's: the player's window brought
/// forward with the selected book loaded at its place, paused, ready to
/// play (Window › Player brings it forward as it is); the book loaded
/// before, saved and stopped. Dimmed with none selected.
struct ShowInPlayerButton: View {
    @Environment(Model.self) private var model

    var body: some View {
        let book = model.selected
        let loaded = book != nil && model.player?.playable?.book.key == book?.key
        let other = model.player?.playable.map { $0.book.key != book?.key } ?? false
        Button("Show in Player", systemImage: "play.rectangle") {
            if let book { model.showInPlayer(book) }
        }
        .disabled(book == nil)
        .help(book == nil ? "Select a book to show it in the player"
              : loaded ? "Show the player"
              : other ? "Load the selected book in the player, paused, stopping “\(model.player?.playable?.book.name ?? "")”"
              : "Load the selected book in the player, paused")
    }
}
#endif

#if os(macOS)
/// View › Highlight Uncertain Words: the transcript's words the speech
/// model was less sure of, highlighted, or not; checked while they are.
struct ConfidenceCommand: View {
    @AppStorage(TranscriptText.showsConfidenceKey) private var showsConfidence = TranscriptText.showsConfidenceByDefault

    var body: some View {
        Toggle("Highlight Uncertain Words", isOn: $showsConfidence)
    }
}
#endif
