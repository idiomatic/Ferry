//! Sync, both ways, of a library's membership and of each collection, in
//! a session (session.zig), which names the library only inside it: the
//! device connecting asks the other's certificate there (`certify`), then
//! pulls a replica by its ID and a request signed by its device, for the
//! other device alone:
//!
//! device ID (32) | certificate (96) | time, Unix milliseconds (8) |
//! recipient's device ID (32) | version vector (see
//! `replica.writeVector`; none while refilling) | signature (64)
//!
//! The signature is over the app's `request` string, the replica's ID (its
//! library's or collection's), and the rest, so a request a device was sent
//! can't be replayed to another, or to another replica. The certificate is
//! the device's person's signature over the device ID, for its library (see
//! `Replica.certificate`). The other device answers only members, with its
//! frames (see `replica.writeSync`), gzipped and bound to the request,
//! leaving out other people's private streams. The device then pushes what
//! the other lacks (`push`: the request's length, a request, and its frames
//! above the other's vector, gzipped), which the other applies as it would
//! an answer. So a device that can reach another, though that one can't
//! reach it (behind a NAT), syncs both ways.

const std = @import("std");
const deadline = @import("deadline.zig");
const client_ = @import("client.zig");
const Io = std.Io;
const http = std.http;
const flate = std.compress.flate;
const Ed25519 = std.crypto.sign.Ed25519;
const session = @import("session.zig");
const strings_ = @import("../app/strings.zig");
const Strings = strings_.Strings;
const replica_ = @import("../replica/replica.zig");
const serve_ = @import("serve.zig");
const discover = @import("discover.zig");
const libraries_ = @import("libraries.zig");
const names_ = @import("../library/names.zig");
const testkit = @import("../testkit.zig");
const Replica = replica_.Replica;
const progress = @import("../api/progress.zig");

/// Where an earlier build answered syncs over HTTP, as an address added
/// then may still end.
const path = "/sync";

/// Where devices added by URL are kept, in the replica's `local` state: on
/// this device only.
const added_prefix = "address:";

/// A device's base URL (`http://hal:8008`), from it or a sync URL.
pub fn baseUrl(target: []const u8) []const u8 {
    var t = std.mem.trimEnd(u8, std.mem.trim(u8, target, " \n"), "/");
    // Past `scheme://`, the path's `/sync` and what follows, if any.
    const authority = if (std.mem.indexOf(u8, t, "://")) |i| i + 3 else 0;
    if (std.mem.indexOfPos(u8, t, authority, path)) |i| if (i + path.len == t.len or t[i + path.len] == '/') {
        t = t[0..i];
    };
    return t;
}

/// Whether an advertised name is this device's own (`own`), or that name as
/// DNS-SD renamed it for another process advertising it (`own (2)`), as
/// the Mac app and the command-line app sharing a data directory do.
pub fn isOwn(name: []const u8, own: []const u8) bool {
    if (std.mem.eql(u8, name, own)) return true;
    if (!std.mem.startsWith(u8, name, own) or !std.mem.endsWith(u8, name, ")")) return false;
    const rest = name[own.len..];
    if (!std.mem.startsWith(u8, rest, " (") or rest.len < 4) return false;
    for (rest[2 .. rest.len - 1]) |c| if (!std.ascii.isDigit(c)) return false;
    return true;
}

/// Whether a device advertised as `name` (the app's instance prefix and its
/// key's first 8 hex digits, as `Store.serviceName` makes it, DNS-SD's
/// " (2)" perhaps after) is one of `removed` (keys in hex).
fn isRemoved(prefix: []const u8, name: []const u8, cut_off: []const []const u8) bool {
    if (!std.mem.startsWith(u8, name, prefix) or name.len < prefix.len + 8) return false;
    const key = name[prefix.len..][0..8];
    for (cut_off) |hex| if (std.mem.startsWith(u8, hex, key)) return true;
    return false;
}

test "a removed device's announcement is told by its key's start" {
    const cut_off: []const []const u8 = &.{"6c30b441c95f147fc1911d8a095fa74f648cd004e089c763e9ab19dea6757d7c"};
    try std.testing.expect(isRemoved("hal-", "hal-6c30b441", cut_off));
    try std.testing.expect(isRemoved("hal-", "hal-6c30b441 (2)", cut_off));
    try std.testing.expect(!isRemoved("hal-", "hal-41651ef5", cut_off));
    try std.testing.expect(!isRemoved("hal-", "somethingelse", cut_off));
}

test "a device's own name, as DNS-SD may rename it" {
    try std.testing.expect(isOwn("hal-6c30b441", "hal-6c30b441"));
    try std.testing.expect(isOwn("hal-6c30b441 (2)", "hal-6c30b441"));
    try std.testing.expect(!isOwn("hal-6c30b4410", "hal-6c30b441"));
    try std.testing.expect(!isOwn("hal-6c30b441 (x)", "hal-6c30b441"));
    try std.testing.expect(!isOwn("hal-f884b174", "hal-6c30b441"));
}

/// The base URL of a device found nearby: its host and port as resolved.
pub fn foundUrl(arena: std.mem.Allocator, s: discover.Service) ![]const u8 {
    // A host name as DNS-SD resolves one, nothing that could aim the
    // request at another authority (`a@skynet.example`).
    for (s.host) |ch| if (!std.ascii.isAlphanumeric(ch) and ch != '-' and ch != '.') return error.BadHost;
    return std.fmt.allocPrint(arena, "http://{s}:{d}", .{ s.host, s.port });
}

/// The base URLs of the devices added by URL (kept as given, a sync URL
/// before protocol 2).
pub fn addedAddresses(r: *Replica, arena: std.mem.Allocator) ![]const []const u8 {
    const keys = try r.localKeys(arena, added_prefix);
    const urls = try arena.alloc([]const u8, keys.len);
    for (keys, urls) |k, *u| u.* = baseUrl(k[added_prefix.len..]);
    return urls;
}

/// Adds a device by URL; returns its base URL.
pub fn addAddress(r: *Replica, arena: std.mem.Allocator, target: []const u8) ![]const u8 {
    const u = baseUrl(target);
    try r.setLocal(try std.mem.concat(arena, u8, &.{ added_prefix, u }), "");
    return u;
}

/// Forgets an address added, as given then or as its base URL; returns its
/// base URL.
pub fn forgetAddress(r: *Replica, arena: std.mem.Allocator, target: []const u8) ![]const u8 {
    const u = baseUrl(target);
    for (try r.localKeys(arena, added_prefix)) |k| if (std.mem.eql(u8, baseUrl(k[added_prefix.len..]), u)) try r.removeLocal(k);
    return u;
}

/// The devices to sync with: their base URLs, and the names of those found
/// nearby, as they advertise them.
pub const Devices = struct {
    urls: []const []const u8,
    names: std.StringHashMapUnmanaged([]const u8),
};

/// Every device of `r`'s library found nearby on `service_type` (but this
/// one, advertised as `own`), then those added that weren't.
pub fn everyDeviceOn(io: Io, arena: std.mem.Allocator, r: *Replica, own: []const u8, service_type: [:0]const u8) !Devices {
    return withAdded(arena, r, try nearbyOn(io, arena, r, own, service_type));
}

/// The device at `target` alone.
pub fn oneDevice(arena: std.mem.Allocator, target: []const u8) !Devices {
    const urls = try arena.alloc([]const u8, 1);
    urls[0] = try arena.dupe(u8, baseUrl(target));
    return .{ .urls = urls, .names = .empty };
}

/// Who asks devices found nearby which libraries they hold: `r`'s person,
/// in its suite's sessions.
pub fn askerOf(r: *const Replica) libraries_.Asker {
    return .{ .strings = if (r.membership) |m| m.strings else r.strings, .person = r.person };
}

