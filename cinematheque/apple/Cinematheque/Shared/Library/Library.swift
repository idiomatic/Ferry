import CCinematheque
import CFerry
import FerryKit
import Foundation
import FreightKit
import Observation
import os
#if os(macOS)
import SystemConfiguration
#endif

@MainActor @Observable
final class Library {
    var handle: Handle?
    private(set) var status: Status?
    private(set) var tiles: [Tile] = [] {
        didSet { derived = .init() }
    }
    /// This person's lists, by name (`ferry_lists`), then other members'
    /// shared ones; every title on any of this person's, which a tile's
    /// star marks; and every title on any list shown.
    var lists: [UserList] = [] {
        didSet { derived.homeRows = nil }
    }
    /// What's worked out from the tiles and lists once, not each time a
    /// view draws: emptied as either changes, as the views reading it read
    /// them, so they're told.
    @ObservationIgnored var derived = Derived()
    struct Derived {
        var seasons: [String: [Tile]]?
        var homeRows: [HomeRow]?
    }
    var listed: Set<String> = []
    var onAnyList: Set<String> = []
    /// This person's own lists, which they change.
    var myLists: [UserList] { lists.filter(\.isMine) }
    private(set) var sources: [Source] = []
    private(set) var members: [Member] = []
    private(set) var devices: [Device] = []
    /// What's wrong and stays so until the next action of its kind
    /// succeeds (reading the library, sharing it, downloading), shown
    /// modelessly (Settings, the Mac's status bar); never an alert, nothing
    /// to dismiss. A source's crawl failing is its own (`Source.last`).
    private(set) var problem: String?
    /// The whole of `problem`, where it says it short (the status bar's
    /// help), else nil.
    private(set) var problemHelp: String?
    /// The file `problem` is about, if it's one (a download's, in the way).
    private(set) var problemFile: URL?
    enum Kind { case read, serve, download }
    private var problemKind: Kind?
    /// Downloading's problem, whole, and its file, for Settings › Downloads.
    var downloadProblem: (text: String, file: URL?)? {
        guard problemKind == .download, let problem else { return nil }
        return (problemHelp ?? problem, problemFile)
    }
    /// What an action this person took just came to, if it failed (a
    /// refresh they started, a change, playing), said briefly where
    /// progress shows (`say`), then gone.
    private(set) var said: String?
    @ObservationIgnored private var sayings = 0
    /// When this device last finished a refresh (`cq_refreshed`), for
    /// "Updated 5 minutes ago".
    private(set) var refreshed: Date?
    var refreshedAtLaunch = false
    /// What a long operation is doing, if one is running.
    private(set) var activity: String?
    /// How far it has come, in steps, from the core, while one runs.
    private(set) var steps: Steps?

    struct Steps: Equatable {
        let phase: Phase
        let done: Int
        let total: Int
    }

    /// The phase of a long operation, as the core names it.
    /// `carrying`: what this device kept from before its suite was its own,
    /// carried after a sync (Ferry's).
    enum Phase { case crawling, describing, episodes, syncing, carrying }
    /// Counts changes, so views showing details can refresh.
    var revision = 0 {
        didSet { details = [:] }
    }
    /// Counts items described from their files (an episode's title, say),
    /// apart from `revision`, so describing a season's episodes one at a
    /// time refreshes only views of details, not what follows progress and
    /// copies (a season's download sizes, worked out on the main thread).
    var described = 0 {
        didSet { details = [:] }
    }
    /// Titles' details as last read, by key, until the library changes or
    /// this device writes: a view's body may ask again each time it's
    /// drawn (a navigation destination, as a menu opens and closes), and a
    /// series' is every episode, read through the core.
    @ObservationIgnored private var details: [String: TitleDetail] = [:]
    /// What views of a title's details follow: changes and descriptions.
    var detailsRevision: [Int] { [revision, described] }

    var hasLibrary: Bool { status?.library != nil }

    /// Opens this device's data directory: `dataDir`, else
    /// `CINEMATHEQUE_DATA`, else the platform's default (see the core's
    /// `defaultDataDir`).
    init(dataDir: String? = nil) {
        guard let pointer = cq_open(dataDir) else {
            problem = "Couldn't open Cinematheque's data: \(Self.reason(.last()))."
            return
        }
        handle = Handle(pointer: pointer)
        describeDevice()
        reread()
        loadFirst()
    }

    /// This device as its platform describes it, for Ferry to name and model
    /// it by in every library (after its first sync, and as it creates or
    /// joins one): its platform's name, model, class, and its person's
    /// name, where the platform knows it.
    private func describeDevice() {
        guard let suite = handle.flatMap({ cq_ferry_suite($0.pointer) }) else { return }
        let failed = withCStrings([ThisDevice.name, ThisDevice.model] + (Platform.personName.map { [$0] } ?? [])) { strings, count in
            var description = FerryDescription(name: strings![0], model: strings![1], form: FerryForm(rawValue: ThisDevice.form.rawValue), person: count > 2 ? strings![2] : nil)
            return ferry_describe_device(suite, &description) != 0
        }
        if failed { report(.read, "Couldn't save this \(ThisDevice.kind)'s name and model for the library's other devices to show: \(Self.reason(.last())).") }
    }

    /// The tiles read at once as the library opens, on the main thread, so
    /// the first frame shows its rows, not an empty page; every reload
    /// after reads them off it (`reread`).
    private func loadFirst() {
        guard hasLibrary, let handle else { return }
        let version = dataVersion(handle)
        let read = Perf.span("loadFirst") { self.read({ cq_tiles($0) }, Tile.all) } ?? []
        readPeople(membershipVersion(handle))
        dirty = false
        loadedVersion = version
        reloads += 1
        apply(read, sorted: Self.sorted(read), sources: collection().flatMap(ferrySources) ?? [])
        readRefreshed()
    }

