//! The libraries two devices' people have in common, as the device asked
//! says: what a device found nearby serves (for syncing, a library's
//! devices told from others, and invitations), told only to a member's
//! device, as DNS-SD's records tell no one.
//!
//! A device asks another, in a session (session.zig), whose hello proves
//! which device answers, a request signed by its person (as it
//! may hold no certificate for a library the other serves), for that device
//! alone and within ten minutes:
//!
//! person ID (32) | time, Unix milliseconds (8) | recipient's device ID
//! (32) | signature (64), over `<suite> libraries` and the rest
//!
//! The other answers only of libraries listing the asker's person as a
//! member, or as removed (so a removed person's device, which no sync
//! would otherwise reach, syncs and is told so, then leaves), saying
//! nothing of its own person (which would link a person's devices for
//! anyone asking): a count (4), then for each its
//! creator's ID (32, as a library's ID is of it), its member count (4), the
//! ID of the app's collection of it this device serves (16), and its name's
//! length (2) and name.

const std = @import("std");
const priority = @import("priority.zig");
const Io = std.Io;
const Ed25519 = std.crypto.sign.Ed25519;
const strings_ = @import("../app/strings.zig");
const Strings = strings_.Strings;
const session = @import("session.zig");
const deadline = @import("deadline.zig");
const names_ = @import("../library/names.zig");
const id_ = @import("../app/id.zig");
const Store = @import("../library/store.zig").Store;

/// How far a request's time may be from the answerer's.
const freshness_ms = 10 * 60 * 1000;
const request_len = 32 + 8 + 32 + 64;

/// What a request's signature covers.
fn message(strings: *const Strings, signed: []const u8) strings_.Message(strings_.max_len + 16 + 32 + 8 + 32) {
    return .of(&.{ strings.suite.name, " libraries", signed });
}

pub fn writeRequest(strings: *const Strings, person: Ed25519.KeyPair, time_ms: u64, recipient: [32]u8) ![request_len]u8 {
    var out: [request_len]u8 = undefined;
    out[0..32].* = person.public_key.toBytes();
    std.mem.writeInt(u64, out[32..40], time_ms, .little);
    out[40..72].* = recipient;
    out[72..].* = (try person.sign(message(strings, out[0..72]).bytes(), null)).toBytes();
    return out;
}

/// The person a request is from, checked: its signature, its time, and that
/// it's for `recipient`.
pub fn readRequest(strings: *const Strings, body: []const u8, now_ms: u64, recipient: [32]u8) ![32]u8 {
    if (body.len != request_len) return error.Malformed;
    const person = body[0..32].*;
    const key = Ed25519.PublicKey.fromBytes(person) catch return error.BadSignature;
    Ed25519.Signature.fromBytes(body[72..][0..64].*).verify(message(strings, body[0..72]).bytes(), key) catch return error.BadSignature;
    const time_ms = std.mem.readInt(u64, body[32..40], .little);
    if (@max(now_ms, time_ms) - @min(now_ms, time_ms) > freshness_ms) return error.Stale;
    if (!std.mem.eql(u8, body[40..72], &recipient)) return error.WrongRecipient;
    return person;
}

/// A library of the answering device's that lists the asker's person.
pub const Held = struct {
    creator: [32]u8,
    members: u32,
    /// The app's collection of it the answering device serves.
    collection: [16]u8,
    name: []const u8,

    pub fn library(h: Held) [16]u8 {
        return id_.library(h.creator);
    }
};

/// What a device answered: who it is (its device ID, proved by the
/// session's hello), and the libraries it says it holds of the asker's
/// person, believed of what it serves only as a sync proves it.
pub const Answer = struct {
    device: [32]u8,
    libraries: []const Held,

    /// Whether it serves the replica `id` names: a library's membership, or
    /// a collection of one.
    pub fn serves(a: Answer, id: [16]u8) bool {
        for (a.libraries) |h| if (std.mem.eql(u8, &h.library(), &id) or std.mem.eql(u8, &h.collection, &id)) return true;
        return false;
    }
};

