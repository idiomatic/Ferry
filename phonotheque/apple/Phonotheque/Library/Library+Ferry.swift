// Ferry's interface (ferry.h), on the library's suite and collection
// (`pq_ferry_suite`, `pq_ferry_collection`): founding and joining a
// library, its people and devices, names, serving, syncing, and leaving.
// Results are copied out and freed (`ferry_free`).

import CFerry
import CPhonotheque
import FerryKit
import Foundation

/// This device as Ferry knows it: its person and device, and once it has a
/// library, the library and how many other devices its person has in it.
struct Status: Equatable {
    let person: String
    let device: String
    let library: String?
    let others: Int
    /// Whether this device holds what it had before Phonotheque's suite was
    /// its own, set aside, not yet carried into a library.
    var carryPending = false
}

/// A new device's offer to be paired: the code it shows, and where it
/// stands.
struct Pairing: Equatable {
    let code: String?
    let status: FerryPairStatus

    init(_ s: FerryPairState) {
        code = s.code.map { String(cString: $0) }
        status = s.status
    }
}

/// Ferry's error, in words, saying what to do where there's something.
nonisolated func reason(_ e: CoreError) -> String { reason(e.error, name: e.name) }

/// Ferry's error `error`, named `name`, in words.
nonisolated func reason(_ error: FerryError, name: String) -> String {
    switch error {
    case FERRY_ERROR_UNREACHABLE: "it couldn't be reached"
    case FERRY_ERROR_PROTOCOL: "what answered there speaks another protocol: if it's a device, update whichever is older; else that address isn't a device's"
    case FERRY_ERROR_UNKNOWN_LIBRARY: "that device isn't in this library"
    case FERRY_ERROR_BUSY: "something else is using the library: try again in a moment"
    case FERRY_ERROR_STALE: "its clock and this one's are more than ten minutes apart"
    case FERRY_ERROR_WRONG_CODE: "that isn't the code it shows, or it's another app's device, or one not yet updated"
    case FERRY_ERROR_BAD_SIGNATURE: "that's another app's device, or one not yet updated"
    case FERRY_ERROR_CLOSED: "it stopped taking codes after too many wrong ones: show a new code on it"
    case FERRY_ERROR_BAD_ADDRESS: "that isn't a web address (http or https)"
    case FERRY_ERROR_SOURCE_EXISTS: "another source is already at that address"
    case FERRY_ERROR_NO_LIBRARY: "this device has no library yet"
    case FERRY_ERROR_NO_ONE_REACHED: "none of the library's other devices could be reached"
    case FERRY_ERROR_NO_IDENTITY: "its data holds a library but not this device's identity, so it can't open it as this device"
    case FERRY_ERROR_NOT_A_MEMBER: "it doesn't know this device's person as a member yet"
    default: name
    }
}

extension Library {
    func status() -> Status? {
        if let c = collection, let r = ferry_collection_status(c) {
            defer { ferry_free(r) }
            let s = r.pointee
            return Status(person: String(cString: s.person), device: String(cString: s.device), library: String(cString: s.library), others: Int(s.others), carryPending: carryPending())
        }
        guard let r = ferry_suite_status(suite) else { return nil }
        defer { ferry_free(r) }
        return Status(person: String(cString: r.pointee.person), device: String(cString: r.pointee.device), library: nil, others: 0, carryPending: r.pointee.carry_pending)
    }

    private func carryPending() -> Bool {
        guard let r = ferry_suite_status(suite) else { return false }
        defer { ferry_free(r) }
        return r.pointee.carry_pending
    }

    /// Creates this person's library, then opens it.
    func found() throws {
        guard let id = ferry_create_library(suite, "") else { throw CoreError() }
        ferry_free(id)
        try openCollection()
    }

    /// This device as its platform describes it, for Ferry to name and
    /// model it by in every library (after its first sync, and as it
    /// creates or joins one): its platform's name, model, class, and its
    /// person's name, where the platform knows it.
    func describeDevice() throws {
        let suite = suite, form = FerryForm(rawValue: ThisDevice.form.rawValue)
        let failed = ThisDevice.model.withCString { model in
            ThisDevice.name.withCString { name in
                func describe(_ person: UnsafePointer<CChar>?) -> Bool {
                    var d = FerryDescription(name: name, model: model, form: form, person: person)
                    return ferry_describe_device(suite, &d) != 0
                }
                guard let person = Platform.personName else { return describe(nil) }
                return person.withCString { describe($0) }
            }
        }
        if failed { throw CoreError() }
    }

