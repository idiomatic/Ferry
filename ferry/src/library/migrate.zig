//! A replica of a build before the split (`replica.db`, a library and its
//! collection in one), made into the library's membership and its
//! collection, once, before the device serves or syncs.
//!
//! The device re-issues every winner it wrote, on its own stream or its
//! private one, at its clock and kind, its key renamed (and fields as the
//! app renames them), numbered afresh after its certificate: the library's
//! keys under the library's ID, the rest under the collection's. Others'
//! winners are dropped, to come back from their writers as they migrate.
//! Membership, being monotone, is written as held, whoever wrote it: a member
//! present as `1`, a removed one `2`, a removed stream's cutoff `0` (as the
//! old numbering names nothing in the new). `local` goes to the collection
//! unchanged.
//!
//! Both are built beside their places (`<name>.migrating`), renamed into
//! place, and the old replica deleted last, so a launch finding it still
//! there migrates again from it.

const std = @import("std");
const Io = std.Io;
const cancel = @import("../net/cancel.zig");
const replica_ = @import("../replica/replica.zig");
const Replica = replica_.Replica;
const keys = @import("keys.zig");
const op_ = @import("../replica/op.zig");
const Strings = @import("../app/strings.zig").Strings;

/// What a migration reads and writes.
pub const Paths = struct {
    old: [:0]const u8,
    membership: [:0]const u8,
    collection: [:0]const u8,
};

pub const Options = struct {
    strings: *const Strings,
    /// The library's membership's (`strings.membership`).
    membership_strings: *const Strings,
    creator: [32]u8,
    identity: replica_.Identity,
    /// The app's, which the collection's ID derives from.
    service_type: []const u8,
    /// The app's fields renamed, `{ old, new }`, on keys of its own.
    fields: []const [2][]const u8 = &.{},
    wall_ms: u64,
};

/// A key of Ferry's, its name before the split, and after.
const renames = [_][2][]const u8{
    .{ "l/", keys.lists },
    .{ "n/", keys.names },
    .{ "p/", keys.private },
    // Freight's, its content type's prefix.
    .{ "r/", "sources/" },
};

/// `key` as it's named now; null for a certificate, written afresh,
/// membership, written as held, and a device's `served` address, which each
/// app now keeps as its own.
fn renamedKey(arena: std.mem.Allocator, key: []const u8, field: []const u8) !?[]const u8 {
    if (std.mem.startsWith(u8, key, "c/") or std.mem.eql(u8, key, keys.members) or std.mem.eql(u8, key, keys.revoked)) return null;
    if (std.mem.startsWith(u8, key, "n/") and std.mem.eql(u8, field, "served")) return null;
    for (renames) |r| if (std.mem.startsWith(u8, key, r[0])) return try std.mem.concat(arena, u8, &.{ r[1], key[r[0].len..] });
    return key;
}

/// Whether a key is one of Ferry's, as named now, whose fields an app
/// doesn't rename.
fn isCore(key: []const u8) bool {
    if (replica_.isLibraryKey(key) or std.mem.eql(u8, key, keys.settings)) return true;
    inline for (.{ "sources/", keys.lists }) |prefix| if (std.mem.startsWith(u8, key, prefix)) return true;
    return false;
}

fn renamedField(key: []const u8, field: []const u8, fields: []const [2][]const u8) []const u8 {
    if (isCore(key)) return field;
    for (fields) |f| if (std.mem.eql(u8, field, f[0])) return f[1];
    return field;
}

/// Whether there's a replica to migrate: an old one, unless both made of it
/// are in place, as then the migration has done all it does but delete it;
/// an old one beside them (a build before the split, run again, makes one
/// afresh) is never migrated over them.
pub fn needed(io: Io, paths: Paths) bool {
    cancel.lenient(io, Io.Dir.cwd().access(io, paths.old, .{})) orelse return false;
    for ([_][]const u8{ paths.membership, paths.collection }) |p| cancel.lenient(io, Io.Dir.cwd().access(io, p, .{})) orelse return true;
    return false;
}

