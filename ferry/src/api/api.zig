//! Ferry's API in Zig's types, through two handles: a `Suite`
//! ([suite.zig](suite.zig): the device's identity and libraries, for one
//! app), and a `Collection` ([collection.zig](collection.zig): the app's
//! part of one library), a reader of one (`openReader`) a collection that
//! only reads, from another thread.
//! Results go in the arena a caller passes; [ferry.h](../../include/ferry.h)
//! mirrors them as structs. A person's or device's ID is 64 lowercase hex
//! digits, a library's ID 32.

const std = @import("std");
/// What an app gives as it opens its suite.
pub const App = @import("../app/app.zig").App;
/// A content type: its name, key prefixes, and rules on who writes some.
pub const ContentType = @import("../app/content_type.zig").ContentType;
pub const Owned = @import("../app/owned.zig").Owned;
pub const Owner = @import("../app/owned.zig").Owner;

pub const Error = error{
    /// Another connection writes as this device, or one is open while
    /// leaving, or another's write (a push applied) outlasted the wait for it.
    Busy,
    /// No such library, or none this device is in.
    NoLibrary,
    /// A person already: offering to pair.
    PersonExists,
    /// Pairing: the code doesn't match.
    WrongCode,
    /// Pairing: the new device stopped offering after too many wrong codes.
    Closed,
    /// Sync: this device was removed from the library; `leaveLibrary` it.
    Removed,
    /// Sync: the other device refused this one as no member.
    NotAMember,
    Refused,
    /// The devices' clocks are over ten minutes apart.
    Stale,
    /// A signed request's signature or certificate doesn't verify.
    BadSignature,
    /// Another device answered at that address.
    WrongRecipient,
    /// Downloading: another file is where this one would go.
    PathTaken,
    /// Moving a source: a source is already at the new address.
    SourceExists,
    /// Not an http(s) address with a host and no query or fragment.
    BadAddress,
    /// Crawling: a source lists more than any library holds, or nests too
    /// deeply.
    TooMany,
    TooDeep,
    InvalidArgument,
    NoSuchKey,
    /// Writing, or filing a copy, outside the app's content types' prefixes.
    OutsideTypes,
    /// A key, field, or value over its limit (`limits`).
    TooLarge,
    /// The device's own storage failed (its database, its data directory).
    Storage,
    /// A long call stopped, as its task was canceled.
    Canceled,
    /// Leaving: no device took the removal, so the library is kept, to
    /// leave again once one can be reached.
    NoOneReached,
    /// A device or server couldn't be reached: nothing answered, in time,
    /// at its address, or its name wasn't found.
    Unreachable,
    /// What answered speaks another protocol: a device, one of the two
    /// needing updating, or not a device at all (a web server's port).
    Protocol,
    /// The other device isn't in this library.
    UnknownLibrary,
    /// A write through a reader (`openReader`), which only reads.
    ReadOnly,
    /// The data directory holds a library but not this device's seeds
    /// (lost), so no new identity is made there.
    NoIdentity,
} || App.Invalid || std.mem.Allocator.Error;

/// The most a key, field, or value inline may be; larger data goes by
/// reference, as a copy at a source.
pub const limits = struct {
    pub const key = 64 * 1024;
    pub const field = 64 * 1024;
    pub const value = 4 * 1024 * 1024;
    /// A signed batch's operations in all, so a request (read whole, up to
    /// 256 MiB) holds several.
    pub const batch = 16 * 1024 * 1024;
    /// A signed batch's operations, at most.
    pub const batch_writes = 1024;
};

// Arguments.

pub const Method = web_.Method;

/// What the web's checks read of a browser's request to a front-end (an
/// app's own server; Ferry's port answers no browser): its method, `Host`,
/// `Origin`, `Sec-Fetch-Site`, `Cookie`, and Ferry's request headers, as
/// sent (null if none), and the address it came from.
pub const WebRequest = web_.Request;

/// Ferry's request header's name and value, which a front-end's own pages
/// send on every change (any method but GET and HEAD), a change without it
/// refused (`WebVerdict.unmarked`), as another site's page can't send it.
pub const request_header = web_.request_header;
pub const request_value = web_.request_value;

/// What the web's checks found: the request may be answered, or why not:
/// a host name another site could take, a change from another site's page,
/// a browser neither on this device nor paired, or a change without Ferry's
/// request header.
pub const WebVerdict = web_.Verdict;

/// The checks' verdict, and, allowed, whose paired browser sent it (null for
/// one on this device).
pub const WebCheck = struct {
    verdict: WebVerdict,
    person: ?[]const u8 = null,
};

/// A browser's pairing begun: the code to show it, and the `Set-Cookie`
/// header's value to answer it with.
pub const BrowserPairing = struct {
    code: []const u8,
    set_cookie: []const u8,
};