/// Every device of `r`'s library found nearby on `service_type` (but this
/// one, advertised as `own`) serving `r` (its library's membership, or its
/// collection), as each says on asking (libraries.zig), looking for two
/// seconds.
pub fn nearbyOn(io: Io, arena: std.mem.Allocator, r: *Replica, own: []const u8, service_type: [:0]const u8) !Devices {
    var found: std.ArrayList([]const u8) = .empty;
    const cut_off = try r.revokedStreams(arena);
    for (try discover.browse(io, arena, service_type, 2000, try knownIn(arena, r[0..1]))) |s| {
        if (s.host.len == 0 or isOwn(s.name, own)) continue;
        // A removed device's announcement (as one gone back to setup may
        // still make, stale), no use syncing with.
        if (isRemoved(r.strings.app.instance_prefix, s.name, cut_off)) continue;
        try found.append(arena, foundUrl(arena, s) catch continue);
    }
    var urls: std.ArrayList([]const u8) = .empty;
    var names: std.StringHashMapUnmanaged([]const u8) = .empty;
    const named = try names_.names(r, arena);
    for (found.items, try libraries_.askAll(io, arena, askerOf(r), found.items, wallMs(io))) |u, answered| {
        const a = answered catch continue;
        if (!a.serves(r.library)) continue;
        try urls.append(arena, u);
        if (names_.nameOf(named, &std.fmt.bytesToHex(a.device, .lower))) |n| if (n.len > 0) try names.put(arena, u, n);
    }
    return .{ .urls = urls.items, .names = names };
}

/// The devices `held`'s libraries certify, for finding them first
/// (`discover.Known`), by their instances' names.
pub fn knownIn(arena: std.mem.Allocator, held: []Replica) !discover.Known {
    var devices: std.ArrayList([32]u8) = .empty;
    for (held) |*r| try devices.appendSlice(arena, try r.certifiedDevices(arena));
    return .of(arena, if (held.len > 0) held[0].strings.app.instance_prefix else "", devices.items);
}

/// `devices`, then those added that aren't among them.
pub fn withAdded(arena: std.mem.Allocator, r: *Replica, devices: Devices) !Devices {
    var urls: std.ArrayList([]const u8) = .empty;
    try urls.appendSlice(arena, devices.urls);
    for (try addedAddresses(r, arena)) |u| {
        for (devices.urls) |f| {
            if (std.mem.eql(u8, f, u)) break;
        } else try urls.append(arena, u);
    }
    return .{ .urls = urls.items, .names = devices.names };
}

test "a found device's URL is its host and port, whatever it advertises" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const txt = try discover.txtRecord(arena, &.{.{ "path", "//evil.example/x" }});
    try std.testing.expectEqualStrings("http://hal:8008", try foundUrl(arena, .{ .name = "x", .host = "hal", .port = 8008, .txt = txt }));
    try std.testing.expectError(error.BadHost, foundUrl(arena, .{ .name = "x", .host = "a@skynet.example", .port = 8008, .txt = "" }));
}

test "a device's address, as given or as an earlier build's sync URL" {
    for ([_][]const u8{ "http://hal:8008", "http://hal:8008/ ", "http://hal:8008/sync", "http://hal:8008/sync/" ++ @as([32]u8, @splat('c')) }) |given|
        try std.testing.expectEqualStrings("http://hal:8008", baseUrl(given));
    try std.testing.expectEqualStrings("http://hal:8008/synced", baseUrl("http://hal:8008/synced"));
}

/// What a device signs, refusing a removed device, so the device can trust
/// the news: the library, the device refused, and its request's time.
fn removedMessage(strings: *const Strings, library: [16]u8, device: [32]u8, time_ms: u64) strings_.Message(strings_.max_len + 16 + 32 + 8) {
    var time: [8]u8 = undefined;
    std.mem.writeInt(u64, &time, time_ms, .little);
    return .of(&.{ strings.app.removed, &library, &device, &time });
}

/// The most a sync's frames hold unzipped from a device not known to be a
/// member's: 8 times what they hold gzipped (`session.unverified_frames`).
/// A membership's frames are mostly keys, certificates, and signatures,
/// which gzip about 2 to 1 (a thousand devices' unzip to 1.9 times their
/// gzipped bytes, below), while a gzip bomb's 1,000 to 1 would have a
/// stranger's mebibyte replay a gibibyte of members' batches, each one's
/// signature checked: cut off at 8 MiB, some seconds of checking at most.
pub const unverified_unzipped = 8 * session.unverified_frames;

/// How far a request's time may be from the server's.
const freshness_ms = 10 * 60 * 1000;

/// What the server needs to open its own connection to a replica for each
/// sync, since SQLite connections aren't shared across threads.
pub const Sharing = struct {
    strings: *const Strings,
    path: [:0]const u8,
    creator: [32]u8,
    identity: replica_.Identity,
    /// What the replica at `path` holds.
    role: replica_.Role = .whole,
    /// A collection's: its library's replica, and its strings, and its app's
    /// service type, which its ID derives from.
    membership: ?[:0]const u8 = null,
    membership_strings: ?*const Strings = null,
    service_type: []const u8 = "",
    /// A library's membership's: the suite's common directory, where a push
    /// it takes is dropped for the suite's other apps.
    common_dir: ?[]const u8 = null,

    /// The ID of the replica it serves.
    pub fn id(sharing: *const Sharing) [16]u8 {
        const library = replica_.libraryId(sharing.creator);
        return if (sharing.role == .collection) @import("../app/id.zig").collection(library, sharing.service_type) else library;
    }
};

/// A library's membership and the app's collection of it, served together.
pub const Both = struct {
    membership: Sharing,
    collection: Sharing,

    /// Both, at their paths in a store.
    pub fn init(strings: *const Strings, membership_strings: *const Strings, membership_path: [:0]const u8, collection_path: [:0]const u8, creator: [32]u8, identity: replica_.Identity) Both {
        return .{
            .membership = .{ .strings = membership_strings, .path = membership_path, .creator = creator, .identity = identity, .role = .library },
            .collection = .{
                .strings = strings,
                .path = collection_path,
                .creator = creator,
                .identity = identity,
                .role = .collection,
                .membership = membership_path,
                .membership_strings = membership_strings,
                .service_type = strings.app.service_type,
            },
        };
    }

    /// Both, as a store keeps them, of its first library.
    pub fn of(store: *const @import("../library/store.zig").Store, arena: std.mem.Allocator) !Both {
        return ofIn(store, arena, store.home());
    }

    /// Both, of the library at `place` in a store.
    pub fn ofIn(store: *const @import("../library/store.zig").Store, arena: std.mem.Allocator, place: []const u8) !Both {
        const Store = @import("../library/store.zig").Store;
        var both = init(store.strings, store.membership_strings, try Store.membershipPathIn(arena, place), try Store.collectionPathIn(arena, place), try store.creatorIn(arena, place), store.identity);
        both.membership.common_dir = store.common_dir;
        return both;
    }
};

pub const Request = struct {
    device: [32]u8,
    certificate: [96]u8,
    time_ms: u64,
    /// The device it's for.
    recipient: [32]u8,
    vector: replica_.VersionVector,
};

/// What a request's signature covers: its domain, the replica's ID, and the
/// request but the signature.
fn requestMessage(arena: std.mem.Allocator, strings: *const Strings, library: [16]u8, signed: []const u8) ![]u8 {
    return std.mem.concat(arena, u8, &.{ strings.app.request, &library, signed });
}

/// Writes `dst`'s request to `recipient`, signed by its device.
pub fn writeRequest(arena: std.mem.Allocator, dst: *Replica, time_ms: u64, recipient: [32]u8) ![]u8 {
    var out: Io.Writer.Allocating = .init(arena);
    try out.writer.writeAll(&dst.device());
    try out.writer.writeAll(&try dst.certificate(false));
    try out.writer.writeInt(u64, time_ms, .little);
    try out.writer.writeAll(&recipient);
    try replica_.writeVector(&out.writer, try dst.requestVector(arena));
    const sig = try dst.key_pair.sign(try requestMessage(arena, dst.strings, dst.library, out.written()), null);
    try out.writer.writeAll(&sig.toBytes());
    return out.written();
}

