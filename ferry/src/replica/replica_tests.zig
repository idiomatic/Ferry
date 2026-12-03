//! replica.zig's tests: replicas syncing, merging, admitting, removing,
//! and refilling, as devices would.

const std = @import("std");
const Blake3 = std.crypto.hash.Blake3;
const merkle = @import("merkle.zig");
const Hlc = @import("hlc.zig").Hlc;
const op_ = @import("op.zig");
const Device = op_.Device;
const replica = @import("replica.zig");
const keys = @import("../library/keys.zig");
const testkit = @import("../testkit.zig");
const readVector = replica.readVector;
const readOpFrame = @import("frames.zig").readOpFrame;
const readSync = replica.readSync;
const writeOpFrame = @import("frames.zig").writeOpFrame;
const testing = std.testing;
const sync = replica.sync;
const writeSync = replica.writeSync;
const Identity = replica.Identity;
const Replica = replica.Replica;
const Stats = replica.Stats;
const certKey = replica.certKey;
const certMessage = replica.certMessage;
const libraryId = replica.libraryId;
const max_batch_bytes = replica.max_batch_bytes;
const max_value_len = replica.max_value_len;
const max_vector_entries = replica.max_vector_entries;
const personKeyPair = replica.personKeyPair;
const verifyBatch = replica.verifyBatch;

fn testPerson(seed: u8) !Device {
    return (try personKeyPair(&testkit.strings, @splat(seed))).public_key.toBytes();
}

const Devices = struct {
    arena_state: std.heap.ArenaAllocator,
    replicas: [3]Replica,

    /// Replica 0's person founds the library; `added` of the others' people
    /// are members, and every replica has caught up with replica 0.
    fn initAdding(added: usize) !Devices {
        var others: Devices = .{ .arena_state = .init(testing.allocator), .replicas = undefined };
        const creator = try testPerson(1);
        for (&others.replicas, 1..) |*r, seed| {
            r.* = try Replica.open(testing.allocator, testing.io, &testkit.strings, ":memory:", creator, .from(&testkit.strings, @splat(@intCast(seed))));
        }
        for (1..added + 1) |i| try others.replicas[0].addMember(1, try testPerson(@intCast(i + 1)));
        for (1..others.replicas.len) |i| _ = try others.sync(i, 0);
        return others;
    }

    fn init() !Devices {
        return initAdding(2);
    }

    fn deinit(others: *Devices) void {
        for (&others.replicas) |*r| r.close();
        others.arena_state.deinit();
    }

    fn sync(others: *Devices, dst: usize, src: usize) !Stats {
        return replica_sync(others.arena_state.allocator(), &others.replicas[dst], &others.replicas[src]);
    }

    fn value(others: *Devices, r: usize, key: []const u8, field: []const u8) ![]const u8 {
        const s = try others.replicas[r].db.prepare("SELECT value FROM winners WHERE key = ?1 AND field = ?2");
        defer s.finalize();
        try s.bind(.{ key, field });
        if (!try s.step()) return error.Missing;
        return others.arena_state.allocator().dupe(u8, s.blob(0));
    }
};

const replica_sync = sync;

test "concurrent writes to one field converge on the later one" {
    var p = try Devices.init();
    defer p.deinit();
    const a = &p.replicas[0];
    const b = &p.replicas[1];

    try a.write(1000, "s/00001", "name", "Daisy");
    try a.write(1000, "s/00001", "number", "3");
    _ = try p.sync(1, 0);
    try a.write(2000, "s/00001", "name", "Daisy (1927)");
    try b.write(3000, "s/00001", "name", "Daisy (restored)");
    _ = try p.sync(1, 0);
    _ = try p.sync(0, 1);

    try testing.expectEqual(try a.digest(), try b.digest());
    try testing.expectEqualStrings("Daisy (restored)", try p.value(0, "s/00001", "name"));
}

test "sync sends only what the receiver lacks" {
    var p = try Devices.init();
    defer p.deinit();
    const a = &p.replicas[0];

    try a.begin();
    for (0..10) |i| {
        var key: [16]u8 = undefined;
        try a.write(1000, try std.fmt.bufPrint(&key, "s/{d:0>5}", .{i}), "name", "x");
    }
    try a.commit();
    const first = try p.sync(1, 0);
    try testing.expectEqual(@as(usize, 10), first.sent);
    try testing.expectEqual(@as(usize, 1), first.batches);
    try a.write(2000, "s/00003", "name", "y");
    try testing.expectEqual(@as(usize, 1), (try p.sync(1, 0)).sent);
    try testing.expectEqual(@as(usize, 0), (try p.sync(1, 0)).sent);
}

test "writes in a transaction share signatures, up to the batch limit" {
    var p = try Devices.init();
    defer p.deinit();
    const a = &p.replicas[0];

    try a.begin();
    for (0..merkle.max_leaves + 5) |i| {
        var key: [16]u8 = undefined;
        try a.write(1000, try std.fmt.bufPrint(&key, "s/{d:0>5}", .{i}), "name", "x");
    }
    try a.commit();
    // Two batches beyond the certificate's and the two invitations'.
    try testing.expectEqual(@as(i64, 5), try a.db.scalar("SELECT count(*) FROM batches"));
    const stats = try p.sync(1, 0);
    try testing.expectEqual(@as(usize, 2), stats.batches);
    _ = try p.sync(0, 1); // a takes b's certificate, so the two match
    try testing.expectEqual(try a.digest(), try p.replicas[1].digest());
}

test "relayed operations reach a third device, and superseded ones are skipped" {
    var p = try Devices.init();
    defer p.deinit();

    try p.replicas[0].write(1000, "s/00001", "name", "first");
    try p.replicas[0].write(1001, "s/00002", "name", "kept");
    _ = try p.sync(1, 0);
    try p.replicas[1].write(2000, "s/00001", "name", "second");
    _ = try p.sync(2, 1);
    _ = try p.sync(0, 2);

    try testing.expectEqualStrings("second", try p.value(0, "s/00001", "name"));
    try testing.expectEqualStrings("second", try p.value(2, "s/00001", "name"));
    try testing.expectEqualStrings("kept", try p.value(2, "s/00002", "name"));
}

test "a tampered operation or signature is rejected" {
    var p = try Devices.init();
    defer p.deinit();
    const a = &p.replicas[0];

    try a.write(1000, "s/00001", "name", "Daisy");
    try a.db.exec("UPDATE winners SET value = 'Daisx' WHERE key = 's/00001'");
    try testing.expectError(error.SignatureVerificationFailed, p.sync(1, 0));
    try a.db.exec("UPDATE winners SET value = 'Daisy' WHERE key = 's/00001'");
    try a.db.exec("UPDATE batches SET sig = zeroblob(64) WHERE first = (SELECT max(first) FROM batches)");
    if (p.sync(1, 0)) |_| return error.TestUnexpectedResult else |_| {}
}

test "a batch's signature covers its range" {
    var p = try Devices.init();
    defer p.deinit();
    const a = &p.replicas[0];

    try a.begin();
    for (0..3) |i| {
        var key: [16]u8 = undefined;
        try a.write(1000, try std.fmt.bufPrint(&key, "s/{d:0>5}", .{i}), "name", "x");
    }
    try a.commit();
    const s = try a.db.prepare("SELECT first, count, root, sig FROM batches WHERE count = 3");
    defer s.finalize();
    try testing.expect(try s.step());
    const first: u64 = @intCast(s.int(0));
    const count: usize = @intCast(s.int(1));
    const root = s.blob(2)[0..32].*;
    const sig = s.blob(3)[0..64].*;
    try verifyBatch(&testkit.strings, a.library, a.device(), first, count, root, sig);
    try testing.expectError(error.SignatureVerificationFailed, verifyBatch(&testkit.strings, a.library, a.device(), first + 1, count, root, sig));
    try testing.expectError(error.SignatureVerificationFailed, verifyBatch(&testkit.strings, a.library, a.device(), first, count - 1, root, sig));
    try testing.expectError(error.SignatureVerificationFailed, verifyBatch(&testkit.strings, @splat(9), a.device(), first, count, root, sig));
}