    /// When this device last finished a refresh, as the core keeps it.
    func readRefreshed() {
        guard let handle else { return }
        let ms = cq_refreshed(handle.pointer)
        let at = ms < 0 ? nil : Date(timeIntervalSince1970: Double(ms) / 1000)
        if at != refreshed { refreshed = at }
    }

    /// Notes that this device finished a refresh now.
    func noteRefreshed() {
        guard let handle else { return }
        _ = cq_note_refreshed(handle.pointer)
        readRefreshed()
    }

    /// Whether this connection changed the library since it was last read
    /// (`ferry_data_version` tells only of other connections' commits).
    var dirty = true
    /// The core's data version when the library was last read.
    private var loadedVersion: Int64 = -2
    /// The tiles as the core gave them, before sorting.
    private var unsortedTiles: [Tile] = []
    /// Counts reloads, so one read off the main thread (`reread`)
    /// that another overtook is dropped.
    private var reloads = 0
    /// Calls under way off the main thread, each on a connection of the
    /// core's own (`apart`), which leaving waits out (the core refuses to
    /// leave while one's open).
    private var callsApart = 0
    /// The membership's data version when members and devices were last
    /// read, and whether this device changed something since (its own
    /// commits don't change the version).
    @ObservationIgnored private var loadedPeopleVersion: Int64 = -2
    @ObservationIgnored var wroteSince = true
    /// Whether the tiles are being read off the main thread, and whether
    /// to read them again once done, as a change came meanwhile.
    @ObservationIgnored private var reading = false
    @ObservationIgnored private var readAgain = false
    /// Changes the writer refused as busy (a sync's exchange or a crawl's
    /// source under way), in the order made, to make once it's free, as a
    /// change waits out what holds it rather than being lost.
    @ObservationIgnored private var waiting: [(OpaquePointer) -> Int32] = []
    /// The collection's reader that rereading reads sources on, off the
    /// main thread, one pass at a time: opened by the first, closed as the
    /// collection is (`forget`).
    @ObservationIgnored private var reader: Handle?
    /// When the tiles may be read again for others' changes.
    @ObservationIgnored private var pacing = ReadPacing()

    /// The one way the app reads the library again, assigning only what
    /// differs, so views showing the rest aren't redrawn: its status at
    /// once (one call); then, off the main thread, one pass at a time,
    /// members and devices if the membership changed, and the tiles and
    /// sources if the collection did. After each change; each second at
    /// the front, its status read only as the membership changes
    /// (`rereadApart`, as `keepInSync` calls it), as on an Apple TV beside a
    /// sync it takes half a second on the main thread.
    func reread() {
        Perf.span("reread") { rereadStatus() }
        guard hasLibrary, handle != nil else { return }
        // The tiles off the main thread, as reading every one takes a
        // quarter second to a second on an Apple TV.
        Task { await rereadApart() }
    }

    private func rereadStatus() {
        // Not while leaving, its collection closed: setup would show
        // before leaving's done, or as it fails.
        guard !collectionClosed else { return }
        let had = hasLibrary
        let now = ferryStatus()
        if now != status { status = now }
        // Problems were the library's, or setup's: a library gained or left
        // starts afresh.
        if hasLibrary != had, status != nil {
            firstSync = FirstSync(waiting: status?.library.map { FirstSync.Store().waiting($0) } ?? false)
            clearProblem()
            said = nil
            dirty = true
            readRefreshed()
        }
    }

    /// Shows a movie's or season's (or with no season, a whole series')
    /// tiles marked as `watched` at once, as reading them back (off the main
    /// thread) takes a moment on a large library: every item watched, or
    /// none, and no position kept.
    func showWatched(_ key: String, season: Int?, _ watched: Bool) {
        for i in tiles.indices where tiles[i].key == key && (season == nil || tiles[i].season == season) {
            tiles[i].watched = watched
            tiles[i].progress = watched ? 1 : 0
            tiles[i].elapsed = watched ? tiles[i].runtime : 0
            tiles[i].started = false
        }
    }

    /// What `reread` reads off the main thread (the whole catalog, so on
    /// it a crawl would stall the Apple TV's focus): one pass at a time, as
    /// on an Apple TV a read can outlast the second between asks, and reads
    /// stacked beside a sync starved the main thread; one asked for
    /// meanwhile made once this one's done.
    func rereadApart() async {
        guard !reading else { return readAgain = true }
        reading = true
        defer { reading = false }
        await rereadOnce()
        while readAgain {
            readAgain = false
            await rereadOnce()
        }
    }

    private func rereadOnce() async {
        // Not while leaving: the suite is leaving's, off the main thread.
        // What's unread stays so, for the next pass.
        guard hasLibrary, let handle, !leavingLibrary else { return }
        // Members and devices, as they change: few, so read here.
        let people = membershipVersion(handle)
        if wroteSince || people < 0 || people != loadedPeopleVersion {
            readPeople(people)
            rereadStatus()
        }
        let version = dataVersion(handle)
        guard dirty || version < 0 || version != loadedVersion else { return }
        // Others' changes wait their turn (`ReadPacing`), as a stream of
        // them (a link's, during another device's crawl) read whole each
        // second kept a core busy; `keepInSync` asks again each second.
        guard dirty || version < 0 || pacing.due(.now) else { return }
        let began = ContinuousClock.now
        // The latest read started wins; a change from here on marks the
        // library again, for a read after this one.
        reloads += 1
        let pass = reloads
        dirty = false
        callsApart += 1
        defer { callsApart -= 1 }
        let kept = reader
        let read: (tiles: [Tile], sorted: [Tile], sources: [Source]?, reader: Handle?)? = await Task.detached(priority: .utility) {
            guard let list = Perf.span("tiles", { cq_tiles(handle.pointer) }) else { return nil }
            defer { ferry_free(list) }
            let tiles = Tile.all(list.pointee)
            let reader = kept ?? cq_ferry_collection(handle.pointer).flatMap(ferry_open_reader).map { Handle(pointer: $0) }
            return (tiles, Self.sorted(tiles), reader.flatMap { ferrySources($0.pointer) }, reader)
        }.value
        if reader == nil { reader = read?.reader }
        // A failed read is left to the next reload.
        guard let read, let sources = read.sources else {
            dirty = true
            return
        }
        guard pass == reloads, hasLibrary else { return }
        loadedVersion = version
        apply(read.tiles, sorted: read.tiles == unsortedTiles ? nil : read.sorted, sources: sources)
        pacing.read(began: began, ended: .now)
    }

