//! Keys only their owner writes: rules a prefix's keys carry, beside
//! membership's, each the same on every device, as a write one refuses
//! another would take. Ferry declares its own (`core`); a layer or app
//! declares rules for prefixes of its content types. Neither is read for
//! what its keys mean.

const std = @import("std");
const Blake3 = std.crypto.hash.Blake3;

/// Who writes a prefix's keys.
pub const Owner = union(enum) {
    /// `<prefix><person>/…`, a person's ID in 64 hex digits: only that
    /// person's devices write them.
    person,
    /// `<prefix><device>/…`, a device's ID in hex: only that device.
    device,
    /// `<prefix><hash>`, `hash` 16 hex digits of BLAKE3 over its `claim`
    /// field's value, which only that value may be (or empty, releasing it,
    /// as anyone may); the device whose claim stands, or a batch writing
    /// one where none stands, alone writes its `fields`, `claim` among them.
    claimed: Claimed,

    pub const Claimed = struct {
        claim: []const u8,
        fields: []const []const u8,
    };
};

/// A rule on one prefix's keys.
pub const Owned = struct {
    /// Ending in `/`.
    prefix: []const u8,
    owner: Owner,
};

/// Ferry's own: a shared list, from its owner's devices.
pub const core = [_]Owned{
    .{ .prefix = "lists/", .owner = .person },
};

/// The rule `key` falls under, Ferry's first, else none.
pub fn find(rules: []const Owned, key: []const u8) ?Owned {
    for (core) |r| if (std.mem.startsWith(u8, key, r.prefix)) return r;
    for (rules) |r| if (std.mem.startsWith(u8, key, r.prefix)) return r;
    return null;
}

/// The key a `person` or `device` rule's key names: the 64 hex digits after
/// its prefix, then `/`; null if it names none.
pub fn ownerOf(rule: Owned, key: []const u8) ?[32]u8 {
    const rest = key[rule.prefix.len..];
    if (rest.len < 65 or rest[64] != '/') return null;
    var out: [32]u8 = undefined;
    _ = std.fmt.hexToBytes(&out, rest[0..64]) catch return null;
    for (rest[0..64]) |c| if (std.ascii.isUpper(c)) return null;
    return out;
}

/// Whether a `claimed` rule's key is the one `value` names.
pub fn names(rule: Owned, key: []const u8, value: []const u8) bool {
    var hash: [8]u8 = undefined;
    Blake3.hash(value, &hash, .{});
    return key.len == rule.prefix.len + 16 and std.mem.eql(u8, &std.fmt.bytesToHex(hash, .lower), key[rule.prefix.len..]);
}

/// The key a `claimed` rule gives `value`, in `out`.
pub fn claimKey(out: []u8, prefix: []const u8, value: []const u8) []const u8 {
    var hash: [8]u8 = undefined;
    Blake3.hash(value, &hash, .{});
    return std.fmt.bufPrint(out, "{s}{s}", .{ prefix, std.fmt.bytesToHex(hash, .lower) }) catch unreachable;
}

pub fn ownsField(claimed: Owner.Claimed, field: []const u8) bool {
    for (claimed.fields) |f| if (std.mem.eql(u8, f, field)) return true;
    return false;
}

pub const Invalid = error{OwnedPrefix};

/// Refuses rules on prefixes outside `prefixes` (a content type's own) or
/// meeting each other, and a claim its rule doesn't own.
pub fn check(rules: []const Owned, prefixes: []const []const u8) Invalid!void {
    for (rules, 0..) |r, i| {
        if (r.prefix.len == 0 or r.prefix[r.prefix.len - 1] != '/') return error.OwnedPrefix;
        for (prefixes) |p| {
            if (std.mem.startsWith(u8, r.prefix, p)) break;
        } else return error.OwnedPrefix;
        for (rules[i + 1 ..]) |o| if (std.mem.startsWith(u8, r.prefix, o.prefix) or std.mem.startsWith(u8, o.prefix, r.prefix)) return error.OwnedPrefix;
        switch (r.owner) {
            .claimed => |c| if (!ownsField(c, c.claim)) return error.OwnedPrefix,
            .person, .device => {},
        }
    }
}

test "rules: found by prefix, owners parsed, claims named" {
    const rules = [_]Owned{.{ .prefix = "hal/pods/", .owner = .device }};
    try std.testing.expect(find(&rules, "hal/pods/x") != null);
    try std.testing.expect(find(&rules, "hal/other") == null);
    try std.testing.expect(find(&rules, "lists/x").?.owner == .person);
    const hex: [64]u8 = @splat('a');
    const upper: [64]u8 = @splat('A');
    try std.testing.expectEqual(@as(u8, 0xaa), ownerOf(rules[0], "hal/pods/" ++ hex ++ "/bay").?[0]);
    try std.testing.expect(ownerOf(rules[0], "hal/pods/" ++ hex) == null);
    try std.testing.expect(ownerOf(rules[0], "hal/pods/" ++ upper ++ "/bay") == null);
    var buf: [64]u8 = undefined;
    const bays: Owned = .{ .prefix = "hal/bays/", .owner = .{ .claimed = .{ .claim = "url", .fields = &.{"url"} } } };
    const key = claimKey(&buf, "hal/bays/", "http://hal/");
    try std.testing.expect(names(bays, key, "http://hal/"));
    try std.testing.expect(!names(bays, key, "http://skynet/"));
    try check(&rules, &.{"hal/"});
    try std.testing.expectError(error.OwnedPrefix, check(&rules, &.{"art/"}));
    try std.testing.expectError(error.OwnedPrefix, check(&.{ rules[0], rules[0] }, &.{"hal/"}));
    try std.testing.expectError(error.OwnedPrefix, check(&.{.{ .prefix = "hal/", .owner = .{ .claimed = .{ .claim = "url", .fields = &.{} } } }}, &.{"hal/"}));
}