/// Migrates `paths.old`, if it's there; whether it was.
pub fn migrate(gpa: std.mem.Allocator, io: Io, paths: Paths, options: Options) !bool {
    if (!needed(io, paths)) return false;
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const building: [2][:0]const u8 = .{
        try std.fmt.allocPrintSentinel(arena, "{s}.migrating", .{paths.membership}, 0),
        try std.fmt.allocPrintSentinel(arena, "{s}.migrating", .{paths.collection}, 0),
    };
    // What an interrupted migration left.
    for (building) |b| try removeDatabase(io, arena, b);
    // An empty one (as opening a path that isn't there makes) holds
    // nothing to migrate, and mustn't replace what a migration made.
    const empty = empty: {
        var old = try Replica.open(gpa, io, options.strings, paths.old, options.creator, options.identity);
        defer old.close();
        break :empty try old.db.scalar("SELECT count(*) FROM winners") == 0;
    };
    if (empty) {
        try removeDatabase(io, arena, paths.old);
        return false;
    }
    {
        var old = try Replica.open(gpa, io, options.strings, paths.old, options.creator, options.identity);
        defer old.close();
        var membership = try Replica.open(gpa, io, options.membership_strings, building[0], options.creator, options.identity);
        defer membership.close();
        membership.role = .library;
        var collection = try Replica.open(gpa, io, options.strings, building[1], options.creator, options.identity);
        defer collection.close();
        collection.collectionOf(&membership, options.service_type);
        try copy(arena, &old, &membership, &collection, options);
        for ([_]*Replica{ &membership, &collection }) |r| try r.db.exec("PRAGMA wal_checkpoint(TRUNCATE)");
    }
    const final = [2][:0]const u8{ paths.membership, paths.collection };
    for (building, final) |b, f| {
        try removeDatabase(io, arena, f);
        // Its journal, emptied by the checkpoint, left behind by SQLite.
        for ([_][]const u8{ "-wal", "-shm" }) |suffix| try removeFile(io, try std.mem.concat(arena, u8, &.{ b, suffix }));
        try Io.Dir.cwd().rename(b, Io.Dir.cwd(), f, io);
    }
    try removeDatabase(io, arena, paths.old);
    return true;
}

/// Deletes a database and its journal's files, any not there aside.
fn removeDatabase(io: Io, arena: std.mem.Allocator, path: []const u8) !void {
    for ([_][]const u8{ "", "-wal", "-shm" }) |suffix| try removeFile(io, try std.mem.concat(arena, u8, &.{ path, suffix }));
}

fn removeFile(io: Io, path: []const u8) !void {
    Io.Dir.cwd().deleteFile(io, path) catch |err| switch (err) {
        error.FileNotFound => {},
        else => |e| return e,
    };
}

const Pending = std.ArrayList(Replica.Reissued);

/// Re-issues `old`'s own winners and its membership into `membership` and
/// `collection`, and copies its `local`.
fn copy(arena: std.mem.Allocator, old: *Replica, membership: *Replica, collection: *Replica, options: Options) !void {
    var library_own: Pending = .empty;
    var collection_own: Pending = .empty;
    var collection_private: Pending = .empty;
    {
        const s = try old.db.prepare("SELECT key, field, kind, hlc, device, value FROM winners WHERE device IN (?1, ?2) ORDER BY key, field");
        defer s.finalize();
        try s.bind(.{ old.own, old.private_own });
        while (try s.step()) {
            const field = s.blob(1);
            const key = try renamedKey(arena, s.blob(0), field) orelse continue;
            const op: Replica.Reissued = .{
                .kind = std.enums.fromInt(op_.Kind, s.int(2)) orelse continue,
                .hlc = @intCast(s.int(3)),
                .key = try arena.dupe(u8, key),
                .field = try arena.dupe(u8, renamedField(key, field, options.fields)),
                .value = try arena.dupe(u8, s.blob(5)),
            };
            const private = s.int(4) == old.private_own;
            // A private stream wrote nothing of the library's.
            if (replica_.isLibraryKey(op.key)) {
                if (!private) try library_own.append(arena, op);
            } else try (if (private) &collection_private else &collection_own).append(arena, op);
        }
    }
    // Membership as held: present `1`, removed `2`; cutoffs `0`.
    {
        const s = try old.db.prepare("SELECT field, hlc, value FROM winners WHERE key = 'members' AND length(value) = 4 ORDER BY field");
        defer s.finalize();
        while (try s.step()) {
            const length = op_.causalLength(s.blob(2));
            if (length == 0) continue;
            const value = try arena.alloc(u8, 4);
            std.mem.writeInt(u32, value[0..4], if (length % 2 == 1) 1 else 2, .little);
            try library_own.append(arena, .{ .kind = .causal_length, .hlc = @intCast(s.int(1)), .key = keys.members, .field = try arena.dupe(u8, s.blob(0)), .value = value });
        }
    }
    {
        const s = try old.db.prepare("SELECT field, hlc FROM winners WHERE key = 'revoked' AND length(value) = 8 ORDER BY field");
        defer s.finalize();
        const zero: [8]u8 = @splat(0);
        while (try s.step()) {
            const op: Replica.Reissued = .{ .kind = .lww, .hlc = @intCast(s.int(1)), .key = keys.revoked, .field = try arena.dupe(u8, s.blob(0)), .value = &zero };
            try library_own.append(arena, op);
            // And the collection's own, in its own numbering.
            try collection_own.append(arena, op);
        }
    }
    for ([_]*Pending{ &library_own, &collection_own, &collection_private }) |p| std.mem.sort(Replica.Reissued, p.items, {}, byKeyAndField);
    try reissueAll(membership, options.wall_ms, .own, library_own.items);
    try reissueAll(collection, options.wall_ms, .own, collection_own.items);
    try reissueAll(collection, options.wall_ms, .private, collection_private.items);

    const s = try old.db.prepare("SELECT key, value FROM local ORDER BY key");
    defer s.finalize();
    while (try s.step()) try collection.setLocal(s.blob(0), s.blob(1));
}

