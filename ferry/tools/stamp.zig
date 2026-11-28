//! A build tool an app's build runs on every build (build.zig's `stamp`),
//! printing the Zig source of the stamp object its build's info is read
//! from (`ferry.build`), exporting two C strings:
//!   stamp VERSION_FILE CHECKOUT TAG_PREFIX
//! `ferry_stamp_version`, the file's text, as whoever builds Ferry gives
//! it; and `ferry_stamp_revision`, what the checkout is: `git describe
//! --tags --match '<TAG_PREFIX>*'` (the app's own tags, lightweight ones
//! too, as a repository holds several parts'), `-dirty` if a tracked file
//! differs from it (but any CHANGELOG.md, whose Unreleased section is kept
//! out of commits), else `unknown`, as with no Git. It runs at make time,
//! not as the build script configures, since Zig caches configuring, which
//! knows nothing of commits.

const std = @import("std");

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const io = init.io;
    const args = try init.minimal.args.toSlice(arena);
    if (args.len != 4) return error.Usage;
    const text = try std.Io.Dir.cwd().readFileAlloc(io, args[1], arena, .limited(256));
    const version = std.mem.trim(u8, text, " \t\r\n");
    if (version.len == 0) return error.NoVersion;
    const checkout = args[2];
    const match = try std.fmt.allocPrint(arena, "{s}*", .{args[3]});

    const described = git(arena, io, &.{ "git", "-C", checkout, "describe", "--tags", "--match", match, "--always", "--abbrev=12" });
    const changed = git(arena, io, &.{ "git", "-C", checkout, "status", "--porcelain", "--untracked-files=no", "--", ":/", ":(top,exclude,glob)**/CHANGELOG.md" });
    const revision = if (described) |d|
        if (changed != null and changed.?.len > 0) try std.fmt.allocPrint(arena, "{s}-dirty", .{d}) else d
    else
        "unknown";

    var buffer: [1024]u8 = undefined;
    var out = std.Io.File.stdout().writer(io, &buffer);
    try out.interface.print(
        \\export const ferry_stamp_version: [*:0]const u8 = "{f}";
        \\export const ferry_stamp_revision: [*:0]const u8 = "{f}";
        \\
    , .{ std.zig.fmtString(version), std.zig.fmtString(revision) });
    try out.interface.flush();
}

/// What a Git command printed, trimmed, or null if it failed (or there's no Git).
fn git(arena: std.mem.Allocator, io: std.Io, argv: []const []const u8) ?[]const u8 {
    const result = std.process.run(arena, io, .{ .argv = argv }) catch return null;
    if (!result.term.success()) return null;
    return std.mem.trim(u8, result.stdout, " \r\n");
}
