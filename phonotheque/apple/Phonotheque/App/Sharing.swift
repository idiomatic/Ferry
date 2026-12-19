// The library as Ferry and Freight share it: whether there's one (setup
// until there is), its people, devices, sources, and this device's
// downloads, as Settings shows them; and what runs while the app does:
// serving, syncing a minute after it last did (5 seconds while a library
// just joined has reached none of its devices), rereading as other
// connections commit, crawling when asked, and reconciling downloads.

import CFerry
import FerryKit
import Foundation
import FreightKit
import Observation
import OSLog
#if os(iOS)
import UIKit
#endif

/// The app's log, by what it's of, as Cinematheque's: `sharing` here.
let sharingLog = Logger(subsystem: "com.rbrian.phonotheque", category: "sharing")

@MainActor
@Observable
final class Sharing {
    let library: Library
    private(set) var hasLibrary = false
    private(set) var status: Status?
    private(set) var members: [Member] = []
    private(set) var devices: [Device] = []
    private(set) var sources: [Source] = []
    private(set) var downloads: Downloads? {
        didSet {
            #if os(iOS)
            // Leaving Now ends once everything asked for is here, and
            // waits no longer once bytes come.
            let coming = downloads?.coming ?? []
            leaving.update(coming: !coming.isEmpty, here: coming.reduce(0) { $0 + $1.held })
            #if DEBUG
            if leaveNowAtLaunch, !coming.isEmpty {
                leaveNowAtLaunch = false
                leaving.start(coming: true)
            }
            #endif
            #endif
        }
    }
    #if os(iOS)
    /// Leaving Now (FreightKit's), its passes `leaveAgain`'s.
    @ObservationIgnored lazy var leaving = LeavingNow { [weak self] in self?.leaveAgain() }
    #if DEBUG
    /// `PHONOTHEQUE_LEAVE_NOW`: Leaving Now to start once something's
    /// coming.
    @ObservationIgnored var leaveNowAtLaunch = false
    #endif
    #endif
    /// This person's lists, then others' shared and collaborative ones.
    private(set) var lists: [UserList] = []
    /// This Mac's folders it serves as sources (Sharing+Folders.swift).
    var folders: [Folder] = []
    @ObservationIgnored var foldersServer: OpaquePointer?
    @ObservationIgnored var loadedFoldersKey: String?
    #if os(macOS)
    /// Whether this Mac's folders, downloads, and transcripts are served to
    /// its network while the app runs, else to this Mac alone: on unless
    /// turned off (Sharing+Folders.swift).
    var sharingFolders = UserDefaults.standard.object(forKey: Sharing.sharingFoldersKey) as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(sharingFolders, forKey: Self.sharingFoldersKey)
            if foldersServer != nil { serveFolders() }
        }
    }
    /// To whom the folders' server serves, while it does.
    @ObservationIgnored var foldersAudience = FREIGHT_NETWORK
    #endif
    /// A library joined here until a sync reaches another of its devices:
    /// syncing every 5 seconds meanwhile, its shelves saying so.
    private(set) var firstSync = FirstSync(waiting: false)
    /// The last sync's outcome logged, so a minute's alike isn't again.
    @ObservationIgnored private var lastSyncLogged: String?
    /// The books on any list, as their rows' stars show.
    var listed: Set<String> { lists.reduce(into: Set<String>()) { $0.formUnion($1.books) } }
    /// What an action came to, if it failed, said for a few seconds.
    private(set) var said: String?
    private(set) var crawling = false
    /// Whether Look for New Books is under way (crawling, too, as
    /// Refresh Cover and Details is).
    private(set) var looking = false
    /// How far the sync under way has come, in devices, and Look for New
    /// Books' crawl, in sources; read twice a second while each runs.
    private(set) var syncSteps: Library.Steps?
    private(set) var crawlSteps: Library.Steps?
    /// When this device last finished looking for new books, and why it
    /// failed for a source, if one did.
    private(set) var crawled: (at: Date, failure: String?)?
    private(set) var reconciling = false
    /// Whether a reconcile was asked for while one ran, to run once it's
    /// done.
    @ObservationIgnored private var reconcileAgain = false
    /// Whether the last reconcile left files for want of room, and why its
    /// files failed, if any did.
    private(set) var noRoom = false
    private(set) var downloadFailure: DownloadFailure?
    /// Whether leaving the library is under way, and why it last failed,
    /// if it did.
    private(set) var leavingLibrary = false
    private(set) var leaveFailure: String?
    /// Called once what's read of the library changed (a sync, a crawl,
    /// a download, founding, joining, or leaving), to reload the books.
    var changed: (() -> Void)?

    private var running: Task<Void, Never>?
    private var lastSync = Date.distantPast
    private var lastVersion: Int64 = -1
    private var lastReread = Date.distantPast
    private var sayings = 0
    /// How many Settings are open (the Mac's window, the iPhone's sheet).
    private var settingsOpen = 0
    /// Serving's starts and stops, each off the main thread, in turn, so
    /// one never overtakes another.
    private var servingTurn: Task<Void, Never>?
    /// Whether serving and downloads were stopped for a suspension.
    private var suspended = false
    /// Whether the last crawl was stopped partway, to crawl again at the
    /// front.
    private var crawlStopped = false
    /// Those waiting for a crawl or reconcile to end (`waitUntil`), each
    /// resumed as one does.
    @ObservationIgnored private var endings: [CheckedContinuation<Void, Never>] = []

    init(library: Library) {
        self.library = library
        // As it opens, library or not, as Cinematheque's does: Ferry names
        // this device and its person, if unnamed, once there's a library.
        change("describe this \(ThisDevice.kind)") { try library.describeDevice() }
        hasLibrary = library.hasLibrary
        reread()
        if hasLibrary { start() }
    }

    /// Reads whether there's a library, and downloads (as a book's page shows
    /// them); and while Settings is open, its people, devices, and sources,
    /// which take a while (counting each source's copies), too long to read
    /// on the main thread every few seconds as a sync commits.
    func reread() {
        guard !leavingLibrary else { return }
        sharingLog.debug("reread")
        hasLibrary = library.hasLibrary
        status = library.status()
        guard hasLibrary else {
            members = []
            devices = []
            sources = []
            downloads = nil
            lists = []
            return
        }
        downloads = library.downloads()
        lists = library.lists()
        guard settingsOpen > 0 else { return }
        members = library.members()
        devices = library.devices()
        sources = library.sources()
        reach(sources)
    }

    /// Tells `Reach` the sources this device wrote, the only ones its own
    /// network serves covers, tracks, and transcripts from.
    func reach(_ sources: [Source]) {
        Reach.shared.update(own: sources.filter { $0.owner != nil && $0.owner == status?.device }.map { $0.address ?? $0.url })
    }

    /// Settings opened: its lists read now, and as they change.
    func settingsAppeared() {
        settingsOpen += 1
        reread()
    }

    func settingsDisappeared() {
        settingsOpen = max(0, settingsOpen - 1)
    }

    /// Says briefly what an action came to, if it failed.
    func say(_ text: String) {
        sayings += 1
        let saying = sayings
        said = text
        Task {
            try? await Task.sleep(for: .seconds(6))
            if saying == sayings { said = nil }
        }
    }

    /// Runs `body`, saying why it failed, if it did, then rereads.
    func change(_ what: String, _ body: () throws -> Void) {
        do { try body() } catch let e as CoreError {
            say("Couldn't \(what): \(reason(e)).")
        } catch {
            say("Couldn't \(what): \(error.localizedDescription).")
        }
        reread()
    }

    // Once there's a library.

    /// Describes this device, sets where it keeps downloads (once), serves,
    /// then keeps in sync and reconciles downloads while the app runs.
    private func start() {
        guard running == nil else { return }
        // Where downloads go, set once on the Mac (then the person's to
        // choose); on iOS, at each launch it's moved, as iOS moves the
        // app's container (a new path as it's updated or reinstalled),
        // which a path kept from before no longer reaches (`Storage`).
        #if os(iOS)
        let stale = downloads?.dir != Platform.downloadsDir
        #else
        let stale = downloads?.dir == nil
        #endif
        if stale {
            sharingLog.info("downloads folder: \(self.downloads?.dir ?? "none", privacy: .public) to \(Platform.downloadsDir, privacy: .public)")
            change("set the downloads folder") { try library.setDownloadsFolder(Platform.downloadsDir) }
        }
        reach(library.sources())
        if let id = status?.library { firstSync = FirstSync(waiting: FirstSync.Store().waiting(id)) }
        let h = library.handle
        running = Task {
            await inServingTurn { Library.serve(h) }
            serveFolders()
            // Where its folders are served now, which `Reach` lets in.
            reach(library.sources())
            // Reconciling as it ends, as each sync does.
            await sync()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                rereadIfChanged()
                // Each minute; every 5 seconds while a library just joined
                // has reached none of its devices (`FirstSync`).
                if Date.now.timeIntervalSince(lastSync) >= firstSync.interval { await sync() }
            }
        }
    }

    /// Reads the library again if another connection committed (a sync's,
    /// a link's, a crawl's), at most every 3 seconds, as a sync commits
    /// every second or so for a while: checked each second, a sync under
    /// way too, so what a link brings shows while one runs.
    private func rereadIfChanged() {
        let version = library.dataVersion
        guard version != lastVersion, Date.now.timeIntervalSince(lastReread) >= 3 else { return }
        lastVersion = version
        lastReread = .now
        reread()
        changed?()
    }

    private func stop() {
        running?.cancel()
        running = nil
        stopServingFolders()
    }

    /// Syncs with every device found, off the main thread; leaves if this
    /// device was removed; else reconciles downloads, as Cinematheque's
    /// syncs do, so a wanted book whose copies were away (its source asleep
    /// at launch) or arrive by syncing comes without a person's asking.
    func sync() async {
        guard hasLibrary else { return }
        lastSync = .now
        let h = library.handle
        let watch = watching { [weak self] in
            self?.syncSteps = Library.syncSteps(h)
            self?.rereadIfChanged()
        }
        let synced = await Task.detached { Library.sync(h) }.value
        watch.cancel()
        syncSteps = nil
        // Logged as it changes, not each minute alike ("no device found"
        // again and again); counts of what came aside, as they change every
        // time something does.
        func shown(_ devices: [String]) -> String { devices.isEmpty ? "no device found" : devices.joined(separator: ", ") }
        let outcome = shown(synced.devices.map { $0.replacing(#/ \(\+\d+, sent \d+\)/#, with: "") })
        if outcome != lastSyncLogged || synced.received > 0 {
            sharingLog.info("synced with \(shown(synced.devices), privacy: .public)")
            lastSyncLogged = outcome
        }
        if firstSync.waiting {
            firstSync.synced(synced.outcomes)
            if !firstSync.waiting, let id = status?.library {
                sharingLog.info("first sync reached a device")
                FirstSync.Store().set(id, waiting: false)
            }
        }
        if synced.removed {
            say("This \(ThisDevice.kind) was removed from the library.")
            await leave()
            return
        }
        reconcileUnlessStopped()
    }

    /// Reconciles, unless downloads were stopped for a suspension (iOS),
    /// which reconciling would start again, or the library's being left.
    private func reconcileUnlessStopped() {
        guard !suspended, !leavingLibrary else { return }
        reconcile()
    }

    private func inServingTurn(_ body: @escaping @Sendable () -> Int32) async {
        let before = servingTurn
        let turn = Task.detached {
            await before?.value
            _ = body()
        }
        servingTurn = turn
        await turn.value
    }

    /// About to be suspended, on iOS (in the background, not playing):
    /// serving stopped, its port and links closed, and downloads stopped
    /// (the file under way kept, to resume), as iOS takes back a suspended
    /// app's sockets, which waking would find gone (a Debug build's core
    /// panicking on the error), as the Apple TV's Cinematheque serves only
    /// at the front.
    func suspending() {
        #if os(iOS)
        guard hasLibrary, !suspended else { return }
        suspended = true
        let h = library.handle
        sharingLog.info("suspending: serving and downloads stopped")
        leaving.stop()
        Library.stopReconciling(h)
        if crawling { Library.stopCrawling(h) }
        // Time asked for to finish stopping, as iOS suspends an app in the
        // background at once, halting the stop part way (its sockets left
        // for iOS to take back, which a Debug build's core aborts on): a
        // crawl's readers each finishing the track in hand.
        let time = UIApplication.shared.beginBackgroundTask(withName: "Stop serving")
        Task {
            await inServingTurn { Library.stopServing(h); return 0 }
            await waitUntil { !self.crawling }
            sharingLog.info("suspending: serving and crawling stopped")
            UIApplication.shared.endBackgroundTask(time)
        }
        #endif
    }

    /// Back at the front: serving again and downloads going on (on iOS, as
    /// suspending stopped them), and links made at once.
    func becameActive() {
        guard hasLibrary, running != nil else { return }
        let h = library.handle
        let resuming = suspended
        suspended = false
        Task {
            if resuming {
                await inServingTurn { Library.serve(h) }
                sharingLog.info("active: serving again")
                reconcile()
                if crawlStopped { await refresh() }
            }
            connectNow()
        }
    }

    /// Links with devices now, as on coming to the front.
    private func connectNow() {
        guard hasLibrary else { return }
        let h = library.handle
        Task.detached { Library.connectNow(h) }
    }

    /// Syncs, then crawls every source.
    func refresh() async {
        guard hasLibrary, !crawling else { return }
        crawling = true
        looking = true
        defer {
            looking = false
            crawlEnded()
        }
        await sync()
        let h = library.handle
        // On iOS, held in the background by time asked for, as iOS takes
        // back a suspended app's sockets (and those of one in the
        // background without it) mid-request, which a Debug build's core
        // aborts on; stopped as that time runs out, each reader finishing
        // the track in hand, to crawl again at the front.
        #if os(iOS)
        let time = UIApplication.shared.beginBackgroundTask(withName: "Look for new books") { Library.stopCrawling(h) }
        defer { UIApplication.shared.endBackgroundTask(time) }
        #endif
        let watch = watching { [weak self] in self?.crawlSteps = Library.crawlSteps(h) }
        let outcome = await Task.detached(operation: { Library.crawl(h) }).value
        watch.cancel()
        crawlSteps = nil
        switch outcome {
        case .done(let failure):
            crawled = (.now, failure)
            crawlStopped = false
        case .stopped:
            // Stopped for a suspension: looked for again at the front, at
            // once if it's there already (back before the stop ended).
            sharingLog.info("crawl stopped")
            crawlStopped = true
            if !suspended { Task { await refresh() } }
        }
        reread()
        changed?()
        // What the crawl found (a source back, a book's tracks moved).
        reconcileUnlessStopped()
    }

    /// Runs `read` now and twice a second until canceled, as long work
    /// runs, to say how far it's come.
    private func watching(_ read: @escaping @MainActor () -> Void) -> Task<Void, Never> {
        Task {
            while !Task.isCancelled {
                read()
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
    }

    /// Returns once `done` holds, checked now and again as each crawl or
    /// reconcile ends, queued behind them rather than polling.
    func waitUntil(_ done: () -> Bool) async {
        while !done() {
            await withCheckedContinuation { endings.append($0) }
        }
    }

    /// A crawl ended: those waiting resumed, each checking again (the
    /// first of them may crawl in turn).
    private func crawlEnded() {
        crawling = false
        resumeEndings()
    }

    private func resumeEndings() {
        let waiting = endings
        endings = []
        for each in waiting { each.resume() }
    }

    /// Reads a book's tracks again (Refresh Cover and Details), in turn
    /// with looking for new books, as it crawls the sources holding them.
    func refreshBook(_ key: String) async -> Library.Refreshed {
        guard hasLibrary else { return Library.Refreshed(key: key, failure: "Couldn't read its cover and details again: this \(ThisDevice.kind) has no library yet.") }
        await waitUntil { !self.crawling }
        crawling = true
        defer { crawlEnded() }
        let h = library.handle
        let refreshed = await Task.detached { Library.refreshBook(h, key) }.value
        if let why = refreshed.failure { sharingLog.info("refreshing \(key, privacy: .public): \(why, privacy: .public)") }
        reread()
        changed?()
        return refreshed
    }

    // Setup.

    func found() {
        change("create a library") { try library.found() }
        joined()
        // Its sources looked through at once: those carried from before
        // an update come without their books, which only a look finds.
        if hasLibrary { Task { await refresh() } }
    }

    /// Once paired or founded: the library opened, and what runs begun.
    func joined() {
        reread()
        guard hasLibrary else { return }
        start()
        changed?()
    }

    func offerPairing() -> Pairing? { library.offerPairing() }

    /// Where the offer stands; once paired, the library's begun here,
    /// waiting for its first sync to reach another of its devices.
    func pairState() -> Pairing? {
        let p = library.pairState()
        if p?.status == FERRY_PAIR_PAIRED {
            // Once, as it's joined, not as it's asked again after.
            if !hasLibrary, let id = library.status()?.library { FirstSync.Store().set(id, waiting: true) }
            joined()
        }
        return p
    }

    func stopPairing() { library.stopPairing() }

    /// Devices nearby, offering or not.
    func nearby() async -> [NearbyDevice] {
        let h = library.handle
        return await Task.detached { Library.nearby(h) }.value
    }

    /// Pairs `device` by its code, as `whose`; why it failed, in words, if
    /// it did.
    func pair(_ device: NearbyDevice, code: String, as whose: Whose) async -> String? {
        guard let library = status?.library else { return "The library isn't open." }
        let h = self.library.handle
        let url = device.url
        let name = device.deviceName ?? "The device"
        let paired = await Task.detached { Library.pair(h, url: url, code: code, as: whose, library: library) }.value
        switch paired {
        case .failure(let e):
            reread()
            switch e.error {
            case FERRY_ERROR_WRONG_CODE: return "That isn't the code \(name) shows, or it's another app's device, or one not yet updated. Check the code, and try again."
            case FERRY_ERROR_CLOSED: return "\(name) stopped taking codes from this \(ThisDevice.kind) after too many wrong ones. On it, show a new code."
            default: return "Couldn't add \(name): \(reason(e))."
            }
        case .success(let id):
            // Named as it advertised itself, so it's among its person's
            // devices at once (until it names itself); then synced, so its
            // own description (model, kind) arrives now, not in a minute.
            if let name = device.deviceName { try? self.library.nameDevice(id, name) }
            reread()
            Task {
                try? await Task.sleep(for: .seconds(2))
                await sync()
                reread()
            }
            return nil
        }
    }

    /// Leaves the library, forgetting this device's identity, back to
    /// setup.
    ///
    /// While it's under way (`leavingLibrary`), nothing rereads whether there's
    /// a library, so setup doesn't show until it's done; if it fails, why
    /// stays where it was asked (`leaveFailure`), the library as it was.
    @discardableResult
    func leave() async -> String? {
        guard !leavingLibrary else { return nil }
        leavingLibrary = true
        leaveFailure = nil
        sharingLog.info("leaving: stopping what runs")
        stop()
        Library.stopReconciling(library.handle)
        await waitUntil { !self.reconciling && !self.crawling }
        do {
            let id = status?.library
            try await library.leave()
            sharingLog.info("left the library")
            if let id { FirstSync.Store().set(id, waiting: false) }
            firstSync = FirstSync(waiting: false)
        } catch let e as CoreError {
            sharingLog.error("leaving failed: \(e.name, privacy: .public)")
            leaveFailure = "Couldn't leave the library: \(reason(e))."
        } catch {
            leaveFailure = "Couldn't leave the library: \(error.localizedDescription)."
        }
        leavingLibrary = false
        reread()
        if hasLibrary { start() }
        changed?()
        return leaveFailure
    }

    // Downloads.

    func want(_ book: String) {
        change("download it") { try library.download(book) }
        changed?()
        reconcile()
    }

    func unwant(_ book: String) {
        change("delete its download") { try library.removeDownload(book) }
        changed?()
        reconcile()
    }

    /// Brings downloads in line off the main thread, rereading their
    /// progress each second after its first meanwhile; asked while it runs,
    /// it runs again once it's done. What's read of the library is read
    /// again only if it fetched or deleted something, or its progress was
    /// shown, so a reconcile finding nothing to do (each minute's, idle)
    /// reads nothing.
    func reconcile() {
        guard hasLibrary else { return }
        guard !reconciling else {
            reconcileAgain = true
            return
        }
        reconciling = true
        reconcileAgain = false
        let h = library.handle
        Task {
            // Whether it read their progress.
            let watch = Task {
                var watched = false
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(1))
                    if Task.isCancelled { break }
                    watched = true
                    downloads = library.downloads()
                }
                return watched
            }
            let done = await Task.detached { Library.reconcile(h) }.value
            // Logged as it does something; an idle one's for debugging.
            if done.fetched + done.deleted + done.failed + done.noRoom > 0 || done.error != nil {
                sharingLog.info("reconciled: fetched \(done.fetched), kept \(done.kept), deleted \(done.deleted), failed \(done.failed), no room \(done.noRoom)\(done.busy ? ", busy" : "", privacy: .public)\(done.error.map { ": " + $0 } ?? "", privacy: .public)")
            } else {
                sharingLog.debug("reconciled: nothing to do")
            }
            // Why files failed, kept where downloads show until one runs
            // without a failure, as a download stalled says nothing else.
            if !done.busy { downloadFailure = done.failed > 0 ? DownloadFailure(error: done.error ?? "Other", book: done.book, path: done.path) : nil }
            // Left for want of room: said where downloads show, until a
            // reconcile fits them.
            noRoom = done.busy ? noRoom : done.noRoom > 0
            watch.cancel()
            let watched = await watch.value
            reconciling = false
            resumeEndings()
            if done.fetched > 0 || done.deleted > 0 {
                reread()
                changed?()
            } else if watched || downloads?.running == true {
                // Its progress shown: shown done.
                downloads = library.downloads()
            }
            if reconcileAgain { reconcileUnlessStopped() }
            #if os(iOS)
            if !done.busy { leaving.reconciled(coming: downloads?.coming.isEmpty == false, away: done.awaySource.map(sourceName)) }
            #endif
        }
    }

    #if os(iOS)
    /// Whether anything asked for isn't here whole yet.
    var downloadsComing: Bool { downloads?.coming.isEmpty == false }

    /// Leaving Now's pass (FreightKit's `LeavingNow`: the screen kept on
    /// until nothing's coming, tried again every 30 seconds while something
    /// is, as a source's server coming back needn't sync anything): a
    /// reconcile, unless one's running, nothing's coming, or downloads are
    /// stopped for a suspension.
    func leaveAgain() {
        if downloadsComing, !reconciling { reconcileUnlessStopped() }
    }

    /// A source's name as people read it, by its ID ("nas › Audiobooks"),
    /// else "its source".
    private func sourceName(_ id: String) -> String {
        library.sources().first { $0.id == id }?.shown ?? "its source"
    }
    #endif

    func setDownloadsFolder(_ path: String) {
        change("use that folder") { try library.setDownloadsFolder(path) }
        reconcile()
    }

    // Lists.

    /// A new list, named; its ID, to show it.
    func createList(_ name: String) -> String? {
        var id: String?
        change("make the list") { id = try library.createList(name) }
        return id
    }

    func renameList(_ id: String, _ name: String) {
        change("rename the list") { try library.renameList(id, name) }
    }

    func removeList(_ id: String) {
        change("delete the list") { try library.removeList(id) }
    }

    func setListMode(_ id: String, _ mode: UserList.Mode) {
        change("change who sees the list") { try library.setListMode(id, mode) }
    }

    func addToList(_ id: String, _ book: String) {
        change("put it on the list") { try library.addToList(id, book) }
    }

    func removeFromList(_ id: String, _ book: String) {
        change("take it off the list") { try library.removeFromList(id, book) }
    }

    // Downloads by list.

    /// Wants each book kept until deleted, then reconciles once.
    func want(all books: [String]) {
        guard !books.isEmpty else { return }
        change("download them") { for b in books { try library.download(b) } }
        changed?()
        reconcile()
    }

    /// Stops wanting each book, canceling those coming and deleting those
    /// here, then reconciles once.
    func unwant(all books: [String]) {
        guard !books.isEmpty else { return }
        change("delete their downloads") { for b in books { try library.removeDownload(b) } }
        changed?()
        reconcile()
    }

    /// The list of what this device keeps: "Downloads on <its name>", as
    /// Ferry names it (else as its platform does).
    var downloadsListName: String {
        let name = library.devices().first(where: \.you)?.name ?? ThisDevice.name
        return "Downloads on \(name)"
    }

    /// This person's list of what this device keeps, if made.
    var downloadsList: UserList? {
        let name = downloadsListName
        return lists.first { $0.mine && $0.name == name }
    }

    /// Makes this person's list of what this device keeps (`books`), or
    /// brings it up to date: its ID.
    func listDownloads(_ books: Set<String>) -> String? {
        guard let id = downloadsList?.id ?? createList(downloadsListName) else { return nil }
        let on = lists.first { $0.id == id }?.books ?? []
        change("bring the list up to date") {
            for b in books.subtracting(on).sorted() { try library.addToList(id, b) }
            for b in on.subtracting(books).sorted() { try library.removeFromList(id, b) }
        }
        return id
    }
}

/// The library as FerryKit's views act on it.
extension Sharing: LibraryModel {
    var otherDevices: Int { status?.others ?? 0 }

    var words: LibraryWords {
        LibraryWords(items: "audiobooks", together: "listen", own: "places and lists", leaving: "forgets who you are")
    }

    func nameYourself(_ name: String) {
        guard let person = status?.person else { return }
        change("rename you") { try library.namePerson(person, name) }
    }

    func nameDevice(_ id: Device.ID, _ name: String) {
        change(id == status?.device ? "rename this \(ThisDevice.kind)" : "rename it") { try library.nameDevice(id, name) }
    }

    func removeDevice(_ id: Device.ID) {
        change("remove it") { try library.removeDevice(id) }
    }

    func removeMember(_ id: Member.ID) {
        change("remove them") { try library.removeMember(id) }
    }
}

/// Why downloading's last file failed: the core's error, by name, and the
/// file's book and path in the downloads folder, where they're known; said
/// short (the status bar's, a book's page's) and whole (the bar's help,
/// Settings › Downloads'), naming the book as the library does.
struct DownloadFailure: Equatable, Sendable {
    let error: String
    let book: String?
    let path: String?

    /// The book's file in the way (`PathTaken`, of another size, which
    /// Freight won't replace, as it may be the person's own, or a download
    /// changed since), within `folder`.
    func inTheWay(_ folder: String?) -> URL? {
        guard error == "PathTaken", let folder, let path, !path.split(separator: "/").contains(where: { $0 == ".." }) else { return nil }
        return URL(fileURLWithPath: folder).appending(path: path)
    }

    /// What failed and why, briefly: "Couldn't download “Silo”: another
    /// file is in its place."
    func short(_ name: String?) -> String {
        guard let name else { return "Couldn't download: \(why)." }
        if error == "PathTaken", path != nil { return "Couldn't download “\(name)”: another file is in its place." }
        return "Couldn't download “\(name)”: \(why)."
    }

    /// What failed, why, and what to do: for a file in the way, where it
    /// is (its name, and its folder in the downloads folder).
    func whole(_ name: String?) -> String {
        guard let name, error == "PathTaken", let path else { return short(name) }
        let parts = path.split(separator: "/").map { Self.shown(String($0)) }
        let file = parts.last ?? Self.shown(path)
        let within = parts.count > 1 ? "in “\(parts.dropLast().joined(separator: "/"))” in the downloads folder" : "in the downloads folder"
        return "Couldn't download “\(name)”: a file of another size, “\(file)”, is already where it would go, \(within). Phonotheque won't replace it, in case it's yours: move or delete it, and Phonotheque downloads the book again."
    }

    /// The error in words.
    private var why: String {
        switch error {
        case "PathTaken": "another file is already where it would go"
        case "NoSuchKey": "it has no copy left to download from: wait for its source to come back, or delete its download"
        case "UnsafePath", "InvalidArgument": "its source names a place outside the downloads folder"
        default: error.replacing(/([a-z])([A-Z])/) { "\($0.1) \($0.2)" }.lowercased()
        }
    }

    /// A name from a source's path, as text shows it: its control
    /// characters (a newline, say) as spaces.
    private static func shown(_ name: String) -> String {
        String(String.UnicodeScalarView(name.unicodeScalars.map { $0.properties.generalCategory == .control ? " " : $0 }))
    }
}