pub fn writeAnswer(arena: std.mem.Allocator, held: []const Held) ![]u8 {
    var out: Io.Writer.Allocating = .init(arena);
    try out.writer.writeInt(u32, @intCast(held.len), .little);
    for (held) |h| {
        try out.writer.writeAll(&h.creator);
        try out.writer.writeInt(u32, h.members, .little);
        try out.writer.writeAll(&h.collection);
        const name = h.name[0..@min(h.name.len, 1024)];
        try out.writer.writeInt(u16, @intCast(name.len), .little);
        try out.writer.writeAll(name);
    }
    return out.written();
}

pub fn readAnswer(arena: std.mem.Allocator, device: [32]u8, bytes: []const u8) !Answer {
    var r: Io.Reader = .fixed(bytes);
    var out: Answer = .{ .device = device, .libraries = &.{} };
    const n = r.takeInt(u32, .little) catch return error.Malformed;
    if (n > 4096) return error.Malformed;
    var held: std.ArrayList(Held) = .empty;
    for (0..n) |_| {
        var h: Held = undefined;
        r.readSliceAll(&h.creator) catch return error.Malformed;
        h.members = r.takeInt(u32, .little) catch return error.Malformed;
        r.readSliceAll(&h.collection) catch return error.Malformed;
        const len = r.takeInt(u16, .little) catch return error.Malformed;
        h.name = try arena.dupe(u8, r.take(len) catch return error.Malformed);
        try held.append(arena, h);
    }
    if (r.seek != bytes.len) return error.Malformed;
    out.libraries = held.items;
    return out;
}

/// The answer to a request from another device's person (`body`), checked
/// as for this device: the libraries of `store`'s that list them, as a
/// member or as removed.
pub fn answerFor(store: *const Store, io: Io, arena: std.mem.Allocator, body: []const u8) ![]u8 {
    const now: u64 = @intCast(Io.Timestamp.now(io, .real).toMilliseconds());
    const person = try readRequest(store.membership_strings, body, now, try store.device());
    var out: std.ArrayList(Held) = .empty;
    for (try store.places(arena)) |place| {
        var r = try store.openMembershipIn(arena, place);
        defer r.close();
        if (!try r.isMemberPerson(person) and !try r.wasRemovedPerson(person)) continue;
        const id = std.fmt.bytesToHex(r.library, .lower);
        try out.append(arena, .{
            .creator = try store.creatorIn(arena, place),
            .members = @intCast((try r.members(arena)).len),
            .collection = id_.collection(r.library, store.strings.app.service_type),
            .name = names_.nameOf(try names_.names(&r, arena), &id) orelse "",
        });
    }
    return writeAnswer(arena, out.items);
}

/// Who asks: its suite's strings (the session's, and the request's
/// domain) and its person.
pub const Asker = struct {
    strings: *const Strings,
    person: Ed25519.KeyPair,
};

/// Asks the device at `base` (`http://hal.local:51234`) which libraries
/// list the asker's person as a member, in a session of its own, within
/// `timeout_ms`.
pub fn ask(io: Io, arena: std.mem.Allocator, asker: Asker, base: []const u8, now_ms: u64, timeout_ms: i64) !Answer {
    return deadline.within(io, timeout_ms, askNow, .{ io, arena, asker, base, now_ms, timeout_ms });
}

fn askNow(io: Io, arena: std.mem.Allocator, asker: Asker, base: []const u8, now_ms: u64, timeout_ms: i64) !Answer {
    var connection = try @import("sync.zig").connect(io, base);
    defer connection.close(io);
    var reader_buf: [64 * 1024]u8 = undefined;
    var writer_buf: [4096]u8 = undefined;
    var reader = connection.reader(io, &reader_buf);
    var writer = connection.writer(io, &writer_buf);
    var s = try session.initiate(io, asker.strings, &reader.interface, &writer.interface);
    const body = try writeRequest(asker.strings, asker.person, now_ms, s.device);
    try s.send(arena, .libraries, &.{&body});
    return switch (try s.answer(io, arena, timeout_ms, .held)) {
        .given => |answer| readAnswer(arena, s.device, answer),
        .refused => |r| r.reason.err(),
    };
}

/// How long a device found nearby has to answer, as one asleep (a phone
/// whose app is suspended, still advertised) never does.
pub const nearby_ms = 3000;

