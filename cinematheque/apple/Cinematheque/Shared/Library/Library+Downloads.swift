import CCinematheque
import CFerry
import FerryKit
import Foundation
#if os(macOS)
import SystemConfiguration
#endif

#if os(macOS)
extension Library {
    // Downloads, this Mac's (see the core's download.zig): kept in a folder
    // served as a source of its own, which no one crawls.

    struct Downloads: Equatable {
        struct Held: Equatable {
            let item: String
            let size: Int
            /// No other source holds it alike.
            let only: Bool
        }

        struct Wanted: Equatable {
            let key: String
            let quality: String
        }

        /// A series' choice of episodes to download as it's watched, as
        /// `cq_download_next` takes it: the next N, or all.
        struct Next: Equatable {
            let title: String
            let choice: DownloadChoice
        }

        let dir: String?
        let source: String?
        let held: [Held]
        let wanted: [Wanted]
        let next: [Next]
        /// The episodes (full item keys) the series' choices come to now.
        let ahead: [String]
        let free: Int?
        let floor: Int
        let running: Bool
        let done_mb: Int
        let total_mb: Int
        /// Files the last pass of reconciling left for want of room.
        let no_room: Int
        /// Its downloads by this Mac's own records, which don't sync: what
        /// it plays and marks from, whatever becomes of `held` (the shared
        /// records, which a source's moving or going empties).
        struct File: Equatable {
            let item: String
            let path: String
            let quality: String
            let size: Int
        }
        let files: [File]
        /// The file being fetched: its item's full key, size, and bytes here.
        struct Fetching: Equatable {
            let item: String
            let size: Int
            let done: Int
        }
        let fetching: Fetching?
        /// A tile coming to the Downloaded shelf: the bytes its items to
        /// come come to, and those here.
        struct Coming: Equatable {
            let size: Int
            let here: Int
        }
        /// The Downloaded shelf's tiles, by ID: nil, held; else coming.
        let shelf: [String: Coming?]

        nonisolated init(_ r: cq_downloads_report) {
            dir = string(r.dir)
            source = string(r.source)
            held = (0..<r.held_count).map { let h = r.held[$0]; return Held(item: String(cString: h.item), size: Int(h.size), only: h.only) }
            wanted = (0..<r.wanted_count).map { let w = r.wanted[$0]; return Wanted(key: String(cString: w.key), quality: String(cString: w.quality)) }
            next = (0..<r.next_count).compactMap { let n = r.next[$0]; return DownloadChoice(n.choice).map { Next(title: String(cString: n.title), choice: $0) } }
            ahead = stringsOf(r.ahead)
            free = r.free < 0 ? nil : Int(r.free)
            floor = Int(r.floor)
            running = r.running
            done_mb = Int(r.done_mb)
            total_mb = Int(r.total_mb)
            no_room = Int(r.no_room)
            files = (0..<r.file_count).map { let f = r.files[$0]; return File(item: String(cString: f.item), path: String(cString: f.path), quality: String(cString: f.quality), size: Int(f.size)) }
            fetching = r.fetching.map { Fetching(item: String(cString: $0.pointee.item), size: Int($0.pointee.size), done: Int($0.pointee.done)) }
            shelf = Dictionary((0..<r.shelf_count).map { let t = r.shelf[$0]; return (String(cString: t.id), t.state == CQ_SHELF_COMING ? Coming(size: Int(t.size), here: Int(t.here)) : nil) }, uniquingKeysWith: { a, _ in a })
        }
    }

    /// Where downloads go unless Settings says otherwise.
    static var defaultDownloads: String { URL.moviesDirectory.appending(path: "Cinematheque").path }

    var downloadsDir: String { downloads?.dir ?? Self.defaultDownloads }

    /// This Mac's name on the local network, e.g., `firefly.local`.
    static var localHost: String {
        let name = SCDynamicStoreCopyLocalHostName(nil) as String? ?? ProcessInfo.processInfo.hostName
        return name.hasSuffix(".local") ? name : name + ".local"
    }

    /// Changes what this Mac keeps (its own, never synced), reading back
    /// its downloads alone: the whole catalog read again, on the main
    /// thread, held a pop-up's choice for a second on a large library.
    private func changeKept(_ body: @escaping (OpaquePointer) -> Int32) {
        write(body)
        reloadDownloads()
    }

