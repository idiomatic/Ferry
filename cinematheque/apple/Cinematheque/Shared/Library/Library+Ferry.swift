import CCinematheque
import CFerry
import FerryKit
import Foundation

/// Ferry's interface (ferry.h), on the library's own suite (`cq_ferry_suite`),
/// for what's Ferry's: membership, pairing, and names. Its results are
/// copied out and freed (`ferry_free`); a failure is said by
/// `ferry_error` (`Failure.last`).
extension Library {
    /// The suite, and the library's ID, for a call to Ferry.
    func ferry() -> (suite: OpaquePointer, library: String)? {
        guard let handle, let suite = cq_ferry_suite(handle.pointer), let library = status?.library else { return nil }
        return (suite, library)
    }

    /// Changes the library through Ferry, by `body`, reporting why it
    /// couldn't, if it couldn't, then reloads.
    func ferryChange(_ body: @escaping (OpaquePointer, String) -> Int32, caller: String = #function) {
        guard let library = status?.library else { return }
        write({ handle in cq_ferry_suite(handle).map { body($0, library) } ?? -1 }, caller: caller)
    }

    /// This device's status, from Ferry: its person and device, and once
    /// it has a library, the library's ID, its person's other devices, and
    /// the crawl interval.
    func ferryStatus() -> Status? { Perf.span("ferryStatus") { ferryStatusTimed() } }

    private func ferryStatusTimed() -> Status? {
        guard let handle else { return nil }
        // With a library, its collection's status says it all, but Freight's
        // crawl interval; else the suite's.
        guard let suite = cq_ferry_suite(handle.pointer), let s = ferry_suite_status(suite) else { return nil }
        defer { ferry_free(s) }
        if let collection = cq_ferry_collection(handle.pointer), let c = ferry_collection_status(collection) {
            defer { ferry_free(c) }
            let st = c.pointee
            return Status(person: String(cString: st.person), device: String(cString: st.device), library: String(cString: st.library), others: Int(st.others), crawl_every: max(0, Int(freight_crawl_interval(collection))), carryPending: s.pointee.carry_pending)
        }
        return Status(person: String(cString: s.pointee.person), device: String(cString: s.pointee.device), library: nil, others: 0, crawl_every: 0, carryPending: s.pointee.carry_pending)
    }

    /// Ferry's collection of the library.
    func collection() -> OpaquePointer? {
        handle.flatMap { cq_ferry_collection($0.pointer) }
    }

    /// Changes the collection through Ferry, by `body`, reporting why it
    /// couldn't, if it couldn't, then reloads.
    func collectionChange(_ body: @escaping (OpaquePointer) -> Int32, caller: String = #function) {
        write({ handle in cq_ferry_collection(handle).map(body) ?? -1 }, caller: caller)
    }

    /// Changes the collection through Freight, by `body` on Freight over
    /// it, as `collectionChange` does.
    func freightChange(_ body: @escaping (OpaquePointer) -> Int32, caller: String = #function) {
        collectionChange({ collection in withFreight(collection, body) ?? -1 }, caller: caller)
    }

    /// The library's members.
    func ferryMembers() -> [Member] { Perf.span("ferryMembers") { ferryMembersTimed() } }

    private func ferryMembersTimed() -> [Member] {
        guard let (suite, library) = ferry() else { return [] }
        return ferryItems(ferry_members(suite, library)) { result in
            UnsafeBufferPointer(start: result.items, count: result.count).map {
                Member(id: String(cString: $0.id), name: $0.name.map { String(cString: $0) }, you: $0.you)
            }
        } ?? []
    }

    /// This person's devices, not removed.
    func ferryDevices() -> [Device] { Perf.span("ferryDevices") { ferryDevicesTimed() } }

