//! The service type every device advertises and browses for, and an app's
//! service type's check.

const std = @import("std");

/// Every suite's and app's: an instance lists the libraries (membership) and
/// collections it serves by ID, so suites and apps share it without meeting.
/// No app's own service type may be it.
pub const channel = "_ferry._tcp";

/// Whether `t` is a TCP service type: `_`, a service name as RFC 6335
/// (5.1) allows, then `._tcp`. A name is 1 to 15 lowercase letters, digits,
/// and hyphens, with a letter, no hyphen at either end, and no two in a row.
/// Lowercase only, though DNS-SD ignores case, so one app has one spelling.
pub fn valid(t: []const u8) bool {
    const prefix = "_";
    const suffix = "._tcp";
    if (!std.mem.startsWith(u8, t, prefix) or !std.mem.endsWith(u8, t, suffix)) return false;
    if (t.len < prefix.len + suffix.len) return false;
    const n = t[prefix.len .. t.len - suffix.len];
    if (n.len < 1 or n.len > 15) return false;
    if (n[0] == '-' or n[n.len - 1] == '-') return false;
    if (std.mem.indexOf(u8, n, "--") != null) return false;
    var letter = false;
    for (n) |c| {
        if (std.ascii.isLower(c)) {
            letter = true;
        } else if (!std.ascii.isDigit(c) and c != '-') return false;
    }
    return letter;
}

/// A service type's name (`_hal._tcp`, `hal`); the type as given if it
/// isn't one (`valid` checks first).
pub fn name(t: []const u8) []const u8 {
    if (!valid(t)) return t;
    return t["_".len .. t.len - "._tcp".len];
}

test "a service type's name" {
    try std.testing.expectEqualStrings("hal", name("_hal._tcp"));
}

test "service types RFC 6335 allows, lowercase" {
    for ([_][]const u8{ "_hal._tcp", "_perihelion._tcp", "_a._tcp", "_a-b._tcp", "_mp3s2._tcp", "_abcdefghijklmno._tcp" }) |t| {
        try std.testing.expect(valid(t));
    }
}

test "service types it refuses" {
    for ([_][]const u8{
        "",
        "_._tcp",
        "_tcp",
        "hal._tcp",
        "_hal._udp",
        "_Hal._tcp",
        "_-a._tcp",
        "_a-._tcp",
        "_a--b._tcp",
        "_123._tcp",
        "_a_b._tcp",
        "_perihelion-mocks._tcp", // 16 characters
    }) |t| {
        try std.testing.expect(!valid(t));
    }
}