    /// Closes rereading's reader, before its collection closes.
    private func closeReader() {
        if let reader { ferry_close_collection(reader.pointer) }
        reader = nil
    }

    /// Reads members and devices (each device's last sync among them), as
    /// of the membership's data version `version`.
    private func readPeople(_ version: Int64) {
        wroteSince = false
        loadedPeopleVersion = version
        let people = ferryMembers()
        if people != members { members = people }
        let own = ferryDevices()
        if own != devices { devices = own }
    }

    /// The tiles by title, as the core orders them, then season.
    private nonisolated static func sorted(_ tiles: [Tile]) -> [Tile] {
        tiles.sorted { ($0.order.title, $0.season ?? 0) < ($1.order.title, $1.season ?? 0) }
    }

    /// Takes what a reload read, assigning only what differs, and reads the
    /// rest (small) here: `sorted` is nil if the tiles are as they were.
    private func apply(_ read: [Tile], sorted: [Tile]?, sources repos: [Source]) {
        Perf.span("apply") { applyTimed(read, sorted: sorted, sources: repos) }
    }

    private func applyTimed(_ read: [Tile], sorted: [Tile]?, sources repos: [Source]) {
        if let sorted {
            unsortedTiles = read
            tiles = sorted
        }
        readLists()
        if repos != sources { sources = repos }
        // Its own sources, the only ones its own network serves covers
        // from: at every apply, as this device's ID (`status`) may come
        // after its sources do.
        Reach.shared.update(own: repos.filter { $0.owner != nil && $0.owner == status?.device }.map(\.reached))
        #if !os(tvOS)
        reloadDownloadsApart()
        #endif
        // Views of a title's details reread them with it: each apply follows
        // a change in the data (its version moved, or this device wrote), so
        // a crawl or sync rereads them at most as reads are paced, and one that
        // changed nothing doesn't.
        revision += 1
    }

    /// A title's details, as last read, else read now, on the main thread,
    /// for an action that can't wait (the Mac's playing from the grid).
    /// Unreported if it fails, as views ask, where setting `problem` would
    /// be observed mid-draw; so for the rest.
    func detail(_ key: String) -> TitleDetail? {
        if let kept = details[key] { return kept }
        guard let handle else { return nil }
        let read = Perf.span("detail") { Self.readDetail(handle, key) }
        if let read { keep(read, key) }
        return read
    }

    /// A title's details, as last read, if they're kept.
    func keptDetail(_ key: String) -> TitleDetail? { details[key] }

    /// A title's details, as last read, else read off the main thread, as a
    /// long series' takes a second on an Apple TV; kept unless the library
    /// changed meanwhile.
    func loadDetail(_ key: String) async -> TitleDetail? {
        if let kept = details[key] { return kept }
        guard let handle else { return nil }
        let revision = detailsRevision
        let read = await Task.detached(priority: .userInitiated) { Perf.span("detail") { Self.readDetail(handle, key) } }.value
        if let read, revision == detailsRevision { keep(read, key) }
        return read
    }

    private nonisolated static func readDetail(_ handle: Handle, _ key: String) -> TitleDetail? {
        guard let result = cq_title(handle.pointer, key) else { return nil }
        defer { ferry_free(result) }
        return TitleDetail(result.pointee)
    }

    /// Keeps a few, as pages are shown one at a time.
    private func keep(_ read: TitleDetail, _ key: String) {
        if details.count >= 16 { details = [:] }
        details[key] = read
    }

    // Stored for Library+Sources.swift (folders on this device), as an
    // extension can't store any.
    /// This device's folders served as sources, for this library.
    var folders: [Folder] = []
    /// Folders not there when last looked (on a drive unplugged, or a share
    /// unmounted), by prefix: served all the same, listed empty while gone,
    /// so crawls find them unavailable, their titles dimmed, not failed.
    var unavailableFolders: Set<String> = []
    /// Whether folders are being looked at (`checkFolders`), and whether
    /// to look again once done, as a mount came meanwhile.
    var checkingFolders = false
    var checkFoldersAgain = false
    /// The key the folders were loaded under: another library's are others.
    var loadedFoldersKey: String?
    /// The port this device serves on, while it does.
    var servingPort: Int?
    /// Ferry's serving asked of so far, in turn (`inServingTurn`), and how
    /// many times, so only the last ask's start is taken up.
    @ObservationIgnored var servingTurn: Task<Void, Never>?
    @ObservationIgnored var servingAsks = 0
    /// Freight's server of this device's folders, while it
    /// serves (`freight_serve`), and to whom.
    @ObservationIgnored var foldersServer: OpaquePointer?
    @ObservationIgnored var foldersAudience = FREIGHT_NETWORK
    #if os(macOS)
    /// Whether this Mac's folders and downloads are served to its network
    /// while the app runs, else to this Mac alone: on unless turned off.
    var sharingFolders = Library.sharingFoldersAtLaunch() {
        didSet {
            UserDefaults.standard.set(sharingFolders, forKey: Self.sharingFoldersKey)
            if servingPort != nil { serve() }
        }
    }

    private static let sharingFoldersKey = "sharingFolders"