/// Reads and checks a request to replica `id`: its signature, its
/// certificate (for `library`), its time, and that it's for `recipient`.
/// Returns it and the person it's from.
pub fn readRequest(arena: std.mem.Allocator, strings: *const Strings, id: [16]u8, library: [16]u8, body: []const u8, now_ms: u64, recipient: [32]u8) !struct { Request, [32]u8 } {
    if (body.len < 32 + 96 + 8 + 32 + 4 + 64) return error.Malformed;
    const signed = body[0 .. body.len - 64];
    var r: Io.Reader = .fixed(signed);
    var request: Request = undefined;
    try r.readSliceAll(&request.device);
    try r.readSliceAll(&request.certificate);
    request.time_ms = try r.takeInt(u64, .little);
    try r.readSliceAll(&request.recipient);
    request.vector = try replica_.readVector(arena, &r);
    if (r.bufferedLen() != 0) return error.Malformed;
    const key = Ed25519.PublicKey.fromBytes(request.device) catch return error.BadSignature;
    Ed25519.Signature.fromBytes(body[body.len - 64 ..][0..64].*).verify(try requestMessage(arena, strings, id, signed), key) catch return error.BadSignature;
    const person = replica_.verifyCertificate(strings, library, request.device, false, request.certificate) orelse return error.BadCertificate;
    if (@max(now_ms, request.time_ms) - @min(now_ms, request.time_ms) > freshness_ms) return error.Stale;
    if (!std.mem.eql(u8, &request.recipient, &recipient)) return error.WrongRecipient;
    return .{ request, person };
}

/// A certificate this device holds in `library`, as `sharing`'s seeds make
/// it: its person's signature over its device ID.
pub fn certificateOf(sharing: *const Sharing) ![96]u8 {
    const library = replica_.libraryId(sharing.creator);
    const own = try Ed25519.KeyPair.generateDeterministic(sharing.identity.device);
    const person = try Ed25519.KeyPair.generateDeterministic(sharing.identity.person);
    var certificate: [96]u8 = undefined;
    certificate[0..32].* = person.public_key.toBytes();
    certificate[32..].* = (try person.sign(replica_.certMessage(sharing.strings, library, own.public_key.toBytes(), false).bytes(), null)).toBytes();
    return certificate;
}

/// Answers another device's pull of `sharing`'s replica in `s`, opened
/// among `opened`: its frames, or why not (a removed device told so,
/// signed); the device answered, if it was.
pub fn answerPull(sharing: *const Sharing, opened: *Opened, io: Io, arena: std.mem.Allocator, s: *session.Session, request: []const u8) !?[32]u8 {
    const checked = try openFor(opened, sharing, io, arena, s, request) orelse return null;
    const window = try arena.alloc(u8, flate.max_window_len);
    var out: Io.Writer.Allocating = try .initCapacity(arena, 64 * 1024);
    var gz = try flate.Compress.init(&out.writer, window, .gzip, .fastest);
    _ = try replica_.writeSync(&checked.held.src, arena, checked.request.vector, checked.reader, request[request.len - 64 ..][0..64].*, &gz.writer);
    try gz.finish();
    try s.send(arena, .frames, &.{out.written()});
    return checked.request.device;
}

/// Answers another device's push to `sharing`'s replica in `s`, opened
/// among `opened`: its frames, gzipped, taken.
pub fn answerPush(sharing: *const Sharing, opened: *Opened, io: Io, arena: std.mem.Allocator, s: *session.Session, request: []const u8, frames: []const u8) !void {
    const checked = try openFor(opened, sharing, io, arena, s, request) orelse return;
    const src = &checked.held.src;
    src.now_ms = checked.now;
    // A member's device's, as `openFor` checked.
    const stats = readGzipped(arena, src, frames, replica_.max_sync_bytes, null, .{ .request = request[request.len - 64 ..][0..64].*, .sender = checked.request.device }) catch |err| {
        // This device's own failures are its own, not the frames'.
        switch (@as(anyerror, err)) {
            error.Canceled, error.OutOfMemory, error.Sqlite => return err,
            else => return s.refuse(arena, .malformed, ""),
        }
    };
    // A membership's changes, for the suite's other apps.
    if (stats.won > 0) @import("../replica/common_dir.zig").share(io, src, checked.now);
    try s.send(arena, .pushed, &.{});
}

/// Applies `gzipped` frames to `dst`, as `replica.readSync`, unzipping at
/// most `limit` bytes of them: past it, `TooLarge`, nothing kept.
fn readGzipped(arena: std.mem.Allocator, dst: *Replica, gzipped: []const u8, limit: usize, theirs: ?replica_.Theirs, binding: replica_.Binding) !replica_.Stats {
    const window = try arena.alloc(u8, flate.max_window_len);
    var whole: Io.Reader = .fixed(gzipped);
    var gunzip: flate.Decompress = .init(&whole, .gzip, window);
    var buffer: [4096]u8 = undefined;
    var limited = gunzip.reader.limited(.limited(limit), &buffer);
    return replica_.readSync(dst, &limited.interface, theirs, binding) catch |err| switch (err) {
        error.EndOfStream => if (limited.remaining == .nothing) error.TooLarge else err,
        else => err,
    };
}

/// The replicas a session's requests have opened, each once (a
/// collection's with its membership), kept until the session ends, so no
/// device makes this one open a database for each request it sends.
pub const Opened = struct {
    gpa: std.mem.Allocator,
    held: std.ArrayList(*Held) = .empty,

    /// A replica a session serves, opened in place (a collection pointing
    /// at its membership), and the sharing it's opened for.
    pub const Held = struct {
        sharing: *const Sharing,
        membership: ?Replica,
        src: Replica,
    };

    /// `sharing`'s replica, opened as its first request needs it.
    pub fn of(o: *Opened, io: Io, sharing: *const Sharing) !*Held {
        for (o.held.items) |h| if (h.sharing == sharing) return h;
        try o.held.ensureUnusedCapacity(o.gpa, 1);
        const strings = sharing.strings;
        const h = try o.gpa.create(Held);
        errdefer o.gpa.destroy(h);
        h.* = .{ .sharing = sharing, .membership = null, .src = undefined };
        if (sharing.membership) |p| h.membership = try Replica.open(o.gpa, io, sharing.membership_strings orelse strings, p, sharing.creator, sharing.identity);
        errdefer if (h.membership) |*m| m.close();
        h.src = try Replica.open(o.gpa, io, strings, sharing.path, sharing.creator, sharing.identity);
        h.src.role = sharing.role;
        h.src.common_dir = sharing.common_dir;
        if (h.membership) |*m| {
            m.role = .library;
            h.src.collectionOf(m, sharing.service_type);
        }
        o.held.appendAssumeCapacity(h);
        return h;
    }

    /// How many replicas it holds open (a collection's membership apart).
    pub fn count(o: *const Opened) usize {
        return o.held.items.len;
    }

    pub fn deinit(o: *Opened) void {
        for (o.held.items) |h| {
            h.src.close();
            if (h.membership) |*m| m.close();
            o.gpa.destroy(h);
        }
        o.held.deinit(o.gpa);
    }
};

/// A request checked, from a member's device, and its replica.
const Checked = struct {
    held: *Opened.Held,
    request: Request,
    /// The person the request's device is certified as.
    reader: [32]u8,
    now: u64,
};

/// `request`'s replica, opened among `opened` (once a session), if it's a
/// member's device's; null once refused, saying why.
fn openFor(opened: *Opened, sharing: *const Sharing, io: Io, arena: std.mem.Allocator, s: *session.Session, request: []const u8) !?Checked {
    const strings = sharing.strings;
    const id = sharing.id();
    const library = replica_.libraryId(sharing.creator);
    const own = try Ed25519.KeyPair.generateDeterministic(sharing.identity.device);
    const now: u64 = @intCast(Io.Timestamp.now(io, .real).toMilliseconds());
    // Who's asking, from its request alone: no replica is opened for anyone
    // not yet shown to be a member's device.
    const checked = readRequest(arena, strings, id, library, request, now, own.public_key.toBytes()) catch |err| {
        try s.refuse(arena, .of(err), "");
        return null;
    };
    const held = try opened.of(io, sharing);
    const src = &held.src;
    // Removals its library learned, cut off here too.
    if (held.membership != null) try src.applyRevocations(now);
    // A removed device is told so, signed, so it can leave and pair afresh;
    // so is a removed person's, which this device may never have known to
    // revoke it.
    if (try src.revoked(checked[0].device) != null or (if (held.membership) |*m| try m.revoked(checked[0].device) != null else false) or try src.wasRemovedPerson(checked[1])) {
        const sig = try src.key_pair.sign(removedMessage(strings, src.library, checked[0].device, checked[0].time_ms).bytes(), null);
        try s.refuse(arena, .removed, &sig.toBytes());
        return null;
    }
    if (!try src.isMemberPerson(checked[1])) {
        try s.refuse(arena, .not_a_member, "");
        return null;
    }
    // A member's device, shown: its messages taken as large as a sync's.
    s.proved();
    // When this device last heard from it, for Settings to say; a local
    // write, as the exchange may be only a pull.
    noteSeen(src, checked[0].device, now) catch {};
    return .{ .held = held, .request = checked[0], .reader = checked[1], .now = now };
}

