// The window: shelves, the shelf's books, and the selected book's page, the
// player bar below; the Mac's transcript laid over the rest when opened.

import SwiftUI
#if os(macOS)
import AppKit
#endif

struct ContentView: View {
    @Environment(Model.self) private var model
    /// The shelf or list shown, as last shown, across launches (a list by
    /// its ID, else the shelf).
    @AppStorage("shelf") private var shelf: Shelf = .books
    @AppStorage("list") private var list = ""
    @State private var search = ""
    /// What the sidebar has selected: on the Mac, always what's shown; on
    /// the iPhone, nothing once Back leaves it, so choosing it again pushes
    /// it again (a selection kept would be no change, pushing nothing).
    @State private var picked: SidebarItem?
    #if os(iOS)
    @State private var settings = false
    #endif
    #if os(macOS)
    /// Whether the book's page shows, as an inspector beside the books.
    @AppStorage(Inspector.key) private var inspecting = true
    /// The transcript's column's width, kept on this device.
    @AppStorage("transcriptColumn") private var transcriptColumn = TranscriptColumn.standard
    @AppStorage(TranscriptText.showsConfidenceKey) private var showsConfidence = true
    /// Where the transcript's text is, as its view says.
    @State private var columnEdges: TranscriptColumnEdges?
    /// SwiftUI's Settings window's identifier, so the library's window is
    /// told from it.
    private static let settingsWindow = "com_apple_SwiftUI_Settings_window"
    #endif

    // The player bar below the split view, not laid over it: AppKit's
    // scroll views (the transcript's) make no room for an inset.
    var body: some View {
        #if os(macOS)
        // Small (under 600 by 400), the window's the player alone: by the
        // window's own size, as a reader takes what the window offers, not
        // the content's, which the library's least widths widen past it;
        // its height with its title bar and toolbar (the safe area's top),
        // as the toolbar comes and goes with the library, and the height
        // beneath it alone would flip the choice back (a window 450 tall
        // leaving 398 under the library's toolbar, 422 under the player's
        // title bar alone), a layout loop AppKit traps on.
        GeometryReader { window in
            // From the left: the library beneath the transcript may be wider
            // than the window (its columns' least widths), and centered it
            // would push the transcript past both edges; lined up from the
            // left, it overflows only past the window's right edge, where the
            // window cuts it off. Not clipped: that hid the columns' tops,
            // which lie under the toolbar.
            content(width: window.size.width)
                .frame(width: window.size.width, height: window.size.height, alignment: .topLeading)
                .onChange(of: CGSize(width: window.size.width + window.safeAreaInsets.leading + window.safeAreaInsets.trailing, height: window.size.height + window.safeAreaInsets.top + window.safeAreaInsets.bottom), initial: true) { _, size in
                    let small = size.width < CompactPlayer<EmptyView>.size.width || size.height < CompactPlayer<EmptyView>.size.height
                    if small != model.compactWindow { model.compactWindow = small }
                }
        }
        #else
        content(width: nil)
        #endif
    }

