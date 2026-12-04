import Observation

/// What FerryKit's views act on: an app's model of the library it opened,
/// its members and this person's devices as Ferry lists them, and what
/// they do through Ferry. Observable, so the views redraw as it changes.
@MainActor
public protocol LibraryModel: AnyObject, Observable {
    /// Whether this device is in a library.
    var hasLibrary: Bool { get }
    /// The library's members, you among them.
    var members: [Member] { get }
    /// This person's devices, not removed, this one among them.
    var devices: [Device] { get }
    /// How many other devices this person has, named or not: with no other
    /// member, none means leaving ends the library.
    var otherDevices: Int { get }
    /// The app's words for what its library holds, as the views say it.
    var words: LibraryWords { get }

    /// Names this person, for every device to show in place of their ID.
    func nameYourself(_ name: String)
    /// Names one of this person's devices, this one among them.
    func nameDevice(_ id: Device.ID, _ name: String)
    /// Removes another of this person's devices from the library, once
    /// asked.
    func removeDevice(_ id: Device.ID)
    /// Removes a member and their devices from the library, once asked.
    func removeMember(_ id: Member.ID)
    /// Devices nearby (or added by address), listened for a moment.
    func nearby() async -> [NearbyDevice]
    /// Adds a device nearby by the code it shows, as `whose`: what went
    /// wrong, in words, if anything did.
    func pair(_ device: NearbyDevice, code: String, as whose: Whose) async -> String?
    /// Leaves the library, once asked: what went wrong, in words, if
    /// anything did.
    func leave() async -> String?
}

/// An app's words for what its library holds, as FerryKit's views say it
/// ("Share the library with the people you watch with: each keeps their own
/// progress and watchlist.").
public struct LibraryWords: Sendable {
    /// What its items are, plural ("videos").
    public var items: String
    /// What its people do with them together ("watch").
    public var together: String
    /// What each person keeps of their own ("progress and watchlist").
    public var own: String
    /// What leaving does to this device, after "This Mac leaves the library
    /// and" ("returns to its welcome window, to join a library again or
    /// create another").
    public var leaving: String

    public init(items: String, together: String, own: String, leaving: String) {
        self.items = items
        self.together = together
        self.own = own
        self.leaving = leaving
    }
}