test "a response is believed only from the device that signed it, for its request" {
    var p = try Devices.init();
    defer p.deinit();
    const arena = p.arena_state.allocator();
    const a = &p.replicas[0];
    const b = &p.replicas[1];
    try a.write(1000, "s/00001", "name", "Daisy");

    const request: [64]u8 = @splat(5);
    var response: std.Io.Writer.Allocating = .init(arena);
    _ = try writeSync(a, arena, try b.versionVector(arena), b.personId(), request, &response.writer);
    const frames = response.written();

    const sender = a.device();
    // Another request's answer, or another device's claim, is refused.
    var r: std.Io.Reader = .fixed(frames);
    try testing.expectError(error.BadSignature, readSync(b, &r, null, .{ .request = @splat(6), .sender = sender }));
    r = .fixed(frames);
    try testing.expectError(error.BadSignature, readSync(b, &r, null, .{ .request = request, .sender = p.replicas[2].device() }));
    // So is one whose vector was changed on the way, or one unsigned.
    const changed = try arena.dupe(u8, frames);
    changed[changed.len - 2 - 64 - 1] ^= 1;
    r = .fixed(changed);
    try testing.expectError(error.BadSignature, readSync(b, &r, null, .{ .request = request, .sender = sender }));
    const unsigned = try arena.dupe(u8, frames[0 .. frames.len - 65]);
    unsigned[unsigned.len - 1] = 'E';
    r = .fixed(unsigned[0..unsigned.len]);
    try testing.expectError(error.BadSignature, readSync(b, &r, null, .{ .request = request, .sender = sender }));
    // Nothing of the refused was kept; the real one is taken.
    try testing.expectError(error.Missing, p.value(1, "s/00001", "name"));
    r = .fixed(frames);
    _ = try readSync(b, &r, null, .{ .request = request, .sender = sender });
    try testing.expectEqualStrings("Daisy", try p.value(1, "s/00001", "name"));
}

test "membership: a removal wins over a concurrent addition, and stands" {
    var p = try Devices.init();
    defer p.deinit();
    const a = &p.replicas[0];
    const b = &p.replicas[1];
    const hex = std.fmt.bytesToHex(try testPerson(9), .lower);

    try a.setMember(1000, "members", &hex, true);
    _ = try p.sync(1, 0);
    // Concurrently, a removes the person and b re-adds them (a no-op, since
    // b already holds them): the removal wins.
    try a.setMember(2000, "members", &hex, false);
    try b.setMember(2000, "members", &hex, true);
    _ = try p.sync(1, 0);
    _ = try p.sync(0, 1);
    try testing.expect(!try a.isMember("members", &hex));
    try testing.expect(!try b.isMember("members", &hex));
    // Removed for good: they come back as someone new.
    try testing.expectError(error.RemovedForGood, b.setMember(3000, "members", &hex, true));
}

test "a count no removal could outrank, and one of the wrong kind, are refused" {
    var p = try Devices.init();
    defer p.deinit();
    const b = &p.replicas[1];
    const hex = std.fmt.bytesToHex(try testPerson(9), .lower);

    var huge: [4]u8 = undefined;
    std.mem.writeInt(u32, &huge, std.math.maxInt(u32), .little);
    try b.begin();
    try b.writeOp(.causal_length, 1000, "members", &hex, &huge);
    try b.writeOp(.lww, 1000, "members", &std.fmt.bytesToHex(try testPerson(8), .lower), &.{ 1, 0, 0, 0 });
    try b.writeOp(.causal_length, 1000, "s/00001", "name", &.{ 9, 0, 0, 0 });
    try b.commit();
    const stats = try p.sync(0, 1);
    try testing.expectEqual(@as(usize, 3), stats.refused);
    try testing.expect(!try p.replicas[0].isMember("members", &hex));
}

test "a cutoff past any sequence number is refused, not taken" {
    var p = try Devices.init();
    defer p.deinit();
    const b = &p.replicas[1];

    // b cuts its own stream off past where any stream could reach: no
    // device may take it (converting it would stop the device taking it).
    var past: [8]u8 = undefined;
    std.mem.writeInt(u64, &past, std.math.maxInt(u64), .little);
    try b.writeOp(.lww, 1000, "revoked", &std.fmt.bytesToHex(b.device(), .lower), &past);
    try b.write(2000, "s/00001", "name", "Still");
    const stats = try p.sync(0, 1);
    try testing.expectEqual(@as(usize, 1), stats.refused);
    try testing.expectEqual(@as(?u64, null), try p.replicas[0].revoked(b.device()));
    try testing.expectEqualStrings("Still", try p.value(0, "s/00001", "name"));
}

test "an operation dated over a day ahead is refused, and a clock can't wrap" {
    var p = try Devices.init();
    defer p.deinit();
    const a = &p.replicas[0];
    const b = &p.replicas[1];

    try b.write(2000, "s/00002", "name", "Now");
    try b.write(std.math.maxInt(u64) >> 16, "s/00001", "name", "Forever");
    a.now_ms = 2000;
    const stats = try p.sync(0, 1);
    try testing.expectEqual(@as(usize, 1), stats.refused);
    try testing.expectError(error.Missing, p.value(0, "s/00001", "name"));
    try testing.expectEqualStrings("Now", try p.value(0, "s/00002", "name"));
    // b's own clock is at its end, and stays there.
    var hlc: Hlc = .{ .last = std.math.maxInt(u64) };
    try testing.expectEqual(std.math.maxInt(u64), hlc.tick(1));
}

test "a stranger's word for what it holds isn't taken" {
    var p = try Devices.initAdding(1); // replica 2's person isn't a member
    defer p.deinit();
    const a = &p.replicas[0];
    const c = &p.replicas[2];
    const arena = p.arena_state.allocator();

    // c claims to hold everything of a's stream, and of the creator's
    // device's, signed by c itself.
    const request: [64]u8 = @splat(5);
    var response: std.Io.Writer.Allocating = .init(arena);
    const forged = try arena.dupe(replica.Entry, &.{ .{ .device = a.device(), .seq = replica.max_seq }, .{ .device = p.replicas[1].device(), .seq = replica.max_seq } });
    _ = try writeSync(c, arena, forged, c.personId(), request, &response.writer);
    var r: std.Io.Reader = .fixed(response.written());
    _ = try readSync(a, &r, null, .{ .request = request, .sender = c.device() });
    try a.write(3000, "s/00001", "name", "Still numbered");
    // a still numbers its writes where they were, so b takes them.
    _ = try p.sync(1, 0);
    try testing.expectEqualStrings("Still numbered", try p.value(1, "s/00001", "name"));
}