fn byKeyAndField(_: void, a: Replica.Reissued, b: Replica.Reissued) bool {
    return switch (std.mem.order(u8, a.key, b.key)) {
        .lt => true,
        .gt => false,
        .eq => std.mem.lessThan(u8, a.field, b.field),
    };
}

/// Re-issues `ops` in batches as large as other devices take.
fn reissueAll(r: *Replica, wall_ms: u64, stream: Replica.Stream, ops: []const Replica.Reissued) !void {
    var rest = ops;
    while (rest.len > 0) {
        var n: usize = 0;
        var text: usize = 0;
        while (n < @min(rest.len, @import("../replica/merkle.zig").max_leaves)) : (n += 1) {
            if (n > 0 and text + rest[n].text() > replica_.max_batch_bytes) break;
            text += rest[n].text();
        }
        // A collection's `revoked` is its own; the rest of membership, its
        // library's, as `reissue` checks.
        try r.reissue(wall_ms, stream, rest[0..n]);
        rest = rest[n..];
    }
}

test "keys renamed as the split names them" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const hex: []const u8 = &@as([64]u8, @splat('a'));
    try std.testing.expectEqual(@as(?[]const u8, null), try renamedKey(arena, "c/" ++ hex, "user"));
    try std.testing.expectEqual(@as(?[]const u8, null), try renamedKey(arena, "members", hex));
    try std.testing.expectEqualStrings("names/" ++ hex, (try renamedKey(arena, "n/" ++ hex, "name")).?);
    try std.testing.expectEqual(@as(?[]const u8, null), try renamedKey(arena, "n/" ++ hex, "served"));
    try std.testing.expectEqualStrings("private/" ++ hex ++ "/s/1", (try renamedKey(arena, "p/" ++ hex ++ "/s/1", "watched")).?);
    try std.testing.expectEqualStrings("sources/0123456789abcdef", (try renamedKey(arena, "r/0123456789abcdef", "url")).?);
    try std.testing.expectEqualStrings("lists/" ++ hex ++ "/x", (try renamedKey(arena, "l/" ++ hex ++ "/x", "name")).?);
    try std.testing.expectEqualStrings("s/hal", (try renamedKey(arena, "s/hal", "name")).?);
    const fields = [_][2][]const u8{.{ "watched", "finished" }};
    try std.testing.expectEqualStrings("finished", renamedField("private/" ++ hex ++ "/s/1", "watched", &fields));
    try std.testing.expectEqualStrings("watched", renamedField("sources/0123456789abcdef", "watched", &fields));
}