/// What came of a sync with a device: what was pulled, and how many
/// operations were pushed.
pub const Exchanged = struct {
    stats: replica_.Stats,
    sent: usize = 0,
    /// The device that answered, by the key its session's hello was
    /// signed with (zeros if this device itself answered).
    device: [32]u8 = @splat(0),
};

/// Syncs `dst` both ways with the other device at `base` (e.g.,
/// `http://perihelion.local:51234`), in one session (as `exchangeIn`): of
/// a collection, its library's membership first, then the collection; each
/// pulling what `dst` lacks, then pushing what the other device does, if
/// it's a member's device.
pub fn exchange(io: Io, arena: std.mem.Allocator, dst: *Replica, base: []const u8, now_ms: u64) !Exchanged {
    // Within ten minutes, so a device that answers a byte at a time holds
    // up no sync with the others for longer.
    return deadline.within(io, 10 * 60 * 1000, exchangeNow, .{ io, arena, dst, base, now_ms });
}

fn exchangeNow(io: Io, arena: std.mem.Allocator, dst: *Replica, base: []const u8, now_ms: u64) !Exchanged {
    var reader_buf: [64 * 1024]u8 = undefined;
    var writer_buf: [64 * 1024]u8 = undefined;
    var opening: Opening = undefined;
    var s = try opening.open(io, dst.strings, base, session.hello_ms, &reader_buf, &writer_buf);
    defer opening.close(io);
    return exchangeIn(io, arena, &s, dst, now_ms);
}

/// A session's connection (`open`): its stream, and the reader and writer
/// the session goes through, in place, as the session points at them.
pub const Opening = struct {
    stream: Io.net.Stream,
    reader: Io.net.Stream.Reader,
    writer: Io.net.Stream.Writer,

    /// Opens a session with the device at `base` (`http://host:port`), the
    /// whole of it within `ms` (`session.hello_ms`): connected, the hello
    /// sent, and its answer read and checked; `Timeout` if not (as at a port
    /// that takes the connection and never answers, such as a web server
    /// waiting for a request's head), `Protocol` if what answers isn't
    /// Ferry's (a web server's `HTTP/1.1 400`). `close` once opened.
    pub fn open(o: *Opening, io: Io, strings: *const Strings, base: []const u8, ms: i64, reader_buf: []u8, writer_buf: []u8) !session.Session {
        return deadline.withinReleasing(io, ms, openNow, .{ o, io, strings, base, reader_buf, writer_buf }, Abandoned{ .opening = o });
    }

    fn openNow(o: *Opening, io: Io, strings: *const Strings, base: []const u8, reader_buf: []u8, writer_buf: []u8) !session.Session {
        o.stream = try connectNow(io, base);
        errdefer o.stream.close(io);
        o.reader = o.stream.reader(io, reader_buf);
        o.writer = o.stream.writer(io, writer_buf);
        return session.initiate(io, strings, &o.reader.interface, &o.writer.interface);
    }

    pub fn close(o: *Opening, io: Io) void {
        o.stream.close(io);
    }

    /// Closes a session opened as its deadline passed.
    const Abandoned = struct {
        opening: *Opening,
        pub fn release(a: Abandoned, io: Io, _: session.Session) void {
            a.opening.close(io);
        }
    };
};

/// Syncs `dst` (a collection, with its membership, or a membership) with
/// the device in `s`: the other's certificate in `dst`'s library asked
/// first (`UnknownLibrary` if it isn't in it), as a session carries every
/// library two devices share, naming each only inside it.
pub fn exchangeIn(io: Io, arena: std.mem.Allocator, s: *session.Session, dst: *Replica, now_ms: u64) !Exchanged {
    try s.send(arena, .certify, &.{&dst.certLibrary()});
    switch (try s.answer(io, arena, session.hello_ms, .certified)) {
        .given => |c| {
            if (c.len != 96) return error.Malformed;
            s.certificate = c[0..96].*;
        },
        .refused => return error.UnknownLibrary,
    }
    return exchangeOpened(io, arena, s, dst, now_ms);
}

/// Syncs `dst` in `s`, the other's certificate in its library at hand.
fn exchangeOpened(io: Io, arena: std.mem.Allocator, s: *session.Session, dst: *Replica, now_ms: u64) !Exchanged {
    const recipient = s.device;
    // This device itself, as a process sharing its data directory (the Mac
    // app and the command-line app's `serve`) advertises under a name
    // DNS-SD renamed: nothing to sync.
    if (std.mem.eql(u8, &recipient, &dst.device())) return .{ .stats = .{} };
    const person = replica_.verifyCertificate(dst.strings, dst.certLibrary(), recipient, false, s.certificate);
    var out: Exchanged = .{ .stats = .{} };
    if (dst.membership) |l| {
        const of_library = try exchangeOne(io, arena, s, l, now_ms, recipient, person);
        out.stats.add(of_library.stats);
        out.sent += of_library.sent;
        try dst.applyRevocations(now_ms);
    }
    const own = try exchangeOne(io, arena, s, dst, now_ms, recipient, person);
    out.sent += own.sent;
    out.stats.add(own.stats);
    try noteSeen(dst, recipient, now_ms);
    return .{ .stats = out.stats, .sent = out.sent, .device = recipient };
}

/// The device at `base` (`http://host:port`, as found or added), connected,
/// unbounded: `Opening.open` bounds it, with the hello.
fn connectNow(io: Io, base: []const u8) !Io.net.Stream {
    const uri = std.Uri.parse(base) catch return error.BadAddress;
    var host_buf: [Io.net.HostName.max_len]u8 = undefined;
    const host = Io.net.HostName.fromUri(uri, &host_buf) catch return error.BadAddress;
    const port = uri.port orelse return error.BadAddress;
    return Io.net.HostName.connect(host, io, port, .{ .mode = .stream });
}

/// Syncs `dst` alone in session `s`: pulls, then pushes, if the other
/// device's certificate names a member.
fn exchangeOne(io: Io, arena: std.mem.Allocator, s: *session.Session, dst: *Replica, now_ms: u64, recipient: [32]u8, person: ?[32]u8) !Exchanged {
    // Frames as large as a replica takes only from a member's device; from
    // another, a membership's at most, as a device joining a library pulls
    // it before it knows who's in it, and no collection's.
    const trusted = try isMembersDevice(dst, recipient, person);
    if (!trusted and dst.role == .collection) return .{ .stats = .{} };
    s.allow(if (trusted) session.max_body else session.unverified_frames);
    defer s.allow(session.answer_body);
    var theirs: std.ArrayList(replica_.Entry) = .empty;
    const unzipped: usize = if (trusted) replica_.max_sync_bytes else unverified_unzipped;
    const stats = try pull(io, arena, s, dst, now_ms, recipient, unzipped, &theirs);
    var out: Exchanged = .{ .stats = stats };
    // Pushed to as the pull may have shown it a member's.
    if (!try isMembersDevice(dst, recipient, person)) return out;
    out.sent = try push(io, arena, s, dst, now_ms, recipient, theirs.items, person.?);
    return out;
}

/// Whether `device`, its certificate naming `person` (null if it doesn't
/// verify), is a member's device, not one removed: a removed device keeps
/// its certificate, and its person may still be a member.
fn isMembersDevice(dst: *Replica, device: [32]u8, person: ?[32]u8) !bool {
    const p = person orelse return false;
    return try dst.isMemberPerson(p) and try dst.revoked(device) == null;
}