    private func ferryDevicesTimed() -> [Device] {
        guard let (suite, library) = ferry() else { return [] }
        return ferryItems(ferry_devices(suite, library)) { result in
            UnsafeBufferPointer(start: result.items, count: result.count).map { d in
                Device(
                    id: String(cString: d.id),
                    name: d.name.map { String(cString: $0) },
                    you: d.you,
                    model: d.model.map { String(cString: $0) },
                    form: Device.Form(rawValue: d.form.rawValue) ?? .other,
                    seen: d.seen_ms == 0 ? nil : Date(timeIntervalSince1970: Double(d.seen_ms) / 1000)
                )
            }
        } ?? []
    }

    /// A Ferry result read by `read`, then freed; nil, and the read reported,
    /// if the call failed.
    private func ferryItems<Result, T>(_ result: UnsafePointer<Result>?, _ read: (Result) -> T) -> T? {
        guard let result else {
            report(.read, "Couldn't read the library: \(Self.reason(.last())).")
            return nil
        }
        defer { ferry_free(result) }
        report(.read, nil)
        return read(result.pointee)
    }
}

/// A number that changes as another connection commits to the library's
/// collection (a long operation's, a sync's), to know when to reload; -1
/// if there's none.
nonisolated func dataVersion(_ handle: Handle) -> Int64 {
    Perf.span("dataVersion") { cq_ferry_collection(handle.pointer).map { Int64(ferry_data_version($0)) } ?? -1 }
}

/// The membership's data version (members, devices, names); -1 if unread.
nonisolated func membershipVersion(_ handle: Handle) -> Int64 {
    cq_ferry_collection(handle.pointer).map { Int64(ferry_membership_version($0)) } ?? -1
}

/// Ferry's devices found nearby, as Settings lists them.
nonisolated func nearbyDevices(_ suite: OpaquePointer) -> [NearbyDevice] {
    guard let result = ferry_nearby(suite) else { return [] }
    defer { ferry_free(result) }
    return UnsafeBufferPointer(start: result.pointee.items, count: result.pointee.count).map { n in
        NearbyDevice(
            url: String(cString: n.url),
            device: n.device.map { String(cString: $0) },
            model: n.model.map { String(cString: $0) },
            relation: NearbyDevice.Relation(rawValue: n.relation.rawValue) ?? .stranger
        )
    }
}

/// A device paired by Ferry (`ferry_pair_own_device`, `ferry_pair_new_person`):
/// its person and its own key; nil, if it failed.
nonisolated func paired(_ result: UnsafePointer<FerryPaired>?) -> Paired? {
    guard let result else { return nil }
    defer { ferry_free(result) }
    return Paired(person: String(cString: result.pointee.person), device: String(cString: result.pointee.device))
}

/// `body` on Freight over `collection` (or a reader), as Cinematheque
/// gives it (`cq_freight_app`), on its thread; nil if it couldn't attach.
nonisolated func withFreight<T>(_ collection: OpaquePointer, _ body: (OpaquePointer) -> T?) -> T? {
    guard let freight = freight_attach(collection, cq_freight_app()) else { return nil }
    defer { freight_detach(freight) }
    return body(freight)
}

/// The collection's sources, as Settings lists them, on the collection's
/// thread (the main one), or a reader's (`ferry_open_reader`), any one;
/// nil if they couldn't be read.
nonisolated func ferrySources(_ collection: OpaquePointer) -> [Source]? {
    guard let result = withFreight(collection, freight_sources) else { return nil }
    defer { ferry_free(result) }
    return UnsafeBufferPointer(start: result.pointee.items, count: result.pointee.count).map { s in
        var settings: [String: String] = [:]
        for setting in UnsafeBufferPointer(start: s.settings, count: s.setting_count) {
            settings[String(cString: setting.name)] = String(cString: setting.value)
        }
        let quality = Source.Quality(settings: settings)
        return Source(
            id: String(cString: s.id),
            url: String(cString: s.url),
            address: s.address.map { String(cString: $0) },
            path: UnsafeBufferPointer(start: s.path, count: s.path_count).map { String(cString: $0!) },
            quality_from: quality.from,
            quality: quality.name,
            skip: settings["skip"] ?? "",
            copies: Int(s.copies),
            unavailable: UnsafeBufferPointer(start: s.unavailable, count: s.unavailable_count).map {
                Source.Unavailable(dir: String(cString: $0.dir), since: Double($0.since_ms))
            },
            managed: s.origin == FREIGHT_SOURCE_DOWNLOADS,
            owner: s.owner.map { String(cString: $0) },
            last: Source.LastCrawl(s)
        )
    }
}

