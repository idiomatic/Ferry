//! Where Freight's fetches may connect. Any member may write a source at
//! any URL, which every device then crawls, races, and downloads from, so
//! one pointing at this device's own network (its loopback, its link, an
//! unspecified or a multicast address) is fetched from only if this device
//! wrote it (its `url`'s writer). Checked at the address connected to,
//! after its name resolved, before anything is sent, so DNS can't rebind
//! past it. A private LAN's addresses stay open, as NASes live there.

const std = @import("std");
const Io = std.Io;
const ferry = @import("ferry");
const sources_ = @import("sources.zig");
const Freight = @import("app.zig").Freight;

/// Which addresses a fetch may connect to.
pub const Scope = enum {
    /// Any: a source this device wrote.
    any,
    /// None of this device's own network: another device's source.
    off_own_network,
};

/// The scope of fetches from `source`, as this device (`device`) knows it.
pub fn scopeOf(source: sources_.Source, device: [32]u8) Scope {
    const owner = source.owner orelse return .off_own_network;
    return if (std.mem.eql(u8, &owner, &device)) .any else .off_own_network;
}

/// Where the sources this device wrote are reached now (`Source.at`), so a
/// copy's URL, which names no source, is scoped by the one it's within.
pub const Reach = struct {
    own: []const []const u8 = &.{},

    /// The library's sources as `freight` reads them.
    pub fn load(freight: Freight, arena: std.mem.Allocator) !Reach {
        const device = try freight.collection.suite.store.device();
        var own: std.ArrayList([]const u8) = .empty;
        for (try sources_.sources(freight, arena)) |s| {
            if (scopeOf(s, device) != .any) continue;
            try own.append(arena, s.at() orelse continue);
        }
        return .{ .own = own.items };
    }

    /// The scope of a fetch of `url`: any, if it's within a source this
    /// device wrote.
    pub fn of(r: Reach, url: []const u8) Scope {
        for (r.own) |base| if (ferry.net.url.within(base, url)) return .any;
        return .off_own_network;
    }
};

/// Whether `address` is on this device's own network: loopback
/// (127.0.0.0/8, ::1), link-local (169.254.0.0/16, fe80::/10), unspecified
/// (0.0.0.0/8, ::), or multicast and broadcast (224.0.0.0/4,
/// 255.255.255.255, ff00::/8), an IPv4-mapped IPv6 address as its IPv4.
pub fn ownNetwork(address: Io.net.IpAddress) bool {
    return switch (address) {
        .ip4 => |a| ownNetwork4(a.bytes),
        .ip6 => |a| ownNetwork6(a.bytes),
    };
}

fn ownNetwork4(b: [4]u8) bool {
    return b[0] == 127 or b[0] == 0 or (b[0] == 169 and b[1] == 254) or b[0] & 0xf0 == 224 or std.mem.eql(u8, &b, &.{ 255, 255, 255, 255 });
}

fn ownNetwork6(b: [16]u8) bool {
    const mapped: [12]u8 = .{ 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0xff, 0xff };
    if (std.mem.eql(u8, b[0..12], &mapped)) return ownNetwork4(b[12..16].*);
    const zero: [15]u8 = @splat(0);
    if (std.mem.eql(u8, b[0..15], &zero) and b[15] <= 1) return true;
    return (b[0] == 0xfe and b[1] & 0xc0 == 0x80) or b[0] == 0xff;
}

/// Refuses `address` for a fetch of `scope` on this device's own network.
pub fn checkAddress(scope: Scope, address: Io.net.IpAddress) error{OwnNetwork}!void {
    switch (scope) {
        .any => {},
        .off_own_network => if (ownNetwork(address)) return error.OwnNetwork,
    }
}

/// Refuses `stream`, as connected, for a fetch of `scope` on this device's
/// own network: by its peer's address.
pub fn checkStream(scope: Scope, stream: Io.net.Stream) error{ OwnNetwork, Unexpected }!void {
    switch (scope) {
        .any => {},
        .off_own_network => try checkAddress(scope, try peerOf(stream)),
    }
}

