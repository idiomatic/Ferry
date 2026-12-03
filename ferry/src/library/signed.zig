//! A device's word for another device, over bytes Ferry leaves unread
//! (a request a layer over Ferry sends, as for a folder's file): signed
//! as this device, for one device, at a time, in one collection; the other
//! checking it's a member's device, not removed, and lately. Its 200 bytes:
//!
//! device ID (32) | certificate (96) | time, Unix milliseconds (8) |
//! signature (64)
//!
//! The signature is over the suite's `signed` separator (`<suite> signed`),
//! the collection's ID, the recipient's device ID, the time, and the bytes,
//! so it holds for nothing else: no other request, device, or collection.
//! None checked is kept, so one seen can be sent again while fresh: one
//! alone authorizes a read, never a change.

const std = @import("std");
const Ed25519 = std.crypto.sign.Ed25519;
const replica_ = @import("../replica/replica.zig");
const Replica = replica_.Replica;
const strings_ = @import("../app/strings.zig");
const Strings = strings_.Strings;

pub const len = 32 + 96 + 8 + 64;

/// How far apart a signature's time and the checker's clock may be.
pub const freshness_ms = 10 * 60 * 1000;

/// What follows the suite's name in the separator.
pub const role = strings_.signed_role;

/// The separator: the suite's name and `role`.
pub fn separator(strings: *const Strings) strings_.Separator {
    return .of(&.{ strings.suite.name, role });
}

/// Who signed: a device, and its person.
pub const Signer = struct { device: [32]u8, person: [32]u8 };

pub const Error = error{ BadSignature, Stale, NotAMember };

fn message(arena: std.mem.Allocator, strings: *const Strings, id: [16]u8, recipient: [32]u8, time_ms: u64, bytes: []const u8) ![]u8 {
    var time: [8]u8 = undefined;
    std.mem.writeInt(u64, &time, time_ms, .little);
    return std.mem.concat(arena, u8, &.{ separator(strings).bytes(), &id, &recipient, &time, bytes });
}

/// `bytes`, signed by `r`'s device for `recipient`'s, at `time_ms`.
pub fn sign(arena: std.mem.Allocator, r: *const Replica, recipient: [32]u8, time_ms: u64, bytes: []const u8) ![len]u8 {
    var out: [len]u8 = undefined;
    out[0..32].* = r.device();
    out[32..128].* = try r.certificate(false);
    std.mem.writeInt(u64, out[128..136], time_ms, .little);
    out[136..].* = (try r.key_pair.sign(try message(arena, r.strings, r.library, recipient, time_ms, bytes), null)).toBytes();
    return out;
}

/// Checks `signed` is over `bytes`, for `r`'s device, by a member's device
/// not removed, within `freshness_ms` of `now_ms`.
pub fn check(arena: std.mem.Allocator, r: *Replica, signed: [len]u8, bytes: []const u8, now_ms: u64) !Signer {
    return checkWithin(arena, r, signed, bytes, now_ms, freshness_ms);
}

/// As `check`, within `within_ms` of `now_ms`, as a token a layer issues
/// for longer (a folder's, for a day) is.
pub fn checkWithin(arena: std.mem.Allocator, r: *Replica, signed: [len]u8, bytes: []const u8, now_ms: u64, within_ms: u64) !Signer {
    const device = signed[0..32].*;
    const time_ms = std.mem.readInt(u64, signed[128..136], .little);
    const key = Ed25519.PublicKey.fromBytes(device) catch return error.BadSignature;
    Ed25519.Signature.fromBytes(signed[136..].*).verify(try message(arena, r.strings, r.library, r.device(), time_ms, bytes), key) catch return error.BadSignature;
    const person = replica_.verifyCertificate(r.strings, r.certLibrary(), device, false, signed[32..128].*) orelse return error.BadSignature;
    if (@max(now_ms, time_ms) - @min(now_ms, time_ms) > within_ms) return error.Stale;
    if (!try r.isMemberPerson(person)) return error.NotAMember;
    if (try r.revoked(device) != null) return error.NotAMember;
    if (r.membership) |l| if (try l.revoked(device) != null) return error.NotAMember;
    return .{ .device = device, .person = person };
}

// Fuzz target: a signed request another layer received, as
// `std.testing.fuzz` varies it.

const testkit = @import("../testkit.zig");

fn fuzzCheck(_: void, smith: *std.testing.Smith) !void {
    var signed: [len]u8 = undefined;
    smith.bytes(&signed);
    var bytes_buf: [1024]u8 = undefined;
    const bytes = bytes_buf[0..smith.slice(&bytes_buf)];
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    var r = try testkit.replica(1);
    defer r.close();
    _ = check(arena_state.allocator(), &r, signed, bytes, 1_000_000) catch {};
}

test "fuzz: signed requests" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var r = try testkit.replica(1);
    defer r.close();
    const signed = try sign(arena, &r, r.device(), 1_000_000, "a folder");
    var seed: std.Io.Writer.Allocating = .init(arena);
    try seed.writer.writeAll(&signed);
    try seed.writer.writeInt(u32, "a folder".len, .little);
    try seed.writer.writeAll("a folder");
    try std.testing.fuzz({}, fuzzCheck, .{ .corpus = &.{seed.written()} });
}

test "a signed request holds for its bytes, its recipient, and lately, from a member's device" {
    var p = try testkit.Devices.init();
    defer p.deinit();
    const arena = p.arena_state.allocator();
    const a = &p.replicas[0];
    const b = &p.replicas[1];
    const c = &p.replicas[2];
    const word = try sign(arena, b, a.device(), 1_000_000, "GET /hal/03 Daisy.smp");
    const by = try check(arena, a, word, "GET /hal/03 Daisy.smp", 1_000_000 + 1000);
    try std.testing.expectEqual(b.device(), by.device);
    try std.testing.expectEqual(b.personId(), by.person);
    try std.testing.expectError(error.BadSignature, check(arena, a, word, "GET /hal/04 Bicycle.smp", 1_000_000));
    try std.testing.expectError(error.BadSignature, check(arena, c, word, "GET /hal/03 Daisy.smp", 1_000_000));
    try std.testing.expectError(error.Stale, check(arena, a, word, "GET /hal/03 Daisy.smp", 1_000_000 + freshness_ms + 1));
    var forged = word;
    forged[140] ^= 1;
    try std.testing.expectError(error.BadSignature, check(arena, a, forged, "GET /hal/03 Daisy.smp", 1_000_000));
    try a.removeMember(2000, b.personId());
    try std.testing.expectError(error.NotAMember, check(arena, a, word, "GET /hal/03 Daisy.smp", 1_000_000));
}
