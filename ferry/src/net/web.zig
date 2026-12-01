//! The web's checks, for a front-end (an app's own server) to make of each
//! browser's request before answering it, as Ferry's port answers no
//! browser: a host name no other site can take (so a site rebinding its
//! name to this device is refused), a change sent from the front-end's own
//! pages or none (by `Origin` and `Sec-Fetch-Site`) carrying Ferry's
//! request header, and a browser on this device or paired as its person's
//! (browsers.zig).

const std = @import("std");
const Io = std.Io;

pub const Method = enum { get, head, post, put, delete };

/// The header a front-end's own pages send with every change, by its name
/// (lowercase, as HTTP/2 sends it) and value (the header's
/// `FERRY_REQUEST_HEADER` and `FERRY_REQUEST_VALUE`): a page elsewhere
/// can't send a header of its own choosing without the browser asking the
/// front-end first (CORS's preflight), which a front-end refuses, so a form
/// or a plain request from another site lacks it.
pub const request_header = "x-ferry-request";
pub const request_value = "1";

/// What the checks read of a request: its method, headers (each as sent,
/// null if none; `ferry_request` the `request_header`'s), and the address
/// it came from.
pub const Request = struct {
    method: Method,
    host: ?[]const u8 = null,
    origin: ?[]const u8 = null,
    fetch_site: ?[]const u8 = null,
    cookie: ?[]const u8 = null,
    from: Io.net.IpAddress,
    ferry_request: ?[]const u8 = null,
};

/// What the checks found: the request may be answered, or why not.
pub const Verdict = enum { allowed, host, cross_site, unpaired, unmarked };

/// Whether `request` may be answered by its host and, changing anything, its
/// origin and Ferry's request header, before asking who sent it.
pub fn reachable(request: Request) Verdict {
    if (!privateHost(request.host orelse "")) return .host;
    const changes = switch (request.method) {
        .get, .head => false,
        .post, .put, .delete => true,
    };
    if (changes and !sameOrigin(request)) return .cross_site;
    if (changes and !marked(request)) return .unmarked;
    return .allowed;
}

/// Whether a request carries Ferry's request header, with its value.
pub fn marked(request: Request) bool {
    const value = request.ferry_request orelse return false;
    return std.mem.eql(u8, value, request_value);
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

test "a change only from the front-end's own pages, or none, with Ferry's header" {
    const here: Io.net.IpAddress = .{ .ip4 = .loopback(8008) };
    try std.testing.expectEqual(Verdict.allowed, reachable(.{ .method = .post, .host = "192.168.1.5:8008", .origin = "http://192.168.1.5:8008", .ferry_request = request_value, .from = here }));
    try std.testing.expectEqual(Verdict.allowed, reachable(.{ .method = .post, .host = "192.168.1.5:8008", .ferry_request = request_value, .from = here }));
    try std.testing.expectEqual(Verdict.cross_site, reachable(.{ .method = .post, .host = "192.168.1.5:8008", .origin = "http://skynet.example", .ferry_request = request_value, .from = here }));
    // Without the header, or with another value, a change is refused, as a
    // form on another site's page could send it; a read needs none.
    try std.testing.expectEqual(Verdict.unmarked, reachable(.{ .method = .post, .host = "192.168.1.5:8008", .origin = "http://192.168.1.5:8008", .from = here }));
    try std.testing.expectEqual(Verdict.unmarked, reachable(.{ .method = .put, .host = "localhost:8008", .fetch_site = "same-origin", .ferry_request = "0", .from = here }));
    try std.testing.expectEqual(Verdict.unmarked, reachable(.{ .method = .delete, .host = "localhost:8008", .ferry_request = "", .from = here }));
    try std.testing.expectEqual(Verdict.allowed, reachable(.{ .method = .get, .host = "localhost:8008", .from = here }));
    try std.testing.expectEqual(Verdict.allowed, reachable(.{ .method = .head, .host = "localhost:8008", .from = here }));
    try std.testing.expectEqual(Verdict.cross_site, reachable(.{ .method = .delete, .host = "192.168.1.5:8008", .fetch_site = "cross-site", .from = here }));
    try std.testing.expectEqual(Verdict.allowed, reachable(.{ .method = .get, .host = "192.168.1.5:8008", .fetch_site = "cross-site", .from = here }));
    try std.testing.expectEqual(Verdict.host, reachable(.{ .method = .get, .host = "rebind.skynet.example", .from = here }));
    // Another host's name on the network, rebound to this one.
    try std.testing.expectEqual(Verdict.host, reachable(.{ .method = .get, .host = "skynet-rebound.local:8008", .from = here }));
    try std.testing.expectEqual(Verdict.host, reachable(.{ .method = .get, .host = "skynet-rebound:8008", .from = here }));
}

// Fuzz target: a browser's request, as `std.testing.fuzz` varies it.

fn fuzzChecks(_: void, smith: *std.testing.Smith) !void {
    var bufs: [4][512]u8 = undefined;
    var fields: [4]?[]const u8 = undefined;
    for (&bufs, &fields) |*b, *f| {
        const n = smith.slice(b);
        f.* = if (n == 0) null else b[0..n];
    }
    const methods = [_]Method{ .get, .head, .post, .put, .delete };
    for (methods) |method| {
        const request: Request = .{ .method = method, .host = fields[0], .origin = fields[1], .fetch_site = fields[2], .ferry_request = fields[3], .from = .{ .ip4 = .loopback(8008) } };
        const verdict = reachable(request);
        // A host no other site can take, as the checks require of all.
        if (verdict != .host) try std.testing.expect(privateHost(fields[0].?));
        // A change allowed is from its own pages, marked as Ferry's.
        if (verdict == .allowed and method != .get and method != .head) try std.testing.expect(sameOrigin(request) and marked(request));
    }
}

test "fuzz: the web's checks" {
    try std.testing.fuzz({}, fuzzChecks, .{ .corpus = @import("../testkit.zig").seeds(&.{
        &.{ "localhost:8008", "http://localhost:8008", "same-origin", "1" },
        &.{ "[::1]:8008", "https://[::1]:8008", "cross-site", "" },
        &.{ "rebind.skynet.example:8008", "http://rebind.skynet.example:8008", "none", "1" },
        &.{ "192.168.1.20.", "", "", "0" },
    }) });
}