    /// Reads this Mac's downloads now, on the main thread, as a change made
    /// here wants them at once (a pop-up's choice shown as chosen).
    func reloadDownloads() {
        downloadReads += 1
        take(read({ cq_downloads($0) }, Downloads.init))
    }

    /// Reads this Mac's downloads off the main thread, as each second while
    /// reconciling and at every apply, as they plan the Downloaded shelf
    /// (each wanted and next item's files: a long series set to All, a
    /// thousand reads); taken unless another read began meanwhile. The
    /// first read at once, as serving and reconciling need its folder.
    func reloadDownloadsApart() {
        guard downloads != nil else { return reloadDownloads() }
        downloadReads += 1
        let pass = downloadReads
        Task {
            let read: Result<Downloads, Failure>? = await apart { handle in
                guard let r = cq_downloads(handle) else { return .failure(.last()) }
                defer { ferry_free(r) }
                return .success(Downloads(r.pointee))
            }
            guard let read, pass == downloadReads, hasLibrary else { return }
            switch read {
            case .success(let loaded):
                report(.read, nil)
                take(loaded)
            case .failure(let failure):
                report(.read, "Couldn't read the library: \(Self.reason(failure)).")
                take(nil)
            }
        }
    }

    /// Takes downloads read, assigning only what differs.
    private func take(_ loaded: Downloads?) {
        guard loaded != downloads else { return }
        downloads = loaded
        // Said as soon as a pass finds it, as reconciling may go on a while
        // (each sync asks it to run again), not only once it ends.
        if let loaded, loaded.running, loaded.no_room > 0 { reportNoRoom(loaded.no_room) }
        // Assigned only if it differs: every tile reads it, for its mark,
        // and any assignment redraws them all (half a second, on a large
        // library), as a series' choice or a download's progress changes
        // what's kept without changing what's held.
        let held = Set(((loaded?.held ?? []).map(\.item) + (loaded?.files ?? []).map(\.item)).compactMap { ItemKey($0)?.tile })
        if held != downloadedTiles { downloadedTiles = held }
        // The Downloaded shelf's, its members apart from what's coming, so
        // a download's progress redraws its tile alone, not the shelf.
        let shelf = Set((loaded?.shelf ?? [:]).keys)
        if shelf != shelfTiles { shelfTiles = shelf }
        let coming = (loaded?.shelf ?? [:]).compactMapValues { $0 }
        if coming != comingTiles { comingTiles = coming }
        if let d = downloads, let id = d.source, let dir = d.dir, let source = sources.first(where: { $0.id == id }) {
            Playback.downloads = source.address.map { .init(source: id, base: $0, dir: dir) }
        } else {
            Playback.downloads = nil
        }
        Playback.localFiles = loaded?.dir.map { dir in
            Dictionary((loaded?.files ?? []).compactMap { f in URL(fileURLWithPath: dir).within(f.path).map { (f.item, ($0, f.size)) } }, uniquingKeysWith: { a, _ in a })
        } ?? [:]
    }

    /// Each quality's short name by its label alone ("4K", "1080p"), as
    /// the core names them (`cq_quality_short_names`), for a list of what's
    /// downloaded, where no title's other qualities tell them apart.
    func shortNames(_ labels: [String]) -> [String: String] {
        guard let handle, !labels.isEmpty,
              let result = withCStrings(labels, { cq_quality_short_names(handle.pointer, $0, $1) }) else { return [:] }
        defer { ferry_free(result) }
        return Dictionary(zip(labels, stringsOf(result.pointee)), uniquingKeysWith: { a, _ in a })
    }

    /// Whether this Mac holds an item (its full key).
    func isDownloaded(_ item: String) -> Bool {
        (downloads?.held.contains { $0.item == item } ?? false) || (downloads?.files.contains { $0.item == item } ?? false)
    }

    /// Whether a title, season, or item is wanted, and being fetched if it
    /// isn't held.
    func isWanted(_ key: String) -> Bool {
        downloads?.wanted.contains { Self.holds(wanted: $0.key, key) } ?? false
    }

