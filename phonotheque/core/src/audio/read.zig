//! Reading a track's file, by its extension's reader, through Freight's
//! window (`freight.window`: over HTTP range requests, or from a local
//! file).

const std = @import("std");
const Window = @import("freight").window.Window;
const Track = @import("track.zig").Track;
const max_size = @import("freight").download.max_size;

pub const Kind = enum { mp4, mp3, aiff };

/// The reader for a file's extension; null if it isn't audio Phonotheque
/// reads.
pub fn kindOf(path: []const u8) ?Kind {
    const ext = std.fs.path.extension(path);
    const pairs = .{ .{ ".m4b", Kind.mp4 }, .{ ".m4a", Kind.mp4 }, .{ ".mp4", Kind.mp4 }, .{ ".mp3", Kind.mp3 }, .{ ".aif", Kind.aiff }, .{ ".aiff", Kind.aiff }, .{ ".aifc", Kind.aiff } };
    inline for (pairs) |p| if (std.ascii.eqlIgnoreCase(ext, p[0])) return p[1];
    return null;
}

/// Reads a track's file; one claiming more than Freight's largest file
/// (`download.max_size`) is refused (`Malformed`), as no real one is, so
/// no reader reckons with a size past it.
pub fn read(w: *Window, kind: Kind) !Track {
    if (w.size > max_size) return error.Malformed;
    var t: Track = .{};
    switch (kind) {
        .mp4 => try @import("mp4.zig").read(w, &t),
        .mp3 => try @import("mp3.zig").read(w, &t),
        .aiff => try @import("aiff.zig").read(w, &t),
    }
    return t;
}

test "a file claiming more than Freight's largest is refused" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var m: @import("freight").window.Memory = .{ .data = "\xff\xfb\x50\x00" };
    var w = m.window(arena.allocator());
    w.size = max_size + 1;
    try std.testing.expectError(error.Malformed, read(&w, .mp3));
}
