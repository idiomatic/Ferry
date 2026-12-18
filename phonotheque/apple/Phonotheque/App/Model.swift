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

/// A book to show in the library's window, by its key, and where.
enum Reveal: Equatable {
    /// On Downloaded, as Settings › Downloads opens a row.
    case downloaded(String)
    /// On the shelf or list shown, if it's there (as searched); else on
    /// Books, the search cleared, as the player's cover and title show it.
    case whereShown(String)

    var key: String {
        switch self {
        case .downloaded(let key), .whereShown(let key): key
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

    /// A book's name, by its key (nil for none, or one not in the library).
    func bookName(_ key: String?) -> String? {
        guard let key else { return nil }
        return books.first { $0.key == key }?.name
    }

    /// Downloading's failure, whole, as Settings › Downloads says it.
    var downloadFailureWhole: String? {
        sharing?.downloadFailure.map { $0.whole(bookName($0.book)) }
    }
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
    /// The book selected, whose page shows.
    var selected: Book? {
        didSet {
            #if os(macOS)
            UserDefaults.standard.set(selected?.key, forKey: Self.selectedKey)
            #else
            // Nothing loaded: the mini player ready to play it. A book
            // loaded, paused, stays, until another's played. (The Mac's
            // player loads a book only as it's played.)
            if let selected, player?.playable == nil { load(selected) }
            #endif
        }
    }
    /// Where the Mac keeps the selected book's key, to select it again on
    /// launching. (The iPhone starts at its shelves, as a page pushed over
    /// them on launching would hide them.)
    private static let selectedKey = "selected"
    /// Where the book last played is kept, to load it again (paused) on
    /// launching, so the player shows it.
    private static let playingKey = "playing"
    /// Whether the person left the Mac's transcript showing, by its button
    /// or ⌘T (not as a book without one hides it), so launching shows it
    /// again where the book loaded has one.
    private static let transcriptKey = "transcriptShown"
    #if os(macOS)
    /// The window launching shows, as the model's made: the player's if a
    /// book was loaded last time and the library opened, to load it again;
    /// else the library's, which says why it couldn't open, should it
    /// not have. `open` shows the library's after all should none load.
    enum LaunchWindow { case library, player }
    private(set) var launchWindow: LaunchWindow = .library
    /// The player's window.
    @ObservationIgnored private(set) var playerWindow: PlayerWindow?
    /// Whether it's the key window, as it tells.
    var playerKey = false
    #endif

    /// Whether the app's in the background, as its scene says.
    var inBackground = false
    /// Whether the playing book's transcript shows (the Mac's in the
    /// player's window, the iPhone's in its full player): its file's,
    /// else transcribed as it plays (`live`), with what that's doing.
    var showingTranscript = false {
        didSet {
            #if os(macOS)
            playerWindow?.transcriptShown(showingTranscript)
            #endif
        }
    }
    /// Whether the iPhone's full player is open.
    var fullPlayer = false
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
    /// Whether File › New List was asked, until the library's sidebar
    /// takes it, naming a new list in place.
    var newListAsked = false
    /// The list whose Delete Downloads is being confirmed, as it loses
    /// books (by its ID).
    var deletingDownloads: String?
    /// A book to show in the library's window, in front, selected and
    /// scrolled to (the window's to take, then empty; the Mac's window
    /// opened for it).
    var revealing: Reveal? {
        didSet {
            #if os(macOS)
            if revealing != nil { LibraryWindow.open() }
            #endif
        }
    }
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
        #if os(macOS)
        playerWindow = PlayerWindow(model: self)
        AppDelegate.model = self
        #endif
        do {
            Platform.readFreeSpace()
            let lib = try Library(dataDir: Platform.dataDir)
            library = lib
            #if os(macOS)
            if UserDefaults.standard.string(forKey: Self.playingKey) != nil { launchWindow = .player }
            #endif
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
            // Said in the library's window (`launchWindow`), its books not
            // being read.
            failure = "\(error)"
            opening = false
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

    /// Marks a book finished by hand, its place kept.
    func markFinished(_ book: Book) {
        do { try library?.markFinished(book.key) } catch { failure = "\(error)" }
        reload()
    }

    /// Marks a book unfinished, its place forgotten, so it plays from the
    /// beginning: the player holding it paused loads it again there, its
    /// place saved first, as loading saves the place it held, which would
    /// write it back.
    func markUnfinished(_ book: Book) {
        let holding = player.map { !$0.playing && $0.playable?.book.key == book.key } ?? false
        if holding { player?.save() }
        do { try library?.markUnfinished(book.key) } catch { failure = "\(error)" }
        if holding { load(key: book.key) }
        reload()
    }

    /// Whether marking `book` unfinished forgets a place short of its end,
    /// so it's asked first: not while the player plays it, going on from
    /// where it is.
    func unfinishingForgets(_ book: Book) -> Bool {
        if let player, player.playing, player.playable?.book.key == book.key { return false }
        return book.shortOfEnd(place(of: book))
    }

    /// This person's place in `book`: the player's, as it moves, for the
    /// book it holds; else as saved.
    func place(of book: Book) -> Int64 {
        (player?.playable?.book.key == book.key ? player?.positionMs : nil) ?? book.positionMs
    }

    /// Show in Player: the player's window brought forward with `book`
    /// loaded at its place, paused (the book loaded before saved and
    /// stopped); just brought forward if it's loaded already.
    func showInPlayer(_ book: Book) {
        guard load(book) else { return }
        #if os(macOS)
        playerWindow?.show()
        #endif
    }

    func play(_ book: Book, from ms: Int64? = nil) {
        guard let player, load(book) else { return }
        if let ms { player.seek(to: ms) }
        if !player.playing { player.toggle() }
        if let p = player.playable { surveyOnFirstPlay(p) }
        #if os(macOS)
        playerWindow?.show()
        #endif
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

    /// Whether Refresh Cover and Details can act now: not while it reads
    /// the book, and only where a source holding its files is reached.
    func canRefresh(_ book: Book) -> Bool {
        guard !refreshing.contains(book.key), let library, sharing?.hasLibrary == true else { return false }
        return library.refreshable(book.key) == .reachable
    }

    #if os(macOS)
    /// Shows the playing book's page, in the library's window, brought
    /// forward, the book selected and scrolled to, on the shelf shown if
    /// it's there.
    func showPlaying() {
        guard let key = player?.playable?.book.key else { return }
        revealing = .whereShown(key)
    }

    /// Opens the library's window, or brings it forward.
    func openLibrary() { LibraryWindow.open() }

    /// The app reopened (its Dock icon clicked) with no window shown: the
    /// player's window if a book's loaded, else the library's.
    func reopen() {
        if player?.playable != nil { playerWindow?.show() } else { openLibrary() }
    }
    #endif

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

    /// Opens or closes the playing book's transcript, reading it first.
    func toggleTranscript() {
        #if os(macOS)
        UserDefaults.standard.set(!showingTranscript, forKey: Self.transcriptKey)
        #endif
        if showingTranscript {
            showingTranscript = false
            return
        }
        #if os(iOS)
        // The iPhone's in its full player: the transcript its page, the
        // cover the other.
        fullPlayer = true
        #else
        // The Mac's in the player's window, brought forward.
        playerWindow?.show()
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
        // Its transcript shown again if the person left it showing, before
        // the player's window opens, so it opens in that shape.
        if UserDefaults.standard.bool(forKey: Self.transcriptKey), !showingTranscript, hasTranscript,
           let player, let p = player.playable, let t = OpenTranscript.open(p, player: player, canTranscribe: canTranscribe) {
            transcript = t
            showingTranscript = true
        }
        if let key = UserDefaults.standard.string(forKey: Self.selectedKey) {
            selected = books.first { $0.key == key }
        }
        // The player's window if a book's loaded; else the library's,
        // which launching left closed if a book was to load.
        if player?.playable != nil { playerWindow?.show() } else if launchWindow == .player { openLibrary() }
        #endif
        #if DEBUG
        let env = ProcessInfo.processInfo.environment
        // A book downloaded at once, by key, selected, to see downloading
        // through where no one can tap (a simulator run by a script).
        if let key = env["PHONOTHEQUE_DOWNLOAD"], let book = books.first(where: { $0.key == key }) {
            selected = book
            sharing.want(key)
        }
        #if os(iOS)
        // Leaving Now started as soon as something's coming, on
        // Downloaded, to see it wait and finish where no one can tap.
        if env["PHONOTHEQUE_LEAVE_NOW"] != nil {
            sharing.leaveNowAtLaunch = true
            revealing = .downloaded("")
        }
        #endif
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
        // A book, by key, selected and its page shown (the Mac's in the
        // library's window, the iPhone's pushed over Books, as ContentView
        // takes it), for screenshots.
        if let key = env["PHONOTHEQUE_SELECT"], books.contains(where: { $0.key == key }) {
            revealing = .whereShown(key)
        }
        // A book, by key or name, loaded paused at its place, its
        // transcript shown (the Mac's in the player's window, the
        // iPhone's in its full player), for screenshots.
        if let which = env["PHONOTHEQUE_TRANSCRIPT"], let book = books.first(where: { $0.key == which || $0.name == which }), load(book), !showingTranscript {
            toggleTranscript()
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
            // The book before's transcript forgotten; the Mac's shown again
            // for this one, where it has one, so the player's window keeps
            // its shape.
            transcript?.close()
            transcript = nil
            #if os(macOS)
            let showing = showingTranscript
            player.load(p)
            if showing, hasTranscript, let t = OpenTranscript.open(p, player: player, canTranscribe: canTranscribe) {
                transcript = t
            } else {
                showingTranscript = false
            }
            #else
            showingTranscript = false
            player.load(p)
            #endif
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
