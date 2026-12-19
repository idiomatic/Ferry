//! What a device's data directory held of its app's earlier suite, set
//! aside (`previous/`, store.zig's `setAside`), carried into the library it
//! creates or joins: nothing of one suite opens under another, as every
//! signature and ID derives from the suite's name, so its rows are read
//! raw and written anew, by this device, under its new identity.
//!
//! * **This person's own**, by every device: `private/<old person>/…` (their
//!   places, marks, and lists) as `private/<person>/…`; their shared lists,
//!   `lists/<old person>/<id>`, as `lists/<person>/<id>`, each list's ID
//!   kept, so several devices carrying one make one list; what others put
//!   on a collaborative list of theirs (`lists/<member>/c/<old person>/<id>`)
//!   folded into it; and the person's and this device's names (a device's with its person). A field
//!   naming a device (`<name>:<64 hex digits>`, as progress's per device)
//!   is carried for this device alone, renamed; each device carries its
//!   own.
//! * **The library's own**, by the device that created the library alone:
//!   keys under the prefixes the app gives (`Shared`), filtered as it says.
//!
//! Each row is written at its old clock and kind (`Replica.reissue`), so a
//! value set in the new library since, its clock newer, stands, and two
//! devices carrying at once agree: an equal value at an equal clock is one
//! value, and of unequal ones the newer wins, as it did before. A row the
//! new library holds at that clock or newer already (a causal length as
//! long) isn't written at all. What else the old library held (its catalog,
//! others' private data, its membership) isn't carried.

const std = @import("std");
const Io = std.Io;
const replica_ = @import("../replica/replica.zig");
const Replica = replica_.Replica;
const sqlite = @import("../replica/sqlite.zig");
const cancel = @import("../net/cancel.zig");
const op_ = @import("../replica/op.zig");
const keys = @import("keys.zig");
const Strings = @import("../app/strings.zig").Strings;

pub const Op = Replica.Reissued;

/// Keys of the library's own the app carries: those under `prefix`, each
/// key's fields as they won, kept as `keep` returns them (null: all), given
/// `context`, the app's bytes.
pub const Shared = struct {
    prefix: []const u8,
    keep: ?*const fn (arena: std.mem.Allocator, context: []const u8, key: []const u8, fields: []const Op) anyerror![]const Op = null,
    context: []const u8 = "",
};

pub const Options = struct {
    /// The data set aside, of the earlier suite.
    previous: []const u8,
    /// The earlier suite's strings, which its person's ID derives by.
    previous_strings: *const Strings,
    /// The library's own carried; null for none.
    shared: ?[]const Shared = null,
    wall_ms: u64,
};

/// What was carried, by row.
pub const Carried = struct {
    own: usize = 0,
    shared: usize = 0,
    names: usize = 0,
    /// Rows the new library held as new already.
    skipped: usize = 0,
};

/// A data directory's identity: its device's ID and its person's.
pub const Ids = struct { device: [32]u8, person: [32]u8 };

/// The IDs `dir`'s seeds made under `strings`' suite.
pub fn idsOf(io: Io, arena: std.mem.Allocator, strings: *const Strings, dir: []const u8) !Ids {
    const cwd = Io.Dir.cwd();
    const seed = try parseKey(try cwd.readFileAlloc(io, try std.fs.path.join(arena, &.{ dir, "identity" }), arena, .limited(128)));
    var identity: replica_.Identity = .from(strings, seed);
    if (cwd.readFileAlloc(io, try std.fs.path.join(arena, &.{ dir, "user" }), arena, .limited(128))) |text| {
        identity.person = try parseKey(text);
    } else |err| if (err != error.FileNotFound) return err;
    const Pair = std.crypto.sign.Ed25519.KeyPair;
    return .{ .device = (try Pair.generateDeterministic(identity.device)).public_key.toBytes(), .person = (try Pair.generateDeterministic(identity.person)).public_key.toBytes() };
}

fn parseKey(text: []const u8) ![32]u8 {
    const hex = std.mem.trim(u8, text, " \n");
    var key: [32]u8 = undefined;
    if (hex.len != 64) return error.BadKey;
    _ = std.fmt.hexToBytes(&key, hex) catch return error.BadKey;
    return key;
}

