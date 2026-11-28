//! People's and devices' names, models, and forms, on top of the replica,
//! and, until a release has moved every device's to Freight's
//! `servers/`, where a device serves (`recordServed`).
//!
//! Keys: `names/<key>`: a person's or device's name, and a device's person
//! and model; `devices/<key>`: where it serves.

const std = @import("std");
const Io = std.Io;
const ascii = std.ascii;
const Replica = @import("../replica/replica.zig").Replica;
const url = @import("../net/url.zig");
const keys = @import("keys.zig");
const testkit = @import("../testkit.zig");
const Blake3 = std.crypto.hash.Blake3;

const testing = std.testing;

/// A person's or device's name: `n/<key>`'s `name`, and for a device, `person`,
/// its person's ID. Any member may set one; devices show names, not keys.
pub const Name = struct {
    key: []const u8,
    name: []const u8,
    /// A device's person; null for a person's own name.
    person: ?[]const u8 = null,
    /// A device's model, as it says ("iPhone 13 mini"), if it has.
    model: ?[]const u8 = null,
    /// A device's class, as it says (`phone`), if it has.
    form: ?[]const u8 = null,
    /// Where a device serves its own sources (see url.zig's `device`)
    /// now, as it says (`http://perihelion.local:58275/`): one field, written
    /// again as its port changes, rather than every copy of theirs.
    served: ?[]const u8 = null,
};

/// Records device `key`'s model (`model.shown`'s), beside its name,
/// unless it's recorded so already, as a device does as it starts.
pub fn recordModel(replica: *Replica, arena: std.mem.Allocator, wall_ms: u64, key: [32]u8, model: []const u8) !void {
    if (model.len == 0 or model.len > 200) return;
    try recordOwn(replica, arena, wall_ms, key, "model", model);
}

/// Records device `key`'s class (`phone`), as it says of itself, unless
/// it's recorded so already.
pub fn recordForm(replica: *Replica, arena: std.mem.Allocator, wall_ms: u64, key: [32]u8, form: []const u8) !void {
    try recordOwn(replica, arena, wall_ms, key, "form", form);
}

/// Records that device `key` is `person`'s, as the device that paired it
/// does before the device names itself.
pub fn recordPerson(replica: *Replica, arena: std.mem.Allocator, wall_ms: u64, key: [32]u8, person: [32]u8) !void {
    try replica.write(wall_ms, try std.fmt.allocPrint(arena, keys.names ++ "{s}", .{std.fmt.bytesToHex(key, .lower)}), "user", &std.fmt.bytesToHex(person, .lower));
}

/// Records where device `key` serves its own sources now (`Name.served`),
/// unless it's recorded so already, as a device does as it starts serving:
/// one field as its port changes, its sources' addresses unchanged.
pub fn recordServed(replica: *Replica, arena: std.mem.Allocator, wall_ms: u64, key: [32]u8, served: []const u8) !void {
    if (!url.fitForSource(replica.strings.app.device_scheme, served) or url.device(replica.strings.app.device_scheme, served) != null or !std.mem.endsWith(u8, served, "/")) return error.BadAddress;
    try recordOwn(replica, arena, wall_ms, key, "served", served);
}

/// Writes a field device `key` alone sets of its name's key (`Name`'s
/// field of that name), unless it's `value` already.
fn recordOwn(replica: *Replica, arena: std.mem.Allocator, wall_ms: u64, key: [32]u8, comptime field: []const u8, value: []const u8) !void {
    const hex = std.fmt.bytesToHex(key, .lower);
    for (try names(replica, arena)) |n| if (std.mem.eql(u8, n.key, &hex)) if (@field(n, field)) |v| if (std.mem.eql(u8, v, value)) return;
    // Where it serves is the collection's, each app serving its own; the
    // rest, the library's names.
    const prefix = if (comptime std.mem.eql(u8, field, "served")) keys.devices else keys.names;
    try replica.write(wall_ms, try std.fmt.allocPrint(arena, "{s}{s}", .{ prefix, hex }), field, value);
}

/// Names a person, or a device (with its person's ID).
pub fn setName(replica: *Replica, arena: std.mem.Allocator, wall_ms: u64, key: [32]u8, name: []const u8, person: ?[32]u8) !void {
    const k = try std.fmt.allocPrint(arena, keys.names ++ "{s}", .{std.fmt.bytesToHex(key, .lower)});
    try replica.write(wall_ms, k, "name", std.mem.trim(u8, name, " \t\n"));
    if (person) |u| try replica.write(wall_ms, k, "user", &std.fmt.bytesToHex(u, .lower));
}