    /// Whether an item is asked for: wanted, itself or by its season or
    /// title, or one of the episodes its series' choice comes to.
    func isRequested(_ item: String) -> Bool {
        isWanted(item) || (downloads?.ahead.contains(item) ?? false)
    }

    /// The qualities a title's, season's, or item's files still coming are
    /// wanted in (not those here already).
    func wantedQualities(_ key: String) -> Set<String> {
        Set((downloads?.wanted ?? []).filter { (Self.holds(wanted: $0.key, key) || Self.holds(wanted: key, $0.key)) && !isDownloaded($0.key) }.map(\.quality))
    }

    /// Whether a key is an item's, or a title's or season's holding it
    /// (`…/e/s01` holds `…/e/s01e02`).
    private static func holds(wanted: String, _ key: String) -> Bool {
        guard key.hasPrefix(wanted) else { return false }
        let rest = key.dropFirst(wanted.count)
        return rest.isEmpty || rest.hasPrefix("/") || (wanted.contains("/e/s") && rest.hasPrefix("e"))
    }

    /// How many of a title's, season's, or item's downloads are the only
    /// copies.
    func onlyCopies(_ key: String) -> Int {
        downloads?.held.filter { $0.only && Self.holds(wanted: key, $0.item) }.count ?? 0
    }

    /// Deletes downloads, asking first, in the window that asked
    /// (`WindowRequests.deletingDownloads`), if any is the only copy: once deleted, it's gone from the library for everyone. If its
    /// series' choice asks for any of them, the choice becomes Nothing, so
    /// they aren't fetched again.
    func deleteDownload(_ key: String, asking requests: WindowRequests) {
        if onlyCopies(key) > 0 { requests.deletingDownloads = key } else { removeDownload(key) }
    }

    /// Which of a series' episodes this Mac downloads as it's watched (see
    /// `Downloads.Next`); the next 0, none.
    func downloadChoice(_ title: String) -> DownloadChoice { downloads?.next.first { $0.title == title }?.choice ?? .nothing }

    /// Bytes this Mac's downloads hold.
    var downloadedBytes: Int { downloads?.held.reduce(0) { $0 + $1.size } ?? 0 }

    /// Downloads a title, season (`<title>/e/s01`), or item, in the
    /// quality given (else the one most items have).
    func download(_ key: String, quality: String?) {
        changeKept { cq_download($0, key, quality) }
        reconcileSoon()
    }

    /// A list's movies and seasons as downloads' keys (`<title>/e/s01` a
    /// season's); placeholders, not in the library, left out.
    func downloadKeys(_ list: UserList) -> [String] {
        let inLibrary = Set(tiles.map(\.id))
        return list.titles.filter(inLibrary.contains).map { ItemKey.download(tile: $0) }
    }

    /// Downloads every one of `keys` not wanted already, in one write, each
    /// in the quality most of its items have.
    func downloadAll(_ keys: [String]) {
        let asked = keys.filter { !isWanted($0) }
        guard !asked.isEmpty else { return }
        changeKept { handle in
            for key in asked {
                let result = cq_download(handle, key, nil)
                if result != 0 { return result }
            }
            return 0
        }
        reconcileSoon()
    }

    /// Of `keys`, those with something downloaded or coming.
    func downloading(_ keys: [String]) -> [String] {
        let items = (downloads?.held ?? []).map(\.item) + (downloads?.files ?? []).map(\.item)
        return keys.filter { key in isWanted(key) || items.contains { Self.holds(wanted: key, $0) } }
    }

    /// Deletes a list's downloads, and stops wanting them, asking first
    /// in the window that asked (`WindowRequests.deletingListDownloads`),
    /// if any is an only copy.
    func deleteDownloads(of list: UserList, asking requests: WindowRequests) {
        let keys = downloading(downloadKeys(list))
        if keys.contains(where: { onlyCopies($0) > 0 }) { requests.deletingListDownloads = list } else { keys.forEach(removeDownload) }
    }

    /// What New List from Downloads names its list: "Downloads on firefly",
    /// by this device's name.
    var downloadsListName: String {
        "Downloads on \(devices.first(where: \.you)?.name ?? ThisDevice.name)"
    }

