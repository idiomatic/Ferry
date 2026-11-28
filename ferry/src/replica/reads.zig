//! A collection's reads and writes as Ferry's API offers them
//! ([api.zig](../api/api.zig), `Collection`, which reads through these),
//! over one of Ferry's replicas, so what's an app's (describing, its views) and
//! Freight's (downloads) reach a replica only as they will through Ferry's
//! API: a
//! key's fields, scans of chosen fields, each field with when it was
//! written, the private variants by keys relative to this person's, and
//! values this device keeps alone.

const std = @import("std");
const Replica = @import("replica.zig").Replica;
const keys = @import("../library/keys.zig");

/// One field of a key, as it's won: its value, and when it was written, in
/// wall milliseconds by its writer's clock.
pub const Field = struct {
    name: []const u8,
    value: []const u8,
    written_ms: u64,
    /// Whether this device wrote it (on its own stream or its private one).
    own: bool = false,
};

/// How many keys hold a field (not empty) of one name.
pub const FieldCount = struct {
    field: []const u8,
    count: u64,
};

pub const Entry = struct {
    key: []const u8,
    fields: []const Field,
};

/// A page of keys with their fields; `next`, to start the next page after.
pub const Scan = struct {
    entries: []const Entry,
    next: ?[]const u8,
};

/// A page of keys; `next`, to start the next page after.
pub const Page = struct {
    keys: []const []const u8,
    next: ?[]const u8,
};

/// A field's value, if set and not empty.
pub fn fieldValue(replica: *Replica, arena: std.mem.Allocator, key: []const u8, field: []const u8) !?[]u8 {
    const s = try replica.winner(key, field) orelse return null;
    defer s.reset();
    return if (s.blob(3).len > 0) try arena.dupe(u8, s.blob(3)) else null;
}

/// Whether `key` holds `field`, even emptied.
pub fn exists(replica: *Replica, key: []const u8, field: []const u8) !bool {
    (try replica.winner(key, field) orelse return false).reset();
    return true;
}

