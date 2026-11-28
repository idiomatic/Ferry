//! The keys Ferry writes, by name, in one place: a library's
//! (`members`, `revoked`, `certificates/<stream>`, `names/<key>`), and a
//! collection's (`settings`, `devices/<key>`, `lists/<owner>/<id>`,
//! `private/<person>/`). Content types' prefixes are
//! clear of them (content_type.zig's `reserved`).

const std = @import("std");

pub const members = "members";
pub const revoked = "revoked";
pub const settings = "settings";
/// `certificates/<stream hex>`: a stream's certificate, `user` or `private`.
pub const certificates = "certificates/";
/// `names/<person or device hex>`: a name, and a device's person and model.
pub const names = "names/";
/// `devices/<device hex>`: where a device serves the app now (`served`).
pub const devices = "devices/";
/// `lists/<owner hex>/<id>`: a shared list.
pub const lists = "lists/";
/// `private/<person hex>/`: a person's own, on their private streams.
pub const private = "private/";

/// The key just past every key under `prefix` (its last byte one higher),
/// for range queries.
pub inline fn past(comptime prefix: []const u8) []const u8 {
    return comptime prefix[0 .. prefix.len - 1] ++ .{prefix[prefix.len - 1] + 1};
}

/// A certificate's key, for `stream`.
pub const CertKey = [certificates.len + 64]u8;

pub fn certKey(buf: *CertKey, stream: [32]u8) []const u8 {
    buf[0..certificates.len].* = certificates.*;
    buf[certificates.len..].* = std.fmt.bytesToHex(stream, .lower);
    return buf;
}

/// A person's private prefix's length: `private/`, 64 hex digits, `/`.
pub const private_len = private.len + 64 + 1;

/// `key` under `person`'s private prefix (`private/<person hex>/<key>`).
pub fn privateKey(arena: std.mem.Allocator, person: [32]u8, key: []const u8) ![]u8 {
    return std.fmt.allocPrint(arena, private ++ "{s}/{s}", .{ std.fmt.bytesToHex(person, .lower), key });
}

/// Whether `key` is under `person`'s (hex) private prefix.
pub fn isPrivateOf(key: []const u8, person: []const u8) bool {
    return key.len > private_len and std.mem.startsWith(u8, key, private) and std.mem.eql(u8, key[private.len..][0..64], person) and key[private_len - 1] == '/';
}

test "keys and ranges" {
    try std.testing.expectEqualStrings("lists0", past(lists));
    const hex: [64]u8 = @splat('a');
    try std.testing.expect(isPrivateOf("private/" ++ hex ++ "/s/1", &hex));
    try std.testing.expect(!isPrivateOf("private/" ++ hex ++ "/", &hex));
}