    /// Puts every movie and season with something downloaded on this
    /// person's list named `downloadsListName`, made if need be, and takes
    /// off it what's no longer downloaded, so it records what this Mac
    /// keeps, to download again should the app be deleted; returns its ID,
    /// nil if it waits.
    @discardableResult
    func listDownloads() -> String? {
        let held = downloadedTiles
        guard let list = myLists.first(where: { $0.name == downloadsListName }) else {
            return createList(named: downloadsListName, holding: held.sorted())
        }
        for key in held where !list.titles.contains(key) { addToList(key, list.id) }
        for key in list.titles where !held.contains(key) { removeFromList(key, list.id) }
        return list.id
    }

    /// Deletes a title's, season's, or item's downloads, and stops wanting
    /// them.
    func removeDownload(_ key: String) {
        // The series' choice, if it asks for any of them, is stopped first
        // (by the core). Off the main thread, as it waits its turn to
        // write, which a refresh may hold a while.
        Task { await changeApart { cq_download_remove($0, key) } }
    }

    /// Stops what's coming of a title's, season's, or item's downloads,
    /// leaving what's here (a coming tile's ring): those not here whole
    /// stop being wanted, and its series' choice becomes Nothing if it
    /// asks for any of them, as choosing Nothing does.
    func stopDownload(_ key: String) {
        changeKept { cq_download_stop($0, key) }
        reconcileSoon()
    }

    /// How far an item, or a movie's or season's items, have come (`of`,
    /// what they come to all told): what's here, and the bytes of the file
    /// under way, if it's theirs; 0 to 1.
    func downloadProgress(_ keys: [String], of size: DownloadSize?) -> Double {
        guard let size, size.size > 0 else { return 0 }
        var here = size.size - size.needed
        if let f = downloads?.fetching, keys.contains(where: { f.item == $0 || f.item.hasPrefix($0 + "/") }) { here += f.done }
        return min(1, Double(here) / Double(size.size))
    }

    /// How far an item being fetched has come, 0 to 1; 0 while it waits.
    func downloadProgress(_ item: String) -> Double {
        guard let f = downloads?.fetching, f.item == item, f.size > 0 else { return 0 }
        return min(1, Double(f.done) / Double(f.size))
    }

    /// What downloading would come to: all its files' `size`, and what of
    /// it isn't here yet (`needed`), in bytes.
    struct DownloadSize: Equatable {
        let size: Int
        let needed: Int
    }

    /// What downloading takes, as the core's `cq_download_choice`: a key's
    /// own files; or a series' next N episodes as it's watched (0, none),
    /// or all of them.
    enum DownloadChoice: Hashable {
        case own, next(Int), all

        /// A series' choice of none: the next 0.
        static let nothing = DownloadChoice.next(0)

        /// As the core gives it; nil for a kind this build doesn't know.
        nonisolated init?(_ c: cq_download_choice) {
            switch c.kind {
            case CQ_DOWNLOAD_OWN: self = .own
            case CQ_DOWNLOAD_NEXT: self = .next(Int(c.count))
            case CQ_DOWNLOAD_ALL: self = .all
            default: return nil
            }
        }

        /// As the core takes it.
        var c: cq_download_choice {
            switch self {
            case .own: cq_download_choice(kind: CQ_DOWNLOAD_OWN, count: 0)
            case .next(let n): cq_download_choice(kind: CQ_DOWNLOAD_NEXT, count: UInt32(clamping: n))
            case .all: cq_download_choice(kind: CQ_DOWNLOAD_ALL, count: 0)
            }
        }
    }

    /// Per choice (a series' choice of episodes, `key` its title's, or
    /// `own` for `key`'s own files in `quality`), what downloading would
    /// come to (`cq_download_sizes`).
    func downloadSizes(_ key: String, choices: [DownloadChoice], quality: String? = nil) -> [DownloadChoice: DownloadSize] {
        let cChoices = choices.map(\.c)
        let sizes = read({ cq_download_sizes($0, key, cChoices, cChoices.count, quality) }) { r in
            (0..<min(r.count, choices.count)).map { (choices[$0], DownloadSize(size: Int(r.items[$0].size), needed: Int(r.items[$0].needed))) }
        } ?? []
        return Dictionary(sizes, uniquingKeysWith: { a, _ in a })
    }