    func members() -> [Member] {
        guard let library = status()?.library, let r = ferry_members(suite, library) else { return [] }
        defer { ferry_free(r) }
        return UnsafeBufferPointer(start: r.pointee.items, count: r.pointee.count).map {
            Member(id: String(cString: $0.id), name: $0.name.map { String(cString: $0) }, you: $0.you)
        }
    }

    func devices() -> [Device] {
        guard let library = status()?.library, let r = ferry_devices(suite, library) else { return [] }
        defer { ferry_free(r) }
        return UnsafeBufferPointer(start: r.pointee.items, count: r.pointee.count).map { d in
            Device(
                id: String(cString: d.id),
                name: d.name.map { String(cString: $0) },
                you: d.you,
                model: d.model.map { String(cString: $0) },
                form: Device.Form(rawValue: d.form.rawValue) ?? .other,
                seen: d.seen_ms == 0 ? nil : Date(timeIntervalSince1970: Double(d.seen_ms) / 1000)
            )
        }
    }

    func namePerson(_ id: String, _ name: String) throws {
        if ferry_name_person(suite, id, name) != 0 { throw CoreError() }
    }

    func nameDevice(_ id: String, _ name: String) throws {
        if ferry_name_device(suite, id, name) != 0 { throw CoreError() }
    }

    func removeMember(_ id: String) throws {
        guard let library = status()?.library else { return }
        if ferry_remove_member(suite, library, id) != 0 { throw CoreError() }
    }

    /// Removes another of this person's devices: its writes refused, and
    /// its downloads forgotten, as none would serve them again.
    func removeDevice(_ id: String) throws {
        guard let library = status()?.library else { return }
        if ferry_remove_device(suite, library, id) != 0 { throw CoreError() }
        try withFreight { freight_forget_device($0, id) }
    }

    // Pairing: the new device offers, showing a code; a member's device
    // finds it nearby and sends the code back, as its person's or someone
    // new's.

    func offerPairing() -> Pairing? {
        guard let r = ferry_pair_offer(suite, ThisDevice.name, ThisDevice.model) else { return nil }
        defer { ferry_free(r) }
        return Pairing(r.pointee)
    }

    /// Where the offer stands; once paired, the library's opened here.
    func pairState() -> Pairing? {
        guard let r = ferry_pair_state(suite) else { return nil }
        defer { ferry_free(r) }
        let p = Pairing(r.pointee)
        if p.status == FERRY_PAIR_PAIRED, !hasLibrary { try? openCollection() }
        return p
    }

    func stopPairing() { ferry_pair_stop(suite) }

    /// Long (several seconds): devices nearby, offering or not.
    nonisolated static func nearby(_ h: Handle) -> [NearbyDevice] {
        guard let r = ferry_nearby(pq_ferry_suite(h.pointer)) else { return [] }
        defer { ferry_free(r) }
        return UnsafeBufferPointer(start: r.pointee.items, count: r.pointee.count).map {
            NearbyDevice(url: String(cString: $0.url), device: $0.device.map { String(cString: $0) }, model: $0.model.map { String(cString: $0) },
                         relation: NearbyDevice.Relation(rawValue: $0.relation.rawValue) ?? .stranger)
        }
    }

    /// Long: every device nearby, as this one judges it, in words, for the
    /// log.
    nonisolated static func nearbyJudged(_ h: Handle) -> [String] {
        guard let r = ferry_nearby(pq_ferry_suite(h.pointer)) else { return ["failed: \(CoreError().name)"] }
        defer { ferry_free(r) }
        return UnsafeBufferPointer(start: r.pointee.items, count: r.pointee.count).map { n in
            let relation = switch n.relation {
            case FERRY_RELATION_OFFERING: "offering"
            case FERRY_RELATION_OURS: "ours"
            case FERRY_RELATION_MEMBER_ELSEWHERE: "a member's elsewhere"
            default: "a stranger"
            }
            let name = n.device.map { String(cString: $0) } ?? "?"
            let person = n.person.map { String(cString: $0) } ?? "?"
            return "\(name) of \(person) at \(String(cString: n.url)): \(relation)"
        }
    }

    /// Long: pairs the device offering at `url`, by its code, as `whose`:
    /// the paired device's ID, or why it failed.
    nonisolated static func pair(_ h: Handle, url: String, code: String, as whose: Whose, library: String) -> Result<String, CoreError> {
        let suite = pq_ferry_suite(h.pointer)
        let r = switch whose {
        case .yours: ferry_pair_own_device(suite, url, code)
        case .someoneNew: ferry_pair_new_person(suite, library, url, code)
        }
        guard let r else { return .failure(CoreError()) }
        defer { ferry_free(r) }
        return .success(String(cString: r.pointee.device))
    }