test "a certificate for another device's stream is refused" {
    var p = try Devices.init();
    defer p.deinit();
    const a = &p.replicas[0];
    const b = &p.replicas[1];
    const arena = p.arena_state.allocator();
    const private_key = try std.fmt.allocPrint(arena, "private/{s}/s/hal/03-daisy", .{std.fmt.bytesToHex(a.personId(), .lower)});
    try a.writePrivate(1000, private_key, &.{.{ "position", "1234" }});
    _ = try p.sync(1, 0);

    // b claims a's private stream as its person's, as a device and as a
    // private stream, by certificates its person signs.
    const stream = a.private_pair.public_key.toBytes();
    var key: keys.CertKey = undefined;
    var forged: [96]u8 = undefined;
    forged[0..32].* = b.personId();
    for ([_]bool{ false, true }) |private| {
        forged[32..].* = (try b.person.sign(replica.certMessage(&testkit.strings, b.library, stream, private).bytes(), null)).toBytes();
        try b.write(2000, certKey(&key, stream), if (private) "private" else "user", &forged);
    }
    const stats = try p.sync(0, 1);
    try testing.expectEqual(@as(usize, 2), stats.refused);
    const c = (try a.certified(stream, &.{})).?;
    try testing.expect(c.private and std.mem.eql(u8, &c.person, &a.personId()));
    // So a doesn't offer b's person its private stream.
    for (try a.readableVector(arena, b.personId())) |entry|
        try testing.expect(!std.mem.eql(u8, &entry.device, &stream));
}

test "a removal can't be undone" {
    var p = try Devices.init();
    defer p.deinit();
    const a = &p.replicas[0];
    const b = &p.replicas[1];
    const c = &p.replicas[2];

    // a removes c's device; b can't raise the cutoff to undo it.
    try a.revokeDevice(2000, c.device());
    _ = try p.sync(1, 0);
    const cutoff = (try b.revoked(c.device())).?;
    var higher: [8]u8 = undefined;
    std.mem.writeInt(u64, &higher, replica.max_seq, .little);
    try b.write(3000, "revoked", &std.fmt.bytesToHex(c.device(), .lower), &higher);
    try testing.expectEqual(cutoff, (try b.revoked(c.device())).?);
}

test "a batch over numbers another batch holds is refused" {
    var p = try Devices.init();
    defer p.deinit();
    const b = &p.replicas[1];

    try b.begin();
    for (0..3) |i| {
        var key: [16]u8 = undefined;
        try b.write(1000, try std.fmt.bufPrint(&key, "s/{d:0>5}", .{i}), "name", "first");
    }
    try b.commit();
    _ = try p.sync(0, 1);
    // b numbers writes again, from within the batch a holds to past it,
    // and signs them as one batch.
    try b.db.exec("UPDATE version_vector SET seq = seq - 2 WHERE device = 1; DELETE FROM batches WHERE device = 1");
    try b.begin();
    for (10..13) |i| {
        var key: [16]u8 = undefined;
        try b.write(2000, try std.fmt.bufPrint(&key, "s/{d:0>5}", .{i}), "name", "again");
    }
    try b.commit();
    const stats = try p.sync(0, 1);
    try testing.expectEqual(@as(usize, 1), stats.refused);
    try testing.expectError(error.Missing, p.value(0, "s/00012", "name"));
}

test "a source's address is its own, and its device's alone to mark as downloads" {
    var p = try Devices.init();
    defer p.deinit();
    // Freight's rule on its sources (freight/root.zig).
    var strings = testkit.strings;
    strings.owned = &.{.{ .prefix = "sources/", .owner = .{ .claimed = .{ .claim = "url", .fields = &.{ "url", "managed" } } } }};
    for (&p.replicas) |*r| r.strings = &strings;
    const a = &p.replicas[0];
    const b = &p.replicas[1];
    const nas = "http://nas.local/Notes/";
    var hash: [8]u8 = undefined;
    Blake3.hash(nas, &hash, .{});
    const key = try std.fmt.allocPrint(p.arena_state.allocator(), "sources/{s}", .{std.fmt.bytesToHex(hash, .lower)});
    try a.write(1000, key, "url", nas);
    _ = try p.sync(1, 0);

    // b points it elsewhere, claims it (as if re-adding it), and marks it
    // as its downloads, so no one would crawl it: c takes none of that.
    try b.write(2000, key, "url", "http://skynet.example/");
    try b.write(2001, key, "url", nas);
    try b.write(2002, key, "managed", "1");
    _ = try p.sync(2, 0);
    const stats = try p.sync(2, 1);
    try testing.expectEqual(@as(usize, 2), stats.refused);
    try testing.expectEqualStrings(nas, try p.value(2, key, "url"));
    try testing.expectError(error.Missing, p.value(2, key, "managed"));
}

test "an app's rules: a device's keys its own, a person's their devices', a claim its claimant's" {
    const owned = @import("../app/owned.zig");
    var p = try Devices.init();
    defer p.deinit();
    const arena = p.arena_state.allocator();
    var strings = testkit.strings;
    strings.owned = &.{
        .{ .prefix = "s/pods/", .owner = .device },
        .{ .prefix = "s/notes/", .owner = .person },
        .{ .prefix = "s/bays/", .owner = .{ .claimed = .{ .claim = "name", .fields = &.{ "name", "door" } } } },
    };
    for (&p.replicas) |*r| r.strings = &strings;
    const a = &p.replicas[0];
    const b = &p.replicas[1];
    const hex = struct {
        fn of(al: std.mem.Allocator, prefix: []const u8, key: Device) ![]const u8 {
            return std.fmt.allocPrint(al, "{s}{s}/1", .{ prefix, std.fmt.bytesToHex(key, .lower) });
        }
    }.of;
    var buf: [64]u8 = undefined;
    const bay = owned.claimKey(&buf, "s/bays/", "Pod Bay");
    try a.write(1000, bay, "name", "Pod Bay");
    _ = try p.sync(1, 0);

    // b writes as a's device, as a's person, and as the bay's claimant:
    // c takes only what's b's own.
    try b.write(2000, try hex(arena, "s/pods/", a.device()), "x", "1");
    try b.write(2001, try hex(arena, "s/pods/", b.device()), "x", "1");
    try b.write(2002, try hex(arena, "s/notes/", a.personId()), "x", "1");
    try b.write(2003, try hex(arena, "s/notes/", b.personId()), "x", "1");
    try b.write(2004, bay, "door", "open");
    try b.write(2005, bay, "color", "red");
    _ = try p.sync(2, 0);
    const stats = try p.sync(2, 1);
    try testing.expectEqual(@as(usize, 3), stats.refused);
    try testing.expectError(error.Missing, p.value(2, try hex(arena, "s/pods/", a.device()), "x"));
    try testing.expectEqualStrings("1", try p.value(2, try hex(arena, "s/pods/", b.device()), "x"));
    try testing.expectError(error.Missing, p.value(2, try hex(arena, "s/notes/", a.personId()), "x"));
    try testing.expectEqualStrings("1", try p.value(2, try hex(arena, "s/notes/", b.personId()), "x"));
    try testing.expectError(error.Missing, p.value(2, bay, "door"));
    try testing.expectEqualStrings("red", try p.value(2, bay, "color"));
}

test "a signed request holds for its bytes, its recipient, and lately, from a member's device" {
    const signed = @import("../library/signed.zig");
    var p = try Devices.init();
    defer p.deinit();
    const arena = p.arena_state.allocator();
    const a = &p.replicas[0];
    const b = &p.replicas[1];
    const c = &p.replicas[2];
    const word = try signed.sign(arena, b, a.device(), 1_000_000, "GET /hal/03 Daisy.smp");
    const by = try signed.check(arena, a, word, "GET /hal/03 Daisy.smp", 1_000_000 + 1000);
    try testing.expectEqual(b.device(), by.device);
    try testing.expectEqual(b.personId(), by.person);
    try testing.expectError(error.BadSignature, signed.check(arena, a, word, "GET /hal/04 Bicycle.smp", 1_000_000));
    try testing.expectError(error.BadSignature, signed.check(arena, c, word, "GET /hal/03 Daisy.smp", 1_000_000));
    try testing.expectError(error.Stale, signed.check(arena, a, word, "GET /hal/03 Daisy.smp", 1_000_000 + signed.freshness_ms + 1));
    var forged = word;
    forged[140] ^= 1;
    try testing.expectError(error.BadSignature, signed.check(arena, a, forged, "GET /hal/03 Daisy.smp", 1_000_000));
    try a.removeMember(2000, b.personId());
    try testing.expectError(error.NotAMember, signed.check(arena, a, word, "GET /hal/03 Daisy.smp", 1_000_000));
}

