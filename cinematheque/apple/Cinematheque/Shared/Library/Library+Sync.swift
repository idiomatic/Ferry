import CCinematheque
import CFerry
import FerryKit
import Foundation
import OSLog

extension Library {
    // Keeping in sync while running, and saying so.

    /// Each exchange that changed something, in the system's log, for
    /// diagnosis (as `crawl` and `playback` log theirs).
    static let syncLog = Logger(subsystem: "com.rbrian.cinematheque", category: "sync")

    /// While the app runs: syncs quietly a minute after it last synced (as
    /// when it comes to the front), every 5 seconds while a library just
    /// joined has reached none of its devices (`FirstSync`), so what other
    /// devices change (progress, the watchlist) arrives without a refresh;
    /// and reloads once a device has pushed its changes here, as the
    /// server's connection or a quiet sync under way commits them
    /// (`ferry_data_version`), asking each second, as often as `ReadPacing`
    /// lets the catalog be read.
    func keepInSync() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(1))
            // Nothing redrawn while the app goes to the background, as the
            // system snapshots it; at the front again, it syncs at once.
            guard active else { continue }
            await rereadApart()
            // Not awaited, so what it brings is read back as it commits.
            if !syncingQuietly, Date.now.timeIntervalSince(lastSync) >= firstSync.interval { Task { await syncQuietly() } }
        }
    }

    /// After a change of this person's (leaving playback, the watchlist, a
    /// watched mark), once changes stop for a second: syncs, which pushes
    /// it to every device, rather than waiting a minute. If a sync or
    /// another long operation is running, it syncs once that's done, not
    /// never: a sync under way may have begun before the change.
    func changed() {
        afterChange?.cancel()
        afterChange = Task {
            try? await Task.sleep(for: .seconds(1))
            while !Task.isCancelled {
                // With the devices the last sync found, without looking
                // for two seconds again.
                if await syncKnownQuietly() { return }
                guard handle != nil, hasLibrary else { return }
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
    }

    /// Links with devices found now, over which changes arrive as they're
    /// made, as a suspended app's links dropped (Ferry's `ferry_connect_now`;
    /// it looks every minute besides).
    func connectNow() {
        // Not while leaving, the suite leaving's off the main thread.
        guard !leavingLibrary, let ferry = ferry() else { return }
        ferry_connect_now(ferry.suite)
    }

    /// Syncs with every device, without showing it as an activity, unless
    /// something else is running; returns whether it did.
    @discardableResult
    func syncQuietly() async -> Bool { await syncQuietly { ferry_sync($0) } }

    /// As `syncQuietly`, with the devices the last sync found
    /// (`ferry_sync_recent`), not looking again.
    @discardableResult
    func syncKnownQuietly() async -> Bool { await syncQuietly { ferry_sync_recent($0) } }

    /// Syncs through Ferry's collection by `sync`, off the main thread.
    private func syncQuietly(_ sync: @escaping @Sendable (OpaquePointer) -> UnsafePointer<FerrySyncs>?) async -> Bool {
        guard handle != nil, hasLibrary, activity == nil, !syncingQuietly, !leavingLibrary else { return false }
        syncingQuietly = true
        defer { syncingQuietly = false }
        lastSync = .now
        let synced = await apart { handle in cq_ferry_collection(handle).flatMap { ferrySynced(sync($0)) } } ?? nil
        if let synced { noteReceived(synced) }
        reread()
        // What's watched, here or elsewhere, moves kept series along.
        #if !os(tvOS)
        reconcileSoon()
        #endif
        return true
    }

    func noteReceived(_ results: [SyncResult]) {
        lastSync = .now
        if firstSync.waiting {
            firstSync.synced(results.map { FirstSync.Synced(device: $0.device, failure: $0.error.map(Self.reason)) })
            if !firstSync.waiting, let id = status?.library {
                Self.syncLog.info("first sync reached a device")
                FirstSync.Store().set(id, waiting: false)
            }
        }
        if let device = results.first(where: { $0.error?.error == FERRY_ERROR_REMOVED }) {
            leave(removedBy: device.device)
            return
        }
        for r in results where r.error == nil && (r.new > 0 || r.sent > 0) {
            Self.syncLog.info("\(r.device, privacy: .public): received \(r.new), sent \(r.sent)")
        }
    }

    /// Reads an item's metadata from its file, in the background.
    func describe(_ itemKey: String) async {
        if await apart({ cq_describe($0, itemKey) == 0 }) == true { described += 1 }
    }

    /// Reads a season's episodes' metadata (titles, descriptions,
    /// durations), or a movie's versions' (durations), one at a time, where
    /// not read from their files as they are now (a crawl reads only a
    /// season's first episode, and a movie's first version; a file
    /// retagged since reads again).
    func describeItems(of key: String, season: Int?) async {
        guard let detail = await loadDetail(key) else { return }
        for item in Playback.items(detail, season: season) where item.described != true {
            if Task.isCancelled { return }
            await describe("\(detail.key)/\(item.key)")
        }
    }
}
