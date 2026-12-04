// What the app shows and does: the library's books, the one selected, the
// player, and the playing book's transcript.

import FerryKit
import Foundation
import Observation
import OSLog

enum Shelf: String, CaseIterable, Identifiable {
    case listening = "Listening"
    case books = "Books"
    case authors = "Authors"
    case series = "Series"
    case downloaded = "Downloaded"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .listening: "headphones"
        case .books: "books.vertical"
        case .authors: "person.2"
        case .series: "list.number"
        case .downloaded: "arrow.down.circle"
        }
    }
}

@MainActor
@Observable
final class Model {
    /// The books, every reload telling the views that read them: a book is
    /// equal to another by its key alone (Book's ==), so Observation, which
    /// tells of no change to an equal value, would tell none of a new place
    /// or download state.
    private(set) var books: [Book] {
        get {
            access(keyPath: \.books)
            return storedBooks
        }
        set {
            withMutation(keyPath: \.books) { storedBooks = newValue }
            covers?.follow(newValue)
        }
    }
    @ObservationIgnored private var storedBooks: [Book] = []
    /// Whether the books are being read at launch: the shelves say so,
    /// with a spinner, as nothing's there to choose yet.
    private(set) var opening = true
    private(set) var failure: String?
    private(set) var library: Library?
    private(set) var player: Player?
    private(set) var covers: Covers?
    /// The library as Ferry and Freight share it: setup, Settings, syncing,
    /// and downloads.
    private(set) var sharing: Sharing?
    private var nowPlaying: NowPlaying?
    /// The book selected, whose page shows (unless the transcript does).
    var selected: Book? {
        didSet {
            // Nothing loaded: the player bar ready to play it. A book
            // loaded, paused, stays, until another's played.
            if let selected, player?.playable == nil { load(selected) }
            #if os(macOS)
            UserDefaults.standard.set(selected?.key, forKey: Self.selectedKey)
            #endif
        }
    }
    /// Where the Mac keeps the selected book's key, to select it again on
    /// launching. (The iPhone starts at its shelves, as a page pushed over
    /// them on launching would hide them.)
    private static let selectedKey = "selected"
    /// Where the book last played is kept, to load it again (paused) on
    /// launching, so the player bar shows it.
    private static let playingKey = "playing"

    /// Whether the app's in the background, as its scene says.
    var inBackground = false
    /// The playing book's transcript, shown over its page while open: its
    /// file's, else transcribed as it plays (`live`), with what that's
    /// doing.
    var showingTranscript = false
    /// Whether the iPhone's full player is open.
    var fullPlayer = false
    /// Whether the Mac's window is small enough (under 600 by 400) to be
    /// the player alone (CompactPlayer.swift).
    var compactWindow = false
    /// A chapter survey under way, if one is (Model+Chapters.swift), or
    /// what the last said.
    var survey: SurveyState?
    @ObservationIgnored var surveyTask: Task<Void, Never>?
    /// Bumped as a book's chapters change, so what shows them reads them
    /// again.
    var chaptersChanged = 0
    /// How many times Find (⌘F) was asked: the Mac's search field focused
    /// as it changes.
    var findAsked = 0
    /// The list whose Delete Downloads is being confirmed, as it loses
    /// books (by its ID).
    var deletingDownloads: String?
    /// A book to show on Downloaded, in the library's window, in front, as
    /// Settings › Downloads opens a row (the window's to take, then
    /// empty).
    var revealing: String?
    /// Why the Mac's Save Transcript… failed, in words, for its alert.
    var transcriptSaveFailure: String?
    /// The playing book's transcript, once opened.
    private(set) var transcript: OpenTranscript?
    /// Whether this device transcribes English as books play: macOS or
    /// iOS 26, where the system's speech model takes it (not a simulator's),
    /// asked once at launch.
    private(set) var canTranscribe = false
    #if os(macOS)
    /// Transcribe Book's queue.
    private(set) var bookTranscriptions: BookTranscriptions?
    #endif
    /// The books Refresh Cover and Details is reading again, or waiting
    /// to, and why each one's last refresh failed, in words.
    private(set) var refreshing: Set<String> = []
    private(set) var refreshFailures: [String: String] = [:]
    /// A book to select once the books are read again: a refreshed one its
    /// tags moved to another key.
    @ObservationIgnored private var selectOnReload: String?
    /// Reloads asked for, so the latest read wins.
    private var reloads = 0

