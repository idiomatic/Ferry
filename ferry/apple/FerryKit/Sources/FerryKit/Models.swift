import Foundation

/// A member of the library, as Ferry lists them (`ferry_members`).
public struct Member: Identifiable, Hashable, Sendable {
    public let id: String
    /// As they named themselves; nil until they have.
    public let name: String?
    public let you: Bool

    public init(id: String, name: String?, you: Bool) {
        self.id = id
        self.name = name
        self.you = you
    }

    /// What to call them: their name, else "Unnamed", the one placeholder
    /// for a person on every platform (Contacts' "No Name" alike).
    public var shownName: String { name ?? "Unnamed" }
}

/// One of this person's devices, as Ferry lists them (`ferry_devices`).
public struct Device: Identifiable, Hashable, Sendable {
    /// A device's class, as it says of itself (`FerryForm`, its raw value
    /// the C enum's).
    public enum Form: UInt32, Sendable {
        case other = 0
        case phone
        case tablet
        case tv
        case laptop
        case desktop
    }

    public let id: String
    /// As it named itself, or the device that paired it did; nil until one
    /// has.
    public let name: String?
    public let you: Bool
    /// Its model, as it recorded it ("iPhone 13 mini"), if it has.
    public var model: String?
    /// Its class; `.other` for one that hasn't said.
    public var form: Form
    /// When it last synced with this device, either way, if it has.
    public var seen: Date?

    public init(id: String, name: String?, you: Bool, model: String?, form: Form, seen: Date?) {
        self.id = id
        self.name = name
        self.you = you
        self.model = model
        self.form = form
        self.seen = seen
    }

    /// What to call it: its name, else its model, else what it is.
    public var shownName: String { name ?? model ?? "Unnamed Device" }

    /// When it was last seen, as Settings says it: "Seen 5 minutes ago",
    /// or "Not seen yet".
    public var seenText: String { seenAgo.map { "Seen \($0)" } ?? "Not seen yet" }

    /// How long ago it was seen ("5 minutes ago", "just now"), if it has
    /// been.
    public var seenAgo: String? {
        guard let seen else { return nil }
        guard Date.now.timeIntervalSince(seen) >= 60 else { return "just now" }
        let when = RelativeDateTimeFormatter()
        when.dateTimeStyle = .named
        return when.localizedString(for: seen, relativeTo: .now)
    }

    /// Its SF Symbol, as Apple's own lists of devices show them: by its
    /// class, a Mac's by its model too; one that hasn't said its class, by
    /// its model alone (as builds before recorded it); else a display's.
    public var symbol: String {
        let model = model ?? ""
        func has(_ part: String) -> Bool { model.localizedCaseInsensitiveContains(part) }
        let desktop = has("mini") ? "macmini" : has("Studio") ? "macstudio" : has("Mac Pro") ? "macpro.gen3" : "desktopcomputer"
        switch form {
        case .phone: return has("iPod") ? "ipodtouch" : "iphone"
        case .tablet: return "ipad"
        case .tv: return "appletv"
        case .laptop: return "laptopcomputer"
        case .desktop: return desktop
        case .other: break
        }
        if has("iPhone") { return "iphone" }
        if has("iPad") { return "ipad" }
        if has("iPod") { return "ipodtouch" }
        if has("Apple TV") { return "appletv" }
        if has("Vision") { return "visionpro" }
        if has("MacBook") { return "laptopcomputer" }
        if has("Mac") { return desktop }
        return "display"
    }

    /// Hashed by ID alone; equal only if every field is (`==`,
    /// synthesized), so a redraw sees a changed name or last sync.
    public func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// A device found nearby, or added by address (`ferry_nearby`).
public struct NearbyDevice: Identifiable, Hashable, Sendable {
    /// How it stands to this device (`FerryRelation`, its raw value the C
    /// enum's).
    public enum Relation: UInt32, Sendable {
        case stranger = 0
        /// Offering to be added: `url` is where to pair it.
        case offering
        case ours
        case memberElsewhere
    }

    public let url: String
    public let device: String?
    /// What kind of device, as one offering to be added says ("iPhone 13
    /// mini").
    public let model: String?
    public let relation: Relation

    public init(url: String, device: String?, model: String?, relation: Relation) {
        self.url = url
        self.device = device
        self.model = model
        self.relation = relation
    }

    public var id: String { url }
    public var isOffering: Bool { relation == .offering }
    /// Its device's name, if any, as Ferry shows it (by its host's, where
    /// it advertised only a generic one, as tvOS and iOS give apps).
    public var deviceName: String? { device.flatMap { $0.isEmpty ? nil : $0 } }
}

/// Whose a device added by its code is: this person's own (sharing their
/// seed, so it can act as them), or someone new's, who joins as a member.
public enum Whose: Sendable {
    case yours
    case someoneNew
}