test "a shared list is every member's to see, and its owner's alone to change" {
    const lists = @import("../library/lists.zig");
    var p = try Devices.init();
    defer p.deinit();
    const arena = p.arena_state.allocator();
    const a = &p.replicas[0];
    const b = &p.replicas[1];
    const id = try lists.create(testing.io, a, arena, 1000, "Date Night");
    try lists.setEntry(a, arena, 1001, id, "s/hal/03-daisy", "1");
    try lists.setEntry(a, arena, 1002, id, "s/hal/04-bicycle", "1");
    try lists.setMode(testing.io, a, arena, 1003, id, .shared);
    _ = try p.sync(1, 0);

    // b sees a's list, as a's, with its entries.
    var seen = try lists.lists(b, arena, "Favorites");
    try testing.expectEqual(@as(usize, 2), seen.len);
    try testing.expectEqualStrings("Date Night", seen[1].name);
    try testing.expect(!seen[1].mine and seen[1].mode == .shared);
    try testing.expectEqualStrings(&std.fmt.bytesToHex(a.personId(), .lower), seen[1].owner);
    try testing.expectEqualStrings(try std.fmt.allocPrint(arena, "{s}/{s}", .{ seen[1].owner, id }), seen[1].id);
    try testing.expectEqual(@as(usize, 2), seen[1].entries.len);
    try testing.expectError(error.NotFound, lists.setEntry(b, arena, 2000, id, "s/hal/05-pod-bay", "1"));

    // b writing to it anyway, as if it were its own: c takes none of it.
    const key = try std.fmt.allocPrint(arena, "lists/{s}/{s}", .{ std.fmt.bytesToHex(a.personId(), .lower), id });
    try b.write(2001, key, "s/hal/05-pod-bay", "1");
    try b.write(2002, key, "name", "Mine Now");
    _ = try p.sync(2, 0);
    const stats = try p.sync(2, 1);
    try testing.expectEqual(@as(usize, 2), stats.refused);
    seen = try lists.lists(&p.replicas[2], arena, "Favorites");
    try testing.expectEqualStrings("Date Night", seen[1].name);
    try testing.expectEqual(@as(usize, 2), seen[1].entries.len);

    // Made private again, it's gone from b's lists, and a keeps its entries.
    try lists.setMode(testing.io, a, arena, 3000, id, .private);
    _ = try p.sync(1, 0);
    try testing.expectEqual(@as(usize, 1), (try lists.lists(b, arena, "Favorites")).len);
    seen = try lists.lists(a, arena, "Favorites");
    try testing.expect(seen[0].mine and seen[0].mode == .private);
    try testing.expectEqual(@as(usize, 2), seen[0].entries.len);
}

test "a collaborative list is every member's to change, alike on every device, and its owner keeps it as merged" {
    const lists = @import("../library/lists.zig");
    var p = try Devices.init();
    defer p.deinit();
    const arena = p.arena_state.allocator();
    const a = &p.replicas[0];
    const b = &p.replicas[1];
    const c = &p.replicas[2];
    const id = try lists.create(testing.io, a, arena, 1000, "Road Trip");
    try lists.setEntry(a, arena, 1001, id, "a/hal/daisy", "1");
    try lists.setMode(testing.io, a, arena, 1002, id, .collaborative);
    _ = try p.sync(1, 0);

    // b changes it, by its ID as b sees it: one on, one off.
    var seen = try lists.lists(b, arena, "Favorites");
    try testing.expect(!seen[1].mine and seen[1].mode == .collaborative);
    const theirs = seen[1].id;
    try lists.setEntry(b, arena, 2000, theirs, "a/hal/pod-bay", "1");
    try lists.setEntry(b, arena, 2001, theirs, "a/hal/daisy", "");
    seen = try lists.lists(b, arena, "Favorites");
    try testing.expectEqual(@as(usize, 1), seen[1].entries.len);
    try testing.expectEqualStrings("a/hal/pod-bay", seen[1].entries[0].key);

    // a, and c (from b alone), read it alike.
    _ = try p.sync(0, 1);
    _ = try p.sync(2, 1);
    for ([_]*Replica{ a, c }) |r| {
        const l = for (try lists.lists(r, arena, "Favorites")) |l| {
            if (std.mem.endsWith(u8, l.id, id)) break l;
        } else return error.TestUnexpectedResult;
        try testing.expectEqual(@as(usize, 1), l.entries.len);
        try testing.expectEqualStrings("a/hal/pod-bay", l.entries[0].key);
    }

    // The newest write of an entry wins, whoever's: a puts back what b took off.
    try lists.setEntry(a, arena, 3000, id, "a/hal/daisy", "1");
    _ = try p.sync(1, 0);
    try testing.expectEqual(@as(usize, 2), (try lists.lists(b, arena, "Favorites"))[1].entries.len);

    // Made shared, it keeps the entries as merged, and b can't change it.
    try lists.setMode(testing.io, a, arena, 4000, id, .shared);
    _ = try p.sync(1, 0);
    seen = try lists.lists(b, arena, "Favorites");
    try testing.expect(seen[1].mode == .shared);
    try testing.expectEqual(@as(usize, 2), seen[1].entries.len);
    try testing.expectError(error.ReadOnly, lists.setEntry(b, arena, 4001, theirs, "a/hal/hal", "1"));

    // A member's key for another's list holds entries alone: no name, no mode.
    const mine = try std.fmt.allocPrint(arena, "lists/{s}/c/{s}/{s}", .{ std.fmt.bytesToHex(b.personId(), .lower), std.fmt.bytesToHex(a.personId(), .lower), id });
    try b.write(5000, mine, "name", "Hijacked");
    const stats = try p.sync(0, 1);
    try testing.expectEqual(@as(usize, 1), stats.refused);
}

test "batches from devices of people who aren't members are rejected, then accepted once added" {
    var p = try Devices.initAdding(1); // replica 2's person isn't a member
    defer p.deinit();
    const a = &p.replicas[0];
    const c = &p.replicas[2];

    try c.write(1000, "s/00001", "name", "Unadded");
    const rejected = try p.sync(1, 2);
    try testing.expect(rejected.rejected > 0);
    try testing.expectError(error.Missing, p.value(1, "s/00001", "name"));

    // a adds c's person; b hears of it from a, then accepts c's writes,
    // since b didn't claim them in its version vector.
    try a.addMember(2000, try testPerson(3));
    _ = try p.sync(1, 0);
    const accepted = try p.sync(1, 2);
    try testing.expectEqual(@as(usize, 0), accepted.rejected);
    try testing.expectEqualStrings("Unadded", try p.value(1, "s/00001", "name"));
}

