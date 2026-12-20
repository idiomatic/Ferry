// Ferry's errors in words, for whichever app.

/// Ferry's error (`FerryError`), its raw value the C enum's, in the
/// header's order (FerryKitTests checks it against ferry.h).
public enum FerryFailure: UInt32, CaseIterable, Sendable {
    case none = 0, busy, noLibrary, personExists, wrongCode, closed, removed, notAMember, refused, stale, badSignature, wrongRecipient, pathTaken, sourceExists, badAddress, tooMany, tooDeep, invalidArgument, noSuchKey, outsideTypes, tooLarge, storage, canceled, noOneReached, unreachable, `protocol`, unknownLibrary, readOnly, noIdentity, suite, serviceType, strings, sharedPrefix, reservedPrefix, badPrefix, ownedPrefix, outOfMemory, other

    /// Its name, as `ferry_name_error` gives it ("NoSuchKey").
    public var name: String {
        let s = String(describing: self)
        return s.prefix(1).uppercased() + s.dropFirst()
    }

    /// The error named `name` (as `ferry_name_error` gives it), if it's
    /// Ferry's.
    public init?(named name: String) {
        guard let found = Self.allCases.first(where: { $0.name == name }) else { return nil }
        self = found
    }

    /// Ferry's error `code`, named `name` (the system's, for `other`), as a
    /// person reads it in `app`: what happened, and what to do where
    /// there's something; an error of the app's own asking reads as a bug
    /// to report; the rest (the system's, or a code newer than this) as
    /// their names, in words.
    public static func reason(_ code: UInt32, name: String, app: String) -> String {
        Self(rawValue: code)?.words(app: app) ?? words(name)
    }

    /// The error named `name` (Ferry's, else the system's) in words, as
    /// `reason(_:name:app:)` says it.
    public static func reason(named name: String, app: String) -> String {
        Self(named: name)?.words(app: app) ?? words(name)
    }

    /// This error in words, as `app` says it; none for `none` and `other`,
    /// which only their names tell.
    public func words(app: String) -> String? {
        switch self {
        case .unreachable: "it couldn't be reached: nothing answered there in time, or no device by that name was found"
        case .protocol: "what answered there speaks another protocol: if it's a device, update whichever is older; else that address isn't a device's"
        case .unknownLibrary: "that device isn't in this library"
        case .badSignature: "that's another app's device, or one not yet updated"
        case .wrongCode: "that isn't the code it shows, or it's another app's device, or one not yet updated"
        case .busy: "something else is using the library: try again in a moment"
        case .stale: "its clock and this one's are more than ten minutes apart"
        case .wrongRecipient: "another device answered at its address"
        case .refused: "that device refused (is it up to date? Devices sync only with others as new)"
        case .pathTaken: "another file is already where it would go"
        case .badAddress: "that isn't a web address (http or https)"
        case .sourceExists: "another source is already at that address"
        case .tooMany: "the server lists far more than any library holds"
        case .tooDeep: "the server's folders nest too deeply"
        case .notAMember: "that device isn't part of this library"
        case .noLibrary: "this device has no library yet"
        case .noOneReached: "none of the library's other devices could be reached"
        case .noIdentity: "its data holds a library but not this device's identity, so it can't open it as this device"
        case .storage: "this device couldn't save to its library: if its disk is full, free some space; else quit and reopen \(app)"
        case .outOfMemory: "this device ran out of memory: quit other apps and try again"
        case .canceled: "it was stopped"
        case .closed: "it stopped taking codes after too many wrong ones: show a new code on it"
        case .removed: "this device was removed from the library"
        case .personExists: "this device already belongs to someone"
        case .noSuchKey: "it's no longer in the library"
        case .tooLarge: "it's larger than the library holds"
        case .invalidArgument, .readOnly, .outsideTypes, .suite, .serviceType, .strings, .sharedPrefix, .reservedPrefix, .badPrefix, .ownedPrefix:
            "\(app) asked its library for something it can't do (a bug: please report it)"
        case .none, .other: nil
        }
    }

    /// An error's name in words: "ConnectionResetByPeer" as "connection
    /// reset by peer".
    public static func words(_ name: String) -> String {
        name.replacing(/([a-z])([A-Z])/) { "\($0.1) \($0.2)" }.lowercased()
    }
}