/// Runs `body` with `settings` as Ferry's (`FreightSetting`), C strings valid
/// for its call.
nonisolated func withSettings<T>(_ settings: [(String, String)], _ body: (UnsafePointer<FreightSetting>?, Int) -> T) -> T {
    withCStrings(settings.flatMap { [$0.0, $0.1] }) { strings, _ in
        let made = settings.indices.map { FreightSetting(name: strings![2 * $0], value: strings![2 * $0 + 1]) }
        return made.withUnsafeBufferPointer { body($0.baseAddress, $0.count) }
    }
}

/// A sync's results through Ferry (`ferry_sync`, `ferry_sync_recent`), as
/// a long operation reports them; nil if it couldn't sync, `Failure.last`
/// saying why.
nonisolated func ferrySynced(_ result: UnsafePointer<FerrySyncs>?) -> [SyncResult]? {
    guard let result else { return nil }
    defer { ferry_free(result) }
    return UnsafeBufferPointer(start: result.pointee.items, count: result.pointee.count).map { (s: FerrySynced) -> SyncResult in
        SyncResult(url: String(cString: s.url), name: string(s.name), new: Int(s.new_ops), sent: Int(s.sent),
                   error: s.failure == FERRY_ERROR_NONE ? nil : Failure(s.failure))
    }
}

/// How far a sync through Ferry has come, if one is running.
nonisolated func ferrySteps(_ collection: OpaquePointer) -> Library.Steps? {
    let steps = ferry_steps(collection)
    switch steps.phase {
    case FERRY_PHASE_SYNCING: return Library.Steps(phase: .syncing, done: Int(steps.done), total: Int(steps.total))
    case FERRY_PHASE_CARRYING: return Library.Steps(phase: .carrying, done: 0, total: 0)
    default: return nil
    }
}

/// This person's lists, then other members' shared ones, as video keeps
/// them on Ferry's lists: an entry `1` a title (a movie's key, or a
/// season's tile, `<title key>#<season>`), and `w\t<name>\t<note>` a
/// placeholder among them; nil if they couldn't be read. A list of a mode
/// this build doesn't know is left out, not taken for another.
nonisolated func ferryLists(_ collection: OpaquePointer) -> [UserList]? {
    guard let result = ferry_lists(collection) else { return nil }
    defer { ferry_free(result) }
    return UnsafeBufferPointer(start: result.pointee.items, count: result.pointee.count).compactMap { (l: FerryList) -> UserList? in
        let mode: UserList.Mode
        switch l.mode {
        case FERRY_MODE_PRIVATE: mode = .private
        case FERRY_MODE_SHARED: mode = .shared
        default: return nil
        }
        var titles: [String] = []
        var wanted: [UserList.Wanted] = []
        for e in UnsafeBufferPointer(start: l.entries, count: l.entry_count) {
            let key = String(cString: e.key)
            let value = String(cString: e.value)
            if value == "1" {
                titles.append(key)
            } else if value.hasPrefix("w\t") {
                let parts = value.dropFirst(2).split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
                titles.append(key)
                wanted.append(.init(key: key, name: parts.first.map(String.init) ?? "", note: parts.count > 1 ? String(parts[1]) : ""))
            }
        }
        return UserList(
            id: String(cString: l.id),
            name: String(cString: l.name),
            owner: String(cString: l.owner),
            ownerName: l.owner_name.map { String(cString: $0) } ?? "",
            mine: l.mine,
            mode: mode,
            titles: titles,
            wanted: wanted
        )
    }
}
