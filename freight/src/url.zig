//! A source's address: an http or https URL, or a device's own, by its key
//! rather than its host and port (`<scheme>://<key, 64 hex digits>/<path>`,
//! the scheme the app's `device_scheme`): the folders a device serves, and
//! its downloads, whose address would change with its port, which changes
//! as another program takes it, and with it the source's ID, so every copy
//! would be written again. Reached where its device says it serves
//! (`servers/<device>/`).

const std = @import("std");

/// Whether `text` may be a source's address: an http or https URL with a
/// host, or a device's own (see `device`), of printable ASCII (spaces
/// escaped), without a query or fragment. A source's address replicates
/// from any member, so a device checks it before fetching from it, or
/// opening it: else a member could aim other devices' requests anywhere,
/// in any form.
pub fn fitForSource(scheme: []const u8, text: []const u8) bool {
    if (startsScheme(text, scheme)) return printable(text) and device(scheme, text) != null;
    return fitForHttp(text);
}

/// Whether `text` is an http or https URL with a host, of printable ASCII,
/// without a query or fragment.
fn fitForHttp(text: []const u8) bool {
    if (!printable(text)) return false;
    const uri = std.Uri.parse(text) catch return false;
    if (!std.ascii.eqlIgnoreCase(uri.scheme, "http") and !std.ascii.eqlIgnoreCase(uri.scheme, "https")) return false;
    const host = uri.host orelse return false;
    return switch (host) {
        .raw, .percent_encoded => |s| s.len > 0,
    };
}

fn printable(text: []const u8) bool {
    for (text) |c| if (c <= 0x20 or c >= 0x7f or c == '\\') return false;
    return std.mem.indexOfAny(u8, text, "?#") == null;
}

fn startsScheme(text: []const u8, scheme: []const u8) bool {
    return std.mem.startsWith(u8, text, scheme) and std.mem.startsWith(u8, text[scheme.len..], "://");
}

/// A device source's device and path within it (from its `/`), if `text`
/// is one.
pub fn device(scheme: []const u8, text: []const u8) ?struct { key: [32]u8, path: []const u8 } {
    if (!startsScheme(text, scheme)) return null;
    const rest = text[scheme.len + "://".len ..];
    if (rest.len < 64 + 1 or rest[64] != '/') return null;
    for (rest[0..64]) |c| if (!std.ascii.isDigit(c) and !(c >= 'a' and c <= 'f')) return null;
    var key: [32]u8 = undefined;
    _ = std.fmt.hexToBytes(&key, rest[0..64]) catch return null;
    return .{ .key = key, .path = rest[64..] };
}

/// A device's own source's address: its key and the path it serves a
/// folder at (`/Archive1841/`).
pub fn deviceSource(arena: std.mem.Allocator, scheme: []const u8, key: [32]u8, path: []const u8) ![]const u8 {
    return std.fmt.allocPrint(arena, "{s}://{s}{s}", .{ scheme, &std.fmt.bytesToHex(key, .lower), path });
}

/// What `typed` trims from either end: spaces, tabs, and line breaks, as
/// FreightKit's `webAddress` trims whitespace and newlines.
const typed_trim = " \t\r\n";

/// A source's address as a person typed it: trimmed (`typed_trim`),
/// percent-encoded (a space within as `%20`), ending in `/`, as sources are
/// stored; the command line's and the C interface's alike.
pub fn typed(arena: std.mem.Allocator, text: []const u8) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    try @import("ferry").net.url.escape(arena, &out, std.mem.trim(u8, text, typed_trim));
    if (!std.mem.endsWith(u8, out.items, "/")) try out.append(arena, '/');
    return out.items;
}

/// A source's address as two are compared, however typed (as FreightKit's
/// `sourceAddress`): an http or https URL's scheme and host lowercased, its
/// scheme's own port (80, 443) dropped, its path decoded and ending in
/// `/`, its user dropped; anything else (a device's own source's) as it
/// is. So `HTTP://NAS.local:80/My%20Videos` is `http://nas.local/My Videos/`.
pub fn normalized(arena: std.mem.Allocator, text: []const u8) ![]const u8 {
    if (!fitForHttp(text)) return text;
    const uri = std.Uri.parse(text) catch return text;
    const scheme = try std.ascii.allocLowerString(arena, uri.scheme);
    const host = try std.ascii.allocLowerString(arena, try uri.host.?.toRawMaybeAlloc(arena));
    const own_port: u16 = if (std.mem.eql(u8, scheme, "https")) 443 else 80;
    const path = try uri.path.toRawMaybeAlloc(arena);
    const slash = if (std.mem.endsWith(u8, path, "/")) "" else "/";
    if (uri.port) |port| if (port != own_port)
        return std.fmt.allocPrint(arena, "{s}://{s}:{d}{s}{s}", .{ scheme, host, port, path, slash });
    return std.fmt.allocPrint(arena, "{s}://{s}{s}{s}", .{ scheme, host, path, slash });
}

