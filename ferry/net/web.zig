//! The web's checks, for a front-end (an app's own server) to make of each
//! browser's request before answering it, as Ferry's port answers no
//! browser: a host name no other site can take (so a site rebinding its
//! name to this device is refused), a change sent from the front-end's own
//! pages or none (by `Origin` and `Sec-Fetch-Site`), and a browser on this
//! device or paired as its person's (browsers.zig).

const std = @import("std");
const Io = std.Io;

pub const Method = enum { get, head, post, put, delete };

/// What the checks read of a request: its method, headers (each as sent,
/// null if none), and the address it came from.
pub const Request = struct {
    method: Method,
    host: ?[]const u8 = null,
    origin: ?[]const u8 = null,
    fetch_site: ?[]const u8 = null,
    cookie: ?[]const u8 = null,
    from: Io.net.IpAddress,
};

/// What the checks found: the request may be answered, or why not.
pub const Verdict = enum { allowed, host, cross_site, unpaired };

/// Whether `request` may be answered by its host and, changing anything, its
/// origin, before asking who sent it.
pub fn reachable(request: Request) Verdict {
    if (!privateHost(request.host orelse "")) return .host;
    const changes = switch (request.method) {
        .get, .head => false,
        .post, .put, .delete => true,
    };
    if (changes and !sameOrigin(request)) return .cross_site;
    return .allowed;
}

/// Whether a request's `Origin`, if it has one, is the server it was sent
/// to (its `Host`), and the browser says it was sent from there, or from no
/// page, as a page elsewhere could otherwise have a browser send it.
pub fn sameOrigin(request: Request) bool {
    if (request.fetch_site) |site| if (!std.mem.eql(u8, site, "same-origin") and !std.mem.eql(u8, site, "none")) return false;
    const o = request.origin orelse return true;
    const h = request.host orelse return false;
    const rest = if (std.mem.startsWith(u8, o, "http://")) o["http://".len..] else if (std.mem.startsWith(u8, o, "https://")) o["https://".len..] else return false;
    return std.ascii.eqlIgnoreCase(rest, h);
}

/// Whether a `Host` (with its port, if any) is one no other site can take:
/// an address, `localhost`, or this computer's own name. Not any `.local`
/// or single-label name, which another host on the network can claim and
/// rebind to this one.
pub fn privateHost(host_port: []const u8) bool {
    if (std.mem.startsWith(u8, host_port, "[")) {
        const end = std.mem.indexOfScalar(u8, host_port, ']') orelse return false;
        return if (Io.net.Ip6Address.parse(host_port[1..end], 0)) |_| true else |_| false;
    }
    var name = host_port[0 .. std.mem.lastIndexOfScalar(u8, host_port, ':') orelse host_port.len];
    // As a browser sends a name typed fully qualified.
    if (std.mem.endsWith(u8, name, ".")) name = name[0 .. name.len - 1];
    if (name.len == 0) return false;
    if (Io.net.Ip4Address.parse(name, 0)) |_| return true else |_| {}
    if (std.ascii.eqlIgnoreCase(name, "localhost")) return true;
    var buf: [std.posix.HOST_NAME_MAX]u8 = undefined;
    return ownName(name, std.posix.gethostname(&buf) catch return false);
}

/// Whether `name` is this computer's, `own` as the system names it: that
/// name, its first label, or that label in `.local`, as DNS-SD advertises it.
fn ownName(name: []const u8, own: []const u8) bool {
    if (own.len == 0) return false;
    if (std.ascii.eqlIgnoreCase(name, own)) return true;
    const label = own[0 .. std.mem.indexOfScalar(u8, own, '.') orelse own.len];
    if (label.len == 0) return false;
    if (std.ascii.eqlIgnoreCase(name, label)) return true;
    return name.len == label.len + ".local".len and std.ascii.eqlIgnoreCase(name[0..label.len], label) and std.ascii.eqlIgnoreCase(name[label.len..], ".local");
}

/// Whether an address is this device's: a loopback address, or one mapped to it.
pub fn local(address: Io.net.IpAddress) bool {
    return switch (address) {
        .ip4 => |a| a.bytes[0] == 127,
        .ip6 => |a| std.mem.eql(u8, &a.bytes, &loopback6) or
            (std.mem.eql(u8, a.bytes[0..12], &mapped4) and a.bytes[12] == 127),
    };
}

