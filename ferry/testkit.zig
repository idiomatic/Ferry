//! What tests share: a replica in memory, and Ferry's internals a test
//! reaches past the API for (another device's writes, at its clocks; what's
//! signed, as released). Only tests import it.

const std = @import("std");
const replica_ = @import("replica/replica.zig");
const Replica = replica_.Replica;

/// A replica in memory of a library person 1 founded, as the device whose
/// seed is `device`'s bytes (device 1 being the founder's own).
pub fn replica(device: u8) !Replica {
    const creator = (try replica_.personKeyPair(&strings, @splat(1))).public_key.toBytes();
    return Replica.open(std.testing.allocator, std.testing.io, &strings, ":memory:", creator, .from(&strings, @splat(device)));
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
