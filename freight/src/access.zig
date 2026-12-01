//! Who may read a device's folders: an app's policy (`Policy`, each
//! request's `Access`), else a folder's token, signed by a member's device
//! for this device and the folder (its mount, as `/downloads/`), within a
//! day, sent as a header (`x-ferry-token`, as crawls send it) or in the URL
//! (`?ferry=`, as copies' URLs carry it, for downloads, racing, describing,
//! and players, which send no headers of their own).

const std = @import("std");
const Io = std.Io;
const http = std.http;
const ferry = @import("ferry");

/// The header a folder's token comes in.
pub const token_header = "x-ferry-token";
/// The URL's query parameter a folder's token comes in.
pub const token_param = "ferry";
/// How long a folder's token holds: a day, so a copy's URL outlasts a long
/// film, its next reading minting another.
pub const token_ms: u64 = 24 * 60 * 60 * 1000;

/// What a folder's token signs: the folder's mount, by its prefix (without
/// slashes, empty for one served at `/`).
fn tokenBytes(arena: std.mem.Allocator, prefix: []const u8) ![]const u8 {
    return std.fmt.allocPrint(arena, "ferry folder /{s}", .{std.mem.trim(u8, prefix, "/")});
}

/// The mount a device's own source's URL path is under, decoded, as a
/// server matches a request's decoded path to its mounts (`/downloads/` and
/// below: `downloads`; `/TV%20Shows/`: `TV Shows`), so a token signs the
/// name the server checks.
pub fn mountOf(arena: std.mem.Allocator, path: []const u8) ![]const u8 {
    const trimmed = std.mem.trimStart(u8, path, "/");
    const encoded = trimmed[0 .. std.mem.indexOfScalar(u8, trimmed, '/') orelse trimmed.len];
    return ferry.net.url.decode(try arena.dupe(u8, encoded));
}

/// A folder's token, minted as this device for `device` (the folder's) and
/// the mount `prefix`, in hex.
pub fn token(db: anytype, arena: std.mem.Allocator, device: [32]u8, prefix: []const u8) ![]const u8 {
    const signed = try db.sign(&std.fmt.bytesToHex(device, .lower), try tokenBytes(arena, prefix));
    return arena.dupe(u8, &std.fmt.bytesToHex(signed, .lower));
}

/// Who may read a request's folder, as an app's policy says: anyone who
/// reaches it (`open`, as a browser on this computer), the library's
/// devices by a folder's token (`token`), or no one (`refused`).
pub const Access = enum { open, token, refused };

/// An app's policy: given where a request came from and the mount it's for
/// (`downloads`), its access. None is a folder's token alone, every time.
pub const Policy = struct {
    context: ?*anyopaque,
    /// `from`, the address the request came from.
    function: *const fn (context: ?*anyopaque, from: Io.net.IpAddress, mount: []const u8) Access,
};

/// Whether `request`, from `from`, may be answered, as `policy` (else a
/// token alone) says, a token checked by `db` (a collection, or a reader,
/// one request at a time): for an app's own server, which chains its
/// folders (folders.zig) beside what else it serves.
pub fn decide(policy: ?Policy, db: anytype, gpa: std.mem.Allocator, request: *http.Server.Request, from: Io.net.IpAddress, prefix: []const u8) bool {
    const access: Access = if (policy) |p| p.function(p.context, from, prefix) else .token;
    return switch (access) {
        .open => true,
        .refused => false,
        .token => allowed(db, gpa, request, prefix),
    };
}

/// Whether `request` carries a folder's token for this device and the mount
/// `prefix`, from a member's device, within a day, as `db` (a collection,
/// or a reader, one request at a time) checks it: for a server of an app's
/// own that serves its folders beside other things.
pub fn allowed(db: anytype, gpa: std.mem.Allocator, request: *http.Server.Request, prefix: []const u8) bool {
    const signed = signedOf(tokenOf(request) orelse return false) orelse return false;
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const bytes = tokenBytes(arena, prefix) catch return false;
    _ = db.checkSignedWithin(arena, signed, bytes, token_ms) catch return false;
    return true;
}

/// A folder's token's signed bytes, from its hex.
fn signedOf(text: []const u8) ?[ferry.api.signed_len]u8 {
    var signed: [ferry.api.signed_len]u8 = undefined;
    if (text.len != 2 * signed.len) return null;
    _ = std.fmt.hexToBytes(&signed, text) catch return null;
    return signed;
}

/// A request's folder's token: its header's, else its URL's.
fn tokenOf(request: *http.Server.Request) ?[]const u8 {
    var it = request.iterateHeaders();
    while (it.next()) |h| if (std.ascii.eqlIgnoreCase(h.name, token_header)) return h.value;
    return queryToken(request.head.target);
}

/// The folder's token a request's target carries (`?ferry=`), if any.
fn queryToken(target: []const u8) ?[]const u8 {
    const q = std.mem.indexOfScalar(u8, target, '?') orelse return null;
    var params = std.mem.splitScalar(u8, target[q + 1 ..], '&');
    while (params.next()) |p| {
        if (std.mem.startsWith(u8, p, token_param ++ "=")) return p[token_param.len + 1 ..];
    }
    return null;
}

test "a folder's mount, by a device's own source's path, decoded" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    try std.testing.expectEqualStrings("downloads", try mountOf(arena, "/downloads/"));
    try std.testing.expectEqualStrings("downloads", try mountOf(arena, "/downloads/Hal/"));
    try std.testing.expectEqualStrings("", try mountOf(arena, "/"));
    try std.testing.expectEqualStrings("YouTube 2", try mountOf(arena, "/YouTube%202/"));
}

// Fuzz target: a request's folder's token, as `std.testing.fuzz` varies it.

fn fuzzToken(_: void, smith: *std.testing.Smith) !void {
    var buf: [2048]u8 = undefined;
    const target = buf[0..smith.slice(&buf)];
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    _ = mountOf(arena_state.allocator(), target) catch {};
    const text = queryToken(target) orelse target;
    _ = signedOf(text);
}

test "fuzz: folders' tokens" {
    try std.testing.fuzz({}, fuzzToken, .{ .corpus = @import("testkit.zig").seeds(&.{
        &.{"/downloads/a.smp?x=1&ferry=" ++ @as([400]u8, @splat('a'))},
        &.{"/downloads/?ferry=&ferry=zz"},
    }) });
}