    /// Sharing folders as kept, else as the earlier "sharing" was kept
    /// (which turned off serving the library and its folders both), so one
    /// who'd turned that off keeps their folders unshared.
    private static func sharingFoldersAtLaunch() -> Bool {
        let defaults = UserDefaults.standard
        if let kept = defaults.object(forKey: sharingFoldersKey) as? Bool { return kept }
        let earlier = defaults.object(forKey: "sharing") as? Bool ?? true
        defaults.set(earlier, forKey: sharingFoldersKey)
        defaults.removeObject(forKey: "sharing")
        return earlier
    }
    #endif

    #if os(macOS)
    /// The sweep describing every episode no describing read, after a
    /// refresh (`describeEpisodes`), and how far it's come.
    var describing: Task<Void, Never>?
    var episodeSteps: Steps?
    /// A tile to select in the library's window, as Settings › Downloads
    /// asks (Return, or a double click, on a download's row).
    var revealing: String?
    #endif

    // Stored for Library+Downloads.swift.
    #if os(iOS)
    /// Leaving Now (FreightKit's), its passes `leaveAgain`'s.
    @ObservationIgnored lazy var leaving = LeavingNow { [weak self] in self?.leaveAgain() }
    /// Changes to `downloadSettings`, kept in the defaults, so views of
    /// them redraw.
    var settingsRevision = 0
    #endif
    #if !os(tvOS)
    var downloads: Downloads?
    /// Reads of `downloads` begun, so one off the main thread finishing
    /// after a later one is dropped.
    @ObservationIgnored var downloadReads = 0
    var reconciling: Task<Void, Never>?
    /// The tiles (movies, and seasons) with something downloaded, as of the
    /// last reload.
    var downloadedTiles: Set<String> = []
    /// The Downloaded shelf's tiles, as the core decides them (the
    /// report's `shelf`): those with something downloaded, and those with
    /// something asked for not yet here.
    var shelfTiles: Set<String> = []
    /// Of `shelfTiles`, those coming, by ID, with their bytes.
    var comingTiles: [String: Downloads.Coming] = [:]
    /// Playback sessions streaming (not playing a file), during which no
    /// download begins, so as not to slow them.
    var streams: Set<ObjectIdentifier> = []
    #endif

    // Stored for Library+Sync.swift.
    var syncingQuietly = false
    /// Whether the app is at the front (its scene active); not observed, so
    /// setting it redraws nothing.
    @ObservationIgnored var active = true
    /// When this device last synced, from which the next quiet sync waits
    /// a minute (`firstSync.interval`).
    var lastSync = Date.distantPast
    /// A library joined here until a sync reaches another of its devices
    /// (FerryKit's): syncing every 5 seconds meanwhile, its shelves saying
    /// they're getting it.
    var firstSync = FirstSync(waiting: false)
    /// Syncing after a change, once changes stop for a moment.
    var afterChange: Task<Void, Never>?
    /// Leaving the library, so no quiet sync starts.
    var leavingLibrary = false
    /// While leaving, its collection closed (`forget`).
    @ObservationIgnored private var collectionClosed = false

    // Setting up.

    /// Why this device last left a library, for setup to say: removed, by a
    /// device (as a sync was told, signed), from its library.
    private(set) var removedBy: String?

    /// Leaves the library, as a device removed from it must: forgets it and
    /// this device's identity, so setup can pair it again as a new device.
    func leave(removedBy device: String) {
        // At once, so nothing more starts (the rest of a refresh), then
        // once what's under way is done.
        leavingLibrary = true
        Task {
            _ = await quietly {
                guard await forget() == nil else { return nil }
                removedBy = device
                return nil
            }
        }
    }

    /// Leaves the library of this person's own accord (Settings): removes
    /// this device from it, syncing so another device hears of it, and
    /// forgets it all, for setup to pair it anew; with no one else in it,
    /// it only forgets it. A device must hear of it before this one
    /// forgets, else they'd list it for good: if none is reached, it stays.
    /// Returns why it couldn't, if it couldn't.
    func leaveLibrary() async -> String? {
        guard handle != nil else { return nil }
        return await quietly {
            guard let failure = await forget() else {
                removedBy = nil
                return nil
            }
            if failure.error == FERRY_ERROR_NO_ONE_REACHED { return "None of the library's other devices could be reached, so they wouldn't hear this one left. Try again while one is on." }
            return "Couldn't leave the library: \(Self.reason(failure))."
        }
    }

    /// Runs `body` once a refresh or quiet sync under way is done (it holds
    /// the writer), and every call off the main thread, starting none
    /// meanwhile; reconciling downloads is stopped, its file under way kept
    /// to resume.
    private func quietly(_ body: () async -> String?) async -> String? {
        afterChange?.cancel()
        leavingLibrary = true
        defer { leavingLibrary = false }
        if let handle {
            cq_reconcile_stop(handle.pointer)
            cq_describe_stop(handle.pointer)
        }
        while activity != nil || syncingQuietly || callsApart > 0 || reconcilingNow || describingNow {
            try? await Task.sleep(for: .milliseconds(250))
        }
        return await body()
    }

    /// Whether the sweep of episodes runs (on the Mac, the only one that
    /// sweeps).
    private var describingNow: Bool {
        #if os(macOS)
        describing != nil
        #else
        false
        #endif
    }

    /// Whether downloads are reconciling (not on the Apple TV, which
    /// doesn't download).
    private var reconcilingNow: Bool {
        #if !os(tvOS)
        reconciling != nil
        #else
        false
        #endif
    }

    /// Runs `body` off the main thread, as the core's long operations must
    /// run, counted so leaving waits it out; none starts while leaving.
    /// Its error, if any, must be read within it (`ferry_error` is the
    /// thread's own).
    func apart<T: Sendable>(_ body: @escaping @Sendable (OpaquePointer) -> T, caller: String = #function) async -> T? {
        guard let handle, !leavingLibrary else { return nil }
        callsApart += 1
        defer { callsApart -= 1 }
        // Beneath the main thread's work, so what the interface does comes
        // first (threads the core starts take this priority too).
        return await Task.detached(priority: .utility) { Perf.span("apart \(caller)") { body(handle.pointer) } }.value
    }

