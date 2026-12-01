//! URLs: percent-encoding (of path segments, as listings' links need, and
//! of a URL as typed), origins, and what lies within a URL.

const std = @import("std");

fn unreserved(c: u8) bool {
    return std.ascii.isAlphanumeric(c) or c == '-' or c == '.' or c == '_' or c == '~';
}

/// Appends `segment` percent-encoded, keeping only unreserved bytes as is.
pub fn encode(gpa: std.mem.Allocator, out: *std.ArrayList(u8), segment: []const u8) !void {
    for (segment) |c| {
        if (unreserved(c)) {
            try out.append(gpa, c);
        } else {
            try out.print(gpa, "%{X:0>2}", .{c});
        }
    }
}

/// Decodes `text` in place, returning the decoded prefix.
pub fn decode(text: []u8) ![]u8 {
    var out: usize = 0;
    var i: usize = 0;
    while (i < text.len) : (out += 1) {
        if (text[i] == '%') {
            if (i + 2 >= text.len) return error.BadEscape;
            // Two hex digits, no sign (`%+1`), as `parseInt` would take.
            const hi = std.fmt.charToDigit(text[i + 1], 16) catch return error.BadEscape;
            const lo = std.fmt.charToDigit(text[i + 2], 16) catch return error.BadEscape;
            text[out] = hi * 16 + lo;
            i += 3;
        } else {
            text[out] = text[i];
            i += 1;
        }
    }
    return text[0..out];
}

/// `path` under `base`, each of its segments percent-encoded.
pub fn fileUrl(arena: std.mem.Allocator, base: []const u8, path: []const u8) ![]const u8 {
    var target: std.ArrayList(u8) = .empty;
    try target.appendSlice(arena, base);
    var segments = std.mem.splitScalar(u8, path, '/');
    var first = true;
    while (segments.next()) |segment| {
        if (!first) try target.append(arena, '/');
        first = false;
        try encode(arena, &target, segment);
    }
    return target.items;
}

test "encode and decode round-trip" {
    const gpa = std.testing.allocator;
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(gpa);
    const name = "Hélène (2001) 100% & more?.smp";
    try encode(gpa, &out, name);
    try std.testing.expectEqualStrings("H%C3%A9l%C3%A8ne%20%282001%29%20100%25%20%26%20more%3F.smp", out.items);
    try std.testing.expectEqualStrings(name, try decode(out.items));
    // Only two hex digits make an escape.
    for ([_][]const u8{ "%+1", "%-0", "%_1", "%4", "%" }) |bad| {
        var buf: [3]u8 = undefined;
        @memcpy(buf[0..bad.len], bad);
        try std.testing.expectError(error.BadEscape, decode(buf[0..bad.len]));
    }
}

/// Percent-encodes what can't appear in a URL as typed (spaces, quotes,
/// non-ASCII letters, and the like), keeping existing escapes and the
/// URL's structure.
pub fn escape(gpa: std.mem.Allocator, out: *std.ArrayList(u8), text: []const u8) !void {
    for (text) |c| {
        const safe = c > 0x20 and c < 0x7f and std.mem.indexOfScalar(u8, "\"<>\\^`{|}", c) == null;
        if (safe) try out.append(gpa, c) else try out.print(gpa, "%{X:0>2}", .{c});
    }
}

test "escape a typed URL" {
    const gpa = std.testing.allocator;
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(gpa);
    try escape(gpa, &out, "http://nas.local/Shared/Notes/Very Fast 720p30/Amélie%20x/");
    try std.testing.expectEqualStrings("http://nas.local/Shared/Notes/Very%20Fast%20720p30/Am%C3%A9lie%20x/", out.items);
}

fn componentText(c: std.Uri.Component) []const u8 {
    return switch (c) {
        .raw, .percent_encoded => |s| s,
    };
}

fn port(uri: std.Uri) ?u16 {
    return uri.port orelse if (std.ascii.eqlIgnoreCase(uri.scheme, "https")) 443 else if (std.ascii.eqlIgnoreCase(uri.scheme, "http")) 80 else null;
}

fn optionalEql(a: ?std.Uri.Component, b: ?std.Uri.Component) bool {
    if (a == null or b == null) return a == null and b == null;
    return std.mem.eql(u8, componentText(a.?), componentText(b.?));
}