    // Sharing and syncing.

    /// Long: serves syncing (and pairing's answers) on its port, advertised.
    nonisolated static func serve(_ h: Handle) -> Int32 { ferry_serve(pq_ferry_suite(h.pointer)) }

    /// Long: stops serving, closing its port and links.
    nonisolated static func stopServing(_ h: Handle) { ferry_stop_serving(pq_ferry_suite(h.pointer)) }

    nonisolated static func connectNow(_ h: Handle) { ferry_connect_now(pq_ferry_suite(h.pointer)) }

    /// Long: syncs with every device found; what each received, whether
    /// this device was removed, and each device's outcome in words (as a
    /// library just joined waits on them, `FirstSync`).
    nonisolated static func sync(_ h: Handle) -> (received: UInt64, removed: Bool, devices: [String], outcomes: [FirstSync.Synced]) {
        guard let c = pq_ferry_collection(h.pointer) else { return (0, false, [], []) }
        guard let r = ferry_sync(c) else {
            let e = CoreError()
            return (0, false, ["failed: \(e.name)"], [FirstSync.Synced(device: "any device", failure: reason(e))])
        }
        defer { ferry_free(r) }
        var received: UInt64 = 0
        var removed = false
        var devices: [String] = []
        var outcomes: [FirstSync.Synced] = []
        for s in UnsafeBufferPointer(start: r.pointee.items, count: r.pointee.count) {
            received += s.new_ops
            if s.failure == FERRY_ERROR_REMOVED { removed = true }
            let who = s.name.map { String(cString: $0) } ?? String(cString: s.url)
            devices.append(s.failure == FERRY_ERROR_NONE ? "\(who) (+\(s.new_ops), sent \(s.sent))" : "\(who): \(String(cString: ferry_name_error(Int32(s.failure.rawValue))))")
            // Unnamed (a library's names not here yet), by its host:
            // "firefly", not "http://firefly.local:55745".
            let host = s.name == nil ? URL(string: who)?.host().map { $0.hasSuffix(".local") ? String($0.dropLast(6)) : $0 } : nil
            outcomes.append(FirstSync.Synced(device: host ?? who, failure: s.failure == FERRY_ERROR_NONE ? nil : reason(s.failure, name: String(cString: ferry_name_error(Int32(s.failure.rawValue))))))
        }
        return (received, removed, devices, outcomes)
    }

    /// Any thread: how far the sync under way has come, in devices; nil
    /// while none runs.
    nonisolated static func syncSteps(_ h: Handle) -> Steps? {
        guard let c = pq_ferry_collection(h.pointer) else { return nil }
        let s = ferry_steps(c)
        // Carrying what was set aside, after a sync, as part of it.
        guard s.phase == FERRY_PHASE_SYNCING || s.phase == FERRY_PHASE_CARRYING else { return nil }
        return Steps(done: Int(s.done), total: Int(s.total))
    }

    /// A number that changes as another connection commits (a sync's, a
    /// crawl's, a download's), to know when to reread.
    var dataVersion: Int64 { collection.map { Int64(ferry_data_version($0)) } ?? -1 }

    /// Leaves the library, forgetting this device's identity, to found or
    /// join afresh: the collection closed here, then left off the main
    /// thread, as leaving syncs.
    ///
    /// Each step is refused, as `Busy`, while another thread has a
    /// connection open (a book reload, a download): it's tried again each
    /// quarter second, for up to 10 seconds.
    func leave() async throws {
        let h = handle
        let until = Date.now.addingTimeInterval(10)
        while pq_close_collection(lib) != 0 {
            let e = CoreError()
            guard e.error == FERRY_ERROR_BUSY, Date.now < until else { throw e }
            try? await Task.sleep(for: .milliseconds(250))
        }
        while true {
            let failure: CoreError? = await Task.detached { pq_leave(h.pointer) == 0 ? nil : CoreError() }.value
            guard let failure else { return }
            if failure.error == FERRY_ERROR_BUSY, Date.now < until {
                try? await Task.sleep(for: .milliseconds(250))
                continue
            }
            try? openCollection()
            throw failure
        }
    }

    // Freight, attached to the collection for a call.

    func withFreight(_ body: (OpaquePointer) -> Int32) throws {
        guard let c = collection, let f = freight_attach(c, pq_freight_app()) else { throw CoreError() }
        defer { freight_detach(f) }
        if body(f) != 0 { throw CoreError() }
    }
}