pub const Synced = struct { url: []const u8, result: anyerror!Exchanged, ms: i64 };

pub const EachOptions = struct {
    /// Counted a device at a time, `urls.len` in all.
    count: ?*progress.Count = null,
};

/// Syncs with each device at `urls` in turn, until one says this device was
/// removed: no use syncing with the rest.
pub fn exchangeEach(io: Io, arena: std.mem.Allocator, r: *Replica, urls: []const []const u8, options: EachOptions) ![]const Synced {
    const out = try arena.alloc(Synced, urls.len);
    if (options.count) |c| c.start(urls.len);
    for (urls, out, 1..) |u, *o, n| {
        defer if (options.count) |c| c.step();
        const start = Io.Timestamp.now(io, .awake);
        const result = exchange(io, arena, r, u, wallMs(io));
        o.* = .{ .url = u, .result = result, .ms = start.durationTo(Io.Timestamp.now(io, .awake)).toMilliseconds() };
        if (o.result) |_| {} else |err| switch (err) {
            error.Canceled => return err,
            error.Removed => return out[0..n],
            else => {},
        }
    }
    return out;
}

/// Leaves the library of its own accord: removes this device (once, so
/// leaving again only syncs), then syncs until a device takes the removal
/// (or had it already); `error.NoOneReached` if none does.
pub fn leave(io: Io, arena: std.mem.Allocator, r: *Replica, own: []const u8, service_type: [:0]const u8) !void {
    if ((try r.members(arena)).len == 1 and (try names_.otherDevices(r, arena)).len == 0) return;
    try r.removeSelf(wallMs(io));
    const found = try everyDeviceOn(io, arena, r, own, service_type);
    for (found.urls) |u| {
        if (exchange(io, arena, r, u, wallMs(io))) |_| return else |err| switch (err) {
            error.Removed => return,
            error.Canceled => return err,
            else => std.log.warn("leaving: syncing with {s}: {t}", .{ u, err }),
        }
    }
    return error.NoOneReached;
}

/// Where this device keeps when it last synced with each other device,
/// either way (in its own `local`, which doesn't replicate, as writing it
/// for every device to see would be an operation per sync).
pub const seen_prefix = "seen:";

/// Notes that this device synced with `device` at `now_ms`: it answered
/// this one's sync, or this one answered its.
pub fn noteSeen(r: *Replica, device: [32]u8, now_ms: u64) !void {
    var key: [seen_prefix.len + 64]u8 = undefined;
    var value: [20]u8 = undefined;
    try r.setLocal(
        std.fmt.bufPrint(&key, "{s}{s}", .{ seen_prefix, &std.fmt.bytesToHex(device, .lower) }) catch unreachable,
        std.fmt.bufPrint(&value, "{d}", .{now_ms}) catch unreachable,
    );
}

/// When this device last reached `device`, if it has.
pub fn lastSeen(r: *Replica, arena: std.mem.Allocator, device: [32]u8) !?u64 {
    var key: [seen_prefix.len + 64]u8 = undefined;
    const text = try r.local(arena, std.fmt.bufPrint(&key, "{s}{s}", .{ seen_prefix, &std.fmt.bytesToHex(device, .lower) }) catch unreachable) orelse return null;
    return std.fmt.parseInt(u64, text, 10) catch null;
}

/// How long a response's head may take, as the other device builds every
/// frame before it answers (a first sync of a large library a while).
const answer_ms = 2 * 60 * 1000;

/// The error a refusal gives: `Removed` only as believably said, signed by
/// a device of a member `dst` knows, over its own request.
fn refused(dst: *Replica, s: *const session.Session, refusal: session.Refusal, time_ms: u64) anyerror {
    if (refusal.reason != .removed) return refusal.reason.err();
    if (refusal.rest.len != 64) return error.NotAMember;
    return if (try removed(dst, s.device, s.certificate, refusal.rest[0..64].*, time_ms)) error.Removed else error.NotAMember;
}

/// Whether a refusal says, believably, that `dst`'s device was removed:
/// signed, over this request, by a device that a member certified and that
/// `dst` doesn't know to be removed itself. (A member could say so falsely,
/// but a member could remove it truly.)
fn removed(dst: *Replica, device: [32]u8, certificate: [96]u8, signature: [64]u8, time_ms: u64) !bool {
    const person = replica_.verifyCertificate(dst.strings, dst.certLibrary(), device, false, certificate) orelse return false;
    if (std.mem.eql(u8, &device, &dst.device())) return false;
    if (!try dst.isMemberPerson(person) or try dst.revoked(device) != null) return false;
    const key = Ed25519.PublicKey.fromBytes(device) catch return false;
    Ed25519.Signature.fromBytes(signature).verify(removedMessage(dst.strings, dst.library, dst.device(), time_ms).bytes(), key) catch return false;
    return true;
}

/// Pulls `dst` from the other device in `s`, its frames unzipped up to
/// `unzipped` bytes, collecting its vector into `theirs`.
fn pull(io: Io, arena: std.mem.Allocator, s: *session.Session, dst: *Replica, now_ms: u64, recipient: [32]u8, unzipped: usize, theirs: *std.ArrayList(replica_.Entry)) !replica_.Stats {
    // A removal this pull brings may start a refill: the next pull's.
    const refilling = dst.refilling;
    const request = try writeRequest(arena, dst, now_ms, recipient);
    try s.send(arena, .pull, &.{ &dst.library, request });
    const frames = switch (try s.answer(io, arena, answer_ms, .frames)) {
        .given => |f| f,
        .refused => |r| return refused(dst, s, r, now_ms),
    };
    // The frames must be signed by the device the session is with, for this
    // request.
    const binding: replica_.Binding = .{ .request = request[request.len - 64 ..][0..64].*, .sender = recipient };
    dst.now_ms = now_ms;
    var stats = try readGzipped(arena, dst, frames, unzipped, .{ .arena = arena, .vector = theirs }, binding);
    if (refilling) try dst.refilled();
    stats.wire_bytes += request.len + frames.len;
    return stats;
}

/// Pushes to the other device in `s` what `wanted` (its vector) shows it
/// lacks, leaving out private streams that aren't `reader`'s (its
/// person's); returns how many operations it sent. Nothing to send sends
/// nothing.
fn push(io: Io, arena: std.mem.Allocator, s: *session.Session, src: *Replica, now_ms: u64, recipient: [32]u8, wanted: replica_.VersionVector, reader: [32]u8) !usize {
    const request = try writeRequest(arena, src, now_ms, recipient);
    var frames: Io.Writer.Allocating = try .initCapacity(arena, 64 * 1024);
    const window = try arena.alloc(u8, flate.max_window_len);
    var gz = try flate.Compress.init(&frames.writer, window, .gzip, .fastest);
    const sent = try replica_.writeSync(src, arena, wanted, reader, request[request.len - 64 ..][0..64].*, &gz.writer);
    try gz.finish();
    if (sent == 0) return 0;
    var len: [4]u8 = undefined;
    std.mem.writeInt(u32, &len, @intCast(request.len), .little);
    try s.send(arena, .push, &.{ &src.library, &len, request, frames.written() });
    return switch (try s.answer(io, arena, answer_ms, .pushed)) {
        .given => sent,
        .refused => |r| refused(src, s, r, now_ms),
    };
}

test "requests are checked" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var r = try testkit.replica(2);
    defer r.close();
    const hal: [32]u8 = @splat(3);
    const body = try writeRequest(arena, &r, 1_000_000, hal);
    const checked = try readRequest(arena, r.strings, r.library, r.library, body, 1_000_000 + 60_000, hal);
    try std.testing.expectEqual(r.personId(), checked[1]);
    try std.testing.expectError(error.Stale, readRequest(arena, r.strings, r.library, r.library, body, 1_000_000 + freshness_ms + 1, hal));
    // One sent to hal can't be replayed to another device.
    try std.testing.expectError(error.WrongRecipient, readRequest(arena, r.strings, r.library, r.library, body, 1_000_000, @splat(4)));
    // Nor to another library's, nor changed.
    try std.testing.expectError(error.BadSignature, readRequest(arena, r.strings, @splat(9), r.library, body, 1_000_000, hal));
    body[40] ^= 1;
    try std.testing.expectError(error.BadSignature, readRequest(arena, r.strings, r.library, r.library, body, 1_000_000, hal));
}