    /// Changes the library by a long operation `body`, off the main thread,
    /// reporting why it couldn't, if it couldn't, then reloads.
    func changeApart(_ body: @escaping @Sendable (OpaquePointer) -> Int32) async {
        dirty = true
        guard let failure = await apart({ body($0) == 0 ? nil : Failure.last() }) else { return }
        reportChange(failure)
        reread()
    }

    /// Leaves the library and forgets this device's identity, and all
    /// that came of them, off the main thread, as leaving syncs; why it
    /// couldn't, if it couldn't, the library kept.
    private func forget() async -> Failure? {
        guard let handle else { return nil }
        let library = status?.library
        // Its folders' server and rereading's reader read the collection
        // leaving closes.
        if let server = foldersServer { freight_stop_serving(server) }
        foldersServer = nil
        closeReader()
        // The collection is this thread's connection: closed here, before
        // leaving syncs off it, and opened here again if leaving fails, as
        // closing it there while this thread read it stopped the app.
        guard cq_close_collection(handle.pointer) == 0 else {
            let failure = Failure.last()
            serve()
            return failure
        }
        collectionClosed = true
        // In serving's turn, as leaving serves afresh.
        let failure: Failure? = await inServingTurn(handle) { cq_leave($0.pointer) == 0 ? nil : Failure.last() }.value
        collectionClosed = false
        if let failure {
            if cq_open_collection(handle.pointer) != 0 { report(.read, "Couldn't open the library again: \(Self.reason(.last())).") }
            reread()
            serve()
            return failure
        }
        Platform.forget()
        if let library { FirstSync.Store().set(library, waiting: false) }
        servingPort = nil
        refreshedAtLaunch = false
        clearProblem()
        said = nil
        refreshed = nil
        // Nothing of the old library stays: not what was read, served, or
        // downloaded, nor what's under way.
        afterChange?.cancel()
        afterChange = nil
        folders = []
        loadedFoldersKey = nil
        unavailableFolders = []
        tiles = []
        unsortedTiles = []
        lists = []
        listed = []
        onAnyList = []
        sources = []
        members = []
        devices = []
        #if !os(tvOS)
        reconciling?.cancel()
        reconciling = nil
        streams = []
        downloads = nil
        downloadedTiles = []
        shelfTiles = []
        comingTiles = [:]
        Playback.downloads = nil
        #endif
        dirty = true
        reread()
        return nil
    }

    /// Creates this person's library through Ferry (joining one is by
    /// pairing), opens it here, on the thread that uses it, then reads the
    /// status, which says there's a library now, so setup gives way to
    /// browsing.
    func found() {
        guard let handle, let suite = cq_ferry_suite(handle.pointer) else { return }
        if takeString(ferry_create_library(suite, "")) == nil {
            reportChange(.last())
        } else if cq_open_collection(handle.pointer) != 0 {
            reportChange(.last())
        }
        reread()
    }

    // Calling the core.

    /// What a long operation came to: run, with why it failed if it did; or
    /// not run, as another held the library or it was being left.
    enum Outcome {
        case ran(failure: String?)
        case notRun
    }

    /// Ends a refresh this person asked for: noted finished if both its
    /// halves ran, and what failed said briefly (`say`), its sync's over its
    /// crawl's; each source's failure stays its own (`Source.last`).
    func endRefresh(asked synced: Outcome, _ crawled: Outcome) {
        endRefresh(synced, crawled)
        for case .ran(let failure?) in [crawled, synced] { say(failure) }
    }

    /// Ends a refresh not asked for (at launch): noted finished if both
    /// ran, nothing said, as nobody's watching for it.
    func endRefresh(_ synced: Outcome, _ crawled: Outcome) {
        if case .ran = synced, case .ran = crawled { noteRefreshed() }
    }

    /// Says what an action this person took came to, if it failed, where
    /// progress shows, for a few seconds.
    func say(_ text: String) {
        sayings += 1
        let saying = sayings
        said = text
        Task {
            try? await Task.sleep(for: .seconds(6))
            if saying == sayings { said = nil }
        }
    }

    /// A long operation's failures in a sentence: the first, by its
    /// server's name and the error in words, and how many more there were.
    /// "Looking for new videos failed for art › Movies › 2160p (and 2
    /// more): the server has nothing at that address." Each source by its
    /// name, if known (as Settings shows it, or a device as it advertised
    /// itself), else its server.
    nonisolated static func describe(_ failed: [(url: String, name: String?, error: Failure)], _ what: String) -> String? {
        guard let first = failed.first else { return nil }
        let host = URL(string: first.url)?.host()?.replacing(/\.local$/, with: "") ?? first.url
        let others = failed.count - 1
        let more = others == 0 ? "" : " (and \(others) more)"
        return "\(what) failed for \(first.name ?? host)\(more): \(reason(first.error))."
    }

