import CCinematheque
import CFerry
import Foundation

extension Library {
    // This person's.

    /// Records this person's progress in an item (a title's key and an
    /// item's, e.g., "t/m/alien/1979/v/-").
    func setProgress(_ item: String, position: Double, duration: Double) {
        guard position.isFinite, duration.isFinite, duration > 0 else { return }
        // Clamped (a position to a day, a duration to ten): a huge finite
        // value would trap in the conversion.
        let day = 86_400.0
        write { cq_set_progress($0, item, UInt64(min(max(0, position), day) * 1000), UInt64(min(duration, day * 10) * 1000)) }
        revision += 1
    }

    /// Marks a tile's items watched, or unwatched (forgetting where this
    /// person stopped, too): a movie's, or a season's. `watched` is what
    /// the tile shows, picking the mark.
    func markWatched(_ tile: Tile, _ watched: Bool) {
        guard let detail = detail(tile.key) else { return }
        let items = Self.itemKeys(Playback.items(detail, season: tile.season), of: detail)
        if watched { markWatched(items) } else { markUnwatched(items) }
        showWatched(tile.key, season: tile.season, watched)
    }

    /// As `markWatched`, every season of the tile's series.
    func markSeriesWatched(_ tile: Tile, _ watched: Bool) {
        guard let detail = detail(tile.key) else { return }
        let items = Self.itemKeys(detail.items, of: detail)
        if watched { markWatched(items) } else { markUnwatched(items) }
        showWatched(tile.key, season: nil, watched)
    }

    /// Forgets the titles this person has watched through (Watched's):
    /// their items unwatched, as Mark as Unwatched would, in one write.
    /// What's partway through stays.
    func forgetWatched() {
        markUnwatched(tiles.filter(\.watched).flatMap { tile in
            detail(tile.key).map { Self.itemKeys(Playback.items($0, season: tile.season), of: $0) } ?? []
        })
    }

    /// Items' full keys, of a title's.
    static func itemKeys(_ items: [TitleDetail.Item], of detail: TitleDetail) -> [String] {
        items.map { "\(detail.key)/\($0.key)" }
    }

    /// Marks items (full keys) watched, forgetting where this person
    /// stopped (the core's rule): one write, read back once.
    func markWatched(_ items: [String]) { mark(items) { cq_mark_watched($0, $1) } }

    /// As `markWatched`, unwatched.
    func markUnwatched(_ items: [String]) { mark(items) { cq_mark_unwatched($0, $1) } }

    /// Marks each of `items` by `mark` in one queued write: refused as busy
    /// partway, it's made again whole, marking again what it had.
    private func mark(_ items: [String], by mark: @escaping (OpaquePointer, String) -> Int32) {
        guard !items.isEmpty else { return }
        write { handle in
            for item in items {
                let result = mark(handle, item)
                if result != 0 { return result }
            }
            return 0
        }
        revision += 1
        changed()
    }

    /// What goes on a list: a movie, by its title's key, or a season, by
    /// its tile's (`<title key>#<season>`), each on its own.
    static func listKey(_ title: String, season: Int?) -> String {
        season.map { "\(title)#\($0)" } ?? title
    }

    /// Reads the lists again, assigning only what differs.
    func readLists() {
        let read = Perf.span("readLists") { collection().flatMap(ferryLists) ?? [] }
        if read != lists {
            lists = read
            listed = Set(read.filter(\.isMine).flatMap(\.titles))
            onAnyList = Set(read.flatMap(\.titles))
        }
    }

    /// This person's lists `key` is on.
    func lists(holding key: String) -> [UserList] {
        myLists.filter { $0.titles.contains(key) }
    }

    /// Changes this person's lists through Ferry by `body`, then reads them
    /// back and syncs.
    private func changeLists(_ body: @escaping (OpaquePointer) -> Int32) {
        collectionChange(body)
        readLists()
        changed()
    }

    /// Puts `key` on the list `id`, as video's: `1`.
    func addToList(_ key: String, _ id: String) { changeLists { ferry_set_list_entry($0, id, key, "1") } }

    /// Takes `key` off the list `id`.
    func removeFromList(_ key: String, _ id: String) { changeLists { ferry_set_list_entry($0, id, key, "") } }

    /// The placeholder keyed `key`, on whichever list, if any.
    func wanted(_ key: String) -> UserList.Wanted? {
        for list in lists { if let w = list.wanted.first(where: { $0.key == key }) { return w } }
        return nil
    }

    /// Shares a list of this person's with everyone in the library.
    func shareList(_ id: String) { changeLists { ferry_set_list_mode($0, id, FERRY_MODE_SHARED) } }

    /// Makes a shared list of this person's theirs alone again.
    func stopSharingList(_ id: String) { changeLists { ferry_set_list_mode($0, id, FERRY_MODE_PRIVATE) } }

    /// Makes a list with `keys` on it, in one write, so a list made once
    /// the writer frees gets them too; returns its ID, nil if it waits.
    @discardableResult
    func createList(named name: String, holding keys: [String] = []) -> String? {
        // Kept across tries, so one made before a busy entry isn't made again.
        var id: String?
        changeLists { collection in
            if id == nil {
                guard let made = ferry_create_list(collection, name) else { return -1 }
                id = String(cString: made)
                ferry_free(made)
            }
            for key in keys {
                let result = ferry_set_list_entry(collection, id!, key, "1")
                if result != 0 { return result }
            }
            return 0
        }
        return id
    }

    func renameList(_ id: String, to name: String) { changeLists { ferry_rename_list($0, id, name) } }

    /// Deletes a list, for good; its titles stay in the library.
    func removeList(_ id: String) { changeLists { ferry_remove_list($0, id) } }

    /// Which titles a crawl should describe first: those on screen.
    func prioritize(_ titleKeys: Set<String>) {
        guard let handle else { return }
        _ = withCStrings(Array(titleKeys)) { cq_prioritize(handle.pointer, $0, $1) }
    }
}