    /// The space available for downloads: what's free, less what they keep
    /// free. Free is the disk's; available, what Cinematheque recommends.
    var availableForDownloads: Int? {
        guard let d = downloads, let free = d.free else { return nil }
        return max(0, free - d.floor)
    }

    /// Chooses which of a series' episodes download as it's watched (see
    /// `Downloads.Next`): the next N (0, none), or all; `own` is no series'
    /// choice, and the core refuses it.
    func chooseDownloads(_ title: String, _ choice: DownloadChoice) {
        let chosen = choice.c
        changeKept { cq_download_next($0, title, chosen) }
        reconcileSoon()
    }

    /// Whether two folders are one, or one holds the other.
    static func overlap(_ a: String, _ b: String) -> Bool {
        func parts(_ path: String) -> [String] { URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.pathComponents }
        let x = parts(a), y = parts(b)
        return x.starts(with: y) || y.starts(with: x)
    }

    /// Why a folder can't be one of this Mac's sources, if it overlaps its
    /// downloads: served and crawled as a source too, its records of them
    /// would count as copies held elsewhere, so a download done with could
    /// be deleted though it's the only copy.
    func overlapsDownloads(_ path: String) -> String? {
        guard Self.overlap(path, downloadsDir) else { return nil }
        return "\(URL(fileURLWithPath: path).lastPathComponent) overlaps the folder this Mac keeps downloads in, which it shares already. Choose another."
    }

    /// Changes where downloads go, unless the folder overlaps one of this
    /// Mac's sources (see `overlapsDownloads`).
    func setDownloads(dir: String? = nil) {
        if let dir {
            loadFolders()
            if let folder = folders.first(where: { Self.overlap($0.path, dir) }) {
                say("\(URL(fileURLWithPath: dir).lastPathComponent) overlaps \(folder.name), which this Mac shares as a source. Choose another folder for downloads.")
                return
            }
        }
        Task {
            await configureDownloads(dir: dir)
            // Served from the new folder; what's wanted is fetched there.
            if let dir, dir != downloadsDir, servingPort != nil { serve() }
            reconcileSoon()
        }
    }

    /// Tells the core where downloads are kept and served, by their
    /// port-free address (`ownAddress`), reached where this Mac serves.
    func configureDownloads(dir: String? = nil) async {
        guard hasLibrary, let url = ownAddress("/\(Self.downloadsPrefix)/") else { return }
        let path = dir ?? downloadsDir
        try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        // Off the main thread, as it waits its turn to write.
        await changeApart { cq_downloads_configure($0, path, url) }
    }

    /// Notes a playback session streaming: the first holds downloads, so
    /// none begins to slow it.
    func startStreaming(_ session: AnyObject) {
        guard streams.insert(ObjectIdentifier(session)).inserted, streams.count == 1, let handle else { return }
        cq_downloads_hold(handle.pointer)
    }

    /// Notes a playback session no longer streaming: once none is, what
    /// waited is fetched.
    func stopStreaming(_ session: AnyObject) {
        guard streams.remove(ObjectIdentifier(session)) != nil, streams.isEmpty, let handle else { return }
        cq_downloads_resume(handle.pointer)
        reconcileSoon()
    }