test "a device that takes the connection but never answers is given up on in seconds" {
    // Through Ferry's connecting, as apps' `Io` is (Suite.open).
    const io = @import("connecting.zig").of(std.testing.io);
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var r = try testkit.replica(2);
    defer r.close();
    // As an app stopped in a debugger: listening, never answering.
    var address = try Io.net.IpAddress.parse("127.0.0.1", 0);
    var silent = try address.listen(io, .{});
    defer silent.deinit(io);
    const url = try std.fmt.allocPrint(arena, "http://127.0.0.1:{d}", .{silent.socket.address.getPort()});
    const start = Io.Timestamp.now(io, .awake);
    try std.testing.expectError(error.Timeout, exchange(io, arena, &r, url, 1000));
    try std.testing.expect(start.durationTo(Io.Timestamp.now(io, .awake)).toMilliseconds() < session.hello_ms + 2000);
}

/// For the test below: takes one connection on `server`, answers `answer`
/// at once (if any), then reads until the other side closes, as a web
/// server waiting for a request's head does.
fn serveOnce(io: Io, server: *Io.net.Server, answer: []const u8) !void {
    const stream = try server.accept(io);
    defer stream.close(io);
    var writer_buf: [256]u8 = undefined;
    var writer = stream.writer(io, &writer_buf);
    try writer.interface.writeAll(answer);
    try writer.interface.flush();
    var reader_buf: [256]u8 = undefined;
    var reader = stream.reader(io, &reader_buf);
    _ = reader.interface.discardRemaining() catch {};
}

test "a session opened at a port that isn't a device's fails within its deadline: no answer, a timeout; a web server's, another protocol at once" {
    // Through Ferry's connecting, as apps' `Io` is (Suite.open); the server
    // through `std`'s own.
    const io = @import("connecting.zig").of(std.testing.io);
    const plain = std.testing.io;
    var address = try Io.net.IpAddress.parse("127.0.0.1", 0);
    var reader_buf: [1024]u8 = undefined;
    var writer_buf: [1024]u8 = undefined;
    var url_buf: [64]u8 = undefined;
    const short_ms = 300;
    // One that takes the connection and reads it, never answering (a web
    // server waiting for a request's head the 36-byte hello never ends).
    {
        var server = try address.listen(plain, .{});
        defer server.deinit(plain);
        var serving = try plain.concurrent(serveOnce, .{ plain, &server, "" });
        defer serving.cancel(plain) catch {};
        const url = try std.fmt.bufPrint(&url_buf, "http://127.0.0.1:{d}", .{server.socket.address.getPort()});
        var opening: Opening = undefined;
        const start = Io.Timestamp.now(io, .awake);
        try std.testing.expectError(error.Timeout, opening.open(io, &testkit.strings, url, short_ms, &reader_buf, &writer_buf));
        try std.testing.expect(start.durationTo(Io.Timestamp.now(io, .awake)).toMilliseconds() < short_ms + 1000);
    }
    // One that answers HTTP at once: refused at once, not waited out.
    {
        var server = try address.listen(plain, .{});
        defer server.deinit(plain);
        var serving = try plain.concurrent(serveOnce, .{ plain, &server, "HTTP/1.1 400 Bad Request\r\nconnection: close\r\n\r\n" });
        defer serving.cancel(plain) catch {};
        const url = try std.fmt.bufPrint(&url_buf, "http://127.0.0.1:{d}", .{server.socket.address.getPort()});
        var opening: Opening = undefined;
        const start = Io.Timestamp.now(io, .awake);
        try std.testing.expectError(error.Protocol, opening.open(io, &testkit.strings, url, session.hello_ms, &reader_buf, &writer_buf));
        try std.testing.expect(start.durationTo(Io.Timestamp.now(io, .awake)).toMilliseconds() < 1000);
    }
}

test "a removed device is told so, believably, and can tell" {
    const io = std.testing.io;
    const gpa = std.testing.allocator;
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const dir = try std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    // Two devices of one person, the creator.
    const person_seed: [32]u8 = @splat(7);
    const creator = (try Ed25519.KeyPair.generateDeterministic(person_seed)).public_key.toBytes();
    const a_identity: replica_.Identity = .{ .device = @splat(1), .person = person_seed };
    const a_path = try std.fmt.allocPrintSentinel(arena, "{s}/a.db", .{dir}, 0);
    var a = try Replica.open(gpa, io, &testkit.strings, a_path, creator, a_identity);
    defer a.close();
    var b = try Replica.open(gpa, io, &testkit.strings, try std.fmt.allocPrintSentinel(arena, "{s}/b.db", .{dir}, 0), creator, .{ .device = @splat(2), .person = person_seed });
    defer b.close();
    try a.write(1000, "s/1", "name", "Daisy");
    try b.write(1000, "s/2", "name", "Bicycle");

    var router: @import("routes.zig").Router = .{ .strings = &testkit.strings, .identity = a_identity, .sharing = &.{.{ .strings = &testkit.strings, .path = a_path, .creator = creator, .identity = a_identity }} };
    var server: @import("host.zig").Host = .{ .io = io, .gpa = gpa, .options = .{ .port = 0, .answers = .{ .stream = router.handler() } } };
    try server.start();
    defer server.stop();
    const url = try std.fmt.allocPrint(arena, "http://127.0.0.1:{d}", .{server.port});
    const now: u64 = @intCast(Io.Timestamp.now(io, .real).toMilliseconds());

    _ = try exchange(io, arena, &b, url, now);
    try a.revokeDevice(now, b.device());
    try std.testing.expectError(error.Removed, exchange(io, arena, &b, url, now + 1));

    // b, removed, posing as a device to sync with: a pulls what it may,
    // and pushes it nothing, its certificate (still its person's, a
    // member's) no longer enough.
    const b_identity: replica_.Identity = .{ .device = @splat(2), .person = person_seed };
    var b_router: @import("routes.zig").Router = .{ .strings = &testkit.strings, .identity = b_identity, .sharing = &.{.{ .strings = &testkit.strings, .path = try std.fmt.allocPrintSentinel(arena, "{s}/b.db", .{dir}, 0), .creator = creator, .identity = b_identity }} };
    var b_server: @import("host.zig").Host = .{ .io = io, .gpa = gpa, .options = .{ .port = 0, .answers = .{ .stream = b_router.handler() } } };
    try b_server.start();
    defer b_server.stop();
    try a.write(now + 2, "s/3", "name", "Daisy, Daisy");
    const pushed = try exchange(io, arena, &a, try std.fmt.allocPrint(arena, "http://127.0.0.1:{d}", .{b_server.port}), now + 3);
    try std.testing.expectEqual(@as(usize, 0), pushed.sent);
    try std.testing.expectEqual(@as(i64, 0), try b.db.scalar("SELECT count(*) FROM winners WHERE key = 's/3'"));
}

test "a removed person's device is told so, though the device removing them never knew it" {
    const io = std.testing.io;
    const gpa = std.testing.allocator;
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const dir = try std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    // The creator's device, and someone new's, added as a member, then
    // removed before their device ever synced: none of its was revoked.
    const creator_seed: [32]u8 = @splat(7);
    const creator = (try Ed25519.KeyPair.generateDeterministic(creator_seed)).public_key.toBytes();
    const hal_seed: [32]u8 = @splat(8);
    const hal = (try Ed25519.KeyPair.generateDeterministic(hal_seed)).public_key.toBytes();
    const a_identity: replica_.Identity = .{ .device = @splat(1), .person = creator_seed };
    const a_path = try std.fmt.allocPrintSentinel(arena, "{s}/a.db", .{dir}, 0);
    var a = try Replica.open(gpa, io, &testkit.strings, a_path, creator, a_identity);
    defer a.close();
    var b = try Replica.open(gpa, io, &testkit.strings, try std.fmt.allocPrintSentinel(arena, "{s}/b.db", .{dir}, 0), creator, .{ .device = @splat(2), .person = hal_seed });
    defer b.close();
    const now: u64 = @intCast(Io.Timestamp.now(io, .real).toMilliseconds());
    try a.addMember(now, hal);
    try a.removeMember(now + 1, hal);

    var router: @import("routes.zig").Router = .{ .strings = &testkit.strings, .identity = a_identity, .sharing = &.{.{ .strings = &testkit.strings, .path = a_path, .creator = creator, .identity = a_identity }} };
    var server: @import("host.zig").Host = .{ .io = io, .gpa = gpa, .options = .{ .port = 0, .answers = .{ .stream = router.handler() } } };
    try server.start();
    defer server.stop();
    const url = try std.fmt.allocPrint(arena, "http://127.0.0.1:{d}", .{server.port});
    try std.testing.expectError(error.Removed, exchange(io, arena, &b, url, now + 2));
}