    /// The core's or Ferry's error, as a person reads it: by its cause
    /// where that says more (a crawl's `NotFound`, which the API names
    /// `Refused`), else as Ferry names it.
    nonisolated static func reason(_ failure: Failure) -> String {
        if let cause = causeReason(failure.name) { return cause }
        return switch failure.error {
        case FERRY_ERROR_UNREACHABLE: "it couldn't be reached: nothing answered there in time, or no device by that name was found"
        case FERRY_ERROR_PROTOCOL: "what answered there speaks another protocol: if it's a device, update whichever is older; else that address isn't a device's"
        case FERRY_ERROR_UNKNOWN_LIBRARY: "that device isn't in this library"
        case FERRY_ERROR_BAD_SIGNATURE: "that's another app's device, or one not yet updated"
        case FERRY_ERROR_WRONG_CODE: "that isn't the code it shows, or it's another app's device, or one not yet updated"
        case FERRY_ERROR_BUSY: "something else is using the library: try again in a moment"
        case FERRY_ERROR_STALE: "its clock and this one's are more than ten minutes apart"
        case FERRY_ERROR_WRONG_RECIPIENT: "another device answered at its address"
        case FERRY_ERROR_REFUSED: "that device refused (is it up to date? Devices sync only with others as new)"
        case FERRY_ERROR_PATH_TAKEN: "another file is already where it would go"
        case FERRY_ERROR_BAD_ADDRESS: "that isn't a web address (http or https)"
        case FERRY_ERROR_SOURCE_EXISTS: "another source is already at that address"
        case FERRY_ERROR_TOO_MANY: "the server lists far more than any library holds"
        case FERRY_ERROR_TOO_DEEP: "the server's folders nest too deeply"
        case FERRY_ERROR_NOT_A_MEMBER: "that device isn't part of this library"
        case FERRY_ERROR_NO_LIBRARY: "this device has no library yet"
        case FERRY_ERROR_NO_ONE_REACHED: "none of the library's other devices could be reached"
        case FERRY_ERROR_NO_IDENTITY: "its data holds a library but not this device's identity, so it can't open it as this device"
        case FERRY_ERROR_STORAGE: "this device couldn't save to its library: if its disk is full, free some space; else quit and reopen Cinematheque"
        case FERRY_ERROR_OUT_OF_MEMORY: "this device ran out of memory: quit other apps and try again"
        case FERRY_ERROR_CANCELED: "it was stopped"
        case FERRY_ERROR_CLOSED: "it stopped taking codes after too many wrong ones: show a new code on it"
        case FERRY_ERROR_REMOVED: "this device was removed from the library"
        case FERRY_ERROR_PERSON_EXISTS: "this device already belongs to someone"
        case FERRY_ERROR_NO_SUCH_KEY: "it's no longer in the library"
        case FERRY_ERROR_TOO_LARGE: "it's larger than the library holds"
        case FERRY_ERROR_INVALID_ARGUMENT, FERRY_ERROR_READ_ONLY, FERRY_ERROR_OUTSIDE_TYPES, FERRY_ERROR_SUITE, FERRY_ERROR_SERVICE_TYPE, FERRY_ERROR_STRINGS, FERRY_ERROR_SHARED_PREFIX, FERRY_ERROR_RESERVED_PREFIX, FERRY_ERROR_BAD_PREFIX, FERRY_ERROR_OWNED_PREFIX:
            "Cinematheque asked its library for something it can't do (a bug: please report it)"
        // FerryError is a C enum, so Swift can't see this switch is whole;
        // the rest (Other's, the system's) read as their names, in words.
        default: words(failure.name)
        }
    }

    /// The system's or network's error, by the name the core gives it, if
    /// it's one that says more than Ferry's.
    nonisolated private static func causeReason(_ name: String) -> String? {
        switch name {
        case "NotFound": "the server has nothing at that address"
        case "AccessDenied": "the server refused access"
        case "ServerError": "the server had a problem"
        case "BadStatus": "the server answered unexpectedly"
        case "ConnectionRefused": "nothing answered there (is the server running?)"
        case "ConnectionTimedOut", "Timeout": "it didn't answer in time"
        case "UnknownHostName", "NameServerFailure", "TemporaryNameServerFailure": "no server by that name was found"
        case "NetworkUnreachable", "HostUnreachable": "it can't be reached from this network"
        case "ProcessFdQuotaExceeded", "SystemFdQuotaExceeded": "too many files are open"
        case "SyntaxError", "UnexpectedToken", "UnexpectedEndOfInput": "its listing couldn't be read"
        case "RedirectedElsewhere", "TooManyHttpRedirects": "it sent this device to another server"
        case "OwnNetwork": "it points at this device's own network, and another device added it"
        case "UnknownQualitySetting": "a newer device set its quality: update this one"
        default: nil
        }
    }

    /// An error's name in words: "ConnectionResetByPeer" as "connection
    /// reset by peer".
    nonisolated private static func words(_ name: String) -> String {
        name.replacing(/([a-z])([A-Z])/) { "\($0.1) \($0.2)" }.lowercased()
    }

    /// Shows a problem (short, with the whole of it as `help`, and the
    /// file it's about), or with none, clears one of the same kind.
    func report(_ kind: Kind, _ failure: String?, help: String? = nil, file: URL? = nil) {
        if let failure {
            problem = failure
            problemHelp = help
            problemFile = file
            problemKind = kind
        } else if problemKind == kind {
            clearProblem()
        }
    }

    private func clearProblem() {
        problem = nil
        problemHelp = nil
        problemFile = nil
        problemKind = nil
    }

    /// Runs a long operation off the main thread, unless another runs or
    /// the library's being left.
    func long(_ what: String, results: (([Crawled]) -> Void)? = nil, _ body: @escaping @Sendable (OpaquePointer) -> UnsafePointer<cq_crawls>?) async -> Outcome {
        guard let handle, activity == nil, !leavingLibrary else { return .notRun }
        activity = what
        let watcher = watch(handle)
        defer {
            watcher.cancel()
            steps = nil
        }
        // Sources by the names Settings gives them.
        let names = Dictionary(sources.map { ($0.url, folder(of: $0).map { "\($0.name) on this Mac" } ?? $0.displayName) }, uniquingKeysWith: { a, _ in a })
        let (failure, crawled): (String?, [Crawled]?) = await Task.detached(priority: .utility) {
            guard let result = body(handle.pointer) else { return ("\(what) failed: \(Library.reason(.last())).", nil) }
            defer { ferry_free(result) }
            let crawled = (0..<result.pointee.count).compactMap { Crawled(result.pointee.items[$0]) }
            let failed = crawled.compactMap { r in r.error.map { (url: r.url, name: names[r.url], error: $0) } }
            return (Library.describe(failed, what), crawled)
        }.value
        if let crawled { results?(crawled) }
        activity = nil
        // What it came to read at once, unpaced, as this device's own.
        dirty = true
        reread()
        return .ran(failure: failure)
    }