    /// Fetches and deletes downloads to match what's kept, off the main
    /// thread, showing how far it's come; if it's running, it runs again.
    func reconcileSoon() {
        guard let handle, hasLibrary, downloads?.dir != nil, !leavingLibrary else { return }
        guard reconciling == nil else {
            Task { _ = await apart { ferry_free(cq_reconcile($0)) } }
            return
        }
        reconciling = Task {
            // Cancelled once reconciling ends, so it holds self no longer.
            // Its downloads as they go; the rest as `reread` reads it.
            let watcher = Task {
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(1))
                    guard !Task.isCancelled else { return }
                    self.reloadDownloadsApart()
                }
            }
            struct Result {
                let failed: Int
                let no_room: Int
                let error: Failure?
                /// The last failure's item and its file's path in the folder.
                let item: String?
                let path: String?
            }
            // The core's error is the thread's own: read where it failed.
            let (result, failure): (Result?, Failure?) = await Task.detached {
                guard let r = cq_reconcile(handle.pointer) else { return (nil, Failure.last()) }
                defer { ferry_free(r) }
                let x = r.pointee
                return (Result(failed: Int(x.failed), no_room: Int(x.no_room), error: string(x.error).map(Failure.init(named:)),
                               item: string(x.failed_item), path: string(x.failed_path)), nil)
            }.value
            watcher.cancel()
            reconciling = nil
            reread()
            if let result, result.no_room > 0 {
                reportNoRoom(result.no_room)
            } else if let result, result.failed > 0, let error = result.error {
                let said = Self.downloadFailure(error, name: result.item.map(downloadName), path: result.path)
                let file = result.path.flatMap { URL(fileURLWithPath: downloadsDir).within($0) }
                report(.download, said.short, help: said.whole, file: error.error == FERRY_ERROR_PATH_TAKEN ? file : nil)
            } else {
                report(.download, failure.map { "Downloading failed: \(Self.reason($0))." })
            }
        }
    }

    /// Why downloading failed, in words, and what to do, short (the status
    /// bar's) and whole (its help, and Settings › Downloads'), naming the
    /// video (`name`) and its file's path in the folder, where they're
    /// known: a video wanted by hand with no copy anywhere (Freight's
    /// planner's `NoSuchKey`) needs its source back or its download
    /// deleted, as nothing else brings it; a file in the way (`PathTaken`,
    /// of another size, which Freight won't replace, as it may be the
    /// person's own, or a download changed since) needs moving or deleting.
    nonisolated static func downloadFailure(_ failure: Failure, name: String? = nil, path: String? = nil) -> (short: String, whole: String) {
        if failure.error == FERRY_ERROR_NO_SUCH_KEY {
            let said = "\(name.map { "“\($0)”" } ?? "A video you asked to download") has no copy left to download from: delete its download, or wait for its source to come back."
            return (said, said)
        }
        guard let name else {
            let said = "Downloading failed: \(reason(failure))."
            return (said, said)
        }
        if failure.error == FERRY_ERROR_PATH_TAKEN, let path {
            let parts = path.split(separator: "/").map { shown(String($0)) }
            let file = parts.last ?? shown(path)
            let within = parts.count > 1 ? "in “\(parts.dropLast().joined(separator: "/"))” in the downloads folder" : "in the downloads folder"
            return ("Couldn't download “\(name)”: another file is in its place.",
                    "Couldn't download “\(name)”: a file of another size, “\(file)”, is already where it would go, \(within). Cinematheque won't replace it, in case it's yours: move or delete it, and Cinematheque downloads the video again.")
        }
        let said = "Couldn't download “\(name)”: \(reason(failure))."
        return (said, said)
    }

    /// A name from a source's path, as text shows it: its control
    /// characters (a newline, say) as spaces.
    nonisolated private static func shown(_ name: String) -> String {
        String(String.UnicodeScalarView(name.unicodeScalars.map { $0.properties.generalCategory == .control ? " " : $0 }))
    }

    /// A download's item as a person names it: its movie's or series'
    /// name, a season's and an episode's after it ("Chernobyl › Season 1
    /// › Episode 2"), as Settings › Downloads lists them.
    func downloadName(_ item: String) -> String {
        guard let key = ItemKey(item) else { return item }
        let tile = tiles.first { $0.id == key.tile } ?? tiles.first { $0.id == key.title }
        guard let tile else { return key.title }
        var name = tile.name
        if let season = tile.seasonName { name += " › \(season)" }
        if let episode = key.item.firstMatch(of: /^e\/s\d+e(\d+)/)?.1, let number = Int(episode) { name += " › Episode \(number)" }
        return name
    }

    /// Says how many files are left for want of room.
    private func reportNoRoom(_ files: Int) {
        let floor = ByteCount.string(downloads?.floor ?? 0)
        report(.download, "Not enough space to download \(files == 1 ? "one more file" : "\(files) more files"): Cinematheque keeps \(floor) free.")
    }
}
#endif