/// Whether two URLs are of one origin: scheme, user, host, and port.
pub fn sameOrigin(a: std.Uri, b: std.Uri) bool {
    return std.ascii.eqlIgnoreCase(a.scheme, b.scheme) and
        optionalEql(a.user, b.user) and optionalEql(a.password, b.password) and
        a.host != null and b.host != null and std.ascii.eqlIgnoreCase(componentText(a.host.?), componentText(b.host.?)) and
        port(a) == port(b);
}

/// Whether `target` lies within `base`: of its origin, and below its path
/// at a segment's boundary, with no `.` or `..` segment (encoded or not)
/// to climb out of it.
pub fn within(base: []const u8, target: []const u8) bool {
    if (std.mem.indexOfAny(u8, target, "?#\\") != null) return false;
    const b = std.Uri.parse(base) catch return false;
    const t = std.Uri.parse(target) catch return false;
    if (!sameOrigin(b, t)) return false;
    const bp = componentText(b.path);
    const tp = componentText(t.path);
    if (!std.mem.startsWith(u8, tp, bp)) return false;
    if (tp.len > bp.len and !std.mem.endsWith(u8, bp, "/") and tp[bp.len] != '/') return false;
    var segments = std.mem.splitScalar(u8, tp, '/');
    while (segments.next()) |s| {
        var buf: [16]u8 = undefined;
        if (s.len > 9) continue; // longer than `%2E%2E` and then some
        @memcpy(buf[0..s.len], s);
        const d = decode(buf[0..s.len]) catch return false;
        if (std.mem.eql(u8, d, ".") or std.mem.eql(u8, d, "..")) return false;
    }
    return true;
}

test "what lies within a URL" {
    try std.testing.expect(within("http://nas/media/", "http://nas/media/a.smp"));
    try std.testing.expect(within("http://nas/media", "http://nas/media/a.smp"));
    try std.testing.expect(within("http://NAS:80/media/", "http://nas/media/a.smp"));
    try std.testing.expect(!within("http://nas/media", "http://nas/media-evil/a.smp"));
    try std.testing.expect(!within("http://nas", "http://nas.evil.com/a.smp"));
    try std.testing.expect(!within("http://nas/media/", "http://nas@evil/media/a.smp"));
    try std.testing.expect(!within("http://nas/media/", "http://nas:81/media/a.smp"));
    try std.testing.expect(!within("http://nas/media/", "https://nas/media/a.smp"));
    try std.testing.expect(!within("http://nas/media/", "http://nas/media/../etc/passwd"));
    try std.testing.expect(!within("http://nas/media/", "http://nas/media/%2e%2E/x"));
    try std.testing.expect(!within("http://nas/media/", "http://nas/media/a.smp?x"));
}

// Fuzz target: URLs and paths from other devices, as `std.testing.fuzz`
// varies them.

fn fuzzUrls(_: void, smith: *std.testing.Smith) !void {
    var a_buf: [1024]u8 = undefined;
    var b_buf: [1024]u8 = undefined;
    const a = a_buf[0..smith.slice(&a_buf)];
    const b = b_buf[0..smith.slice(&b_buf)];
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    _ = within(a, b);
    _ = within(b, a);
    // A segment encoded decodes to itself.
    var encoded: std.ArrayList(u8) = .empty;
    try encode(arena, &encoded, a);
    try std.testing.expectEqualSlices(u8, a, try decode(encoded.items));
    var escaped: std.ArrayList(u8) = .empty;
    try escape(arena, &escaped, a);
    _ = try fileUrl(arena, "http://hal.local:8008/", b);
    const decoded = decode(try arena.dupe(u8, b)) catch return;
    try std.testing.expect(decoded.len <= b.len);
}

test "fuzz: URLs" {
    try std.testing.fuzz({}, fuzzUrls, .{ .corpus = @import("../testkit.zig").seeds(&.{
        &.{ "http://hal.local:8008/Shared/", "http://hal.local:8008/Shared/a%20b" },
        &.{ "%2e%2e/%00", "http://[::1]:8008/../x?y#z" },
        &.{ "%", "%4" },
    }) });
}