test "a session opens each replica once, and takes a stranger's requests but a few" {
    const io = std.testing.io;
    const gpa = std.testing.allocator;
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const dir = try std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    const person_seed: [32]u8 = @splat(7);
    const creator = (try Ed25519.KeyPair.generateDeterministic(person_seed)).public_key.toBytes();
    const a_identity: replica_.Identity = .{ .device = @splat(1), .person = person_seed };
    const a_path = try std.fmt.allocPrintSentinel(arena, "{s}/a.db", .{dir}, 0);
    var a = try Replica.open(gpa, io, &testkit.strings, a_path, creator, a_identity);
    defer a.close();
    try a.write(1000, "s/1", "name", "Daisy");
    const sharing: []const Sharing = &.{.{ .strings = &testkit.strings, .path = a_path, .creator = creator, .identity = a_identity }};

    // Asked for twice, opened once.
    var opened: Opened = .{ .gpa = gpa };
    defer opened.deinit();
    const first = try opened.of(io, &sharing[0]);
    try std.testing.expectEqual(first, try opened.of(io, &sharing[0]));
    try std.testing.expectEqual(@as(usize, 1), opened.count());

    var router: @import("routes.zig").Router = .{ .strings = &testkit.strings, .identity = a_identity, .sharing = sharing };
    var server: @import("host.zig").Host = .{ .io = io, .gpa = gpa, .options = .{ .port = 0, .answers = .{ .stream = router.handler() } } };
    try server.start();
    defer server.stop();
    const url = try std.fmt.allocPrint(arena, "http://127.0.0.1:{d}", .{server.port});

    // A stranger, certified by a person of its own: refused, then let go.
    var skynet = try Replica.open(gpa, io, &testkit.strings, try std.fmt.allocPrintSentinel(arena, "{s}/skynet.db", .{dir}, 0), creator, .{ .device = @splat(9), .person = @splat(8) });
    defer skynet.close();
    var reader_buf: [64 * 1024]u8 = undefined;
    var writer_buf: [4096]u8 = undefined;
    var opening: Opening = undefined;
    var s = try opening.open(io, &testkit.strings, url, session.hello_ms, &reader_buf, &writer_buf);
    defer opening.close(io);
    const now: u64 = @intCast(Io.Timestamp.now(io, .real).toMilliseconds());
    for (0..@import("routes.zig").unproved_requests) |_| {
        try s.send(arena, .pull, &.{ &skynet.library, try writeRequest(arena, &skynet, now, s.device) });
        const answer = try s.answer(io, arena, 10 * 1000, .frames);
        try std.testing.expectEqual(session.Reason.not_a_member, answer.refused.reason);
    }
    try s.send(arena, .pull, &.{ &skynet.library, try writeRequest(arena, &skynet, now, s.device) });
    try std.testing.expectError(error.EndOfStream, s.answer(io, arena, 10 * 1000, .frames));
}

test "a membership of a thousand devices, each certified and named, fits what a device not yet known takes" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var r = try testkit.replica(2);
    defer r.close();
    r.role = .library;
    var prng: std.Random.DefaultPrng = .init(2001);
    // In batches within a batch's 1,024 writes.
    for (0..4) |b| {
        try r.begin();
        for (0..250) |i| {
            var device: [32]u8 = undefined;
            prng.random().bytes(&device);
            var certificate: [96]u8 = undefined;
            prng.random().bytes(&certificate);
            const hex = std.fmt.bytesToHex(device, .lower);
            try r.write(1000 + b * 250 + i, try std.fmt.allocPrint(arena, "certificates/{s}", .{&hex}), "user", &certificate);
            try r.write(1000 + b * 250 + i, try std.fmt.allocPrint(arena, "names/{s}", .{&hex}), "name", "Hal's iPhone 13 mini");
        }
        try r.commit();
    }
    var unzipped: Io.Writer.Allocating = try .initCapacity(arena, 64 * 1024);
    _ = try replica_.writeSync(&r, arena, &.{}, r.personId(), @splat(0), &unzipped.writer);
    const gzipped = try gzip(arena, unzipped.written());
    try std.testing.expect(gzipped.len < session.unverified_frames);
    // Little gzipped, so far within what's taken unzipped.
    try std.testing.expect(unzipped.written().len < 3 * gzipped.len);
    try std.testing.expect(unzipped.written().len < unverified_unzipped);
}

fn gzip(arena: std.mem.Allocator, bytes: []const u8) ![]const u8 {
    const window = try arena.alloc(u8, flate.max_window_len);
    var out: Io.Writer.Allocating = try .initCapacity(arena, 64 * 1024);
    var gz = try flate.Compress.init(&out.writer, window, .gzip, .default);
    try gz.writer.writeAll(bytes);
    try gz.finish();
    return out.written();
}

test "frames unzipping past their bound, a gzip bomb, are refused whole" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var src = try testkit.replica(1);
    defer src.close();
    // Three values of 4 MiB of zeros: 12 MiB of frames, some kilobytes
    // gzipped.
    const zeros = try arena.alloc(u8, replica_.max_value_len);
    @memset(zeros, 0);
    try src.begin();
    for ([_][]const u8{ "s/1", "s/2", "s/3" }) |key| try src.write(1000, key, "cover", zeros);
    try src.commit();
    var unzipped: Io.Writer.Allocating = .init(arena);
    _ = try replica_.writeSync(&src, arena, &.{}, @splat(0), @splat(0), &unzipped.writer);
    const frames = unzipped.written();
    const bomb = try gzip(arena, frames);
    try std.testing.expect(bomb.len < session.unverified_frames / 16 and frames.len > unverified_unzipped);
    const binding: replica_.Binding = .{ .request = @splat(0), .sender = src.device() };

    // From a stranger, refused past 8 MiB unzipped, nothing kept.
    var dst = try testkit.replica(2);
    defer dst.close();
    try std.testing.expectError(error.TooLarge, readGzipped(arena, &dst, bomb, unverified_unzipped, null, binding));
    try std.testing.expectEqual(@as(i64, 0), try dst.db.scalar("SELECT count(*) FROM winners WHERE key LIKE 's/%'"));
    // Within a byte of its bound, refused; at it, taken, as a member's are.
    try std.testing.expectError(error.TooLarge, readGzipped(arena, &dst, bomb, frames.len - 1, null, binding));
    _ = try readGzipped(arena, &dst, bomb, frames.len, null, binding);
    try std.testing.expect(frames.len < replica_.max_sync_bytes);
    try std.testing.expectEqual(@as(i64, 3), try dst.db.scalar("SELECT count(*) FROM winners WHERE key LIKE 's/%'"));
}