/// Carries what `options.previous` holds of its first library (the data
/// directory's own; others it joined stay there) into `collection` and its
/// `membership`, as their device's.
pub fn carry(gpa: std.mem.Allocator, io: Io, collection: *Replica, membership: *Replica, options: Options) !Carried {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var out: Carried = .{};
    const path = try std.fs.path.joinZ(arena, &.{ options.previous, "collection.db" });
    // A library of a build before the split (`replica.db`) isn't carried.
    Io.Dir.cwd().access(io, path, .{}) catch |err| return if (err == error.FileNotFound) out else err;
    const old_ids = try idsOf(io, arena, options.previous_strings, options.previous);
    const old = .{ .person = std.fmt.bytesToHex(old_ids.person, .lower), .device = std.fmt.bytesToHex(old_ids.device, .lower) };
    const new = .{ .person = std.fmt.bytesToHex(collection.personId(), .lower), .device = std.fmt.bytesToHex(collection.device(), .lower) };

    const db = try sqlite.Db.open(path, io);
    defer db.close();
    var own: Ops = .init(arena);
    var private: Ops = .init(arena);
    var names: Ops = .init(arena);
    var shared: Ops = .init(arena);

    // This person's private keys, and their lists'.
    const private_prefix = keys.private ++ old.person ++ "/";
    for (try rows(arena, db, private_prefix)) |r| {
        const field = deviceField(arena, r.field, &old.device, &new.device) catch continue;
        try private.put(.{ .kind = r.kind, .hlc = r.hlc, .key = try std.mem.concat(arena, u8, &.{ keys.private, &new.person, "/", r.key[private_prefix.len..] }), .field = field, .value = r.value });
    }
    for (try rows(arena, db, keys.lists)) |r| {
        const id = if (keys.parsePublic(r.key)) |p| (if (std.mem.eql(u8, p.owner, &old.person)) p.id else null) else if (keys.parseContribution(r.key)) |c| (if (std.mem.eql(u8, c.owner, &old.person)) c.id else null) else null;
        if (id == null or !keys.validPublicField(r.field, r.value)) continue;
        try own.put(.{ .kind = r.kind, .hlc = r.hlc, .key = try std.mem.concat(arena, u8, &.{ keys.lists, &new.person, "/", id.? }), .field = r.field, .value = r.value });
    }
    // The person's name and this device's, the membership's.
    const membership_path = try std.fs.path.joinZ(arena, &.{ options.previous, "membership.db" });
    const names_db = if (cancel.lenient(io, Io.Dir.cwd().access(io, membership_path, .{})) != null) try sqlite.Db.open(membership_path, io) else null;
    defer if (names_db) |n| n.close();
    if (names_db) |ndb| for ([_][2][]const u8{ .{ &old.person, &new.person }, .{ &old.device, &new.device } }, 0..) |ids, i| {
        for (try rows(arena, ndb, try std.mem.concat(arena, u8, &.{ keys.names, ids[0] }))) |r| {
            if (r.key.len != keys.names.len + 64) continue;
            // A device's name with its person (`user`), now this one, as a
            // name's listed as a person's device's only with it.
            const value = if (std.mem.eql(u8, r.field, "name")) r.value else if (i == 1 and std.mem.eql(u8, r.field, "user")) &new.person else continue;
            try names.put(.{ .kind = r.kind, .hlc = r.hlc, .key = try std.mem.concat(arena, u8, &.{ keys.names, ids[1] }), .field = r.field, .value = value });
        }
    };
    // The library's own the app carries, key by key.
    if (options.shared) |given| for (given) |s| {
        const all = try rows(arena, db, s.prefix);
        var i: usize = 0;
        while (i < all.len) {
            var j = i + 1;
            while (j < all.len and std.mem.eql(u8, all[j].key, all[i].key)) j += 1;
            for (if (s.keep) |keep| try keep(arena, s.context, all[i].key, all[i..j]) else all[i..j]) |r| try shared.put(r);
            i = j;
        }
    };

    out.skipped += try reissue(collection, options.wall_ms, .private, &private, &out.own);
    out.skipped += try reissue(collection, options.wall_ms, .own, &own, &out.own);
    out.skipped += try reissue(collection, options.wall_ms, .own, &shared, &out.shared);
    out.skipped += try reissue(membership, options.wall_ms, .own, &names, &out.names);
    return out;
}

