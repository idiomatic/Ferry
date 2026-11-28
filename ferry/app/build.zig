//! What an app's build is: which app, its version (as its builder gives
//! it), what it was built from (`git describe` of its checkout, as its
//! build stamped it: build.zig's `stamp`), how it was optimized, and by
//! which Zig, so a device's report of a problem says which code it ran; and
//! that as JSON, as a session's version answers another device.
//!
//! The version and revision are read from the stamp object the app links
//! (`ferry_stamp_version`, `ferry_stamp_revision`), an object apart, so a
//! commit recompiles it alone; the rest is known as it compiles.

const std = @import("std");
const builtin = @import("builtin");

pub const Info = struct {
    app: []const u8,
    version: []const u8,
    revision: []const u8,
    mode: []const u8,
    zig: []const u8,
};

extern const ferry_stamp_version: [*:0]const u8;
extern const ferry_stamp_revision: [*:0]const u8;

/// The build of `app`, its version and revision as the stamp object it
/// links says.
pub fn of(comptime app: []const u8) Info {
    return .{ .app = app, .version = std.mem.span(ferry_stamp_version), .revision = std.mem.span(ferry_stamp_revision), .mode = @tagName(builtin.mode), .zig = builtin.zig_version_string };
}

/// `info` as JSON, as a session's version answers it, in `arena`.
pub fn answer(arena: std.mem.Allocator, info: Info) error{OutOfMemory}![:0]const u8 {
    var out: std.Io.Writer.Allocating = .init(arena);
    std.json.Stringify.value(info, .{}, &out.writer) catch return error.OutOfMemory;
    out.writer.writeByte(0) catch return error.OutOfMemory;
    const text = out.written();
    return text[0 .. text.len - 1 :0];
}

test answer {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const info: Info = .{ .app = "hal", .version = "9000", .revision = "v1-2-g\"abc", .mode = "Debug", .zig = "0.17.1" };
    const parsed = try std.json.parseFromSlice(Info, std.testing.allocator, try answer(arena_state.allocator(), info), .{});
    defer parsed.deinit();
    try std.testing.expectEqualStrings("hal", parsed.value.app);
    try std.testing.expectEqualStrings("v1-2-g\"abc", parsed.value.revision);
}
