import CCinematheque
import CFerry
import FerryKit
import Foundation
import FreightKit
import os
#if os(macOS)
import AppKit
#else
import UIKit
#endif

extension Library {
    // Managing.

    private func addSource(_ url: String, skip: String?, quality: Source.Quality = .path) {
        // Video's settings on the source: its quality's, and the prefix of
        // names to skip.
        let settings = (quality.settings ?? Source.Quality.path.settings!) + (skip.map { [("skip", $0)] } ?? [])
        freightChange { freight in withSettings(settings) { freight_add_source(freight, url, $0, $1) } }
    }

    /// Adds a server by its address as typed (FreightKit's `webAddress`),
    /// its files' quality from `quality`, names starting with `skip` left
    /// out (none if empty), and looks for its videos; false if it isn't a
    /// web address.
    @discardableResult
    func addServer(_ typed: String, quality: Source.Quality = .path, skip: String = "") -> Bool {
        guard let url = webAddress(typed) else { return false }
        addSource(url, skip: skip.isEmpty ? nil : skip, quality: quality)
        Task { await crawl(url) }
        return true
    }

    /// Moves a server to another address, as typed (`webAddress`), with
    /// `quality` and `skip`: the new address is added (Freight's
    /// `freight_add_moved_source`, refusing one already a source's, saying
    /// so) and looked through first, and the old removed only once it's
    /// reached, so its titles never leave the library meanwhile (a source
    /// is known by its address, so moving it is adding another); if the
    /// new one can't be reached, it's removed and the old kept, saying why.
    /// False if it isn't a web address.
    @discardableResult
    func moveServer(_ source: Source, to typed: String, quality: Source.Quality, skip: String) async -> Bool {
        guard let url = webAddress(typed) else { return false }
        // Added now, not queued, so nothing's crawled or removed unless it
        // was.
        let refused: Failure? = {
            guard let handle, let collection = cq_ferry_collection(handle.pointer) else { return Failure(named: "Unreachable") }
            let added: Int32? = withFreight(collection) { freight_add_moved_source($0, source.id, url) }
            return added == 0 ? nil : Failure.last()
        }()
        if let refused {
            say("Couldn't move \(source.displayName): \(Self.reason(refused)). It's kept where it was.")
            return true
        }
        let settings = (quality.settings ?? Source.Quality.path.settings!) + [("skip", skip)]
        freightChange { freight in withSettings(settings) { freight_set_source_settings(freight, url, $0, $1) } }
        // The new address's crawl: nil if it was reached, else why not.
        let failed: Failure?? = await apart { handle in
            guard let crawled = cq_crawl_source(handle, url) else { return .some(.last()) }
            defer { ferry_free(crawled) }
            guard crawled.pointee.count > 0 else { return .some(Failure(named: "NotFound")) }
            let item = crawled.pointee.items[0]
            return item.outcome == CQ_CRAWL_CRAWLED ? .none : .some(Failure(named: item.error.map { String(cString: $0) } ?? "Unreachable"))
        }
        // Not run at all (the library closing) is as not reached.
        if let failure = failed ?? .some(Failure(named: "Unreachable")) {
            removeSource(url)
            say("Couldn't move \(source.displayName): \(Self.reason(failure)). It's kept where it was.")
        } else {
            removeSource(source.id)
        }
        reread()
        return true
    }

    /// Sets the prefix of names a source skips, by ID or URL, none if
    /// empty; applied at its next crawl.
    func setSkip(_ source: String, _ skip: String) {
        freightChange { freight in withSettings([("skip", skip)]) { freight_set_source_settings(freight, source, $0, $1) } }
    }

    /// Sets where a source's files' quality comes from, by ID or URL;
    /// copies move at its next crawl. A newer device's setting is left as
    /// it is.
    func setQuality(_ source: String, _ quality: Source.Quality) {
        switch quality {
        case .path, .named:
            freightChange { freight in withSettings(quality.settings!) { freight_set_source_settings(freight, source, $0, $1) } }
        case .unknown: break
        }
    }