pub const Reads = struct {
    replica: *Replica,

    pub fn of(replica: *Replica) Reads {
        return .{ .replica = replica };
    }

    /// A key's fields, as they've won (cleared ones left out).
    pub fn getFields(self: Reads, arena: std.mem.Allocator, key: []const u8) ![]const Field {
        const s = try scanUnder(self, arena, key, &.{}, null, 1, true);
        return if (s.entries.len > 0) s.entries[0].fields else &.{};
    }

    pub fn getPrivateFields(self: Reads, arena: std.mem.Allocator, key: []const u8) ![]const Field {
        return self.getFields(arena, try keys.privateKey(arena, self.replica.personId(), key));
    }

    /// Keys under `prefix` with their fields, after `after` if given, at most
    /// `limit`. With `fields`, only fields beginning one of them, and only
    /// keys with one; empty, all. Copies' `held:<source>` come as any field.
    pub fn scan(self: Reads, arena: std.mem.Allocator, prefix: []const u8, fields: []const []const u8, after: ?[]const u8, limit: u32) !Scan {
        return scanUnder(self, arena, prefix, fields, after, limit, false);
    }

    /// As `scan`, this person's private keys, relative to theirs.
    pub fn scanPrivate(self: Reads, arena: std.mem.Allocator, prefix: []const u8, fields: []const []const u8, after: ?[]const u8, limit: u32) !Scan {
        const own = try keys.privateKey(arena, self.replica.personId(), "");
        const full_after = if (after) |a| try std.mem.concat(arena, u8, &.{ own, a }) else null;
        const s = try scanUnder(self, arena, try std.mem.concat(arena, u8, &.{ own, prefix }), fields, full_after, limit, false);
        const entries = try arena.alloc(Entry, s.entries.len);
        for (s.entries, entries) |e, *o| o.* = .{ .key = e.key[own.len..], .fields = e.fields };
        return .{ .entries = entries, .next = if (s.next) |n| n[own.len..] else null };
    }

    /// Every page of `scan`, as one.
    pub fn scanAll(self: Reads, arena: std.mem.Allocator, prefix: []const u8, fields: []const []const u8) ![]const Entry {
        return (try self.scan(arena, prefix, fields, null, std.math.maxInt(u32))).entries;
    }

    pub fn scanAllPrivate(self: Reads, arena: std.mem.Allocator, prefix: []const u8, fields: []const []const u8) ![]const Entry {
        return (try self.scanPrivate(arena, prefix, fields, null, std.math.maxInt(u32))).entries;
    }

    /// The device that wrote `key`'s `field`, as it's won, if it's held.
    pub fn writer(self: Reads, key: []const u8, field: []const u8) !?[32]u8 {
        const s = try self.replica.winner(key, field) orelse return null;
        defer s.reset();
        return try self.replica.keyOf(s.int(2));
    }

    /// How many keys hold each field (not empty) beginning `prefix`, by
    /// name, in order.
    pub fn countFields(self: Reads, arena: std.mem.Allocator, prefix: []const u8) ![]const FieldCount {
        var out: std.ArrayList(FieldCount) = .empty;
        const end = try pastPrefix(arena, prefix);
        const s = try self.replica.db.prepare(if (end != null)
            "SELECT field, count(*) FROM winners WHERE field >= ?1 AND field < ?2 AND length(value) > 0 GROUP BY field ORDER BY field"
        else
            "SELECT field, count(*) FROM winners WHERE field >= ?1 AND length(value) > 0 GROUP BY field ORDER BY field");
        defer s.finalize();
        try s.bindText(1, prefix);
        if (end) |e| try s.bindText(2, e);
        while (try s.step()) try out.append(arena, .{ .field = try arena.dupe(u8, s.blob(0)), .count = @intCast(s.int(1)) });
        return out.items;
    }

    // This device's own: values never synced.

    pub fn setLocal(self: Reads, key: []const u8, value: []const u8) !void {
        try self.replica.setLocal(key, value);
    }

    /// `key`'s local value, if set.
    pub fn getLocal(self: Reads, arena: std.mem.Allocator, key: []const u8) !?[]const u8 {
        return self.replica.local(arena, key);
    }

    pub fn removeLocal(self: Reads, key: []const u8) !void {
        try self.replica.removeLocal(key);
    }

    /// Local keys under `prefix`, after `after` if given, at most `limit`
    /// (0, as a scan takes it, for no limit).
    pub fn localKeys(self: Reads, arena: std.mem.Allocator, prefix: []const u8, after: ?[]const u8, given_limit: u32) !Page {
        const limit = if (given_limit == 0) std.math.maxInt(u32) else given_limit;
        var out: std.ArrayList([]const u8) = .empty;
        const s = try self.replica.db.prepare("SELECT key FROM local WHERE substr(key, 1, length(?1)) = ?1 AND key > ?2 ORDER BY key LIMIT ?3");
        defer s.finalize();
        try s.bind(.{ prefix, after orelse "", @as(i64, limit) + 1 });
        while (try s.step()) try out.append(arena, try arena.dupe(u8, s.blob(0)));
        if (out.items.len <= limit) return .{ .keys = out.items, .next = null };
        return .{ .keys = out.items[0..limit], .next = out.items[limit - 1] };
    }

    /// Every page of `localKeys`, as one.
    pub fn allLocalKeys(self: Reads, arena: std.mem.Allocator, prefix: []const u8) ![]const []const u8 {
        return (try self.localKeys(arena, prefix, null, std.math.maxInt(u32))).keys;
    }
};

/// The first string after every one beginning `prefix`, or null if none is
/// (all bytes 0xff).
fn pastPrefix(arena: std.mem.Allocator, prefix: []const u8) !?[]const u8 {
    var end = try arena.dupe(u8, prefix);
    while (end.len > 0) {
        if (end[end.len - 1] < 0xff) {
            end[end.len - 1] += 1;
            return end;
        }
        end = end[0 .. end.len - 1];
    }
    return null;
}