/// Asks each of `bases` at once, each within `nearby_ms`; each one's answer,
/// else why it gave none. `arena` must be thread-safe, as an
/// `ArenaAllocator` over a thread-safe allocator is.
pub fn askAll(io: Io, arena: std.mem.Allocator, asker: Asker, bases: []const []const u8, now_ms: u64) ![]const anyerror!Answer {
    const out = try arena.alloc(anyerror!Answer, bases.len);
    const Task = struct {
        fn run(o: *anyerror!Answer, io_: Io, a: std.mem.Allocator, who: Asker, base: []const u8, now: u64) void {
            priority.background();
            o.* = ask(io_, a, who, base, now, nearby_ms);
        }
    };
    var group: Io.Group = .init;
    errdefer group.cancel(io);
    for (bases, out) |b, *o| {
        o.* = error.Canceled;
        try group.concurrent(io, Task.run, .{ o, io, arena, asker, b, now_ms });
    }
    try group.await(io);
    return out;
}

test "a request is the person's, for its recipient, and fresh" {
    const strings = &@import("../testkit.zig").strings;
    const person = try Ed25519.KeyPair.generateDeterministic(@splat(7));
    const hal: [32]u8 = @splat(3);
    const body = try writeRequest(strings, person, 1_000_000, hal);
    try std.testing.expectEqualSlices(u8, &person.public_key.toBytes(), &try readRequest(strings, &body, 1_000_000 + 60_000, hal));
    try std.testing.expectError(error.Stale, readRequest(strings, &body, 1_000_000 + freshness_ms + 1, hal));
    try std.testing.expectError(error.WrongRecipient, readRequest(strings, &body, 1_000_000, @splat(4)));
    var changed = body;
    changed[33] ^= 1;
    try std.testing.expectError(error.BadSignature, readRequest(strings, &changed, 1_000_000, hal));
}

test "an answer reads back as written" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const written = try writeAnswer(arena, &.{ .{ .creator = @splat(1), .members = 2, .collection = @splat(5), .name = "Home" }, .{ .creator = @splat(2), .members = 1, .collection = @splat(6), .name = "" } });
    const read = try readAnswer(arena, @splat(3), written);
    try std.testing.expectEqual(@as(usize, 2), read.libraries.len);
    try std.testing.expectEqualStrings("Home", read.libraries[0].name);
    try std.testing.expectEqual(@as(u32, 2), read.libraries[0].members);
    try std.testing.expect(read.serves(@splat(6)) and read.serves(id_.library(@splat(1))) and !read.serves(@splat(7)));
    try std.testing.expectError(error.Malformed, readAnswer(arena, @splat(3), written[0 .. written.len - 1]));
    try std.testing.expectError(error.Malformed, readAnswer(arena, @splat(3), try std.mem.concat(arena, u8, &.{ written, "x" })));
}

// Fuzz targets: what another device sends, as `std.testing.fuzz` varies it.

const testkit = @import("../testkit.zig");

fn fuzzLibraries(_: void, smith: *std.testing.Smith) !void {
    var buf: [16 << 10]u8 = undefined;
    const bytes = buf[0..smith.slice(&buf)];
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    _ = readRequest(&testkit.strings, bytes, 1_000_000, @splat(3)) catch {};
    const answer = readAnswer(arena_state.allocator(), @splat(3), bytes) catch return;
    try std.testing.expect(answer.libraries.len <= 4096);
}

test "fuzz: libraries in common, asked and answered" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const held: []const Held = &.{.{ .creator = @splat(1), .members = 2, .collection = @splat(2), .name = "Den" }};
    const answer = try writeAnswer(arena, held);
    const person = try Ed25519.KeyPair.generateDeterministic(@splat(4));
    const request = try writeRequest(&testkit.strings, person, 1_000_000, @splat(3));
    const seeds = try arena.alloc([]const u8, 2);
    for (seeds, [_][]const u8{ answer, &request }) |*s, b| s.* = try std.mem.concat(arena, u8, &.{ std.mem.asBytes(&std.mem.nativeToLittle(u32, @intCast(b.len))), b });
    try std.testing.fuzz({}, fuzzLibraries, .{ .corpus = seeds });
}