    private func removeSource(_ id: String) { freightChange { freight_remove_source($0, id) } }

    /// Removes a member, for good: they come back only as someone new.
    func removeMember(_ key: String) { ferryChange { ferry_remove_member($0, $1, key) } }

    /// Once a launch, if there's a library: serves it, syncs (after which
    /// Ferry names this device and person as described, if they have no
    /// names yet), then crawls (devices may bring its sources to a device
    /// that has none yet).
    func startAtLaunch() async {
        guard !refreshedAtLaunch, hasLibrary else { return }
        refreshedAtLaunch = true
        serve()
        // Syncing before writing anything: a device whose replica was lost
        // (as tvOS may purge one) learns its own writes back, and so where
        // its numbering left off, before it writes again.
        let synced = await longSync("Catching up", results: noteReceived, unreported: \.isAway) { ferry_sync($0) }
        // Told while catching up that it was removed, it left: nothing more
        // to refresh, and no library to look for videos for.
        guard hasLibrary else { return }
        // Not asked for: sources another device crawled lately, whose
        // copies syncing brought, aren't crawled again.
        let crawled = await crawlSources { cq_crawl_due($0) }
        endRefresh(synced, crawled)
        // The sources' servers' names, looked up now, so the first play's
        // copy racing finds them answered.
        let urls = sources.compactMap(\.address)
        Task { _ = await apart { handle in withCStrings(urls) { cq_race_warm(handle, $0, $1) } } }
        #if !os(tvOS)
        reconcileSoon()
        #endif
    }

    // Folders on this device.

    /// The path a Mac's downloads are served at, beside its folders'.
    static let downloadsPrefix = "downloads"

    nonisolated private static func missing(_ folders: [Folder]) -> Set<String> {
        Set(folders.filter { folder in
            var directory: ObjCBool = false
            return !FileManager.default.fileExists(atPath: folder.path, isDirectory: &directory) || !directory.boolValue
        }.map(\.prefix))
    }

    /// Notes folders that have come back, or gone, for Settings to show,
    /// and crawls each one's source at once: gone (a drive unplugged), its
    /// copies are marked unavailable (one field) for every device, so Play
    /// passes over them; back, the mark goes, and downloads waiting on it
    /// come. One look at a time: asked while looking, it looks again after.
    func checkFolders() {
        guard !checkingFolders else {
            checkFoldersAgain = true
            return
        }
        checkingFolders = true
        Task {
            defer { checkingFolders = false }
            repeat {
                checkFoldersAgain = false
                // Off the main actor: a share that's hung can hold a stat
                // for its timeout.
                let folders = folders
                let now = await Task.detached { Self.missing(folders) }.value
                guard now != unavailableFolders else { continue }
                let changed = now.symmetricDifference(unavailableFolders)
                unavailableFolders = now
                for folder in folders where changed.contains(folder.prefix) {
                    if let source = sources.first(where: { $0.url == folder.url }) { await crawlQuietly(source.id) }
                }
            } while checkFoldersAgain
        }
    }

