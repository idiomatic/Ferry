//! A content type, as its app gives it to Ferry: a name for logs, and the
//! key prefixes only it writes. What its data means (parsing files, sidecars,
//! describing) is the app's alone; Ferry names no content type.

const std = @import("std");

pub const ContentType = struct {
    /// For logs and errors; never stored.
    name: []const u8,
    /// The key prefixes only this content type writes, each ending in `/`.
    prefixes: []const []const u8,
    /// Rules on who writes some of them: keys only their owner writes.
    owned: []const owned_.Owned = &.{},
};

const owned_ = @import("owned.zig");

/// One field of a key, its value the content type's own bytes.
pub const Field = struct {
    name: []const u8,
    value: []const u8,
    /// When it was written, in wall milliseconds, by its writer's clock.
    written_ms: i64,
    /// Whether this device wrote it (on its own stream or its private one).
    own: bool = false,
};

/// How many keys hold a field (not empty) of one name.
pub const FieldCount = struct {
    field: []const u8,
    count: u64,
};

/// One write of many: `value` set on `key`'s `field`, or the field cleared if
/// null.
pub const Write = struct {
    key: []const u8,
    field: []const u8,
    value: ?[]const u8,
};

/// The keys Ferry writes, whole (`members`) or as prefixes (`names/`):
/// words, which a content type's prefix never overlaps. Ferry adds one only
/// clear of every content type's an app gathers beside it.
pub const reserved = [_][]const u8{
    "members",
    "revoked",
    "settings",
    "certificates/",
    // Written by none now, but collections migrated by builds before hold
    // devices' `served` addresses there, which a content type would meet.
    "devices/",
    "lists/",
    "names/",
    "private/",
};

/// Whether a prefix is well formed: lowercase letters and digits, then `/`.
fn wellFormed(p: []const u8) bool {
    if (p.len < 2 or p[p.len - 1] != '/') return false;
    for (p[0 .. p.len - 1]) |c| if (!std.ascii.isLower(c) and !std.ascii.isDigit(c)) return false;
    return true;
}

/// Whether one key prefix or whole key could name another's keys.
fn overlaps(a: []const u8, b: []const u8) bool {
    return std.mem.startsWith(u8, a, b) or std.mem.startsWith(u8, b, a);
}

pub const Conflict = error{ ReservedPrefix, SharedPrefix, BadPrefix } || owned_.Invalid;

/// Checks that a set of content types' prefixes are well formed, clear of
/// Ferry's keys, and clear of each other's, so no two writers share a key.
pub fn check(types: []const ContentType) Conflict!void {
    for (types, 0..) |k, i| {
        try owned_.check(k.owned, k.prefixes);
        for (k.prefixes) |p| {
            if (!wellFormed(p)) return error.BadPrefix;
            for (reserved) |r| if (overlaps(p, r)) return error.ReservedPrefix;
            for (types[i + 1 ..]) |other| {
                for (other.prefixes) |q| if (overlaps(p, q)) return error.SharedPrefix;
            }
        }
    }
}

test "check refuses prefixes ill formed, Ferry's, or another content type's" {
    const a: ContentType = .{ .name = "a", .prefixes = &.{ "a/", "book2/" } };
    try check(&.{a});
    try std.testing.expectError(error.SharedPrefix, check(&.{ a, a }));
    for ([_][]const u8{ "names/", "member" ++ "s/", "certificates/" }) |p| {
        try std.testing.expectError(error.ReservedPrefix, check(&.{.{ .name = "c", .prefixes = &.{p} }}));
    }
    for ([_][]const u8{ "b", "/", "B/", "a/b/", "a-b/" }) |p| {
        try std.testing.expectError(error.BadPrefix, check(&.{.{ .name = "b", .prefixes = &.{p} }}));
    }
}
