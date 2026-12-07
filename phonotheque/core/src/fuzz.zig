//! Fuzz targets' helpers: seeds as `std.testing.Smith` reads them, an
//! input's bytes, a window on them, and what any track read must hold.
//! Each parser of what a source sends has a target beside its tests
//! ([SECURITY.md](../../SECURITY.md)); `zig build test` runs each on its
//! seeds alone, `zig build test --fuzz` searches.

const std = @import("std");
const window = @import("freight").window;
const Track = @import("audio/track.zig").Track;
const max_text = @import("audio/id3.zig").max_text;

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

/// A window on `data`, after it the size it claims: its own, or (as a
/// listing may say anything) any larger, its bytes past `data` missing.
pub fn claimed(smith: *std.testing.Smith, m: *window.Memory, arena: std.mem.Allocator) window.Window {
    var w = m.window(arena);
    if (smith.value(bool)) w.size = @max(w.size, smith.value(u64));
    return w;
}

/// What any track read holds: texts of UTF-8 within `max_text`, markers'
/// titles too, and a cover within the file's `size`.
pub fn expectBounded(t: Track, size: u64) !void {
    inline for (.{ "album", "album_artist", "artist", "composer", "title", "date", "genre", "description", "publisher", "series", "place" }) |name| {
        if (@field(t, name)) |s| try expectText(s);
    }
    for (t.markers) |m| try expectText(m.title);
    if (t.cover) |c| try std.testing.expect(c.offset <= size and c.length <= size - c.offset);
}

fn expectText(s: []const u8) !void {
    try std.testing.expect(s.len <= max_text);
    try std.testing.expect(std.unicode.utf8ValidateSlice(s));
}