test "two devices migrate, each re-issuing its own, and sync as library and collection" {
    const testkit = @import("../testkit.zig");
    const io = std.testing.io;
    const gpa = std.testing.allocator;
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const dir = try std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    const person_seed: [32]u8 = @splat(7);
    const creator = (try std.crypto.sign.Ed25519.KeyPair.generateDeterministic(person_seed)).public_key.toBytes();
    const person_hex = std.fmt.bytesToHex(creator, .lower);
    const identities = [2]replica_.Identity{ .{ .device = @splat(1), .person = person_seed }, .{ .device = @splat(2), .person = person_seed } };
    var paths: [2]Paths = undefined;
    for (&paths, 0..) |*p, i| p.* = .{
        .old = try std.fmt.allocPrintSentinel(arena, "{s}/{d}-replica.db", .{ dir, i }, 0),
        .membership = try std.fmt.allocPrintSentinel(arena, "{s}/{d}-membership.db", .{ dir, i }, 0),
        .collection = try std.fmt.allocPrintSentinel(arena, "{s}/{d}-collection.db", .{ dir, i }, 0),
    };
    const removed: [64]u8 = @splat('b');
    const cut: [64]u8 = @splat('c');
    var daisy_hlc: i64 = undefined;
    {
        // Two devices of a build before the split, synced.
        var a = try Replica.open(gpa, io, &testkit.strings, paths[0].old, creator, identities[0]);
        defer a.close();
        var b = try Replica.open(gpa, io, &testkit.strings, paths[1].old, creator, identities[1]);
        defer b.close();
        try a.write(1000, "s/1", "name", "Daisy");
        try a.write(1001, "sources/" ++ "0123456789abcdef", "name", "Pod Bay");
        try a.writePrivate(1002, keys.private ++ person_hex ++ "/s/1", &.{.{ "watched", "1" }});
        try @import("names.zig").setName(&a, arena, 1003, a.device(), "Hal", creator);
        try a.setMember(1004, keys.members, &removed, true);
        try a.setMember(1005, keys.members, &removed, false);
        var cutoff: [8]u8 = undefined;
        std.mem.writeInt(u64, &cutoff, 9, .little);
        try a.write(1006, keys.revoked, &cut, &cutoff);
        try a.setLocal("address:http://hal:8008/sync", "");
        try b.write(1007, "s/2", "name", "Bicycle");
        _ = try replica_.sync(arena, &b, &a);
        _ = try replica_.sync(arena, &a, &b);
        // As that build named its keys.
        for ([_]*Replica{ &a, &b }) |r| try r.db.exec(
            \\UPDATE winners SET key = 'c/' || substr(key, 14) WHERE key LIKE 'certificates/%';
            \\UPDATE winners SET key = 'n/' || substr(key, 7) WHERE key LIKE 'names/%';
            \\UPDATE winners SET key = 'r/' || substr(key, 9) WHERE key LIKE 'sources/%';
            \\UPDATE winners SET key = 'p/' || substr(key, 9) WHERE key LIKE 'private/%';
        );
        daisy_hlc = try a.db.scalar("SELECT hlc FROM winners WHERE key = 's/1'");
    }
    const fields = [_][2][]const u8{.{ "watched", "finished" }};
    const membership_strings = try @import("../app/strings.zig").membership(arena, &testkit.strings);
    for (paths, identities) |p, identity|
        try std.testing.expect(try migrate(gpa, io, p, .{ .strings = &testkit.strings, .membership_strings = &membership_strings, .creator = creator, .identity = identity, .service_type = "_hal._tcp", .fields = &fields, .wall_ms = 2000 }));
    // Once, leaving nothing of its building behind.
    try std.testing.expect(!try migrate(gpa, io, paths[0], .{ .strings = &testkit.strings, .membership_strings = &membership_strings, .creator = creator, .identity = identities[0], .service_type = "_hal._tcp", .wall_ms = 2000 }));
    try std.testing.expect(!needed(io, paths[0]));
    var listing = try Io.Dir.cwd().openDir(io, dir, .{ .iterate = true });
    defer listing.close(io);
    var it = listing.iterate();
    while (try it.next(io)) |entry| try std.testing.expect(std.mem.indexOf(u8, entry.name, "migrating") == null);
    // An old build's replica, made afresh beside what a migration made,
    // isn't migrated over it.
    {
        var again = try Replica.open(gpa, io, &testkit.strings, paths[0].old, creator, identities[0]);
        defer again.close();
        try again.write(5000, "s/9", "name", "Old build");
    }
    try std.testing.expect(!needed(io, paths[0]));
    try std.testing.expect(!try migrate(gpa, io, paths[0], .{ .strings = &testkit.strings, .membership_strings = &membership_strings, .creator = creator, .identity = identities[0], .service_type = "_hal._tcp", .wall_ms = 2000 }));
    try std.testing.expect(!needed(io, .{ .old = paths[0].old, .membership = paths[0].membership, .collection = paths[0].collection }));
    {
        var kept = try Replica.open(gpa, io, &testkit.strings, paths[0].collection, creator, identities[0]);
        defer kept.close();
        try std.testing.expectEqual(@as(i64, 1), try kept.db.scalar("SELECT count(*) FROM winners WHERE key = 's/1'"));
    }
    for ([_][]const u8{ "", "-wal", "-shm" }) |suffix| try removeFile(io, try std.mem.concat(arena, u8, &.{ paths[0].old, suffix }));
    // An empty replica where the old was (as opening a missing path makes)
    // is deleted, not migrated over what was.
    {
        var empty = try Replica.open(gpa, io, &testkit.strings, paths[0].old, creator, identities[0]);
        empty.close();
    }
    try std.testing.expect(!try migrate(gpa, io, paths[0], .{ .strings = &testkit.strings, .membership_strings = &membership_strings, .creator = creator, .identity = identities[0], .service_type = "_hal._tcp", .wall_ms = 2000 }));
    try std.testing.expect(!needed(io, paths[0]));

    var libraries: [2]Replica = undefined;
    var collections: [2]Replica = undefined;
    for (0..2) |i| {
        libraries[i] = try Replica.open(gpa, io, &membership_strings, paths[i].membership, creator, identities[i]);
        libraries[i].role = .library;
        collections[i] = try Replica.open(gpa, io, &testkit.strings, paths[i].collection, creator, identities[i]);
        collections[i].collectionOf(&libraries[i], "_hal._tcp");
    }
    defer for (0..2) |i| {
        collections[i].close();
        libraries[i].close();
    };
    const a = &collections[0];
    // Its own alone, renamed, at their clocks.
    try std.testing.expectEqual(daisy_hlc, try a.db.scalar("SELECT hlc FROM winners WHERE key = 's/1'"));
    try std.testing.expectEqual(@as(i64, 0), try a.db.scalar("SELECT count(*) FROM winners WHERE key = 's/2'"));
    try std.testing.expectEqual(@as(i64, 1), try a.db.scalar("SELECT count(*) FROM winners WHERE key = 'sources/0123456789abcdef'"));
    try std.testing.expectEqual(@as(i64, 1), try a.db.scalar("SELECT count(*) FROM winners WHERE key = 'private/" ++ person_hex ++ "/s/1' AND field = 'finished'"));
    try std.testing.expectEqual(@as(i64, 0), try a.db.scalar("SELECT count(*) FROM winners WHERE key LIKE 'names/%' OR key LIKE 'certificates/%' OR key = 'members'"));
    // Its name, and whose device it is.
    try std.testing.expectEqual(@as(i64, 2), try libraries[0].db.scalar("SELECT count(*) FROM winners WHERE key LIKE 'names/%'"));
    // Membership as held: removed for good, cut off from the start.
    try std.testing.expect(!try a.isMember(keys.members, &removed));
    try std.testing.expectError(error.RemovedForGood, libraries[0].setMember(3000, keys.members, &removed, true));
    var cut_key: [32]u8 = undefined;
    _ = try std.fmt.hexToBytes(&cut_key, &cut);
    try std.testing.expectEqual(@as(?u64, 0), try libraries[0].revoked(cut_key));
    try std.testing.expectEqual(@as(?u64, 0), try a.revoked(cut_key));
    try std.testing.expectEqual(@as(i64, 1), try a.db.scalar("SELECT count(*) FROM local WHERE key = 'address:http://hal:8008/sync'"));
    // b's, from b, as each syncs.
    _ = try replica_.sync(arena, &libraries[0], &libraries[1]);
    _ = try replica_.sync(arena, &collections[0], &collections[1]);
    _ = try replica_.sync(arena, &libraries[1], &libraries[0]);
    _ = try replica_.sync(arena, &collections[1], &collections[0]);
    for (&collections) |*c| {
        try std.testing.expectEqual(@as(i64, 2), try c.db.scalar("SELECT count(*) FROM winners WHERE key IN ('s/1', 's/2')"));
        try std.testing.expectEqual(@as(i64, 1), try c.db.scalar("SELECT count(*) FROM winners WHERE key LIKE 'private/%'"));
    }
}
