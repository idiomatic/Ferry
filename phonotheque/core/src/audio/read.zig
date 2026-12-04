//! Reading a track's file, by its extension's reader, through Freight's
//! window (`freight.window`: over HTTP range requests, or from a local
//! file).

const std = @import("std");
const Window = @import("freight").window.Window;
const Track = @import("track.zig").Track;

pub const Kind = enum { mp4, mp3, aiff };

/// The reader for a file's extension; null if it isn't audio Phonotheque
/// reads.
pub fn kindOf(path: []const u8) ?Kind {
    const ext = std.fs.path.extension(path);
    const pairs = .{ .{ ".m4b", Kind.mp4 }, .{ ".m4a", Kind.mp4 }, .{ ".mp4", Kind.mp4 }, .{ ".mp3", Kind.mp3 }, .{ ".aif", Kind.aiff }, .{ ".aiff", Kind.aiff }, .{ ".aifc", Kind.aiff } };
    inline for (pairs) |p| if (std.ascii.eqlIgnoreCase(ext, p[0])) return p[1];
    return null;
}

pub fn read(w: *Window, kind: Kind) !Track {
    var t: Track = .{};
    switch (kind) {
        .mp4 => try @import("mp4.zig").read(w, &t),
        .mp3 => try @import("mp3.zig").read(w, &t),
        .aiff => try @import("aiff.zig").read(w, &t),
    }
    return t;
}