    /// The window's content; `width`, the window's, which the Mac's
    /// transcript takes, whatever the library beneath it needs.
    private func content(width: CGFloat?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            // The Mac's transcript over the whole split view, which stays
            // beneath it (its selection and scroll kept) until it closes.
            ZStack(alignment: .topLeading) {
                #if os(macOS)
                // The small window's player alone, the library out of its
                // layout (its columns' least widths would widen the window's
                // content past it, the player centered and cut off); the
                // shelf, list, and book selected kept, the list's scrolling
                // not.
                if model.compactWindow {
                    CompactPlayer(transcript: transcriptPage)
                        .navigationTitle(model.player?.playable?.book.name ?? "Phonotheque")
                } else {
                    // Hidden, not removed, beneath the transcript: kept as it
                    // was, but drawing nothing (a focused field's ring would
                    // show over it) and taking no focus.
                    split
                        .confirmingDeletingDownloads(model)
                        .opacity(model.showingTranscript ? 0 : 1)
                        .disabled(model.showingTranscript)
                        .accessibilityHidden(model.showingTranscript)
                    if model.showingTranscript {
                        transcriptPage.frame(width: width).frame(maxHeight: .infinity).background(.background)
                    }
                }
                #else
                split
                    .confirmingDeletingDownloads(model)
                #endif
            }
            // Always on the Mac, which has no way to hide it; on the
            // iPhone once a book's loaded.
            #if os(macOS)
            if !model.compactWindow {
                Divider()
                PlayerBar()
            }
            #else
            if model.player?.playable != nil {
                Divider()
                MiniPlayer()
            }
            #endif
        }
        #if os(iOS)
        .fullScreenCover(isPresented: Binding(get: { model.fullPlayer }, set: { model.fullPlayer = $0 })) {
            FullPlayer().environment(model)
        }
        #else
        // Save Transcript… failing: what, and why.
        .alert("Couldn't Save the Transcript", isPresented: Binding(get: { model.transcriptSaveFailure != nil }, set: { if !$0 { model.transcriptSaveFailure = nil } })) {
            Button("OK") {}
        } message: {
            Text(model.transcriptSaveFailure ?? "")
        }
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
                // One toggle at a time: the books' while the inspector's
                // hidden, its own while it shows (SwiftUI keeps a hidden
                // inspector's toolbar items, so each is guarded); neither
                // while the transcript's over the window (it would toggle
                // what's hidden) or the window's the player alone.
                .toolbar {
                    if !inspecting, !coveredLibrary { ToolbarItem(placement: .primaryAction) { Inspector.toggle($inspecting) } }
                }
                .inspector(isPresented: $inspecting) {
                    // One container, so switching between pages isn't
                    // taken for the inspector's content leaving.
                    ZStack { detail }
                        .unfocusesOnClick()
                        .inspectorColumnWidth(min: 300, ideal: 380, max: 560)
                        // At the end of its section, the window's far
                        // right, where the books' is while it's hidden.
                        .toolbar {
                            if inspecting, !coveredLibrary {
                                if #available(macOS 26, *) { ToolbarSpacer(.flexible) }
                                ToolbarItem(placement: .primaryAction) { Inspector.toggle($inspecting) }
                            }
                        }
                }
        }
        // The sidebar's toggle gone while the library's covered (it would
        // toggle what's hidden).
        .toolbar(removing: coveredLibrary ? .sidebarToggle : nil)
        // A download's row in Settings › Downloads opened shows its book,
        // on Downloaded, in front.
        .onChange(of: model.revealing) { _, key in
            guard let key else { return }
            model.revealing = nil
            show(.shelf(.downloaded))
            if model.showingTranscript { model.toggleTranscript() }
            model.selected = model.books.first { $0.key == key }
            inspecting = true
            NSApp.windows.first { $0.isVisible && $0.canBecomeMain && $0.identifier?.rawValue != Self.settingsWindow }?.makeKeyAndOrderFront(nil)
        }
        #else
        NavigationSplitView {
            sidebar
        } content: {
            bookList
        } detail: {
            // One container, so switching between the transcript and a page
            // isn't taken for the detail leaving.
            ZStack { detail }
        }
        #endif
    }

    private var sidebar: some View {
        Sidebar(selection: Binding(get: { sidebarSelection }, set: { show($0) }))
        .navigationSplitViewColumnWidth(min: 160, ideal: 200)
        #if os(macOS)
        // Where Apple's documentation removes it, in the sidebar's
        // column; on the split too (below), as the sidebar collapses.
        .toolbar(removing: coveredLibrary ? .sidebarToggle : nil)
        #else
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

    /// Whether the library's covered (by the transcript) or out of the
    /// layout (the window the player alone), so its toggles act on nothing
    /// shown.
    private var coveredLibrary: Bool { model.showingTranscript || model.compactWindow }

    private var bookList: some View {
        BookList(shelf: shelf, list: shownList, search: search, selection: Binding(get: { model.selected }, set: { model.selected = $0 }), showList: { show(.list($0)) })
            .bookSearch($search)
            .navigationSplitViewColumnWidth(min: 280, ideal: 340)
    }

    #if os(macOS)
    /// The playing book's transcript over the window: the text, in a
    /// column whose width is the person's, and closing.
    @ViewBuilder private var transcriptPage: some View {
        if let t = model.transcript, let text = t.text, let player = model.player, t.key == player.playable?.book.key {
            TranscriptView(text: text, player: player, columnWidth: transcriptColumn, showsConfidence: showsConfidence) { columnEdges = $0 }
                .id(t.key)
                .waitingForWords(t.waiting, status: t.status, progress: t.progress)
                .overlay { TranscriptColumn(width: $transcriptColumn, edges: columnEdges) }
                // Its close button in its upper left corner, over its
                // margin (52 points at least), floating; its status the
                // window's subtitle, under the book's name (BookList.swift).
                .overlay(alignment: .topLeading) {
                    Button { model.toggleTranscript() } label: {
                        Image(systemName: "xmark").font(.title3).frame(width: 28, height: 28)
                    }
                    .buttonStyle(.borderless)
                    .help("Close the Transcript (⌘T)")
                    .accessibilityLabel("Close the Transcript")
                    .padding(12)
                }
        } else {
            ProgressView("Opening the Transcript…").frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
    #endif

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
        picked
        #endif
    }

    private func show(_ item: SidebarItem?) {
        picked = item
        switch item {
        case .shelf(let s)?:
            shelf = s
            list = ""
        case .list(let id)?: list = id
        case nil: break
        }
    }
}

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
/// The book's page as an inspector: whether it shows, kept across launches
/// (`inspecting`), and its toggle, the toolbar's and View's (⌃⌘I, as the
/// system's), as Cinematheque's.
enum Inspector {
    static let key = "inspecting"

    /// Its toggle's title, as it is.
    static func title(_ inspecting: Bool) -> LocalizedStringKey { inspecting ? "Hide Inspector" : "Show Inspector" }

    static func toggle(_ inspecting: Binding<Bool>) -> some View {
        Button(title(inspecting.wrappedValue), systemImage: "sidebar.trailing") { inspecting.wrappedValue.toggle() }
            .help(inspecting.wrappedValue ? "Hide the book's page (⌃⌘I)" : "Show the book's page (⌃⌘I)")
    }
}

/// View › Highlight Uncertain Words: the transcript's words the speech
/// model was less sure of, highlighted, or not; checked while they are.
struct ConfidenceCommand: View {
    @AppStorage(TranscriptText.showsConfidenceKey) private var showsConfidence = true

    var body: some View {
        Toggle("Highlight Uncertain Words", isOn: $showsConfidence)
    }
}

/// View › Show Inspector or Hide Inspector (⌃⌘I).
struct InspectorCommand: View {
    @AppStorage(Inspector.key) private var inspecting = true

    var body: some View {
        Button(Inspector.title(inspecting)) { inspecting.toggle() }
            .keyboardShortcut("i", modifiers: [.control, .command])
    }
}
#endif