    init() {
        do {
            Platform.setDownloadFloor()
            let lib = try Library(dataDir: Platform.dataDir)
            library = lib
            let player = Player(library: lib)
            self.player = player
            covers = Covers(library: lib)
            // What's listening, and where, once a book pauses; paused in
            // the background (from the lock screen), the app's about to be
            // suspended.
            player.onPause = { [weak self] in
                guard let self else { return }
                reload()
                if inBackground { sharing?.suspending() }
            }
            let now = NowPlaying(player: player)
            nowPlaying = now
            player.onChange = { [weak now] in now?.update() }
            if #available(macOS 26, iOS 26, *) {
                Task { canTranscribe = await Transcribing.supported() }
            }
            let sharing = Sharing(library: lib)
            self.sharing = sharing
            sharing.changed = { [weak self] in self?.reload() }
            #if os(macOS)
            // A transcript written: filed as its book's, by looking.
            let transcriptions = BookTranscriptions(library: lib)
            transcriptions.onWritten = { Task { await sharing.refresh() } }
            bookTranscriptions = transcriptions
            #endif
            // The books read off the main thread, the shelves saying so
            // meanwhile, then what launching restores.
            Task { await open(lib, sharing) }
        } catch {
            failure = "\(error)"
        }
    }

    func reload() {
        guard let library else { return }
        guard library.hasLibrary else {
            books = []
            selected = nil
            return
        }
        // Off the main thread, the latest read winning.
        reloads += 1
        let reload = reloads
        let h = library.handle
        Task {
            let read = await Task.detached { Result { try Library.books(h) } }.value
            guard reload == reloads else { return }
            switch read {
            case .success(let b):
                books = b
                if let key = selectOnReload, let book = b.first(where: { $0.key == key }) {
                    selectOnReload = nil
                    selected = book
                }
                // The loaded book's place, as another device moved it.
                if let player, let key = player.playable?.book.key, let book = b.first(where: { $0.key == key }) {
                    player.follow(book)
                }
            case .failure(let e): failure = "\(e)"
            }
        }
    }

    func play(_ book: Book, from ms: Int64? = nil) {
        guard let player, load(book) else { return }
        if let ms { player.seek(to: ms) }
        if !player.playing { player.toggle() }
        if let p = player.playable { surveyOnFirstPlay(p) }
    }

    /// Refresh Cover and Details: the book's tracks read again from its
    /// sources, however unchanged their files look, in the background; its
    /// cover fetched afresh here once it's done, the player loading it
    /// again if it holds it paused, and its page kept on it should its tags
    /// have moved it to another key.
    func refresh(_ book: Book) {
        guard let sharing, !refreshing.contains(book.key) else { return }
        refreshing.insert(book.key)
        refreshFailures[book.key] = nil
        Task {
            let r = await sharing.refreshBook(book.key)
            refreshing.remove(book.key)
            refreshFailures[r.key] = r.failure
            // Loaded and paused: loaded again, as it now reads (playing,
            // it plays on as it was).
            if let player, !player.playing, player.playable?.book.key == book.key { load(key: r.key) }
            if r.key != book.key, selected?.key == book.key {
                selectOnReload = r.key
                reload()
            }
        }
    }

    /// Why Refresh Cover and Details can't now, if it can't, short, for
    /// its title, as menus show no tooltips.
    func cantRefresh(_ book: Book) -> String? {
        if refreshing.contains(book.key) { return "reading it now…" }
        guard let library, sharing?.hasLibrary == true else { return "no library yet" }
        switch library.refreshable(book.key) {
        case .reachable: return nil
        case .outOfReach: return "its sources can't be reached now"
        case .unheld: return "no source holds its files now"
        }
    }

    /// Shows the playing book's page.
    func showPlaying() {
        guard let key = player?.playable?.book.key else { return }
        showingTranscript = false
        selected = books.first { $0.key == key } ?? selected
    }

    // The transcript.

    /// Why the transcript can't be shown, if it can't.
    var transcriptUnavailable: String? {
        guard player?.playable != nil else { return "Nothing's loaded to play" }
        return hasTranscript ? nil : "This book has no transcript, and this \(ThisDevice.kind) can't make one as it plays"
    }

    /// Whether the playing book has a transcript (this device's, or the
    /// book's, downloaded or a source's), or this device can make one.
    var hasTranscript: Bool {
        guard let p = player?.playable else { return false }
        return canTranscribe || Transcript.exists(for: p.book.key) || p.transcriptURL != nil
    }

    /// Opens or closes the playing book's transcript, reading it first; the
    /// playing book selected, so closing it leaves its page.
    func toggleTranscript() {
        if showingTranscript {
            showingTranscript = false
            return
        }
        #if os(iOS)
        // The iPhone's in its full player: the transcript its page, the
        // cover the other.
        fullPlayer = true
        #endif
        guard let player, let p = player.playable else { return }
        // Opened or opening already: shown at once.
        if transcript?.key == p.book.key {
            showingTranscript = true
            return
        }
        guard let t = OpenTranscript.open(p, player: player, canTranscribe: canTranscribe) else { return }
        transcript?.close()
        transcript = t
        showingTranscript = true
    }

    // Launching and loading.

    /// Reads the books off the main thread, then loads the book last played
    /// and selects the one last selected (the Mac's), and takes a debug
    /// build's launch options.
    private func open(_ lib: Library, _ sharing: Sharing) async {
        defer { opening = false }
        if lib.hasLibrary {
            // Segments kept in the library before they were a cache
            // (TranscriptCache.swift): gone, once; none after.
            for k in lib.localKeys("transcript:") { lib.removeLocal(k) }
            let h = lib.handle
            switch await Task.detached(operation: { Result { try Library.books(h) } }).value {
            case .success(let b): books = b
            case .failure(let e): failure = "\(e)"
            }
        }
        if let key = UserDefaults.standard.string(forKey: Self.playingKey),
           let book = books.first(where: { $0.key == key }) {
            load(book)
        }
        #if os(macOS)
        if let key = UserDefaults.standard.string(forKey: Self.selectedKey) {
            selected = books.first { $0.key == key }
        }
        #endif
        #if DEBUG
        let env = ProcessInfo.processInfo.environment
        // A book downloaded at once, by key, selected, to see downloading
        // through where no one can tap (a simulator run by a script).
        if let key = env["PHONOTHEQUE_DOWNLOAD"], let book = books.first(where: { $0.key == key }) {
            selected = book
            sharing.want(key)
        }
        // Devices nearby as this one judges them, in the log.
        if env["PHONOTHEQUE_NEARBY"] != nil {
            let h = lib.handle
            Task.detached {
                for line in Library.nearbyJudged(h) { sharingLog.info("nearby: \(line, privacy: .public)") }
                if let s = await MainActor.run(body: { lib.status() }) {
                    sharingLog.info("this device \(s.device.prefix(8), privacy: .public) of \(s.person.prefix(8), privacy: .public), library \(s.library ?? "none", privacy: .public), \(s.others) others of its person")
                }
            }
        }
        // Looking for new books at once, to see a crawl stopped by a
        // suspension where no one can tap.
        if env["PHONOTHEQUE_CRAWL"] != nil {
            Task { try? await Task.sleep(for: .seconds(3)); await sharing.refresh() }
        }
        // Leaving the library at once, its steps in the log (`sharing`).
        if env["PHONOTHEQUE_LEAVE"] != nil {
            Task { try? await Task.sleep(for: .seconds(3)); await sharing.leave() }
        }
        // A book, by key or name, played at once (to reproduce what playing
        // does, under a debugger).
        if let which = env["PHONOTHEQUE_PLAY"], let book = books.first(where: { $0.key == which || $0.name == which }) {
            selected = book
            play(book)
        }
        #endif
    }

    /// Loads `book` into the player, paused at its place, unless it's
    /// there already; remembered as the book last played. Whether it is.
    @discardableResult
    private func load(_ book: Book) -> Bool {
        guard player?.playable?.book.key != book.key else { return true }
        return load(key: book.key)
    }

    /// Loads the book at `key` into the player, paused, whatever it holds.
    @discardableResult private func load(key: String) -> Bool {
        guard let library, let player else { return false }
        do {
            let p = try library.playable(key)
            // The book before's transcript forgotten.
            transcript?.close()
            transcript = nil
            showingTranscript = false
            player.load(p)
        } catch {
            failure = "\(error)"
            return false
        }
        UserDefaults.standard.set(key, forKey: Self.playingKey)
        // Its cover for Now Playing, once it's here.
        Task { [weak self] in
            if let image = await self?.covers?.image(key) { self?.nowPlaying?.setCover(image, for: key) }
        }
        return true
    }
}