test "a source's address typed, and as compared" {
    const t = std.testing;
    var arena_state = std.heap.ArenaAllocator.init(t.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    try t.expectEqualStrings("http://nas.local/My%20Videos/", try typed(arena, " \thttp://nas.local/My Videos\r\n"));
    // FreightKit's `sourceAddress`'s cases, alike here.
    const saved = try normalized(arena, "http://nas.local/My%20Videos/");
    try t.expectEqualStrings("http://nas.local/My Videos/", saved);
    for ([_][]const u8{ "HTTP://NAS.local/My%20Videos", "http://nas.local:80/My%20Videos/", "http://hal@nas.local/My%20Videos/" }) |same|
        try t.expectEqualStrings(saved, try normalized(arena, same));
    for ([_][]const u8{ "http://nas.local/My%20Videos/Movies/", "https://nas.local/My%20Videos/", "http://nas.local:8080/My%20Videos/", "http://hal.local/My%20Videos/" }) |other|
        try t.expect(!std.mem.eql(u8, saved, try normalized(arena, other)));
    try t.expectEqualStrings("https://nas.local/", try normalized(arena, "https://NAS.local:443"));
    try t.expectEqualStrings("https://nas.local:80/", try normalized(arena, "https://nas.local:80/"));
    const own = "haldevice://" ++ @as([64]u8, @splat('a')) ++ "/x/";
    try t.expectEqualStrings(own, try normalized(arena, own));
}

/// Whether `text` may be where a device serves its own sources: an http or
/// https URL ending in `/`.
pub fn fitForServed(text: []const u8) bool {
    return std.mem.endsWith(u8, text, "/") and fitForHttp(text);
}

/// Where a device source is reached: its device's address (`fitForServed`)
/// and the path within it; null if the address isn't fit to fetch from.
pub fn reach(arena: std.mem.Allocator, served: []const u8, path: []const u8) !?[]const u8 {
    if (!fitForServed(served)) return null;
    const joined = try std.fmt.allocPrint(arena, "{s}{s}", .{ served, path[1..] });
    return if (fitForHttp(joined)) joined else null;
}

test "a device's own source, by its key" {
    const t = std.testing;
    var arena_state = std.heap.ArenaAllocator.init(t.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const key: [32]u8 = @splat(0xab);
    const text = try deviceSource(arena, "haldevice", key, "/Archive1841/");
    try t.expect(fitForSource("haldevice", text));
    const d = device("haldevice", text).?;
    try t.expectEqualSlices(u8, &key, &d.key);
    try t.expectEqualStrings("/Archive1841/", d.path);
    try t.expectEqualStrings("http://perihelion.local:58275/Archive1841/", (try reach(arena, "http://perihelion.local:58275/", d.path)).?);
    // Not a whole key, upper case, or no path: none.
    try t.expect(!fitForSource("haldevice", "haldevice://abab/x/"));
    try t.expect(!fitForSource("haldevice", "haldevice://" ++ @as([64]u8, @splat('A')) ++ "/x/"));
    try t.expect(!fitForSource("haldevice", "haldevice://" ++ @as([64]u8, @splat('a'))));
    try t.expect(!fitForSource("haldevice", "haldevice://" ++ @as([64]u8, @splat('a')) ++ "/x/?y"));
    // Reached only at an http address.
    try t.expect(try reach(arena, "file:///etc/", "/x/") == null);
    try t.expect(try reach(arena, "http://h:1", "/x/") == null);
    try t.expect(try reach(arena, "haldevice://" ++ @as([64]u8, @splat('a')) ++ "/", "/x/") == null);
}

test "a source's address" {
    try std.testing.expect(fitForSource("haldevice", "http://nas.local/Shared/"));
    try std.testing.expect(fitForSource("haldevice", "https://user:pw@nas:8443/a%20b/"));
    try std.testing.expect(!fitForSource("haldevice", "file:///Users/Shared/"));
    try std.testing.expect(!fitForSource("haldevice", "smb://nas/share/"));
    try std.testing.expect(!fitForSource("haldevice", "http://127.0.0.1:8080/x HTTP/1.1\r\nHost: a\r\n\r\n"));
    try std.testing.expect(!fitForSource("haldevice", "http:///nohost/"));
    try std.testing.expect(!fitForSource("haldevice", "http://nas/a?b"));
}

// Fuzz target: a source's address as any member may write it, and where a
// device says it serves, as `std.testing.fuzz` varies them.

fn fuzzSourceUrl(_: void, smith: *std.testing.Smith) !void {
    var a_buf: [2048]u8 = undefined;
    var b_buf: [2048]u8 = undefined;
    const a = a_buf[0..smith.slice(&a_buf)];
    const b = b_buf[0..smith.slice(&b_buf)];
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    // A source fit to keep is compared and typed again (as `addMoved`
    // does with every source's) without failing.
    if (fitForSource("cqdevice", a)) {
        const n = try normalized(arena, a);
        if (fitForHttp(a)) try std.testing.expect(std.mem.endsWith(u8, n, "/"));
        try std.testing.expect(std.mem.endsWith(u8, try typed(arena, a), "/"));
    }
    _ = try normalized(arena, b);
    _ = try typed(arena, b);
    if (device("cqdevice", a)) |d| try std.testing.expect(d.path[0] == '/');
    if (b.len > 0 and b[0] == '/') if (try reach(arena, a, b)) |joined| try std.testing.expect(fitForHttp(joined));
}

test "fuzz: sources' addresses" {
    try std.testing.fuzz({}, fuzzSourceUrl, .{ .corpus = @import("testkit.zig").seeds(&.{
        &.{ "http://hal.local:8008/", "/Shared/" },
        &.{ "cqdevice://" ++ @as([64]u8, @splat('a')) ++ "/downloads/", "/x?y" },
        &.{ "https://a@skynet.example/#", "/" },
    }) });
}
