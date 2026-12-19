//! What tests share: a replica in memory, and Ferry's internals a test
//! reaches past the API for (another device's writes, at its clocks; what's
//! signed, as released). Only tests import it.

const std = @import("std");
const replica_ = @import("replica/replica.zig");
const Replica = replica_.Replica;

/// A service type of this test run's own for `name`'s tests to advertise and
/// browse for, `_<name><6 hex digits>._tcp`, drawn once a run: test runs at
/// once (several checkouts', or Ferry's beside Freight's, as the monorepo's
/// `zig build test` runs them) would otherwise find each other's devices,
/// syncing or linking where a test counts on quiet. `name` is a letter or
/// two, so its pairing type's (`pairType`) fits a service name's 15.
pub fn serviceType(comptime name: []const u8) [:0]const u8 {
    comptime std.debug.assert(name.len >= 1 and name.len <= 2);
    const Drawn = struct {
        var buf: [1 + name.len + 6 + "._tcp".len:0]u8 = @splat(0);
    };
    if (Drawn.buf[0] == 0) {
        var bytes: [3]u8 = undefined;
        std.testing.io.random(&bytes);
        Drawn.buf = ("_" ++ name).* ++ std.fmt.bytesToHex(bytes, .lower) ++ "._tcp".*;
    }
    return &Drawn.buf;
}

/// The pairing type beside `serviceType(name)`: `_<name><6 hex digits>-p._tcp`.
pub fn pairType(comptime name: []const u8) [:0]const u8 {
    const Made = struct {
        var buf: [1 + name.len + 6 + "-p._tcp".len:0]u8 = @splat(0);
    };
    if (Made.buf[0] == 0) {
        const t = serviceType(name);
        _ = std.fmt.bufPrint(&Made.buf, "{s}-p._tcp", .{t[0 .. t.len - "._tcp".len]}) catch unreachable;
    }
    return &Made.buf;
}

/// This test run's service types for `name`'s tests (`serviceType`,
/// `pairType`), as a suite opens on them.
pub fn discovery(comptime name: []const u8) @import("api/suite.zig").Discovery {
    return .{ .service_type = serviceType(name), .pair_type = pairType(name) };
}

test "a test run's service types are well formed, and its own" {
    const t = serviceType("ft");
    try std.testing.expectEqual(@as(usize, "_ft000000._tcp".len), t.len);
    try std.testing.expectEqualStrings(t, serviceType("ft"));
    try std.testing.expect(@import("app/service.zig").valid(t));
    try std.testing.expect(@import("app/service.zig").valid(pairType("fl")));
    try std.testing.expect(!std.mem.eql(u8, serviceType("fl"), pairType("fl")));
}

/// A replica in memory of a library person 1 founded, as the device whose
/// seed is `device`'s bytes (device 1 being the founder's own).
pub fn replica(device: u8) !Replica {
    const creator = (try replica_.personKeyPair(&strings, @splat(1))).public_key.toBytes();
    return Replica.open(std.testing.allocator, std.testing.io, &strings, ":memory:", creator, .from(&strings, @splat(device)));
}

/// Person `seed`'s ID, as its seed's bytes make it (person 1 founding
/// `replica`'s library).
pub fn person(seed: u8) ![32]u8 {
    return (try replica_.personKeyPair(&strings, @splat(seed))).public_key.toBytes();
}

/// Three devices of one library in memory, each its own person's, syncing
/// as devices would.
pub const Devices = struct {
    arena_state: std.heap.ArenaAllocator,
    replicas: [3]Replica,

    /// Replica 0's person founds the library; `added` of the others' people
    /// are members, and every replica has caught up with replica 0.
    pub fn initAdding(added: usize) !Devices {
        var others: Devices = .{ .arena_state = .init(std.testing.allocator), .replicas = undefined };
        const creator = try person(1);
        for (&others.replicas, 1..) |*r, seed| {
            r.* = try Replica.open(std.testing.allocator, std.testing.io, &strings, ":memory:", creator, .from(&strings, @splat(@intCast(seed))));
        }
        for (1..added + 1) |i| try others.replicas[0].addMember(1, try person(@intCast(i + 1)));
        for (1..others.replicas.len) |i| _ = try others.sync(i, 0);
        return others;
    }

    pub fn init() !Devices {
        return initAdding(2);
    }

    pub fn deinit(others: *Devices) void {
        for (&others.replicas) |*r| r.close();
        others.arena_state.deinit();
    }

    /// Replica `dst` pulls from `src`.
    pub fn sync(others: *Devices, dst: usize, src: usize) !replica_.Stats {
        return replica_.sync(others.arena_state.allocator(), &others.replicas[dst], &others.replicas[src]);
    }

    /// Replica `r`'s winning value of `key`'s `field`, else `Missing`.
    pub fn value(others: *Devices, r: usize, key: []const u8, field: []const u8) ![]const u8 {
        const s = try others.replicas[r].db.prepare("SELECT value FROM winners WHERE key = ?1 AND field = ?2");
        defer s.finalize();
        try s.bind(.{ key, field });
        if (!try s.step()) return error.Missing;
        return others.arena_state.allocator().dupe(u8, s.blob(0));
    }
};

/// A fuzz test's corpus (`std.testing.fuzz`'s), each input its parts, one
/// for each `Smith.slice` the test takes, length-prefixed as `Smith` reads
/// them; plain `zig build test` runs each once.
pub inline fn seeds(comptime inputs: []const []const []const u8) []const []const u8 {
    return comptime blk: {
        var out: [inputs.len][]const u8 = undefined;
        for (inputs, &out) |parts, *o| {
            var s: []const u8 = "";
            for (parts) |p| {
                var len: [4]u8 = undefined;
                std.mem.writeInt(u32, &len, p.len, .little);
                s = s ++ len ++ p;
            }
            o.* = s;
        }
        const final = out;
        break :blk &final;
    };
}

/// The strings tests' replicas take, as Ferry names no real app.
pub const strings = @import("app/strings.zig").sample;

/// Ferry's internals, for tests alone.
pub const internals = struct {
    pub const replica = replica_;
    pub const Replica = replica_.Replica;
    pub const reads = @import("replica/reads.zig");
    pub const names = @import("library/names.zig");
    pub const store = @import("library/store.zig");
};
