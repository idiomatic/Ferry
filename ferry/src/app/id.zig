//! Libraries' and collections' IDs, each 16 bytes, derived so every device
//! comes to the same one without asking.

const std = @import("std");
const Blake3 = std.crypto.hash.Blake3;

pub const Id = [16]u8;

/// A library's: the first 16 bytes of the BLAKE3 hash of its creator's
/// person ID.
pub fn library(creator: [32]u8) Id {
    var out: [32]u8 = undefined;
    Blake3.hash(&creator, &out, .{});
    return out[0..16].*;
}

/// A collection's: the first 16 bytes of the BLAKE3 hash of its library's ID
/// and its app's service type as released, so an app's collection of a
/// library is one, wherever it's created.
pub fn collection(library_id: Id, service_type: []const u8) Id {
    var h: Blake3 = .init(.{});
    h.update(&library_id);
    h.update(service_type);
    var out: [32]u8 = undefined;
    h.final(&out);
    return out[0..16].*;
}

test "a library's ID is its creator's ID's hash; a collection's, its library's and service type's" {
    const a = library(@splat(1));
    try std.testing.expect(!std.mem.eql(u8, &a, &library(@splat(2))));
    var whole: [32]u8 = undefined;
    Blake3.hash(&@as([32]u8, @splat(1)), &whole, .{});
    try std.testing.expectEqualSlices(u8, whole[0..16], &a);
    const c = collection(a, "_hal._tcp");
    try std.testing.expectEqualSlices(u8, &c, &collection(a, "_hal._tcp"));
    try std.testing.expect(!std.mem.eql(u8, &c, &collection(a, "_perihelion._tcp")));
    try std.testing.expect(!std.mem.eql(u8, &c, &collection(library(@splat(2)), "_hal._tcp")));
}