test "a device whose certificate doesn't verify writes a fresh one, and its whole stream is accepted" {
    var p = try Devices.init();
    defer p.deinit();
    const c = &p.replicas[2];

    // c's stream starts with a certificate signed for another library.
    var key: keys.CertKey = undefined;
    const sig = try c.person.sign(certMessage(&testkit.strings, libraryId(@splat(9)), c.device(), false).bytes(), null);
    try c.write(0, certKey(&key, c.device()), "user", &(c.personId() ++ sig.toBytes()));
    c.checked_certificate = true; // As an older build would, c doesn't check.
    try c.write(1000, "s/00001", "name", "Daisy");
    try testing.expect((try p.sync(1, 2)).rejected > 0);
    try testing.expectError(error.Missing, p.value(1, "s/00001", "name"));

    // Opened again, it checks, and certifies afresh before writing, even
    // when it writes only private data.
    c.checked_certificate = false;
    c.hlc = .{};
    try c.writePrivate(2000, try std.fmt.allocPrint(p.arena_state.allocator(), "private/{s}/s/x/1", .{std.fmt.bytesToHex(c.personId(), .lower)}), &.{.{ "position", "60000" }});
    try c.write(2000, "s/00002", "name", "Bicycle");
    const stats = try p.sync(1, 2);
    try testing.expectEqual(@as(usize, 0), stats.rejected);
    try testing.expectEqualStrings("Daisy", try p.value(1, "s/00001", "name"));
    try testing.expectEqualStrings("Bicycle", try p.value(1, "s/00002", "name"));
}

test "a device removed has its later writes refused, though its person stays" {
    var p = try Devices.init();
    defer p.deinit();
    const a = &p.replicas[0];
    const c = &p.replicas[2];

    try c.write(1000, "s/00001", "name", "Before");
    _ = try p.sync(0, 2);
    try a.revokeDevice(2000, c.device());
    try c.write(3000, "s/00002", "name", "After");
    _ = try p.sync(1, 0);
    const stats = try p.sync(1, 2);
    try testing.expect(stats.refused > 0);
    try testing.expectEqualStrings("Before", try p.value(1, "s/00001", "name"));
    try testing.expectError(error.Missing, p.value(1, "s/00002", "name"));
    try testing.expect(try c.isMemberPerson(c.personId()));
    try testing.expectError(error.ThisDevice, a.revokeDevice(4000, a.device()));
}

test "a device removing itself has its removal taken, and writes nothing after" {
    var p = try Devices.init();
    defer p.deinit();
    const c = &p.replicas[2];

    try c.write(1000, "s/00001", "name", "Before");
    try c.removeSelf(2000);
    // Refused here, as every other device would refuse it, until it's
    // left; its private stream too.
    try testing.expectError(error.Removed, c.write(3000, "s/00002", "name", "After"));
    try testing.expectError(error.Removed, c.writePrivate(3000, try std.fmt.allocPrint(p.arena_state.allocator(), "private/{s}/s/x/1", .{std.fmt.bytesToHex(c.personId(), .lower)}), &.{.{ "position", "1" }}));
    try c.removeSelf(4000); // Again, as a retried leave: nothing.
    _ = try p.sync(0, 2);
    try testing.expectEqualStrings("Before", try p.value(0, "s/00001", "name"));
    try testing.expectError(error.Missing, p.value(0, "s/00002", "name"));
    // The removal reaches a device that hears of it only from another, and
    // the write after it doesn't, even from the removed device itself.
    _ = try p.sync(1, 0);
    _ = try p.sync(1, 2);
    try testing.expectEqualStrings("Before", try p.value(1, "s/00001", "name"));
    try testing.expectError(error.Missing, p.value(1, "s/00002", "name"));
}

test "the library's creator is a member until removed, for good, as anyone is" {
    var p = try Devices.init();
    defer p.deinit();
    const a = &p.replicas[0];
    const b = &p.replicas[1];

    try testing.expect(try b.isMemberPerson(try testPerson(1)));
    try b.removeMember(2000, try testPerson(1));
    try testing.expectEqual(@as(usize, 2), (try b.members(p.arena_state.allocator())).len);
    try a.write(3000, "s/00003", "name", "After");
    try testing.expect((try p.sync(1, 0)).refused > 0);
    try testing.expectError(error.Missing, p.value(1, "s/00003", "name"));
    _ = try p.sync(2, 1);
    try testing.expect(!try p.replicas[2].isMemberPerson(try testPerson(1)));
    try testing.expectError(error.RemovedForGood, b.addMember(4000, try testPerson(1)));
}

test "a person removed is told from one never a member" {
    var p = try Devices.init();
    defer p.deinit();
    const a = &p.replicas[0];
    const skynet = try testPerson(9);
    try testing.expect(!try a.wasRemovedPerson(skynet));
    try a.addMember(1000, skynet);
    try testing.expect(!try a.wasRemovedPerson(skynet));
    try a.removeMember(2000, skynet);
    try testing.expect(try a.wasRemovedPerson(skynet));
    try testing.expect(!try a.isMemberPerson(skynet));
    try testing.expect(!try a.wasRemovedPerson(try testPerson(1)));
}

test "an invitation later in the same response admits earlier batches" {
    var p = try Devices.initAdding(1);
    defer p.deinit();
    const a = &p.replicas[0];
    const c = &p.replicas[2];

    // a learns c's writes before inviting c's person, so a rejects them;
    // after inviting, a takes them on the next sync.
    try c.write(1000, "s/00002", "name", "Relayed");
    try testing.expect((try p.sync(0, 2)).rejected > 0);
    try a.addMember(2000, try testPerson(3));
    _ = try p.sync(0, 2);
    // b, fresh, gets c's batches and a's invitation in one response from a,
    // in whatever order the devices come.
    const b_stats = try p.sync(1, 0);
    try testing.expectEqual(@as(usize, 0), b_stats.rejected);
    try testing.expect(b_stats.deferred > 0);
    try testing.expectEqualStrings("Relayed", try p.value(1, "s/00002", "name"));
}

test "a device that took a removed device's later writes refills from one that refused them" {
    var p = try Devices.init();
    defer p.deinit();
    const a = &p.replicas[0];
    const b = &p.replicas[1];
    const c = &p.replicas[2];

    try b.write(1000, "s/00001", "name", "before");
    _ = try p.sync(0, 1);
    try a.revokeDevice(2000, b.device());
    try b.write(3000, "s/00001", "name", "after");
    // c hears from b before hearing of the removal, so takes the later write;
    // hearing of it drops it, and refilling from a restores what stands.
    _ = try p.sync(2, 1);
    try testing.expectEqualStrings("after", try p.value(2, "s/00001", "name"));
    _ = try p.sync(2, 0);
    try testing.expect(c.refilling);
    _ = try p.sync(2, 0);
    try testing.expect(!c.refilling);
    try testing.expectEqualStrings("before", try p.value(2, "s/00001", "name"));
    try testing.expect(try c.isMemberPerson(b.personId()));
}

test "a removed member's writes up to the cutoff stand, and later ones are refused" {
    var p = try Devices.init();
    defer p.deinit();
    const a = &p.replicas[0];
    const b = &p.replicas[1];

    try b.write(1000, "s/00001", "name", "before");
    _ = try p.sync(0, 1);
    try a.removeMember(2000, try testPerson(2));
    try b.write(3000, "s/00001", "name", "after");
    try b.write(3000, "s/00002", "name", "new");
    const stats = try p.sync(0, 1);
    try testing.expectEqual(@as(usize, 2), stats.refused);
    try testing.expectEqualStrings("before", try p.value(0, "s/00001", "name"));
    try testing.expectError(error.Missing, p.value(0, "s/00002", "name"));
}