/// `::1`, and the prefix of an IPv4 address mapped into IPv6.
const loopback6 = [16]u8{ 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1 };
const mapped4 = [12]u8{ 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0xff, 0xff };

test "a host no other site can take" {
    try std.testing.expect(privateHost("192.168.1.20:8008"));
    try std.testing.expect(privateHost("[fe80::1]:8008"));
    try std.testing.expect(!privateHost("[skynet]:8008"));
    try std.testing.expect(privateHost("localhost:8008"));
    try std.testing.expect(!privateHost("rebind.skynet.example:8008"));
    try std.testing.expect(!privateHost(":8008"));
    try std.testing.expect(!privateHost(""));
    // This computer's own names, from other browsers on the network too.
    var buf: [std.posix.HOST_NAME_MAX]u8 = undefined;
    const own = try std.posix.gethostname(&buf);
    const label = own[0 .. std.mem.indexOfScalar(u8, own, '.') orelse own.len];
    var name_buf: [std.posix.HOST_NAME_MAX + 16]u8 = undefined;
    try std.testing.expect(privateHost(try std.fmt.bufPrint(&name_buf, "{s}:8008", .{own})));
    try std.testing.expect(privateHost(try std.fmt.bufPrint(&name_buf, "{s}.local:8008", .{label})));
    try std.testing.expect(privateHost(try std.fmt.bufPrint(&name_buf, "{s}.local.:8008", .{label})));
    // Another host's, which it could rebind to this one.
    try std.testing.expect(!privateHost(try std.fmt.bufPrint(&name_buf, "skynet-{s}.local:8008", .{label})));
}

test "this computer's own names" {
    try std.testing.expect(ownName("hal", "hal"));
    try std.testing.expect(ownName("HAL.local", "hal"));
    try std.testing.expect(ownName("hal.local", "hal.local"));
    try std.testing.expect(ownName("hal.example.com", "hal.example.com"));
    try std.testing.expect(ownName("hal", "hal.example.com"));
    try std.testing.expect(ownName("hal.local", "hal.example.com"));
    try std.testing.expect(!ownName("skynet.local", "hal"));
    try std.testing.expect(!ownName("skynet", "hal.local"));
    try std.testing.expect(!ownName("hal.skynet.example", "hal"));
    try std.testing.expect(!ownName("hal", ""));
}

test "only this device's own addresses are local" {
    try std.testing.expect(local(.{ .ip4 = .loopback(8008) }));
    try std.testing.expect(local(try Io.net.IpAddress.parse("::1", 8008)));
    try std.testing.expect(local(try Io.net.IpAddress.parse("::ffff:127.0.0.1", 8008)));
    try std.testing.expect(!local(try Io.net.IpAddress.parse("192.168.1.20", 8008)));
    try std.testing.expect(!local(try Io.net.IpAddress.parse("fe80::1", 8008)));
}

test "a change only from the front-end's own pages, or none" {
    const here: Io.net.IpAddress = .{ .ip4 = .loopback(8008) };
    try std.testing.expectEqual(Verdict.allowed, reachable(.{ .method = .post, .host = "192.168.1.5:8008", .origin = "http://192.168.1.5:8008", .from = here }));
    try std.testing.expectEqual(Verdict.allowed, reachable(.{ .method = .post, .host = "192.168.1.5:8008", .from = here }));
    try std.testing.expectEqual(Verdict.cross_site, reachable(.{ .method = .post, .host = "192.168.1.5:8008", .origin = "http://skynet.example", .from = here }));
    try std.testing.expectEqual(Verdict.cross_site, reachable(.{ .method = .delete, .host = "192.168.1.5:8008", .fetch_site = "cross-site", .from = here }));
    try std.testing.expectEqual(Verdict.allowed, reachable(.{ .method = .get, .host = "192.168.1.5:8008", .fetch_site = "cross-site", .from = here }));
    try std.testing.expectEqual(Verdict.host, reachable(.{ .method = .get, .host = "rebind.skynet.example", .from = here }));
    // Another host's name on the network, rebound to this one.
    try std.testing.expectEqual(Verdict.host, reachable(.{ .method = .get, .host = "skynet-rebound.local:8008", .from = here }));
    try std.testing.expectEqual(Verdict.host, reachable(.{ .method = .get, .host = "skynet-rebound:8008", .from = here }));
}