    /// As `long`, a sync through Ferry's collection (`ferry_sync`,
    /// `ferry_sync_recent`), off the main thread, its results given to
    /// `results`, failures `unreported` left unsaid.
    func longSync(_ what: String, results: (([SyncResult]) -> Void)? = nil, unreported: (Failure) -> Bool = { _ in false }, _ body: @escaping @Sendable (OpaquePointer) -> UnsafePointer<FerrySyncs>?) async -> Outcome {
        guard let handle, activity == nil, !leavingLibrary else { return .notRun }
        activity = what
        let watcher = watch(handle)
        defer {
            watcher.cancel()
            steps = nil
        }
        let names = Dictionary(sources.map { ($0.url, folder(of: $0).map { "\($0.name) on this Mac" } ?? $0.displayName) }, uniquingKeysWith: { a, _ in a })
        let synced: Result<[SyncResult], Failure> = await Task.detached(priority: .utility) {
            guard let collection = cq_ferry_collection(handle.pointer) else { return .failure(.last()) }
            return Perf.span("sync \(what)") { ferrySynced(body(collection)).map { .success($0) } ?? .failure(.last()) }
        }.value
        let failure: String?
        switch synced {
        case .success(let synced):
            results?(synced)
            let failed = synced.compactMap { r in r.error.map { (url: r.url, name: r.name ?? names[r.url], error: $0) } }.filter { !unreported($0.error) }
            failure = Library.describe(failed, what)
        case .failure(let why):
            failure = "\(what) failed: \(Library.reason(why))."
        }
        activity = nil
        dirty = true
        reread()
        return .ran(failure: failure)
    }

    /// Shows what a long operation commits as it commits it (titles once
    /// crawled, covers as they're found), reloading at most each second,
    /// and how far it has come, twice a second: a sync through Ferry, else
    /// the core's own steps.
    private func watch(_ handle: Handle) -> Task<Void, Never> {
        Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard let self, !Task.isCancelled else { return }
                let steps = cq_ferry_collection(handle.pointer).flatMap(ferrySteps) ?? Steps(cq_steps(handle.pointer))
                if steps != self.steps { self.steps = steps }
            }
        }
    }

    /// The one way the app changes the library, the core's or Ferry's
    /// (`ferryChange`, `collectionChange`): `body` on the handle; its
    /// failure said; refused as busy, made once the writer frees, after any
    /// change already waiting; then read back. Not while leaving's off the
    /// main thread, its collection closed.
    func write(_ body: @escaping (OpaquePointer) -> Int32, caller: String = #function) {
        Perf.span("write \(caller)") { writeTimed(body) }
    }

    private func writeTimed(_ body: @escaping (OpaquePointer) -> Int32) {
        guard let handle, !collectionClosed else { return }
        dirty = true
        wroteSince = true
        details = [:]
        guard waiting.isEmpty else { return waiting.append(body) }
        let failure = body(handle.pointer) == 0 ? nil : Failure.last()
        guard failure?.error != FERRY_ERROR_BUSY else {
            waiting.append(body)
            Task { await makeWaiting() }
            return
        }
        reportChange(failure)
        reread()
    }

    /// Makes the changes waiting, in order, as the writer frees, then reads
    /// the library back; drops them if the library's left meanwhile.
    private func makeWaiting() async {
        while !waiting.isEmpty {
            try? await Task.sleep(for: .milliseconds(200))
            guard let handle, !leavingLibrary else { return waiting.removeAll() }
            while let body = waiting.first {
                let failure = body(handle.pointer) == 0 ? nil : Failure.last()
                if failure?.error == FERRY_ERROR_BUSY { break }
                waiting.removeFirst()
                dirty = true
                reportChange(failure)
            }
        }
        reread()
        #if !os(tvOS)
        reloadDownloads()
        #endif
    }

    /// Reports why a change failed, or with none, clears a change's
    /// problem.
    func reportChange(_ failure: Failure?) {
        guard let failure else { return }
        say(failure.error == FERRY_ERROR_BUSY ? "Couldn't change the library while \(activity?.lowercased() ?? "it's busy"); try again when it's done." : "Couldn't change the library: \(Self.reason(failure)).")
    }

    /// A struct the core returned, read by `convert` and freed (`ferry_free`);
    /// nil, said, if it returned none.
    func read<C, T>(_ body: (OpaquePointer) -> UnsafePointer<C>?, _ convert: (C) -> T, caller: String = #function) -> T? {
        Perf.span("read \(caller)") { readTimed(body, convert) }
    }

    private func readTimed<C, T>(_ body: (OpaquePointer) -> UnsafePointer<C>?, _ convert: (C) -> T) -> T? {
        guard let handle else { return nil }
        guard let result = body(handle.pointer) else {
            report(.read, "Couldn't read the library: \(Self.reason(.last())).")
            return nil
        }
        defer { ferry_free(result) }
        report(.read, nil)
        return convert(result.pointee)
    }

    isolated deinit {
        if let server = foldersServer { freight_stop_serving(server) }
        if let reader { ferry_close_collection(reader.pointer) }
        if let handle { cq_close(handle.pointer) }
    }
}