/// Refuses `request`'s connection, made as it was (`Client.request`)
/// before anything's sent, for a fetch of `scope` on this device's own
/// network.
pub fn checkRequest(scope: Scope, request: *const std.http.Client.Request) error{ OwnNetwork, Unexpected }!void {
    const connection = request.connection orelse return error.Unexpected;
    try checkStream(scope, connection.stream_reader.stream);
}

/// `length` bytes of a copy at `uri` from `offset`, as Ferry's
/// `net.client.getRange` reads them, its connection checked against `scope`
/// before anything's sent.
pub fn getRange(arena: std.mem.Allocator, client: *std.http.Client, scope: Scope, uri: std.Uri, offset: u64, length: u64, limits: ferry.net.client.Limits) !ferry.net.client.Ranged {
    var range: ferry.net.client.RangeHeader = undefined;
    var request = try ferry.net.client.askRange(client, uri, offset, length, &range);
    defer request.deinit();
    try checkRequest(scope, &request);
    return ferry.net.client.takeRange(arena, &request, limits);
}

/// The address `stream` is connected to.
fn peerOf(stream: Io.net.Stream) error{Unexpected}!Io.net.IpAddress {
    const posix = std.posix;
    var storage: extern union { any: posix.sockaddr, in: posix.sockaddr.in, in6: posix.sockaddr.in6 } = undefined;
    var len: posix.socklen_t = @sizeOf(@TypeOf(storage));
    if (posix.errno(posix.system.getpeername(stream.socket.handle, &storage.any, &len)) != .SUCCESS) return error.Unexpected;
    return switch (storage.any.family) {
        posix.AF.INET => .{ .ip4 = .{ .bytes = @bitCast(storage.in.addr), .port = std.mem.bigToNative(u16, storage.in.port) } },
        posix.AF.INET6 => .{ .ip6 = .{ .bytes = storage.in6.addr, .port = std.mem.bigToNative(u16, storage.in6.port) } },
        else => error.Unexpected,
    };
}

test "this device's own network, and a LAN's beside it" {
    for ([_][]const u8{ "127.0.0.1", "127.8.9.10", "0.0.0.0", "169.254.1.2", "224.0.0.251", "239.1.2.3", "255.255.255.255", "::1", "::", "fe80::1", "febf::1", "ff02::fb", "::ffff:127.0.0.1", "::ffff:169.254.9.9" }) |text|
        try std.testing.expect(ownNetwork(try Io.net.IpAddress.parse(text, 80)));
    for ([_][]const u8{ "192.168.1.5", "10.0.0.2", "172.16.4.4", "8.8.8.8", "fd00::5", "fc00::1", "2001:db8::1", "fec0::1", "::ffff:192.168.1.5", "::2" }) |text|
        try std.testing.expect(!ownNetwork(try Io.net.IpAddress.parse(text, 80)));
    try std.testing.expectError(error.OwnNetwork, checkAddress(.off_own_network, try Io.net.IpAddress.parse("127.0.0.1", 80)));
    try checkAddress(.any, try Io.net.IpAddress.parse("127.0.0.1", 80));
    try checkAddress(.off_own_network, try Io.net.IpAddress.parse("192.168.1.5", 80));
}

test "a copy's URL is scoped by the source of this device's it's within" {
    const r: Reach = .{ .own = &.{"http://127.0.0.1:8191/media/"} };
    try std.testing.expectEqual(Scope.any, r.of("http://127.0.0.1:8191/media/a.smp"));
    try std.testing.expectEqual(Scope.off_own_network, r.of("http://127.0.0.1:8191/other/a.smp"));
    try std.testing.expectEqual(Scope.off_own_network, r.of("http://127.0.0.1:22/media/a.smp"));
}

test "a connection's own address is checked, as connected" {
    const io = std.testing.io;
    var server = try (try Io.net.IpAddress.parse("127.0.0.1", 0)).listen(io, .{});
    defer server.deinit(io);
    const stream = try (try Io.net.IpAddress.parse("127.0.0.1", server.socket.address.getPort())).connect(io, .{ .mode = .stream });
    defer stream.close(io);
    try std.testing.expectError(error.OwnNetwork, checkStream(.off_own_network, stream));
    try checkStream(.any, stream);
}