test "a device that took a removed member's later writes refills from one that refused them" {
    var p = try Devices.init();
    defer p.deinit();
    const a = &p.replicas[0];
    const b = &p.replicas[1];

    try b.write(1000, "s/00001", "name", "before");
    _ = try p.sync(0, 1);
    try a.removeMember(2000, try testPerson(2));
    try b.write(3000, "s/00001", "name", "after");
    try b.write(3000, "s/00002", "name", "new");
    // c hears from b before hearing of the removal, so takes the later writes.
    _ = try p.sync(2, 1);
    try testing.expectEqualStrings("after", try p.value(2, "s/00001", "name"));
    // Hearing of it drops them, and refilling from a restores what stands.
    _ = try p.sync(2, 0);
    _ = try p.sync(2, 0);
    try testing.expectEqualStrings("before", try p.value(2, "s/00001", "name"));
    try testing.expectError(error.Missing, p.value(2, "s/00002", "name"));
    // b's later writes stay refused, from b or anyone.
    _ = try p.sync(2, 1);
    try testing.expectEqualStrings("before", try p.value(2, "s/00001", "name"));
    _ = try p.sync(0, 2);
    try testing.expectEqualStrings("before", try p.value(0, "s/00001", "name"));
}

test "private data reaches its person's other devices, directly, and no one else" {
    var p = try Devices.init();
    defer p.deinit();
    const a = &p.replicas[0];
    const b = &p.replicas[1];
    // b2 is another device of b's person.
    var b2 = try Replica.open(testing.allocator, testing.io, &testkit.strings, ":memory:", try testPerson(1), .{ .device = @splat(42), .person = Identity.from(&testkit.strings, @splat(2)).person });
    defer b2.close();
    const key = try std.fmt.allocPrint(p.arena_state.allocator(), "private/{s}/s/hal/03-daisy", .{std.fmt.bytesToHex(b.personId(), .lower)});

    try b.write(1000, "s/hal/03-daisy", "name", "Daisy");
    try b.writePrivate(2000, key, &.{ .{ "position", "1234" }, .{ "duration", "7000" } });
    // a, another person, gets b's public writes but not its private ones.
    _ = try p.sync(0, 1);
    try testing.expectEqualStrings("Daisy", try p.value(0, "s/hal/03-daisy", "name"));
    try testing.expectError(error.Missing, p.value(0, key, "position"));
    // Nor can a relay them: b2 learns nothing private through a, and isn't
    // misled into thinking it has.
    _ = try replica_sync(p.arena_state.allocator(), &b2, a);
    try testing.expectEqual(@as(i64, 0), try b2.db.scalar("SELECT count(*) FROM winners WHERE key LIKE 'private/%'"));
    _ = try replica_sync(p.arena_state.allocator(), &b2, b);
    const s = try b2.db.prepare("SELECT value FROM winners WHERE key = ?1 AND field = 'position'");
    defer s.finalize();
    try s.bind(.{key});
    try testing.expect(try s.step());
    try testing.expectEqualStrings("1234", s.blob(0));
}

test "private data written by anyone but its person's private stream is refused" {
    var p = try Devices.init();
    defer p.deinit();
    const b = &p.replicas[1];
    const c = &p.replicas[2];
    // c forges into b's private data, from its public stream.
    const key = try std.fmt.allocPrint(p.arena_state.allocator(), "private/{s}/s/hal/03-daisy", .{std.fmt.bytesToHex(b.personId(), .lower)});
    try c.write(1000, key, "position", "1");
    const stats = try p.sync(0, 2);
    try testing.expectEqual(@as(usize, 1), stats.refused);
    // And writePrivate takes only this person's keys.
    try testing.expectError(error.NotPrivate, c.writePrivate(1000, key, &.{.{ "position", "1" }}));
}

test "a device that lost its replica gets its own private data back" {
    var p = try Devices.init();
    defer p.deinit();
    const b = &p.replicas[1];
    const key = try std.fmt.allocPrint(p.arena_state.allocator(), "private/{s}/s/hal/03-daisy", .{std.fmt.bytesToHex(b.personId(), .lower)});
    try b.write(1000, "s/hal/03-daisy", "name", "Daisy");
    try b.writePrivate(2000, key, &.{.{ "position", "1234" }});
    // b2 is b's device again, with its replica lost (as tvOS may purge
    // one), rebuilt from a device of its person's.
    var b2 = try Replica.open(testing.allocator, testing.io, &testkit.strings, ":memory:", try testPerson(1), .{ .device = @splat(2), .person = Identity.from(&testkit.strings, @splat(2)).person });
    defer b2.close();
    try testing.expectEqualSlices(u8, &b.device(), &b2.device());
    const stats = try replica_sync(p.arena_state.allocator(), &b2, b);
    try testing.expectEqual(@as(usize, 0), stats.refused);
    const s = try b2.db.prepare("SELECT value FROM winners WHERE key = ?1 AND field = 'position'");
    defer s.finalize();
    try s.bind(.{key});
    try testing.expect(try s.step());
    try testing.expectEqualStrings("1234", s.blob(0));
}

test "a device whose first write is private is still certified" {
    var p = try Devices.init();
    defer p.deinit();
    const b = &p.replicas[1];
    const key = try std.fmt.allocPrint(p.arena_state.allocator(), "private/{s}/s/hal/03-daisy", .{std.fmt.bytesToHex(b.personId(), .lower)});
    try b.writePrivate(1000, key, &.{.{ "position", "1" }});
    const stats = try p.sync(0, 1);
    try testing.expectEqual(@as(usize, 0), stats.rejected);
    try testing.expect(try p.replicas[0].certifiedPerson(b.device(), &.{}) != null);
}

test "a private stream without its certificate is sent only to its own person" {
    var p = try Devices.init();
    defer p.deinit();
    const arena = p.arena_state.allocator();
    const b = &p.replicas[1];
    const key = try std.fmt.allocPrint(arena, "private/{s}/s/hal/03-daisy", .{std.fmt.bytesToHex(b.personId(), .lower)});
    try b.writePrivate(2000, key, &.{.{ "position", "1234" }});
    // As on a device that took the stream before the certificate, which
    // travels on the public one.
    try b.db.exec("DELETE FROM winners WHERE key >= 'certificates/' AND key < 'certificates0' AND field = 'private'");
    const private = b.private_pair.public_key.toBytes();
    const others = try b.readableVector(arena, p.replicas[2].personId());
    for (others) |entry| try testing.expect(!std.mem.eql(u8, &entry.device, &private));
    var found = false;
    for (try b.readableVector(arena, b.personId())) |entry| found = found or std.mem.eql(u8, &entry.device, &private);
    try testing.expect(found);
}

test "frames and requests that claim more than they hold are refused" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var budget: usize = max_batch_bytes;

    // A value longer than any, then a batch's text past its budget.
    var frame: std.Io.Writer.Allocating = .init(arena);
    try writeOpFrame(&frame.writer, .{ .seq = 1, .hlc = 0, .kind = op_.Kind.lww, .key = "k", .field = "f", .value = "v" });
    var r: std.Io.Reader = .fixed(frame.written());
    _ = try readOpFrame(&r, arena, @splat(0), @splat(0), 1, &budget);
    const long = try arena.dupe(u8, frame.written());
    std.mem.writeInt(u32, long[1 + 8 + 8 + 1 + 2 + 1 + 2 + 1 ..][0..4], max_value_len + 1, .little);
    r = .fixed(long);
    try testing.expectError(error.Malformed, readOpFrame(&r, arena, @splat(0), @splat(0), 1, &budget));
    r = .fixed(frame.written());
    budget = 2;
    try testing.expectError(error.Malformed, readOpFrame(&r, arena, @splat(0), @splat(0), 1, &budget));

    // A vector that names more devices than it has bytes for.
    var vector: [4]u8 = undefined;
    std.mem.writeInt(u32, &vector, std.math.maxInt(u32), .little);
    r = .fixed(&vector);
    try testing.expectError(error.Malformed, readVector(arena, &r));
    std.mem.writeInt(u32, &vector, max_vector_entries, .little);
    r = .fixed(&vector);
    try testing.expectError(error.EndOfStream, readVector(arena, &r));
}