/// This device's person's other devices: certified, or named as theirs by
/// the device that paired them before they've written a certificate; but
/// this one and those removed.
pub fn otherDevices(replica: *Replica, arena: std.mem.Allocator) ![]const [32]u8 {
    const me = replica.personId();
    var all: std.AutoArrayHashMapUnmanaged([32]u8, void) = .empty;
    for (try replica.devicesOf(arena, me)) |d| try all.put(arena, d, {});
    const hex = std.fmt.bytesToHex(me, .lower);
    for (try names(replica, arena)) |n| if (n.person) |p| if (std.mem.eql(u8, p, &hex)) {
        try all.put(arena, @import("../replica/replica.zig").parseHex(n.key) orelse continue, {});
    };
    var out: std.ArrayList([32]u8) = .empty;
    for (all.keys()) |d| {
        if (!std.mem.eql(u8, &d, &replica.device()) and try replica.revoked(d) == null) try out.append(arena, d);
    }
    return out.items;
}

/// Every name set, people's and devices'. A device's person (`user`) is
/// taken only as one of that person's own devices wrote it, or its
/// certificate says: any member may write a name, and a device counted as
/// someone's could keep them from handing the library over as they leave.
pub fn names(replica: *Replica, arena: std.mem.Allocator) ![]Name {
    var out: std.ArrayList(Name) = .empty;
    // A collection's names are its library's, where it serves its own.
    if (replica.membership) |l| {
        try namesIn(l, arena, &out, keys.names);
        try namesIn(replica, arena, &out, keys.devices);
    } else {
        try namesIn(replica, arena, &out, keys.names);
        try namesIn(replica, arena, &out, keys.devices);
    }
    return out.items;
}

fn namesIn(replica: *Replica, arena: std.mem.Allocator, out: *std.ArrayList(Name), comptime prefix: []const u8) !void {
    const s = try replica.db.prepare("SELECT key, field, value, device FROM winners WHERE key >= '" ++ prefix ++ "' AND key < '" ++ keys.past(prefix) ++ "' AND length(value) > 0 ORDER BY key");
    defer s.finalize();
    while (try s.step()) {
        const key = s.blob(0)[prefix.len..];
        const n = for (out.items) |*n| {
            if (std.mem.eql(u8, n.key, key)) break n;
        } else blk: {
            try out.append(arena, .{ .key = try arena.dupe(u8, key), .name = "" });
            break :blk &out.items[out.items.len - 1];
        };
        const value = try arena.dupe(u8, s.blob(2));
        const writer = try replica.keyOf(s.int(3));
        if (std.mem.eql(u8, s.blob(1), "name")) {
            n.name = value;
        } else if (std.mem.eql(u8, s.blob(1), "user")) {
            if (try ownedBy(replica, writer, key, value)) n.person = value;
        } else if (std.mem.eql(u8, s.blob(1), "model")) {
            // As the device says of itself, as no other knows it.
            if (std.mem.eql(u8, &std.fmt.bytesToHex(writer, .lower), key)) n.model = value;
        } else if (std.mem.eql(u8, s.blob(1), "form")) {
            if (std.mem.eql(u8, &std.fmt.bytesToHex(writer, .lower), key)) n.form = value;
        } else if (std.mem.eql(u8, s.blob(1), "served")) {
            // Its own word alone, as another's could aim its sources
            // anywhere.
            if (std.mem.eql(u8, &std.fmt.bytesToHex(writer, .lower), key)) n.served = value;
        }
    }
}

/// Whether `person` (hex) is the one `writer` acts for, or the one the
/// certificate of `device` (hex) names.
fn ownedBy(replica: *Replica, writer: [32]u8, device: []const u8, person: []const u8) !bool {
    // Whole keys alone: a short one would leave bytes unwritten.
    var claimed: [32]u8 = undefined;
    if ((std.fmt.hexToBytes(&claimed, person) catch return false).len != claimed.len) return false;
    if (try replica.certifiedPerson(writer, &.{})) |p| if (std.mem.eql(u8, &p, &claimed)) return true;
    var key: [32]u8 = undefined;
    if ((std.fmt.hexToBytes(&key, device) catch return false).len != key.len) return false;
    const p = try replica.certifiedPerson(key, &.{}) orelse return false;
    return std.mem.eql(u8, &p, &claimed);
}

/// The name of `key` (hex), if set.
pub fn nameOf(list: []const Name, key: []const u8) ?[]const u8 {
    for (list) |n| if (std.mem.eql(u8, n.key, key) and n.name.len > 0) return n.name;
    return null;
}

test "people and devices are named, a device with its person" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var r = try testkit.replica(1);
    defer r.close();
    const creator = r.personId();
    try setName(&r, arena, 1, creator, " Brian ", null);
    try setName(&r, arena, 2, r.device(), "Brian's MacBook Pro", creator);
    const list = try names(&r, arena);
    try std.testing.expectEqual(@as(usize, 2), list.len);
    try std.testing.expectEqualStrings("Brian", nameOf(list, &std.fmt.bytesToHex(creator, .lower)).?);
    const device = std.fmt.bytesToHex(r.device(), .lower);
    for (list) |n| if (std.mem.eql(u8, n.key, &device)) try std.testing.expectEqualStrings(&std.fmt.bytesToHex(creator, .lower), n.person.?);
}
