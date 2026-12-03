//! The keys Ferry writes, by name, in one place: a library's
//! (`members`, `revoked`, `certificates/<stream>`, `names/<key>`), and a
//! collection's (`settings`, `lists/<owner>/<id>`, `private/<person>/`).
//! Content types' prefixes are clear of them (content_type.zig's
//! `reserved`). Also lists' keys and fields as admission takes them, so
//! the replica checks them without the lists above it.

const std = @import("std");

pub const members = "members";
pub const revoked = "revoked";
pub const settings = "settings";
/// `certificates/<stream hex>`: a stream's certificate, `user` or `private`.
pub const certificates = "certificates/";
/// `names/<person or device hex>`: a name, and a device's person and model.
pub const names = "names/";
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

// Lists' keys and fields, as admission takes them from other devices
// (lists.zig keeps the lists).

/// The first list's ID, as its entries were first stored.
pub const first_list_id = "watchlist";

/// A list's name's most bytes: a word or two.
pub const max_list_name = 200;
/// An entry's key's most bytes.
const max_entry = 1024;

/// Who sees a list, and who changes it: its owner alone, every member
/// seeing it, or every member changing its entries too, as its mode's log
/// names it (`private`, `shared`, `collaborative`).
pub const Mode = enum { private, shared, collaborative };

/// Whether a list's field names an entry: neither a list's `name` nor its
/// mode's log, and of a key's length.
pub fn validEntry(field: []const u8) bool {
    return field.len > 0 and field.len <= max_entry and !std.mem.eql(u8, field, "name") and !std.mem.startsWith(u8, field, "mode:");
}

/// A member's collaborative key's member, owner (64 hex digits each), and
/// list ID, if it's well formed.
pub fn parseContribution(k: []const u8) ?struct { member: []const u8, owner: []const u8, id: []const u8 } {
    const n = lists.len;
    if (k.len < n + 64 + 3 + 64 + 2 or !std.mem.startsWith(u8, k, lists)) return null;
    const member = k[n..][0..64];
    if (!isHex(member) or !std.mem.eql(u8, k[n + 64 ..][0..3], "/c/")) return null;
    const owner = k[n + 67 ..][0..64];
    if (!isHex(owner) or k[n + 67 + 64] != '/') return null;
    const id = k[n + 67 + 65 ..];
    return if (validListId(id)) .{ .member = member, .owner = owner, .id = id } else null;
}

fn isHex(s: []const u8) bool {
    for (s) |c| if (!std.ascii.isDigit(c) and !(c >= 'a' and c <= 'f')) return false;
    return true;
}

/// Whether a field of a member's collaborative key is one it has: an
/// entry, as only the owner names a list or changes its mode.
pub fn validContributionField(field: []const u8, value: []const u8) bool {
    _ = value;
    return validEntry(field);
}

/// A public list key's owner (64 hex digits) and ID, if it's well formed.
pub fn parsePublic(k: []const u8) ?struct { owner: []const u8, id: []const u8 } {
    const n = lists.len;
    if (k.len < n + 64 + 2 or !std.mem.startsWith(u8, k, lists) or k[n + 64] != '/') return null;
    const owner = k[n..][0..64];
    for (owner) |c| if (!std.ascii.isDigit(c) and !(c >= 'a' and c <= 'f')) return null;
    const id = k[n + 65 ..];
    return if (validListId(id)) .{ .owner = owner, .id = id } else null;
}

/// Whether a field of a public list key is one a list has: its `name`, a
/// change of its mode (`mode:` and 16 hex digits, a `Mode`'s name), or an
/// entry.
pub fn validPublicField(field: []const u8, value: []const u8) bool {
    if (std.mem.eql(u8, field, "name")) return value.len <= max_list_name;
    if (std.mem.startsWith(u8, field, "mode:")) {
        if (field.len != 5 + 16) return false;
        for (field[5..]) |c| if (!std.ascii.isHex(c)) return false;
        return std.meta.stringToEnum(Mode, value) != null;
    }
    return validEntry(field);
}

/// A list's ID this code makes (16 hex digits), or the Watchlist's: none
/// from another device can name a key of another kind.
pub fn validListId(id: []const u8) bool {
    if (std.mem.eql(u8, id, first_list_id)) return true;
    if (id.len != 16) return false;
    for (id) |c| if (!std.ascii.isHex(c)) return false;
    return true;
}

test "keys and ranges" {
    try std.testing.expectEqualStrings("lists0", past(lists));
    const hex: [64]u8 = @splat('a');
    try std.testing.expect(isPrivateOf("private/" ++ hex ++ "/s/1", &hex));
    try std.testing.expect(!isPrivateOf("private/" ++ hex ++ "/", &hex));
}