/// Keys under `prefix` (or, `exact`, the key itself) with their fields
/// beginning one of `fields`, in key order, `limit` keys at most.
fn scanUnder(self: Reads, arena: std.mem.Allocator, prefix: []const u8, fields: []const []const u8, after: ?[]const u8, limit: u32, exact: bool) !Scan {
    var sql: std.ArrayList(u8) = .empty;
    try sql.appendSlice(arena, "SELECT key, field, value, hlc, device FROM winners WHERE length(value) > 0");
    var params: std.ArrayList([]const u8) = .empty;
    if (exact) {
        try sql.appendSlice(arena, " AND key = ?");
        try params.append(arena, prefix);
    } else {
        // One lower bound, the later, so SQLite starts a page where it
        // begins, not at the prefix (which made paging a prefix quadratic).
        if (after != null and std.mem.order(u8, after.?, prefix) != .lt) {
            try sql.appendSlice(arena, " AND key > ?");
            try params.append(arena, after.?);
        } else {
            try sql.appendSlice(arena, " AND key >= ?");
            try params.append(arena, prefix);
        }
        if (try pastPrefix(arena, prefix)) |end| {
            try sql.appendSlice(arena, " AND key < ?");
            try params.append(arena, end);
        }
    }
    if (exact) if (after) |a| {
        try sql.appendSlice(arena, " AND key > ?");
        try params.append(arena, a);
    };
    if (fields.len > 0) {
        try sql.appendSlice(arena, " AND (");
        for (fields, 0..) |f, i| {
            if (i > 0) try sql.appendSlice(arena, " OR ");
            try sql.appendSlice(arena, "(field >= ?");
            try params.append(arena, f);
            if (try pastPrefix(arena, f)) |end| {
                try sql.appendSlice(arena, " AND field < ?");
                try params.append(arena, end);
            }
            try sql.appendSlice(arena, ")");
        }
        try sql.appendSlice(arena, ")");
    }
    try sql.appendSlice(arena, " ORDER BY key, field");
    const s = try self.replica.db.prepare(sql.items);
    defer s.finalize();
    for (params.items, 1..) |p, i| try s.bindText(@intCast(i), p);

    var entries: std.ArrayList(Entry) = .empty;
    var key: []const u8 = "";
    var row_fields: std.ArrayList(Field) = .empty;
    while (try s.step()) {
        if (!std.mem.eql(u8, key, s.blob(0))) {
            if (key.len > 0) {
                try entries.append(arena, .{ .key = key, .fields = row_fields.items });
                row_fields = .empty;
                if (entries.items.len == limit) return .{ .entries = entries.items, .next = key };
            }
            key = try arena.dupe(u8, s.blob(0));
        }
        try row_fields.append(arena, .{
            .name = try arena.dupe(u8, s.blob(1)),
            .value = try arena.dupe(u8, s.blob(2)),
            .written_ms = @as(u64, @bitCast(s.int(3))) >> 16,
            .own = s.int(4) == self.replica.own or s.int(4) == self.replica.private_own,
        });
    }
    if (key.len > 0) try entries.append(arena, .{ .key = key, .fields = row_fields.items });
    return .{ .entries = entries.items, .next = null };
}

test "scans chosen fields by key, pages, privately, and keeps local values apart" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var r = try @import("../testkit.zig").replica(1);
    defer r.close();
    const c: Reads = .of(&r);
    try r.write(1 << 20, "s/hal/03-daisy", "name", "Daisy");
    try r.write(2 << 20, "s/hal/03-daisy/r/hq", "held:abc", "Daisy.smp\t1\t2");
    try r.write(3 << 20, "s/hal/03-daisy/r/hq", "held:abd", "");
    try r.write(4 << 20, "s/perihelion/01-orbit/r/lq", "held:abc", "Orbit.smp\t1\t2");
    try r.write(5 << 20, "u/x", "held:abc", "x.smp\t1\t2");
    const held = try c.scanAll(a, "s/", &.{"held:"});
    try std.testing.expectEqual(@as(usize, 2), held.len);
    try std.testing.expectEqualStrings("s/hal/03-daisy/r/hq", held[0].key);
    try std.testing.expectEqual(@as(usize, 1), held[0].fields.len);
    const page = try c.scan(a, "s/", &.{}, null, 2);
    try std.testing.expectEqual(@as(usize, 2), page.entries.len);
    const rest = try c.scan(a, "s/", &.{}, page.next, 2);
    try std.testing.expectEqualStrings("s/perihelion/01-orbit/r/lq", rest.entries[0].key);
    try std.testing.expect(rest.next == null);
    const name = (try c.getFields(a, "s/hal/03-daisy"))[0];
    try std.testing.expectEqualStrings("Daisy", name.value);
    try r.write(6 << 20, try keys.privateKey(a, r.personId(), "s/hal/03-daisy"), "finished", "1");
    const mine = try c.scanAllPrivate(a, "s/", &.{});
    try std.testing.expectEqualStrings("s/hal/03-daisy", mine[0].key);
    try std.testing.expectEqualStrings("1", (try c.getPrivateFields(a, "s/hal/03-daisy"))[0].value);
    try c.setLocal("want:a", "1");
    try c.setLocal("want:b", "2");
    try c.setLocal("wanted", "3");
    try std.testing.expectEqual(@as(usize, 2), (try c.allLocalKeys(a, "want:")).len);
    try std.testing.expectEqualStrings("want:a", (try c.localKeys(a, "want:", null, 1)).next.?);
    try std.testing.expectEqualStrings("2", (try c.getLocal(a, "want:b")).?);
    // Who wrote what, and how many hold each.
    try std.testing.expect(held[0].fields[0].own);
    try std.testing.expectEqual(r.device(), (try c.writer("s/hal/03-daisy", "name")).?);
    try std.testing.expect(try c.writer("s/hal/03-daisy", "skynet") == null);
    const counts = try c.countFields(a, "held:");
    try std.testing.expectEqual(@as(usize, 1), counts.len);
    try std.testing.expectEqualStrings("held:abc", counts[0].field);
    try std.testing.expectEqual(@as(u64, 3), counts[0].count);
}