/// A field as carried: one naming the old device (`<name>:<hex>`) as the
/// new; `error.Other` for one naming another device, which carries its own.
fn deviceField(arena: std.mem.Allocator, field: []const u8, old: []const u8, new: []const u8) ![]const u8 {
    const colon = std.mem.lastIndexOfScalar(u8, field, ':') orelse return field;
    const id = field[colon + 1 ..];
    if (id.len != 64) return field;
    for (id) |c| if (!std.ascii.isDigit(c) and !(c >= 'a' and c <= 'f')) return field;
    if (!std.mem.eql(u8, id, old)) return error.Other;
    return std.mem.concat(arena, u8, &.{ field[0 .. colon + 1], new });
}

/// Every winner under `prefix`, by key and field.
fn rows(arena: std.mem.Allocator, db: sqlite.Db, prefix: []const u8) ![]const Op {
    var out: std.ArrayList(Op) = .empty;
    const past = try arena.dupe(u8, prefix);
    past[past.len - 1] += 1;
    const s = try db.prepare("SELECT key, field, kind, hlc, value FROM winners WHERE key >= ?1 AND key < ?2 ORDER BY key, field");
    defer s.finalize();
    try s.bind(.{ prefix, past });
    while (try s.step()) {
        try out.append(arena, .{
            .key = try arena.dupe(u8, s.blob(0)),
            .field = try arena.dupe(u8, s.blob(1)),
            .kind = std.enums.fromInt(op_.Kind, s.int(2)) orelse continue,
            .hlc = @intCast(s.int(3)),
            .value = try arena.dupe(u8, s.blob(4)),
        });
    }
    return out.items;
}

/// Rows by key and field, the one that would win of any two.
const Ops = struct {
    arena: std.mem.Allocator,
    map: std.StringArrayHashMapUnmanaged(Op) = .empty,

    fn init(arena: std.mem.Allocator) Ops {
        return .{ .arena = arena };
    }

    fn put(ops: *Ops, op: Op) !void {
        const id = try std.mem.concat(ops.arena, u8, &.{ op.key, "\x00", op.field });
        const got = try ops.map.getOrPut(ops.arena, id);
        if (!got.found_existing or wins(op, got.value_ptr.*)) got.value_ptr.* = op;
    }
};

fn wins(a: Op, b: Op) bool {
    if (a.kind == .causal_length and b.kind == .causal_length) return op_.causalLength(a.value) > op_.causalLength(b.value);
    return a.hlc > b.hlc;
}

/// Writes `ops` into `r` on `stream` but those it holds as new already,
/// counting them into `count`; how many it skipped.
fn reissue(r: *Replica, wall_ms: u64, stream: Replica.Stream, ops: *Ops, count: *usize) !usize {
    var due: std.ArrayList(Op) = .empty;
    const held = try r.db.prepare("SELECT kind, hlc, value FROM winners WHERE key = ?1 AND field = ?2");
    defer held.finalize();
    for (ops.map.values()) |op| {
        held.reset();
        try held.bind(.{ op.key, op.field });
        if (try held.step()) {
            const kind = std.enums.fromInt(op_.Kind, held.int(0));
            const current: Op = .{ .kind = kind orelse .lww, .hlc = @intCast(held.int(1)), .key = op.key, .field = op.field, .value = held.blob(2) };
            if (!wins(op, current)) continue;
        }
        try due.append(ops.arena, op);
    }
    std.mem.sort(Op, due.items, {}, byKeyAndField);
    var rest = due.items;
    while (rest.len > 0) {
        var n: usize = 0;
        var text: usize = 0;
        while (n < @min(rest.len, @import("../replica/merkle.zig").max_leaves)) : (n += 1) {
            if (n > 0 and text + rest[n].text() > replica_.max_batch_bytes) break;
            text += rest[n].text();
        }
        try r.reissue(wall_ms, stream, rest[0..n]);
        rest = rest[n..];
    }
    count.* += due.items.len;
    return ops.map.count() - due.items.len;
}

fn byKeyAndField(_: void, a: Op, b: Op) bool {
    return switch (std.mem.order(u8, a.key, b.key)) {
        .lt => true,
        .gt => false,
        .eq => std.mem.lessThan(u8, a.field, b.field),
    };
}