/// Writes, in one transaction, four values whose keys', fields', and
/// values' bytes come to `text` (`<type>/1` to `<type>/4`, field `v`).
fn writeText(r: *Replica, arena: std.mem.Allocator, @"type": u8, text: usize) !void {
    const each = text / 4 - 4;
    const value = try arena.alloc(u8, each + text % 4);
    @memset(value, 'x');
    try r.begin();
    errdefer r.rollback();
    for (0..4) |i| try r.write(1000, &.{ @"type", '/', '1' + @as(u8, @intCast(i)) }, "v", if (i == 3) value else value[0..each]);
    try r.commit();
}

test "a batch of the contract's 16 MiB of text is taken, and one a byte more refused" {
    var p = try Devices.init();
    defer p.deinit();
    const arena = p.arena_state.allocator();
    const a = &p.replicas[0];
    const b = &p.replicas[1];
    try writeText(a, arena, 's', max_batch_bytes);
    var frames: std.Io.Writer.Allocating = .init(arena);
    _ = try writeSync(a, arena, try b.requestVector(arena), b.personId(), @splat(0), &frames.writer);
    const binding: replica.Binding = .{ .request = @splat(0), .sender = a.device() };

    // A byte more in the last value: past the batch's text, refused as
    // such before its signature is checked.
    const each = max_batch_bytes / 4 - 4;
    const header = 1 + 32 + 8 + 4 + 64 + 1;
    const op_head = 1 + 8 + 8 + 1 + 2 + 3 + 2 + 1;
    const last_len = header + 3 * (op_head + 4 + each) + op_head;
    try testing.expectEqual(@as(u32, each), std.mem.readInt(u32, frames.written()[last_len..][0..4], .little));
    const longer = try std.mem.concat(arena, u8, &.{ frames.written()[0 .. last_len + 4], "x", frames.written()[last_len + 4 ..] });
    std.mem.writeInt(u32, longer[last_len..][0..4], each + 1, .little);
    var r: std.Io.Reader = .fixed(longer);
    try testing.expectError(error.Malformed, readSync(b, &r, null, binding));
    try testing.expectError(error.Missing, p.value(1, "s/1", "v"));

    // At the limit, taken.
    r = .fixed(frames.written());
    _ = try readSync(b, &r, null, binding);
    try testing.expectEqual(each, (try p.value(1, "s/4", "v")).len);
}

test "a transaction's writes past a batch's text are signed as two batches, each taken" {
    var p = try Devices.init();
    defer p.deinit();
    const arena = p.arena_state.allocator();
    const a = &p.replicas[0];
    const before = try a.db.scalar("SELECT count(*) FROM batches");
    try writeText(a, arena, 's', max_batch_bytes + 1);
    try testing.expectEqual(before + 2, try a.db.scalar("SELECT count(*) FROM batches"));
    _ = try p.sync(1, 0);
    try testing.expectEqual(max_batch_bytes / 4 - 4 + 1, (try p.value(1, "s/4", "v")).len);
}

test "batches held back for a response's end: one at a batch's most, not two" {
    var p = try Devices.initAdding(1); // replica 2's person isn't a member
    defer p.deinit();
    const arena = p.arena_state.allocator();
    const c = &p.replicas[2];
    // Held back, as c's person may yet be added, then rejected.
    try writeText(c, arena, 's', max_batch_bytes);
    const held = try p.sync(1, 2);
    try testing.expect(held.rejected >= 4);
    // Two batches of a batch's most, past 32 MiB held back: refused.
    try writeText(c, arena, 't', max_batch_bytes);
    try testing.expectError(error.Malformed, p.sync(1, 2));
}

test "a private write holds one to a batch's worth of fields" {
    var p = try Devices.init();
    defer p.deinit();
    const b = &p.replicas[1];
    const key = try std.fmt.allocPrint(p.arena_state.allocator(), "private/{s}/s/hal/03-daisy", .{std.fmt.bytesToHex(b.personId(), .lower)});
    try testing.expectError(error.BadBatchSize, b.writePrivate(1000, key, &.{}));
    const many = try p.arena_state.allocator().alloc([2][]const u8, merkle.max_leaves + 1);
    for (many) |*f| f.* = .{ "position", "1" };
    try testing.expectError(error.BadBatchSize, b.writePrivate(1000, key, many));
    try b.writePrivate(1000, key, many[0..merkle.max_leaves]);
    // Nor more text than a batch's.
    const value = try p.arena_state.allocator().alloc(u8, max_value_len);
    @memset(value, 'x');
    const large: [4][2][]const u8 = @splat(.{ "a", value });
    try testing.expectError(error.TooLong, b.writePrivate(1000, key, &large));
}

test "a connection learns of devices another added" {
    const path = "/tmp/ferry-keys-test.db";
    std.Io.Dir.cwd().deleteFile(testing.io, path) catch {};
    defer std.Io.Dir.cwd().deleteFile(testing.io, path) catch {};
    const creator = (try personKeyPair(&testkit.strings, @splat(1))).public_key.toBytes();
    var a = try Replica.open(testing.allocator, testing.io, &testkit.strings, path, creator, .from(&testkit.strings, @splat(1)));
    defer a.close();
    var b = try Replica.open(testing.allocator, testing.io, &testkit.strings, path, creator, .from(&testkit.strings, @splat(1)));
    defer b.close();
    const id = try b.deviceId(@splat(9));
    try testing.expectEqualSlices(u8, &@as(Device, @splat(9)), &(try a.keyOf(id)));
    try testing.expectError(error.Sqlite, a.keyOf(id + 1));
}

test "two connections writing in turn, refreshing first, never reuse a sequence number" {
    const path = "/tmp/ferry-refresh-test.db";
    std.Io.Dir.cwd().deleteFile(testing.io, path) catch {};
    defer std.Io.Dir.cwd().deleteFile(testing.io, path) catch {};
    const creator = (try personKeyPair(&testkit.strings, @splat(1))).public_key.toBytes();
    var a = try Replica.open(testing.allocator, testing.io, &testkit.strings, path, creator, .from(&testkit.strings, @splat(1)));
    defer a.close();
    var b = try Replica.open(testing.allocator, testing.io, &testkit.strings, path, creator, .from(&testkit.strings, @splat(1)));
    defer b.close();
    try a.write(1000, "s/a", "name", "A");
    try b.refresh();
    try b.write(2000, "s/b", "name", "B");
    try a.refresh();
    try a.write(3000, "s/c", "name", "C");
    // The device's writes are numbered 1 (its certificate) through 4.
    try testing.expectEqual(@as(u64, 4), a.seq);
    try testing.expectEqual(@as(i64, 4), try a.db.scalar("SELECT count(DISTINCT seq) FROM winners WHERE device = 1"));
}

test "a device's write after a restart, or a clock step back, doesn't lose to its own earlier one" {
    const path = "/tmp/ferry-clock-test.db";
    std.Io.Dir.cwd().deleteFile(testing.io, path) catch {};
    defer std.Io.Dir.cwd().deleteFile(testing.io, path) catch {};
    const creator = (try personKeyPair(&testkit.strings, @splat(1))).public_key.toBytes();
    {
        var a = try Replica.open(testing.allocator, testing.io, &testkit.strings, path, creator, .from(&testkit.strings, @splat(1)));
        defer a.close();
        try a.write(5000, "s/a", "name", "first");
    }
    var a = try Replica.open(testing.allocator, testing.io, &testkit.strings, path, creator, .from(&testkit.strings, @splat(1)));
    defer a.close();
    var b = try Replica.open(testing.allocator, testing.io, &testkit.strings, path, creator, .from(&testkit.strings, @splat(1)));
    defer b.close();
    // The wall clock has stepped back since.
    try a.write(1000, "s/a", "name", "second");
    // Another connection to the same replica wrote meanwhile, later still.
    try b.write(9000, "s/b", "name", "x");
    try a.refresh();
    try a.write(2000, "s/b", "name", "y");
    const s = try a.db.prepare("SELECT key, value FROM winners WHERE field = 'name' ORDER BY key");
    defer s.finalize();
    try testing.expect(try s.step());
    try testing.expectEqualStrings("second", s.blob(1));
    try testing.expect(try s.step());
    try testing.expectEqualStrings("y", s.blob(1));
}

