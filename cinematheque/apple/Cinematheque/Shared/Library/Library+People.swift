import CCinematheque
import CFerry
import FerryKit
import Foundation

extension Library {
    // Pairing a new device, by a code it shows, with a member's: to be
    // another of that person's devices, or a new member's.

    /// A new device's offer: the code to show, and where it stands, as
    /// Ferry says (paired, it has the library; closed, after too many
    /// wrong codes).
    struct Pairing: Equatable {
        let code: String?
        let status: FerryPairStatus

        nonisolated init(_ s: FerryPairState) {
            code = string(s.code)
            status = s.status
        }
    }

    /// On this device, before it has a library: offers to be added to one,
    /// as a member's device decides (another of theirs, or a new member's),
    /// with a new code.
    func offerPairing() -> Pairing? {
        // As setup leaves, once paired, its screen may ask once more.
        guard !hasLibrary else { return nil }
        return read({ cq_ferry_suite($0).flatMap { ferry_pair_offer($0, ThisDevice.name, ThisDevice.model) } }, Pairing.init)
    }

    /// The offer's state; once paired, this device has its person and library.
    func checkPairing() -> Pairing? {
        guard !hasLibrary else { return nil }
        let state = read({ cq_ferry_suite($0).flatMap(ferry_pair_state) }, Pairing.init)
        if state?.status == FERRY_PAIR_PAIRED, let handle {
            // Its library, opened here, on the thread that uses it.
            if cq_open_collection(handle.pointer) != 0 { report(.read, "Couldn't open the library: \(Self.reason(.last())).") }
            // Waiting for a sync to reach another of its devices.
            if let id = ferryStatus()?.library { FirstSync.Store().set(id, waiting: true) }
            dirty = true
            reread()
        }
        return state
    }

    func stopPairing() {
        if let suite = handle.flatMap({ cq_ferry_suite($0.pointer) }) { ferry_pair_stop(suite) }
    }

    /// Adds the new device `device` as another of this person's devices,
    /// given the code it shows: sends it the library and this person's
    /// secret, then takes it in (`welcome`). Returns what went wrong, in
    /// words, if anything did.
    func pairPerson(_ device: NearbyDevice, code: String) async -> String? {
        await pair(device, code: code) { suite, _, url, code in paired(ferry_pair_own_device(suite, url, code)) }
    }

    /// As `pairPerson`, as a new member's device: sends it the library
    /// alone, and adds its person as a member.
    func pairMember(_ device: NearbyDevice, code: String) async -> String? {
        await pair(device, code: code) { suite, library, url, code in paired(ferry_pair_new_person(suite, library, url, code)) }
    }

    private func pair(_ device: NearbyDevice, code: String, by send: @escaping @Sendable (OpaquePointer, String, String, String) -> Paired?) async -> String? {
        let url = device.url
        let name = device.deviceName ?? "The device"
        guard let library = status?.library else { return "The library isn't open." }
        let called: Result<Paired, Failure>? = await apart { handle in
            guard let suite = cq_ferry_suite(handle), let paired = send(suite, library, url, code) else { return .failure(.last()) }
            return .success(paired)
        }
        switch called {
        case nil: return "The library isn't open."
        case .success(let paired)?:
            welcome(paired, from: device)
            return nil
        case .failure(let failure)?:
            switch failure.error {
            case FERRY_ERROR_WRONG_CODE: return "That isn't the code \(name) shows, or it's another app's device, or one not yet updated. Check the code, and try again."
            case FERRY_ERROR_CLOSED: return "\(name) stopped taking codes from this \(ThisDevice.kind) after too many wrong ones. On it, show a new code."
            default: return "Couldn't pair with \(name): \(Self.reason(failure))."
            }
        }
    }

    /// Renames another of this person's devices (or this one), for every
    /// device: as when its platform won't tell it its own name.
    func renameDevice(_ key: String, _ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        ferryChange { suite, _ in ferry_name_device(suite, key, trimmed) }
    }

    /// Copy racing (see the core's race.zig): `urls`, an item's copies, in
    /// the order to try them, those whose servers answer first; off the
    /// main thread, for up to 1.5 seconds.
    func race(_ urls: [URL]) async -> [URL] {
        guard urls.count > 1 else { return urls }
        let strings = urls.map(\.absoluteString)
        let ordered = await apart { handle -> [String]? in
            guard let result = withCStrings(strings, { cq_race(handle, $0, $1) }) else { return nil }
            defer { ferry_free(result) }
            return stringsOf(result.pointee)
        } ?? nil
        return ordered?.compactMap(URL.init(string:)) ?? urls
    }

    /// Notes a copy that didn't load, so its server is raced last a while.
    func raceLost(_ url: URL) {
        guard let handle else { return }
        cq_race_lost(handle.pointer, url.absoluteString)
    }

    /// Forgets a source's unavailable directory, as if it were deleted: its
    /// copies go, for every device.
    func removeUnavailable(_ source: String, _ dir: String) { freightChange { freight_remove_unavailable($0, source, dir) } }

    /// Removes another of this person's devices from the library: its later
    /// writes are refused, it's served no more, and its downloads go, as no
    /// one would serve them again.
    func removeDevice(_ key: String) {
        ferryChange { ferry_remove_device($0, $1, key) }
        freightChange { freight_forget_device($0, key) }
    }

    /// Takes in a device just paired: names it as it advertised itself, or
    /// as its host is named if that's generic (until it names itself), so
    /// it's among its person's devices at once.
    private func welcome(_ paired: Paired, from device: NearbyDevice) {
        if let name = device.deviceName {
            ferryChange { suite, _ in ferry_name_device(suite, paired.device, name) }
        }
        reread()
    }

    // Names and devices.

    /// Names this person, for every device to show in place of keys, and
    /// advertises the new name.
    func setPersonName(_ name: String) {
        guard let person = status?.person else { return }
        setName(name) { ferry_name_person($0, person, $1) }
    }

    /// As `setPersonName`, this device.
    func setDeviceName(_ name: String) {
        guard let device = status?.device else { return }
        setName(name) { ferry_name_device($0, device, $1) }
    }

    private func setName(_ name: String, by set: @escaping (OpaquePointer, String) -> Int32) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        ferryChange { suite, _ in set(suite, trimmed) }
    }

    /// Devices found nearby (listening for 2 seconds), and any added by
    /// address with the command-line app's.
    func nearby() async -> [NearbyDevice] {
        await apart { handle in cq_ferry_suite(handle).map(nearbyDevices) ?? [] } ?? []
    }
}

/// The library as FerryKit's views act on it.
extension Library: LibraryModel {
    var otherDevices: Int { status?.others ?? 0 }

    var words: LibraryWords {
        LibraryWords(items: "videos", together: "watch", own: "progress and lists", leaving: "returns to its welcome window")
    }

    func nameYourself(_ name: String) { setPersonName(name) }

    /// This device's name, as its own; another's, under this person.
    func nameDevice(_ id: Device.ID, _ name: String) {
        if id == status?.device { setDeviceName(name) } else { renameDevice(id, name) }
    }

    func pair(_ device: NearbyDevice, code: String, as whose: Whose) async -> String? {
        switch whose {
        case .yours: await pairPerson(device, code: code)
        case .someoneNew: await pairMember(device, code: code)
        }
    }

    func leave() async -> String? { await leaveLibrary() }
}
