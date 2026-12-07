//! release-check.sh's test, for the root's `zig build test`: the script run
//! on small trees made in SCRATCH, a part a case, each case's exit status
//! (0 ready, 1 not, 2 a usage error), and its notes or its error's words,
//! as expected.
//!
//!   zig run tools/release-check-test.zig -- SCRIPT SCRATCH
//!
//! SCRIPT is release-check.sh; SCRATCH an empty directory, the monorepo's
//! top as the script sees it. Prints each case that fails, saying how, and
//! exits 0 when every case passes, 1 when any fails, and 2 on a usage
//! error.

const std = @import("std");
const Io = std.Io;

const usage = "usage: release-check-test SCRIPT SCRATCH\n";

/// A part's files; null leaves the file out.
const Tree = struct {
    zon: ?[]const u8 = zon("0.2.0"),
    xcconfig: ?[]const u8 = "MARKETING_VERSION = 0.2\nCURRENT_PROJECT_VERSION = 1\n",
    changelog: ?[]const u8 = changelog,
};

/// A build.zig.zon at `version`, laid out as `zig fmt` lays one out.
fn zon(comptime version: []const u8) []const u8 {
    return ".{\n    .name = .app,\n    .version = \"" ++ version ++ "\",\n}\n";
}

const changelog =
    \\# Changelog
    \\
    \\## Unreleased
    \\
    \\* Not yet.
    \\
    \\## 0.2
    \\
    \\* One.
    \\
    \\
    \\* Two.
    \\
    \\## 0.1
    \\
    \\* First.
    \\
;

const Case = struct {
    name: []const u8,
    tree: Tree = .{},
    /// The script's arguments; `{part}` is the case's part.
    args: []const []const u8 = &.{ "{part}", "0.2" },
    status: u8,
    /// The whole of its standard output, when given.
    stdout: ?[]const u8 = null,
    /// Words its standard error holds.
    stderr: []const u8 = "",
};

const cases = [_]Case{
    .{ .name = "good", .status = 0, .stdout = "* One.\n\n\n* Two.\n" },
    .{
        .name = "good-patch",
        .tree = .{ .zon = zon("0.1.3"), .xcconfig = "MARKETING_VERSION = 0.1.3\n", .changelog = "## 0.1.3\n\n* Fixed.\n" },
        .args = &.{ "{part}", "0.1.3" },
        .status = 0,
        .stdout = "* Fixed.\n",
    },
    .{ .name = "bad-version", .args = &.{ "{part}", "v0.2" }, .status = 1, .stderr = "isn't a version" },
    .{ .name = "bad-version-patchless", .args = &.{ "{part}", "2" }, .status = 1, .stderr = "isn't a version" },
    .{ .name = "bad-version-lines", .args = &.{ "{part}", "0.2\n0.2" }, .status = 1, .stderr = "isn't a version" },
    .{ .name = "zon-mismatch", .tree = .{ .zon = zon("0.3.0") }, .status = 1, .stderr = "build.zig.zon's version is 0.3.0, released as 0.3, not 0.2" },
    .{ .name = "zon-patch-kept", .tree = .{ .zon = zon("0.2.1") }, .status = 1, .stderr = "build.zig.zon's version is 0.2.1" },
    .{ .name = "xcconfig-mismatch", .tree = .{ .xcconfig = "MARKETING_VERSION = 0.2.0\n" }, .status = 1, .stderr = "MARKETING_VERSION is 0.2.0, not 0.2" },
    .{ .name = "empty-section", .tree = .{ .changelog = "## Unreleased\n\n## 0.2\n\n\n## 0.1\n\n* First.\n" }, .status = 1, .stderr = "section \"## 0.2\" is empty" },
    .{ .name = "missing-section", .tree = .{ .changelog = "## Unreleased\n\n* Not yet.\n\n## 0.1\n\n* First.\n" }, .status = 1, .stderr = "has no section \"## 0.2\"" },
    .{ .name = "missing-zon", .tree = .{ .zon = null }, .status = 1, .stderr = "missing-zon/build.zig.zon is missing" },
    .{ .name = "missing-xcconfig", .tree = .{ .xcconfig = null }, .status = 1, .stderr = "missing-xcconfig/apple/Version.xcconfig is missing" },
    .{ .name = "missing-changelog", .tree = .{ .changelog = null }, .status = 1, .stderr = "missing-changelog/CHANGELOG.md is missing" },
    .{ .name = "usage-no-version", .args = &.{"{part}"}, .status = 2, .stderr = "usage:" },
    .{ .name = "usage-none", .args = &.{}, .status = 2, .stderr = "usage:" },
    .{ .name = "usage-too-many", .args = &.{ "{part}", "0.2", "more" }, .status = 2, .stderr = "usage:" },
    .{ .name = "usage-path", .args = &.{ "x/{part}", "0.2" }, .status = 2, .stderr = "usage:" },
    .{ .name = "usage-parent", .args = &.{ "..", "0.2" }, .status = 2, .stderr = "usage:" },
};