/// Why a call to the core or Ferry failed, as Ferry numbers it
/// (`ferry_error`), carried as such; `name` only shows or logs it (the
/// system's or network's own, under `FERRY_ERROR_OTHER`; a crawl's cause).
nonisolated struct Failure: Error, Hashable {
    let error: FerryError
    let name: String

    private init(error: FerryError, name: String) {
        self.error = error
        self.name = name
    }

    /// Why this thread's last call failed.
    static func last() -> Failure {
        Failure(error: ferry_error(), name: string(ferry_error_name()) ?? "Other")
    }

    /// An error Ferry gave in a result (a sync's).
    init(_ error: FerryError) {
        self.init(error: error, name: string(ferry_name_error(Int32(error.rawValue))) ?? "Other")
    }

    /// A crawl's, as Freight keeps it: as Ferry names it, with its cause's
    /// own name, for display (`NotFound`).
    init(_ error: FerryError, cause: String) {
        self.init(error: error, name: cause.isEmpty ? string(ferry_name_error(Int32(error.rawValue))) ?? "Other" : cause)
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(error.rawValue)
        hasher.combine(name)
    }

    /// One the core gives by name alone (a crawl's, reconciling's), parsed
    /// here: Ferry's error of that name, else the system's or network's.
    init(named name: String) {
        self.init(error: Self.byName[name] ?? FERRY_ERROR_OTHER, name: name)
    }

    /// Ferry's errors by name, but Other, which names the system's.
    private static let byName: [String: FerryError] = {
        var out: [String: FerryError] = [:]
        var n: Int32 = 1
        while let name = ferry_name_error(n) {
            let error = FerryError(rawValue: .init(n))
            if error != FERRY_ERROR_OTHER { out[String(cString: name)] = error }
            n += 1
        }
        return out
    }()

    /// Whether it says only that a device or server couldn't be reached (a
    /// phone whose app is suspended, a computer asleep), which syncing
    /// leaves unsaid: it's synced with when it's back.
    var isAway: Bool {
        switch error {
        case FERRY_ERROR_UNREACHABLE: true
        case FERRY_ERROR_OTHER: Self.network.contains(name)
        default: false
        }
    }

    /// The network's errors that say so, by name.
    private static let network: Set<String> = ["ConnectionRefused", "ConnectionTimedOut", "Timeout", "HostUnreachable", "NetworkUnreachable", "UnknownHostName", "ConnectionResetByPeer"]
}

/// A C string, or nil.
nonisolated func string(_ text: UnsafePointer<CChar>?) -> String? {
    text.map { String(cString: $0) }
}

/// A result's strings.
nonisolated func stringsOf(_ list: cq_strings) -> [String] {
    (0..<list.count).map { String(cString: list.items[$0]!) }
}

/// A string result, freed (`ferry_free`); nil if there's none.
nonisolated func takeString(_ text: UnsafePointer<CChar>?) -> String? {
    guard let text else { return nil }
    defer { ferry_free(text) }
    return String(cString: text)
}

extension Library.Steps {
    /// A long operation's steps, as the core counts them; nil while none runs.
    nonisolated init?(_ s: cq_steps_state) {
        let phase: Library.Phase
        switch s.phase {
        case CQ_PHASE_CRAWLING: phase = .crawling
        case CQ_PHASE_DESCRIBING: phase = .describing
        case CQ_PHASE_EPISODES: phase = .episodes
        case CQ_PHASE_SYNCING: phase = .syncing
        default: return nil
        }
        self.init(phase: phase, done: Int(s.done), total: Int(s.total))
    }
}

/// JSON decoded (what the app keeps in its preferences); nil if there's
/// none, or it doesn't read.
nonisolated func decoded<T: Decodable>(_ type: T.Type, _ data: Data?) -> T? {
    data.flatMap { try? JSONDecoder().decode(T.self, from: $0) }
}

/// A source's crawl (`cq_crawl`): what it found, or why it failed or was
/// skipped (declined among them, a newer device having set its quality: no
/// failure, as Sources says why), with its times and counts.
nonisolated struct Crawled {
    enum Skipped { case lately, manual, downloads, away, declined }

    let url: String
    let files: Int
    let error: Failure?
    let skipped: Skipped?
    let crawlMs: Int
    let totalMs: Int
    let requests: Int
    let reused: Int
    let changed: Int

    /// Nil for an outcome or a reason skipped this build doesn't know,
    /// refused rather than taken for another.
    init?(_ c: cq_crawled) {
        switch c.outcome {
        case CQ_CRAWL_CRAWLED:
            error = nil
            skipped = nil
        case CQ_CRAWL_FAILED:
            error = Failure(named: string(c.error) ?? "Other")
            skipped = nil
        case CQ_CRAWL_SKIPPED:
            error = nil
            switch c.skipped {
            case CQ_SKIP_LATELY: skipped = .lately
            case CQ_SKIP_MANUAL: skipped = .manual
            case CQ_SKIP_DOWNLOADS: skipped = .downloads
            case CQ_SKIP_AWAY: skipped = .away
            default: return nil
            }
        case CQ_CRAWL_DECLINED:
            error = nil
            skipped = .declined
        default: return nil
        }
        url = String(cString: c.url)
        files = Int(c.files)
        crawlMs = Int(c.crawl_ms)
        totalMs = Int(c.total_ms)
        requests = Int(c.requests)
        reused = Int(c.reused)
        changed = Int(c.changed)
    }
}

/// A device's result of a sync (`ferry_sync`): operations won and sent, or
/// why it failed.
nonisolated struct SyncResult {
    let url: String
    /// The device as the library names it, else as it advertised itself.
    let name: String?
    let new: Int
    let sent: Int
    let error: Failure?

    /// The device, as a person calls it: by its name, else its host, but
    /// `.local`.
    var device: String {
        name ?? URL(string: url)?.host().map { $0.hasSuffix(".local") ? String($0.dropLast(6)) : $0 } ?? url
    }
}

/// Calls `body` with `strings` as a C array of C strings and its count,
/// each copied for the call and freed after it.
nonisolated func withCStrings<R>(_ strings: [String], _ body: (UnsafePointer<UnsafePointer<CChar>?>?, Int) -> R) -> R {
    let copies = strings.map { UnsafePointer(strdup($0)) }
    defer { for c in copies { free(UnsafeMutablePointer(mutating: c)) } }
    return copies.withUnsafeBufferPointer { body($0.baseAddress, $0.count) }
}
