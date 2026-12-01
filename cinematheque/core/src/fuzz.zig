//! Fuzz targets' helpers: seeds as `std.testing.Smith` reads them, and an
//! input's bytes. Each parser of untrusted input has a target beside its
//! tests ([SECURITY.md](../../SECURITY.md)); `zig build test` runs each on
//! its seeds alone, `zig build test --fuzz` searches.

const std = @import("std");

/// `inputs` as a fuzz test's corpus, each as `bytes` reads it: its length
/// (32 bits, little-endian), then it.
pub fn seeds(arena: std.mem.Allocator, inputs: []const []const u8) ![]const []const u8 {
    const out = try arena.alloc([]const u8, inputs.len);
    for (inputs, out) |in, *o| {
        const seed = try arena.alloc(u8, 4 + in.len);
        std.mem.writeInt(u32, seed[0..4], @intCast(in.len), .little);
        @memcpy(seed[4..], in);
        o.* = seed;
    }
    return out;
}

/// One input's bytes, at most `buf`'s length.
pub fn bytes(smith: *std.testing.Smith, buf: []u8) []const u8 {
    return buf[0..smith.slice(buf)];
}

/// Whether `part` lies within `whole`'s memory.
pub fn within(part: []const u8, whole: []const u8) bool {
    const p = @intFromPtr(part.ptr);
    const w = @intFromPtr(whole.ptr);
    return part.len == 0 or (p >= w and p + part.len <= w + whole.len);
}