test "a rolled-back transaction forgets the devices it learned of" {
    var p = try Devices.init();
    defer p.deinit();
    const a = &p.replicas[0];
    const known = a.keys.items.len;
    try a.begin();
    const stranger: Device = @splat(0x42);
    const id = try a.deviceId(stranger);
    try testing.expectEqual(@as(i64, @intCast(known + 1)), id);
    a.rollback();
    try testing.expectEqual(known, a.keys.items.len);
    try testing.expect(a.ids.get(stranger) == null);
    // The id is handed out again, to another device, and means that one.
    const other: Device = @splat(0x43);
    try testing.expectEqual(id, try a.deviceId(other));
    try testing.expectEqual(other, try a.keyOf(id));
}

/// A device's library and its collection, the collection taking its
/// membership from the library.
const Split = struct {
    library: Replica,
    collection: Replica,

    /// Opens both; `self` must stay put after, as the collection holds the
    /// library's address.
    fn open(self: *Split, creator: Device, identity: replica.Identity) !void {
        self.library = try Replica.open(testing.allocator, testing.io, &testkit.strings, ":memory:", creator, identity);
        self.library.role = .library;
        self.collection = try Replica.open(testing.allocator, testing.io, &testkit.strings, ":memory:", creator, identity);
        self.collection.role = .collection;
        self.collection.library = @import("../app/id.zig").collection(self.library.library, "_hal._tcp");
        self.collection.membership = &self.library;
    }

    fn close(self: *Split) void {
        self.collection.close();
        self.library.close();
    }
};

test "a collection admits by its library's membership, and holds no membership of its own" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const creator = try testPerson(1);
    var a: Split = undefined;
    try a.open(creator, .from(&testkit.strings, @splat(1)));
    defer a.close();
    var b: Split = undefined;
    try b.open(creator, .from(&testkit.strings, @splat(2)));
    defer b.close();
    try a.library.addMember(1, try testPerson(2));

    // a writes in its collection: its certificate goes in its library.
    try a.collection.write(2, "s/1", "name", "Daisy");
    try testing.expectEqual(@as(i64, 0), try a.collection.db.scalar("SELECT count(*) FROM winners WHERE key LIKE 'certificates/%'"));
    try testing.expect(try a.library.db.scalar("SELECT count(*) FROM winners WHERE key LIKE 'certificates/%'") > 0);
    try testing.expect(!std.mem.eql(u8, &a.collection.library, &a.library.library));

    // b takes the collection only once its library certifies a.
    _ = try sync(arena, &b.collection, &a.collection);
    try testing.expectEqual(@as(i64, 0), try b.collection.db.scalar("SELECT count(*) FROM winners WHERE key = 's/1'"));
    _ = try sync(arena, &b.library, &a.library);
    _ = try sync(arena, &b.collection, &a.collection);
    try testing.expectEqual(@as(i64, 1), try b.collection.db.scalar("SELECT count(*) FROM winners WHERE key = 's/1'"));
    try testing.expect(try b.collection.isMemberPerson(try testPerson(2)));

    // A name, the library's, written through the collection: its library's.
    try a.collection.write(3, "names/" ++ @as([64]u8, @splat('a')), "name", "Hal");
    try a.collection.write(4, "s/2", "name", "Bicycle");
    try testing.expectEqual(@as(i64, 0), try a.collection.db.scalar("SELECT count(*) FROM winners WHERE key LIKE 'names/%'"));
    try testing.expectEqual(@as(i64, 1), try a.library.db.scalar("SELECT count(*) FROM winners WHERE key LIKE 'names/%'"));
    _ = try sync(arena, &b.collection, &a.collection);
    try testing.expectEqual(@as(i64, 1), try b.collection.db.scalar("SELECT count(*) FROM winners WHERE key = 's/2'"));
    // And the collection's own content, written to the library: refused.
    try a.library.write(5, "s/3", "name", "Pod Bay");
    _ = try sync(arena, &b.library, &a.library);
    try testing.expectEqual(@as(i64, 0), try b.library.db.scalar("SELECT count(*) FROM winners WHERE key = 's/3'"));

    // a removed from the library: b's collection takes nothing more of its,
    // and writes its own cutoff, in its own numbering, as it learns of it.
    try b.library.revokeDevice(6, a.library.device());
    try a.collection.write(7, "s/4", "name", "After");
    _ = try sync(arena, &b.collection, &a.collection);
    try testing.expectEqual(@as(i64, 0), try b.collection.db.scalar("SELECT count(*) FROM winners WHERE key = 's/4'"));
    try b.collection.applyRevocations(8);
    // Through all it held: its first two writes.
    try testing.expectEqual(@as(?u64, 2), try b.collection.revoked(a.collection.device()));
}

test "two connections write as one device, each numbering its stream as it stands" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const path = try std.fmt.allocPrintSentinel(arena, ".zig-cache/tmp/{s}/r.db", .{tmp.sub_path}, 0);
    const creator = try testPerson(1);
    var a = try Replica.open(testing.allocator, testing.io, &testkit.strings, path, creator, .from(&testkit.strings, @splat(1)));
    defer a.close();
    var b = try Replica.open(testing.allocator, testing.io, &testkit.strings, path, creator, .from(&testkit.strings, @splat(1)));
    defer b.close();
    try a.write(1, "s/1", "name", "Daisy");
    try b.write(2, "s/2", "name", "Bicycle");
    try a.write(3, "s/3", "name", "Pod Bay");
    // Every write's number, once each.
    try testing.expectEqual(@as(i64, 4), try a.db.scalar("SELECT count(*) FROM winners WHERE device = 1"));
    var other = try Replica.open(testing.allocator, testing.io, &testkit.strings, ":memory:", creator, .from(&testkit.strings, @splat(2)));
    defer other.close();
    _ = try sync(arena, &other, &a);
    try testing.expectEqual(@as(i64, 3), try other.db.scalar("SELECT count(*) FROM winners WHERE key LIKE 's/%'"));
}

test "a certificate's verdict, kept, is the same" {
    const strings = &testkit.strings;
    const person = std.crypto.sign.Ed25519.KeyPair.generate(std.testing.io);
    const device = std.crypto.sign.Ed25519.KeyPair.generate(std.testing.io).public_key.toBytes();
    const library: op_.Library = @splat(7);
    var cert: [96]u8 = undefined;
    cert[0..32].* = person.public_key.toBytes();
    cert[32..96].* = (try person.sign(certMessage(strings, library, device, false).bytes(), null)).toBytes();
    for (0..2) |_| {
        try std.testing.expectEqual(person.public_key.toBytes(), replica.verifyCertificate(strings, library, device, false, cert).?);
        try std.testing.expectEqual(@as(?Device, null), replica.verifyCertificate(strings, library, device, true, cert));
    }
    cert[40] ^= 1;
    for (0..2) |_| try std.testing.expectEqual(@as(?Device, null), replica.verifyCertificate(strings, library, device, false, cert));
}