/// Where a browser stands, by its cookie.
pub const BrowserState = browsers_.State;

// Results.

/// One field of a key, its value the content type's own bytes.
pub const Field = @import("../app/content_type.zig").Field;
pub const FieldCount = @import("../app/content_type.zig").FieldCount;

/// A key and its fields, as they've won.
pub const Entry = struct {
    key: []const u8,
    fields: []const Field,
};

/// Keys under a prefix with their fields, in order, for reading a collection
/// in one pass; `next`, to start the next page after.
pub const Scan = struct {
    entries: []const Entry,
    next: ?[]const u8,
};

/// Keys under a prefix, in order; `next`, to start the next page after.
pub const Page = struct {
    keys: []const []const u8,
    next: ?[]const u8,
};

pub const Write = @import("../app/content_type.zig").Write;

/// A page of keys changed since a data version, in key order: `next`, to
/// start the next page after; `version`, the data version as of the page.
/// Pass the first page's as `since` once the last page is read: a key
/// changed while paging comes again.
pub const Changes = struct {
    version: i64,
    keys: []const []const u8,
    next: ?[]const u8,
};

pub const SuiteStatus = struct {
    person: []const u8,
    device: []const u8,
    /// Acting as another of its person's devices.
    paired: bool,
    /// How many libraries it's in.
    libraries: u32,
    /// The name it advertises its instance by (DNS-SD's).
    instance: []const u8,
    /// Whether it holds data of an earlier suite, set aside, not yet
    /// carried into a library (`Carry`).
    carry_pending: bool = false,
};

pub const LibraryInfo = struct {
    id: []const u8,
    name: ?[]const u8,
    members: u32,
};

pub const CollectionStatus = struct {
    /// This device's person and this device, as the suite's status has
    /// them, so an app with a library needs this alone.
    person: []const u8,
    device: []const u8,
    library: []const u8,
    /// The person who created its library, whose key its ID is of.
    creator: []const u8,
    /// Its person's other devices in the library, not removed.
    others: u32,
};

pub const Member = struct {
    id: []const u8,
    name: ?[]const u8,
    you: bool,
};

/// A device's class, as the device says of itself, which apps map to their own
/// symbols beside its model; never a product's name, so none is added with
/// each new one. `other` for any it isn't (a headset, a watch) or a device
/// that hasn't said.
pub const Form = enum { other, phone, tablet, tv, laptop, desktop };

/// This device as its platform describes it (`Suite.describe`).
pub const Description = struct {
    /// As the platform names it, generic or not ("Apple TV").
    name: []const u8,
    /// An Apple identifier, or a name.
    model: []const u8,
    form: Form,
    /// Its person's name, if the platform knows it (a Mac's account's).
    person: ?[]const u8 = null,
};

pub const Device = struct {
    id: []const u8,
    name: ?[]const u8,
    you: bool,
    model: ?[]const u8,
    form: Form,
    /// When it last synced with this device, either way, in milliseconds;
    /// null if it hasn't.
    seen_ms: ?i64 = null,
};

/// How a device found nearby stands to this one, one relation at a time:
/// offering to pair (so in no library yet); in a library this device is in;
/// its person a member of one of them, though it isn't in it itself (a library
/// it hasn't joined, or its own elsewhere); or none of these.
pub const Relation = enum { stranger, offering, ours, member_elsewhere };

/// A device found by DNS-SD or added by address.
pub const Nearby = struct {
    url: []const u8,
    /// As advertised, or its host's where generic.
    device: ?[]const u8,
    model: ?[]const u8,
    host: ?[]const u8,
    person: ?[]const u8,
    person_id: ?[]const u8,
    relation: Relation,
    /// Added by address, else found by DNS-SD.
    added: bool,
};

/// Where an offer to pair stands, one state at a time.
pub const PairState = union(enum) {
    /// Not offering.
    idle,
    /// Offering, showing this code.
    offering: []const u8,
    /// Taken: the device has its person.
    paired,
    /// Stopped after too many wrong codes.
    closed,
};

/// A browser paired as a device: its ID, its person, and when it was.
pub const Browser = struct {
    id: []const u8,
    person: []const u8,
    paired_ms: i64,
};

pub const Paired = struct {
    person: []const u8,
    device: []const u8,
};

pub const Synced = struct {
    url: []const u8,
    name: ?[]const u8,
    /// Operations won and pushed.
    new: u64,
    sent: u64,
    /// Why it failed, if it did.
    failure: ?Error,
    /// What came of its pulls, as a diagnostic tells it.
    counts: SyncCounts = .{},
    /// How long it took.
    ms: i64 = 0,
};