pub fn main(init: std.process.Init) !u8 {
    const io = init.io;
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    var buffer: [1024]u8 = undefined;
    var stderr = Io.File.stderr().writer(io, &buffer);
    const out = &stderr.interface;
    if (args.len != 3) {
        try out.writeAll(usage);
        try out.flush();
        return 2;
    }
    const script = try Io.Dir.cwd().realPathFileAlloc(io, args[1], arena);
    var scratch = try Io.Dir.cwd().createDirPathOpen(io, args[2], .{});
    defer scratch.close(io);

    var failed: usize = 0;
    for (cases) |case| {
        try make(io, scratch, case.name, case.tree);
        var argv: std.ArrayList([]const u8) = .empty;
        try argv.append(arena, script);
        for (case.args) |arg| try argv.append(arena, try std.mem.replaceOwned(u8, arena, arg, "{part}", case.name));
        const result = try std.process.run(arena, io, .{ .argv = argv.items, .cwd = .{ .dir = scratch } });
        const status: ?u8 = switch (result.term) {
            .exited => |code| code,
            else => null,
        };
        var why: ?[]const u8 = null;
        if (status != case.status) {
            why = try std.fmt.allocPrint(arena, "exited {?d}, not {d}", .{ status, case.status });
        } else if (case.stdout) |expected| {
            if (!std.mem.eql(u8, result.stdout, expected)) why = try std.fmt.allocPrint(arena, "printed \"{s}\", not \"{s}\"", .{ result.stdout, expected });
        } else if (result.stdout.len > 0) {
            why = try std.fmt.allocPrint(arena, "printed \"{s}\", failing", .{result.stdout});
        }
        if (why == null and std.mem.indexOf(u8, result.stderr, case.stderr) == null)
            why = try std.fmt.allocPrint(arena, "said \"{s}\", lacking \"{s}\"", .{ std.mem.trimEnd(u8, result.stderr, "\n"), case.stderr });
        if (why) |w| {
            failed += 1;
            try out.print("release-check.sh, {s}: {s}\n", .{ case.name, w });
        }
    }
    if (failed > 0) try out.print("release-check.sh: {d} of {d} cases failed\n", .{ failed, cases.len });
    try out.flush();
    return if (failed > 0) 1 else 0;
}

/// The case's part, `name` in `scratch`, with the tree's files.
fn make(io: Io, scratch: Io.Dir, name: []const u8, tree: Tree) !void {
    var buffer: [256]u8 = undefined;
    try scratch.createDirPath(io, try std.fmt.bufPrint(&buffer, "{s}/apple", .{name}));
    const files = [_]struct { path: []const u8, text: ?[]const u8 }{
        .{ .path = "build.zig.zon", .text = tree.zon },
        .{ .path = "apple/Version.xcconfig", .text = tree.xcconfig },
        .{ .path = "CHANGELOG.md", .text = tree.changelog },
    };
    for (files) |file| {
        const path = try std.fmt.bufPrint(&buffer, "{s}/{s}", .{ name, file.path });
        if (file.text) |text| {
            try scratch.writeFile(io, .{ .sub_path = path, .data = text });
        } else scratch.deleteFile(io, path) catch |err| switch (err) {
            error.FileNotFound => {},
            else => return err,
        };
    }
}