    #if os(macOS)
    /// While the app runs, front or not: looks at its folders as a volume
    /// mounts or unmounts (a drive plugged in or out), as macOS says, and
    /// once a minute besides, for a share gone without unmounting (its
    /// server asleep).
    func watchFolders() async {
        let center = NSWorkspace.shared.notificationCenter
        let observers = [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification].map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.checkFolders() }
            }
        }
        defer { for o in observers { center.removeObserver(o) } }
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(60))
            checkFolders()
        }
    }
    #endif

    /// Crawls one source, unshown (it's this Mac's own folder, come or
    /// gone), then reads back, and fetches what waited on it.
    private func crawlQuietly(_ source: String) async {
        guard hasLibrary else { return }
        await apart { ferry_free(cq_crawl_source($0, source)) }
        reread()
        #if !os(tvOS)
        reconcileSoon()
        #endif
    }

    private var foldersKey: String { "folders-" + (status?.library ?? "") }

    func loadFolders() {
        guard loadedFoldersKey != foldersKey else { return }
        loadedFoldersKey = foldersKey
        let data = UserDefaults.standard.data(forKey: foldersKey)
        folders = decoded([Folder].self, data) ?? []
    }

    private func saveFolders() {
        UserDefaults.standard.set(try? JSONEncoder().encode(folders), forKey: foldersKey)
    }

    /// A copy's file in this device's folder, as its source is reached (the
    /// copy's URL as served now).
    static func file(of copy: TitleDetail.Copy, in folder: Folder, at source: Source) -> URL? {
        source.address.flatMap { servedFile(copy.url, at: $0, in: folder.path) }
    }

    /// This device's own folder's address, served at `path` (`/TV%20Shows/`),
    /// port-free: by this device's ID, reached where it says it serves, so
    /// a new port is one field, not every copy written again.
    func ownAddress(_ path: String) -> String? {
        status.map { "cqdevice://\($0.device)\(path)" }
    }

    /// Whether an item is in one of this device's folders on its own disks,
    /// so a download would copy it beside itself (the core plans none); a
    /// NAS's share mounted here isn't, as a download keeps it for when the
    /// share isn't.
    func onDisk(_ item: TitleDetail.Item) -> Bool {
        item.qualities.flatMap(\.copies).contains(where: onDisk)
    }

    /// Whether a copy is in one of this device's folders on its own disks,
    /// by its folder's volume, as the core decides it by its source.
    func onDisk(_ copy: TitleDetail.Copy) -> Bool {
        guard !copy.unavailable, let source = sources.first(where: { $0.id == copy.source }), let folder = folder(of: source),
              !unavailableFolders.contains(folder.prefix) else { return false }
        return (try? URL(fileURLWithPath: folder.path).resourceValues(forKeys: [.volumeIsLocalKey]))?.volumeIsLocal == true
    }

    /// A source's name as a person knows it: a folder of this Mac's by its
    /// own name, else its server and folders ("sulaco › Video › TV Shows").
    func sourceName(_ id: String) -> String {
        guard let source = sources.first(where: { $0.id == id }) else { return "its source" }
        return folder(of: source)?.name ?? source.displayName
    }

    /// The folder a source serves from this device, if it's one.
    func folder(of source: Source) -> Folder? {
        folders.first { $0.url == source.url }
    }

    /// Serves a folder of this device as a source at `/NAME/`, by its
    /// port-free address (`ownAddress`), adds it, and crawls it.
    func addFolder(_ path: String) async {
        loadFolders()
        #if os(macOS)
        if let why = overlapsDownloads(path) { return say(why) }
        #endif
        // The folder's own name, whole, as its address's path (encoded), so
        // nothing's lost that would be read back: not a slug ("TV Shows",
        // not tv-shows). Nothing hidden, as the server serves nothing
        // starting with a dot.
        let base = URL(fileURLWithPath: path).lastPathComponent.trimmingCharacters(in: CharacterSet(charactersIn: "."))
        var prefix = base.isEmpty ? "Folder" : base
        var n = 2
        // Downloads have a prefix of their own.
        while folders.contains(where: { $0.prefix == prefix }) || prefix == Self.downloadsPrefix {
            prefix = "\(base.isEmpty ? "Folder" : base) \(n)"
            n += 1
        }
        // URLs' unreserved characters, ASCII's alone; the rest encoded. The
        // address is port-free, so it's made whether serving or not.
        let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        guard let encoded = prefix.addingPercentEncoding(withAllowedCharacters: unreserved),
              let url = ownAddress("/\(encoded)/") else { return }
        folders.append(Folder(prefix: prefix, path: path, url: url))
        saveFolders()
        serve()
        addSource(url, skip: nil)
        await crawl(url)
    }

    /// Serves a folder's source from another folder of this device (a drive
    /// replaced, a folder moved), at the same address, so it stays the same
    /// source: its next crawl keeps the copies that are there alike.
    func changeFolder(_ folder: Folder, to path: String) async {
        loadFolders()
        #if os(macOS)
        if let why = overlapsDownloads(path) { return say(why) }
        #endif
        guard let i = folders.firstIndex(where: { $0.prefix == folder.prefix }) else { return }
        folders[i] = Folder(prefix: folder.prefix, path: path, url: folder.url)
        saveFolders()
        serve()
        await crawl(folder.url)
    }

    /// Removes a source, and if it's one of this device's folders, stops
    /// serving it.
    func remove(_ source: Source) {
        if let folder = folder(of: source) { removeFolder(folder) } else { removeSource(source.id) }
    }

    /// Stops serving a folder, and removes its source.
    private func removeFolder(_ folder: Folder) {
        loadFolders()
        if let source = sources.first(where: { $0.url == folder.url }) { removeSource(source.id) }
        folders.removeAll { $0.prefix == folder.prefix }
        saveFolders()
        serve()
    }

    /// Serves this library to devices (their syncs, so this device's changes,
    /// such as progress, reach them) while the app runs, and a Mac's folders
    /// and downloads, to its network or to itself alone (`sharingFolders`),
    /// each on the port it served on last (Ferry and Freight keep them), so
    /// devices that knew it find it there; serving again (a folder added,
    /// moved, or gone) goes on, the folders changed in place.
    func serve() { Perf.span("serve") { serveTimed() } }

    private func serveTimed() {
        guard let handle, hasLibrary else { return }
        loadFolders()
        // Which folders are there, looked at off the main thread (a hung
        // share holds a stat), those come or gone crawled.
        checkFolders()
        servingAsks += 1
        let ask = servingAsks
        let turn = inServingTurn(handle) { handle -> Result<Int32, Failure> in
            guard let suite = cq_ferry_suite(handle.pointer) else { return .failure(Failure(FERRY_ERROR_NO_LIBRARY)) }
            let port = ferry_serve(suite)
            return port >= 0 ? .success(port) : .failure(.last())
        }
        Task {
            let served = await turn.value
            // Stopped or asked again meanwhile: the last ask stands.
            guard ask == servingAsks else { return }
            self.served(served)
        }
    }

    /// Takes up Ferry's serving once it listens (or couldn't), serving
    /// a Mac's folders beside it.
    private func served(_ served: Result<Int32, Failure>) {
        let port: Int32
        switch served {
        case .success(let p): port = p
        case .failure(let failure):
            servingPort = nil
            return report(.serve, "Couldn't share the library with your other devices: \(Self.reason(failure)).")
        }
        servingPort = Int(port)
        #if os(macOS)
        let before = foldersAudience
        guard serveFolders() else {
            return report(.serve, "Couldn't serve this Mac's folders: \(Self.reason(Failure.last())).")
        }
        // Served to another audience: where its own folders are reached
        // now (loopback, or its name), its copies' URLs and `Reach` too.
        if foldersAudience != before {
            dirty = true
            reread()
        }
        #endif
        report(.serve, nil)
        nameFolders()
        #if !os(tvOS)
        Task { await configureDownloads() }
        #endif
    }

    #if os(macOS)
    /// This Mac's folders and downloads, on Freight's port, where Freight
    /// records it's reached, at this Mac's name: shared, to anyone on its
    /// network (no policy: by a host no other site can take), as a NAS's;
    /// else to this Mac alone, at loopback, other devices finding them
    /// away. Changed in place if served already to the same, so a crawl
    /// under way finishes; served again to change whom.
    private func serveFolders() -> Bool {
        guard let collection = collection() else { return false }
        if downloads == nil { reloadDownloads() }
        try? FileManager.default.createDirectory(atPath: downloadsDir, withIntermediateDirectories: true)
        let audience = sharingFolders ? FREIGHT_NETWORK : FREIGHT_THIS_DEVICE
        if let server = foldersServer, foldersAudience != audience {
            freight_stop_serving(server)
            foldersServer = nil
        }
        let mounts = folders.map { ($0.prefix, $0.path) } + [(Self.downloadsPrefix, downloadsDir)]
        return withCStrings(mounts.flatMap { [$0.0, $0.1] }) { strings, _ in
            let cFolders = mounts.indices.map { FreightFolder(prefix: strings![2 * $0], path: strings![2 * $0 + 1]) }
            if let server = foldersServer { return freight_set_folders(server, cFolders, cFolders.count) == 0 }
            guard let server = freight_serve(collection, Self.localHost, cFolders, cFolders.count, audience, nil, nil) else { return false }
            foldersServer = server
            foldersAudience = audience
            return true
        }
    }
    #endif

    /// Names this device's folders' sources by the folders' own names
    /// ("Archive1841", "TV Shows"), as their addresses can't put them, so
    /// every device shows them so (the core writes only what's changed).
    private func nameFolders() {
        for folder in folders where !folder.url.isEmpty {
            guard let source = sources.first(where: { $0.url == folder.url }), source.path.last != folder.name else { continue }
            freightChange { freight_name_source($0, source.id, folder.name) }
        }
    }

    func stopServing() {
        if let server = foldersServer { freight_stop_serving(server) }
        foldersServer = nil
        servingPort = nil
        guard let handle else { return }
        servingAsks += 1
        let turn = inServingTurn(handle) { handle in
            if let suite = cq_ferry_suite(handle.pointer) { ferry_stop_serving(suite) }
        }
        #if !os(macOS)
        // Time asked for to finish stopping, as iOS and tvOS suspend an app
        // in the background at once, halting the stop part way.
        let time = UIApplication.shared.beginBackgroundTask(withName: "Stop serving")
        Task {
            await turn.value
            UIApplication.shared.endBackgroundTask(time)
        }
        #else
        _ = turn
        #endif
    }

    /// Runs `body` off the main thread once what was asked of Ferry's
    /// serving before it has run, so starting (waiting for its listener),
    /// stopping (for its connections), and leaving keep their order.
    func inServingTurn<T: Sendable>(_ handle: Handle, _ body: @escaping @Sendable (Handle) -> T) -> Task<T, Never> {
        let before = servingTurn
        let turn = Task.detached(priority: .userInitiated) {
            await before?.value
            return body(handle)
        }
        servingTurn = Task.detached { _ = await turn.value }
        return turn
    }

    /// Refresh Library, asked for: syncs with devices found or added, then
    /// crawls every source, listing every folder afresh (`cq_crawl`), as a
    /// folder's time doesn't change as a file in it is retagged in place.
    /// What devices have crawled and described arrives first, so describing
    /// then finds little to do. Shown as looking for new videos throughout,
    /// as catching up goes on by itself anyway.
    func refresh() async {
        let synced = await longSync("Looking for new videos", results: noteReceived, unreported: \.isAway) { ferry_sync($0) }
        let crawled = await crawlSources { cq_crawl($0) }
        endRefresh(asked: synced, crawled)
        #if !os(tvOS)
        reconcileSoon()
        #endif
    }

    #if os(macOS)
    /// Whether the sweep of episodes runs, as File › Describe All Episodes
    /// shows it.
    var describingEpisodes: Bool { describing != nil }

    /// Stops the sweep: no more episodes begin, and it ends once those
    /// under way are read; started again, it goes on where it stopped.
    func stopDescribing() {
        if let handle { cq_describe_stop(handle.pointer) }
    }

    /// Describes every episode no describing has read (its title,
    /// description, and length), so they're there before a season's opened,
    /// as File › Describe All Episodes asks: beside what else runs, its
    /// progress in the status bar, none beginning while a stream plays. The
    /// first is the long one; later ones read only what's new.
    func describeEpisodes() {
        guard let handle, hasLibrary, describing == nil, !leavingLibrary else { return }
        describing = Task {
            // Its progress, and what it's found, read back as it commits.
            // How far it's come; what it describes as `reread` reads it.
            let watcher = Task {
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(1))
                    guard !Task.isCancelled else { return }
                    let steps = Steps(cq_describe_steps(handle.pointer))
                    if steps != episodeSteps { episodeSteps = steps }
                }
            }
            _ = await Task.detached(priority: .utility) { if let result = cq_describe_all(handle.pointer) { ferry_free(result) } }.value
            watcher.cancel()
            episodeSteps = nil
            describing = nil
            reread()
        }
    }
    #endif

    /// Crawls a source just added or moved to another folder
    /// (`cq_crawl_source`, reusing what's unchanged): if another long
    /// operation holds the library (a refresh under way, which may have
    /// listed it before it was added), once that's done. What failed stays
    /// with its source (`Source.last`), unsaid.
    func crawl(_ source: String) async {
        while true {
            switch await crawlSources({ cq_crawl_source($0, source) }) {
            case .ran: return
            case .notRun:
                guard handle != nil, hasLibrary, !leavingLibrary else { return }
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
    }

    /// How often refreshes not asked for (at launch) look for new videos,
    /// for every device: hours, or 0 for only on Refresh Library.
    var crawlEvery: Int { status?.crawl_every ?? 24 }

    func setCrawlEvery(_ hours: Int) {
        collectionChange { freight_set_crawl_interval($0, UInt32(max(hours, 0))) }
    }

    /// The choices of how often to look, and their names.
    static let crawlChoices: [(hours: Int, name: String)] = [
        (0, "Manually"),
        (1, "Every Hour"),
        (3, "Every 3 Hours"),
        (24, "Every Day"),
        (168, "Every Week"),
    ]

    /// Crawls by `crawl` (`cq_crawl`, `cq_crawl_due`, or `cq_crawl_source`),
    /// logging how long each source that failed or changed took, and
    /// describing after, to tell where a slow crawl goes.
    private func crawlSources(_ crawl: @escaping @Sendable (OpaquePointer) -> UnsafePointer<cq_crawls>?) async -> Outcome {
        let clock = ContinuousClock()
        let start = clock.now
        return await long("Looking for new videos", results: { Self.logCrawl($0, took: clock.now - start) }, crawl)
    }

    /// Crawling's steps and their times, in the system's log (Xcode's
    /// console, or `log stream`).
    static let crawlLog = Logger(subsystem: "com.rbrian.cinematheque", category: "crawl")

    private static func logCrawl(_ sources: [Crawled], took: Duration) {
        // Those skipped (crawled lately, only on Refresh Library, a
        // device's downloads, or a device's folder whose device hasn't said
        // where it serves), and those unchanged, aren't worth a line each;
        // a crawl that found nothing, none at all.
        let told = sources.filter { $0.skipped == nil && ($0.error != nil || $0.changed > 0) }
        guard !told.isEmpty else { return }
        for s in told {
            if let error = s.error {
                crawlLog.notice("Crawled \(Self.logged(s.url), privacy: .public): failed, \(error.name, privacy: .public)")
                continue
            }
            let total = Duration.milliseconds(s.totalMs), listing = Duration.milliseconds(s.crawlMs)
            crawlLog.notice("Crawled \(Self.logged(s.url), privacy: .public) in \(total.logged, privacy: .public): listing \(listing.logged, privacy: .public) (\(s.requests) read, \(s.reused) reused), recording \((total - listing).logged, privacy: .public); \(s.files) files, \(s.changed) copies changed")
        }
        let crawling = Duration.milliseconds(sources.reduce(0) { $0 + $1.totalMs })
        crawlLog.notice("Looked for new videos in \(took.logged, privacy: .public): \(sources.count) sources in \(crawling.logged, privacy: .public), then describing (and the rest) \((took - crawling).logged, privacy: .public)")
    }
}

extension Library {
    /// A source's address for the log, without any password in it.
    nonisolated static func logged(_ address: String) -> String {
        guard var parts = URLComponents(string: address) else { return "?" }
        parts.user = nil
        parts.password = nil
        return parts.string ?? "?"
    }
}