/// A sync's pulls, counted: operations received, of them won, lost (older
/// than what's held), known, rejected (from a device not yet admitted),
/// and refused (past a cutoff), in how many batches, and the bytes carried.
pub const SyncCounts = struct {
    received: u64 = 0,
    won: u64 = 0,
    lost: u64 = 0,
    known: u64 = 0,
    rejected: u64 = 0,
    refused: u64 = 0,
    batches: u64 = 0,
    bytes: u64 = 0,
};

/// A long operation's phase: a crawl's, a sync's, or, after a sync, the
/// carry of what was set aside (`Carry`).
pub const Phase = enum { crawling, syncing, carrying };

/// What a device carries from the data its app kept in an earlier suite,
/// set aside, into the library it creates or joins (library/carry.zig), as
/// the app sets it on its collection (`Collection.carry`): its person's
/// own always; the library's own (`shared`) if it created the library.
pub const Carry = struct {
    /// The earlier suite's name.
    previous_suite: []const u8,
    shared: []const Shared = &.{},

    pub const Shared = @import("../library/carry.zig").Shared;
    pub const Op = @import("../library/carry.zig").Op;
};

pub const Steps = struct {
    phase: ?Phase,
    done: u64,
    total: u64,
};

/// A device's last progress in a key: its place there.
pub const DeviceProgress = struct {
    device: []const u8,
    place: []const u8,
};

/// Progress in a key: its content type's own bytes, carried unread.
pub const Progress = struct {
    /// This person's place in the key, as their devices last wrote it,
    /// whichever wrote it; null if they've written none.
    place: ?[]const u8,
    /// When the place was written (wall ms, by its writer's clock), as
    /// an item was last played; 0 if none.
    written_ms: i64 = 0,
    /// Each device's last.
    devices: []const DeviceProgress,
};

pub const Mode = enum { private, shared, collaborative };

pub const List = struct {
    /// Another member's is `<owner>/<id>`.
    id: []const u8,
    name: []const u8,
    owner: []const u8,
    owner_name: ?[]const u8,
    mine: bool,
    mode: Mode,
    /// What it holds, in key order: keys under the app's content types'
    /// prefixes (an item's, one to come, or more), each with the app's own
    /// value, opaque here.
    entries: []const ListEntry,
};

pub const ListEntry = @import("../library/lists.zig").Entry;
/// The list every person has first, its ID as first stored; named as its
/// app names it (`App.first_list`).
pub const first_list_id = @import("../library/lists.zig").first_list_id;
/// A list's name, trimmed, or `InvalidArgument` if it's empty or too long.
pub fn checkListName(name: []const u8) Error![]const u8 {
    return @import("../library/lists.zig").checkName(name) catch |e| wrap(e);
}
/// The name a device shows itself by, told `name` by its platform, at
/// `host`: `name`, unless it's empty or generic (iOS and tvOS tell apps only
/// "iPhone" or "Apple TV"); then its host's, as other devices show it
/// (`Not-Your-AppleTV.local` as "Not Your AppleTV"), unless that's generic
/// too; else null.
pub fn shownName(arena: std.mem.Allocator, name: []const u8, host: []const u8) Error!?[]const u8 {
    const discover = @import("../net/discover.zig");
    const s: discover.Service = .{ .name = "", .host = host, .port = 0, .txt = discover.txtRecord(arena, &.{.{ "name", name }}) catch |e| return wrap(e) };
    return s.shownName(arena);
}
/// Where a new device's offer to pair is served, beside its base URL.
pub const pair_path = @import("../net/pair.zig").path;
/// A long operation's progress, counted as it goes.
pub const Count = @import("progress.zig").Count;

pub const Suite = @import("suite.zig").Suite;
pub const Discovery = @import("suite.zig").Discovery;
pub const DataDir = @import("suite.zig").DataDir;
pub const dataDir = @import("suite.zig").dataDir;
pub const Collection = @import("collection.zig").Collection;

const common = @import("common.zig");
const store_ = common.store_;
const replica_ = common.replica_;
const strings_ = common.strings_;
const reads_ = common.reads_;
const names_ = common.names_;
const id_ = common.id_;
const progress_ = common.progress_;
const wrap = common.wrap;
const dupeApp = common.dupeApp;
const lists_ = common.lists_;
const sync_ = common.sync_;
const Invited = common.Invited;
const Pairing = common.Pairing;
const keyArg = common.keyArg;
const keys_ = common.keys_;
const browsers_ = common.browsers_;
const web_ = common.web_;
const Serving = common.Serving;
const progress_field = common.progress_field;
const isProgress = common.isProgress;
const changesOf = common.changesOf;
const hex = common.hex;
const writerOf = common.writerOf;
const countsOf = common.countsOf;
const fieldsOf = common.fieldsOf;
const scanOf = common.scanOf;
const pageOf = common.pageOf;

test {
    _ = @import("tests.zig");
}
