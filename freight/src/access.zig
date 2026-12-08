//! Who may read a device's folders: anyone reaching their port, as a NAS's
//! are, by a `Host` no other site can take (an address, `localhost`, or
//! this computer's own name, as Ferry's web checks take it, or the name the
//! app records its folders at), so a site rebinding its name to this device
//! can't read them through a visitor's browser; then as an app's policy
//! says (`Policy`).

const std = @import("std");
const Io = std.Io;
const http = std.http;
const ferry = @import("ferry");

/// The mount a device's own source's URL path is under, decoded, as a
/// server matches a request's decoded path to its mounts (`/downloads/` and
/// below: `downloads`; `/TV%20Shows/`: `TV Shows`).
pub fn mountOf(arena: std.mem.Allocator, path: []const u8) ![]const u8 {
    const trimmed = std.mem.trimStart(u8, path, "/");
    const encoded = trimmed[0 .. std.mem.indexOfScalar(u8, trimmed, '/') orelse trimmed.len];
    return ferry.net.url.decode(try arena.dupe(u8, encoded));
}

/// Who may read a request's folder, as an app's policy says: anyone whose
/// request names a host no other site can take (`open`), or no one
/// (`refused`).
pub const Access = enum { open, refused };

/// An app's policy: given where a request came from and the mount it's for
/// (`downloads`), its access. None is `open`, every time.
pub const Policy = struct {
    context: ?*anyopaque,
    /// `from`, the address the request came from.
    function: *const fn (context: ?*anyopaque, from: Io.net.IpAddress, mount: []const u8) Access,
};

/// Whether `request`, from `from`, may be answered: its `Host` one no other
/// site can take, or `own` (the name the app records its folders at, as
/// `hal.local`, if any), then as `policy` says (none, open): for Freight's
/// server and an app's own, which chains its folders (folders.zig) beside
/// what else it serves.
pub fn decide(policy: ?Policy, own: ?[]const u8, request: *http.Server.Request, from: Io.net.IpAddress, prefix: []const u8) bool {
    if (!hostAllowed(hostOf(request) orelse return false, own)) return false;
    const access: Access = if (policy) |p| p.function(p.context, from, prefix) else .open;
    return switch (access) {
        .open => true,
        .refused => false,
    };
}

/// Whether a request's `Host` (with its port, if any) is one no other site
/// can take (Ferry's `privateHost`), or `own`, the name the app records its
/// folders at, whatever its port.
pub fn hostAllowed(host_port: []const u8, own: ?[]const u8) bool {
    if (ferry.net.web.privateHost(host_port)) return true;
    const name = own orelse return false;
    if (name.len == 0) return false;
    const given = host_port[0 .. std.mem.lastIndexOfScalar(u8, host_port, ':') orelse host_port.len];
    return std.ascii.eqlIgnoreCase(std.mem.trimEnd(u8, given, "."), name);
}

/// A request's `Host`, if it has one.
fn hostOf(request: *http.Server.Request) ?[]const u8 {
    var it = request.iterateHeaders();
    while (it.next()) |h| if (std.ascii.eqlIgnoreCase(h.name, "host")) return h.value;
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

test "a host no other site can take, or the app's own name for this computer" {
    try std.testing.expect(hostAllowed("192.168.1.20:8008", null));
    try std.testing.expect(hostAllowed("localhost:8008", null));
    try std.testing.expect(hostAllowed("hal.local:8008", "hal.local"));
    try std.testing.expect(hostAllowed("HAL.local.:8008", "hal.local"));
    try std.testing.expect(hostAllowed("hal.local", "hal.local"));
    try std.testing.expect(!hostAllowed("skynet.example:8008", "hal.local"));
    try std.testing.expect(!hostAllowed("skynet.local:8008", "hal.local"));
    try std.testing.expect(!hostAllowed("hal.local.skynet.example:8008", "hal.local"));
    try std.testing.expect(!hostAllowed("", "hal.local"));
    try std.testing.expect(!hostAllowed(":8008", ""));
}

// Fuzz target: a request's path and host, as `std.testing.fuzz` varies them.

fn fuzzRequest(_: void, smith: *std.testing.Smith) !void {
    var buf: [2048]u8 = undefined;
    const target = buf[0..smith.slice(&buf)];
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    _ = mountOf(arena_state.allocator(), target) catch {};
    _ = hostAllowed(target, "hal.local");
}

test "fuzz: folders' requests' paths and hosts" {
    try std.testing.fuzz({}, fuzzRequest, .{ .corpus = @import("testkit.zig").seeds(&.{
        &.{"/downloads/a.smp?x=1"},
        &.{"[fe80::1]:8008"},
        &.{"hal.local.:"},
    }) });
}