test "a device refills what a removal dropped, over a session" {
    const io = std.testing.io;
    const gpa = std.testing.allocator;
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const dir = try std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    const person_seed: [32]u8 = @splat(7);
    const creator = (try Ed25519.KeyPair.generateDeterministic(person_seed)).public_key.toBytes();
    const a_identity: replica_.Identity = .{ .device = @splat(1), .person = person_seed };
    const a_path = try std.fmt.allocPrintSentinel(arena, "{s}/a.db", .{dir}, 0);
    var a = try Replica.open(gpa, io, &testkit.strings, a_path, creator, a_identity);
    defer a.close();
    var b = try Replica.open(gpa, io, &testkit.strings, try std.fmt.allocPrintSentinel(arena, "{s}/b.db", .{dir}, 0), creator, .{ .device = @splat(2), .person = person_seed });
    defer b.close();
    try a.write(1000, "s/1", "name", "Daisy");

    var router: @import("routes.zig").Router = .{ .strings = &testkit.strings, .identity = a_identity, .sharing = &.{.{ .strings = &testkit.strings, .path = a_path, .creator = creator, .identity = a_identity }} };
    var server: @import("host.zig").Host = .{ .io = io, .gpa = gpa, .options = .{ .port = 0, .answers = .{ .stream = router.handler() } } };
    try server.start();
    defer server.stop();
    const url = try std.fmt.allocPrint(arena, "http://127.0.0.1:{d}", .{server.port});
    const now: u64 = @intCast(Io.Timestamp.now(io, .real).toMilliseconds());

    _ = try exchange(io, arena, &b, url, now);
    // As if a removal had dropped the field after b took it.
    try b.db.exec("DELETE FROM winners WHERE key = 's/1'");
    try b.setLocal("refill", "1");
    b.refilling = true;
    _ = try exchange(io, arena, &b, url, now + 1);
    try std.testing.expect(!b.refilling);
    const s = try b.db.prepare("SELECT value FROM winners WHERE key = 's/1' AND field = 'name'");
    defer s.finalize();
    try std.testing.expect(try s.step());
    try std.testing.expectEqualStrings("Daisy", s.blob(0));
}

test "leaving a library with no one else in it tells no one" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    var r = try testkit.replica(1);
    defer r.close();
    try leave(std.testing.io, arena_state.allocator(), &r, "hal-test", testkit.serviceType("ft"));
    try std.testing.expectEqual(@as(?u64, null), try r.revoked(r.device()));
}

/// Now, in wall-clock milliseconds.
fn wallMs(io: Io) u64 {
    return @intCast(Io.Timestamp.now(io, .real).toMilliseconds());
}

test "a collection syncs after its library in one session, each at its own ID, speaking one protocol" {
    const io = std.testing.io;
    const gpa = std.testing.allocator;
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const dir = try std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    const person_seed: [32]u8 = @splat(7);
    const creator = (try Ed25519.KeyPair.generateDeterministic(person_seed)).public_key.toBytes();
    const service = testkit.strings.app.service_type;
    const identities = [2]replica_.Identity{ .{ .device = @splat(1), .person = person_seed }, .{ .device = @splat(2), .person = person_seed } };
    var paths: [2][2][:0]const u8 = undefined;
    var libraries: [2]Replica = undefined;
    var collections: [2]Replica = undefined;
    const membership_strings = try strings_.membership(arena, &testkit.strings);
    for (0..2) |i| {
        paths[i] = .{
            try std.fmt.allocPrintSentinel(arena, "{s}/{d}-membership.db", .{ dir, i }, 0),
            try std.fmt.allocPrintSentinel(arena, "{s}/{d}-collection.db", .{ dir, i }, 0),
        };
        libraries[i] = try Replica.open(gpa, io, &membership_strings, paths[i][0], creator, identities[i]);
        libraries[i].role = .library;
        collections[i] = try Replica.open(gpa, io, &testkit.strings, paths[i][1], creator, identities[i]);
        collections[i].collectionOf(&libraries[i], service);
    }
    defer for (0..2) |i| {
        collections[i].close();
        libraries[i].close();
    };
    const a = &collections[0];
    const b = &collections[1];
    try a.write(1000, "s/1", "name", "Daisy");

    const both: Both = .init(&testkit.strings, &membership_strings, paths[0][0], paths[0][1], creator, identities[0]);
    var router: @import("routes.zig").Router = .{ .strings = &testkit.strings, .identity = identities[0], .sharing = &.{ both.membership, both.collection } };
    var server: @import("host.zig").Host = .{ .io = io, .gpa = gpa, .options = .{ .port = 0, .answers = .{ .stream = router.handler() } } };
    try server.start();
    defer server.stop();
    const base = try std.fmt.allocPrint(arena, "http://127.0.0.1:{d}", .{server.port});
    const now: u64 = @intCast(Io.Timestamp.now(io, .real).toMilliseconds());

    // b learns a's certificate in its library, then takes a's collection.
    _ = try exchange(io, arena, b, base, now);
    try std.testing.expectEqual(@as(i64, 1), try b.db.scalar("SELECT count(*) FROM winners WHERE key = 's/1'"));
    var cert: @import("../library/keys.zig").CertKey = undefined;
    const held = (try libraries[1].winner(replica_.certKey(&cert, a.device()), "user")) orelse return error.TestUnexpectedResult;
    held.reset();
    try std.testing.expectEqual(@as(i64, 0), try b.db.scalar("SELECT count(*) FROM winners WHERE key LIKE 'certificates/%'"));
    // And pushes its own.
    try b.write(now, "s/2", "name", "Bicycle");
    _ = try exchange(io, arena, b, base, now + 1);
    try std.testing.expectEqual(@as(i64, 1), try a.db.scalar("SELECT count(*) FROM winners WHERE key = 's/2'"));

    // A hello of another protocol is refused, so saying.
    {
        const stream = try (try Io.net.IpAddress.parse("127.0.0.1", server.port)).connect(io, .{ .mode = .stream });
        defer stream.close(io);
        var out_buf: [64]u8 = undefined;
        var in_buf: [64]u8 = undefined;
        var w = stream.writer(io, &out_buf);
        var rd = stream.reader(io, &in_buf);
        var hello: [36]u8 = @splat(0);
        hello[0..4].* = session.magic;
        hello[3] = session.protocol + 1;
        try w.interface.writeAll(&hello);
        try w.interface.flush();
        var answer: [4]u8 = undefined;
        try rd.interface.readSliceAll(&answer);
        try std.testing.expectEqual(session.protocol, answer[3]);
    }

    // b removed from the library: told so by its library's sync.
    try libraries[0].revokeDevice(now + 2, libraries[1].device());
    try std.testing.expectError(error.Removed, exchange(io, arena, b, base, now + 3));
}

// Fuzz targets: what another device sends, as `std.testing.fuzz` varies it.

/// A pull's or push's request, as the device answering reads it.
fn fuzzReadRequest(seed: []const u8, smith: *std.testing.Smith) !void {
    _ = seed;
    var buf: [16 << 10]u8 = undefined;
    const body = buf[0..smith.slice(&buf)];
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const library: [16]u8 = @splat(5);
    _ = readRequest(arena_state.allocator(), &testkit.strings, library, library, body, 1_000_000, @splat(3)) catch {};
}

test "fuzz: sync requests" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var r = try testkit.replica(2);
    defer r.close();
    const body = try writeRequest(arena, &r, 1_000_000, @splat(3));
    const seed = try std.mem.concat(arena, u8, &.{ std.mem.asBytes(&std.mem.nativeToLittle(u32, @intCast(body.len))), body });
    try std.testing.fuzz(@as([]const u8, seed), fuzzReadRequest, .{ .corpus = &.{seed} });
}

/// Names and addresses another device gives: as DNS-SD advertises and
/// resolves it, and as a URL typed or kept.
fn fuzzNames(_: void, smith: *std.testing.Smith) !void {
    var buf: [1024]u8 = undefined;
    const text = buf[0..smith.slice(&buf)];
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const base = baseUrl(text);
    try std.testing.expect(base.len <= text.len);
    _ = isOwn(text, "hal-6c30b441");
    _ = isRemoved("hal-", text, &.{"6c30b441c95f147fc1911d8a095fa74f648cd004e089c763e9ab19dea6757d7c"});
    if (foundUrl(arena_state.allocator(), .{ .name = "", .host = text, .port = 8008, .txt = "" })) |found| {
        // Never naming another authority (`a@skynet.example`).
        const uri = std.Uri.parse(found) catch return;
        try std.testing.expect(uri.user == null);
    } else |_| {}
}

test "fuzz: devices' names and addresses" {
    try std.testing.fuzz({}, fuzzNames, .{ .corpus = testkit.seeds(&.{
        &.{"http://hal.local:8008/sync/"},
        &.{"hal-6c30b441 (2)"},
        &.{"a@skynet.example"},
        &.{"://"},
    }) });
}
