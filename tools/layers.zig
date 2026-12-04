//! Each part's layers, checked by `zig build check`: every `@import` of a
//! `.zig` path in a part's sources goes to its own layer or one of a lower
//! level, never up, so module dependencies go one way.
//!
//!   layers ROOT
//!
//! ROOT is the repository's top. It prints each import against the order to
//! stderr, `<file>: imports <file>, <layer> (level N) above <layer> (level
//! M)`, each import of `known` no longer made too, and exits 1 if there are
//! any; else it exits 0.
//!
//! A layer is a directory or file under a part's sources, named without
//! `.zig`, the longest name holding a file being its layer (`net/cancel`
//! before `net`); a file in none fails the check, so a new one is placed.
//! Layers of one level don't import each other. A module's root and test
//! kits are outside the layers (`null`), their imports and imports of them
//! unchecked. Imports of modules (`std`, `ferry`, headers) aren't checked.

const std = @import("std");
const Io = std.Io;

/// A layer's level: imports go only to a lower one, or the layer's own;
/// null is outside the layers, unchecked.
const Levels = std.StaticStringMap(?u8);

const Part = struct {
    /// Its sources, from the repository's top.
    src: []const u8,
    levels: Levels,
    /// Imports against the order as they stand, each a finding in the
    /// part's DEVELOPMENT.md: the importing file and the file imported,
    /// from `src`.
    known: []const [2][]const u8 = &.{},
    /// Kept outside Git (Phonotheque, for now), so absent from a clone:
    /// checked where it's checked out, passed over where it isn't.
    outside_git: bool = false,
};

const parts = parts: {
    // Sorting every part's map at compile time takes past the default 1,000
    // backwards branches once there are four.
    @setEvalBranchQuota(10_000);
    break :parts [_]Part{
        .{
            .src = "ferry/src",
            .levels = .initComptime(.{
                .{ "root", null },
                .{ "testkit", null },
                .{ "app", 0 },
                .{ "net/cancel", 0 },
                .{ "library/keys", 0 },
                .{ "api/progress", 0 },
                .{ "replica", 1 },
                .{ "library", 2 },
                .{ "net", 3 },
                .{ "api", 4 },
                .{ "cli", 5 },
            }),
        },
        .{
            .src = "freight/src",
            .levels = .initComptime(.{
                .{ "root", null },
                .{ "testkit", null },
                .{ "access", 0 },
                .{ "app", 0 },
                .{ "folders", 0 },
                .{ "url", 0 },
                .{ "volumes", 0 },
                .{ "sources", 1 },
                .{ "reach", 2 },
                .{ "crawl", 3 },
                .{ "race", 3 },
                .{ "window", 3 },
                .{ "download", 4 },
                .{ "mp4", 4 },
                .{ "keep", 5 },
                .{ "api", 6 },
                .{ "server", 7 },
                .{ "capi", 8 },
                .{ "cli", 9 },
            }),
        },
        .{
            .src = "cinematheque/core/src",
            .levels = .initComptime(.{
                .{ "root", null },
                .{ "fixture", null },
                .{ "fuzz", null },
                .{ "app", 0 },
                .{ "video", 1 },
                .{ "art", 2 },
                .{ "views", 3 },
                .{ "keep", 4 },
                .{ "carry", 4 },
                .{ "capi", 5 },
            }),
        },
        .{
            .src = "phonotheque/core/src",
            .levels = .initComptime(.{
                .{ "root", null },
                .{ "app", 0 },
                .{ "audio", 1 },
                .{ "book/keys", 2 },
                .{ "book/views", 3 },
                .{ "book/crawl", 4 },
                .{ "book/keep", 4 },
                .{ "capi", 5 },
            }),
            .outside_git = true,
        },
    };
};

pub fn main(init: std.process.Init) !u8 {
    const arena = init.arena.allocator();
    const io = init.io;
    const args = try init.minimal.args.toSlice(arena);
    if (args.len != 2) {
        std.debug.print("usage: layers ROOT\n", .{});
        return 2;
    }
    var root = try Io.Dir.cwd().openDir(io, args[1], .{});
    defer root.close(io);
    var stderr_buffer: [1024]u8 = undefined;
    var stderr = Io.File.stderr().writer(io, &stderr_buffer);
    const out = &stderr.interface;
    var failed = false;
    for (parts) |part| {
        var dir = root.openDir(io, part.src, .{ .iterate = true }) catch |e| switch (e) {
            error.FileNotFound => if (part.outside_git) continue else return e,
            else => return e,
        };
        defer dir.close(io);
        var files: std.ArrayList(File) = .empty;
        var walker = try dir.walk(arena);
        defer walker.deinit();
        while (try walker.next(io)) |entry| {
            if (entry.kind != .file or !std.mem.endsWith(u8, entry.basename, ".zig")) continue;
            const path = try arena.dupe(u8, entry.path);
            std.mem.replaceScalar(u8, path, std.fs.path.sep, '/');
            try files.append(arena, .{ .path = path, .text = try dir.readFileAlloc(io, entry.path, arena, .limited(1 << 24)) });
        }
        if (try check(arena, part, files.items, out)) failed = true;
    }
    try out.flush();
    return @intFromBool(failed);
}

const File = struct { path: []const u8, text: []const u8 };

/// Writes each of `files`' imports against `part`'s order, and each of its
/// known imports no longer made, to `out`, saying whether there were any.
fn check(arena: std.mem.Allocator, part: Part, files: []const File, out: *Io.Writer) !bool {
    var failed = false;
    const seen = try arena.alloc(bool, part.known.len);
    @memset(seen, false);
    for (files) |file| {
        const from = layerOf(part.levels, file.path) orelse {
            try out.print("{s}/{s}: in no layer\n", .{ part.src, file.path });
            failed = true;
            continue;
        };
        var imports = Imports{ .text = file.text };
        while (imports.next()) |import| {
            const target = resolve(arena, file.path, import) orelse {
                try out.print("{s}/{s}: imports {s}, outside {s}\n", .{ part.src, file.path, import, part.src });
                failed = true;
                continue;
            };
            const to = layerOf(part.levels, target) orelse continue;
            if (allowed(from, to)) continue;
            if (knownAt(part.known, file.path, target)) |i| {
                seen[i] = true;
                continue;
            }
            try out.print("{s}/{s}: imports {s}, {s} (level {d}) above {s} (level {d})\n", .{ part.src, file.path, target, to.name, to.level.?, from.name, from.level.? });
            failed = true;
        }
    }
    for (part.known, seen) |edge, made| if (!made) {
        try out.print("{s}/{s}: imports {s} no longer against the order; drop it from tools/layers.zig's known\n", .{ part.src, edge[0], edge[1] });
        failed = true;
    };
    return failed;
}

const Layer = struct { name: []const u8, level: ?u8 };

/// The layer holding `path` (from the sources, `/`-separated): the longest
/// of `levels`' names that is it, less `.zig`, or a directory holding it.
fn layerOf(levels: Levels, path: []const u8) ?Layer {
    var best: ?Layer = null;
    for (levels.keys(), levels.values()) |name, level| {
        const holds = (std.mem.startsWith(u8, path, name) and
            (std.mem.eql(u8, path[name.len..], ".zig") or std.mem.startsWith(u8, path[name.len..], "/")));
        if (holds and (best == null or name.len > best.?.name.len)) best = .{ .name = name, .level = level };
    }
    return best;
}

/// Whether a file in `from` may import one in `to`: either outside the
/// layers, the same layer, or a lower level.
fn allowed(from: Layer, to: Layer) bool {
    const f = from.level orelse return true;
    const t = to.level orelse return true;
    return std.mem.eql(u8, from.name, to.name) or t < f;
}

fn knownAt(known: []const [2][]const u8, from: []const u8, to: []const u8) ?usize {
    for (known, 0..) |edge, i| if (std.mem.eql(u8, edge[0], from) and std.mem.eql(u8, edge[1], to)) return i;
    return null;
}

/// `import`, imported by the file at `from`, from the sources, or null if
/// it reaches outside them.
fn resolve(arena: std.mem.Allocator, from: []const u8, import: []const u8) ?[]const u8 {
    var components: std.ArrayList([]const u8) = .empty;
    var dirs = std.mem.splitScalar(u8, from, '/');
    while (dirs.next()) |c| if (dirs.peek() != null) components.append(arena, c) catch return null;
    var rest = std.mem.splitScalar(u8, import, '/');
    while (rest.next()) |c| {
        if (c.len == 0 or std.mem.eql(u8, c, ".")) continue;
        if (std.mem.eql(u8, c, "..")) {
            _ = components.pop() orelse return null;
        } else components.append(arena, c) catch return null;
    }
    return std.mem.join(arena, "/", components.items) catch null;
}

/// The `.zig` paths a file's `@import`s name, but those in comments.
const Imports = struct {
    text: []const u8,
    at: usize = 0,

    fn next(it: *Imports) ?[]const u8 {
        const open = "@import(\"";
        while (std.mem.indexOfPos(u8, it.text, it.at, open)) |found| {
            const start = found + open.len;
            const end = std.mem.indexOfScalarPos(u8, it.text, start, '"') orelse return null;
            it.at = end;
            const line_start = if (std.mem.lastIndexOfScalar(u8, it.text[0..found], '\n')) |n| n + 1 else 0;
            if (std.mem.indexOf(u8, it.text[line_start..found], "//") != null) continue;
            const path = it.text[start..end];
            if (std.mem.endsWith(u8, path, ".zig")) return path;
        }
        return null;
    }
};

const testing = std.testing;

test layerOf {
    const levels: Levels = .initComptime(.{
        .{ "root", null },
        .{ "app", 0 },
        .{ "net/cancel", 0 },
        .{ "net", 1 },
    });
    try testing.expectEqualStrings("net/cancel", layerOf(levels, "net/cancel.zig").?.name);
    try testing.expectEqualStrings("net", layerOf(levels, "net/cancellation.zig").?.name);
    try testing.expectEqualStrings("app", layerOf(levels, "app.zig").?.name);
    try testing.expectEqual(@as(?u8, null), layerOf(levels, "root.zig").?.level);
    try testing.expect(layerOf(levels, "apple/x.zig") == null);
    try testing.expect(layerOf(levels, "other.zig") == null);
}

test resolve {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    try testing.expectEqualStrings("net/pair.zig", resolve(arena, "library/store.zig", "../net/pair.zig").?);
    try testing.expectEqualStrings("library/keys.zig", resolve(arena, "library/store.zig", "keys.zig").?);
    try testing.expectEqualStrings("api.zig", resolve(arena, "sources.zig", "api.zig").?);
    try testing.expect(resolve(arena, "app/app.zig", "../../x.zig") == null);
}

test Imports {
    var it = Imports{ .text =
        \\const std = @import("std");
        \\const a = @import("../a/a.zig");
        \\// @import("commented.zig")
        \\    _ = @import("b.zig"); // @import("trailing.zig")
        \\
    };
    try testing.expectEqualStrings("../a/a.zig", it.next().?);
    try testing.expectEqualStrings("b.zig", it.next().?);
    try testing.expect(it.next() == null);
}

test check {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const part: Part = .{
        .src = "x/src",
        .levels = .initComptime(.{
            .{ "root", null },
            .{ "low", 0 },
            .{ "side", 0 },
            .{ "high", 1 },
        }),
        .known = &.{.{ "low/a.zig", "high/b.zig" }},
    };
    var buffer: [1024]u8 = undefined;
    var out: Io.Writer = .fixed(&buffer);
    const good = [_]File{
        .{ .path = "root.zig", .text = "const h = @import(\"high/b.zig\");" },
        .{ .path = "low/a.zig", .text = "const b = @import(\"../high/b.zig\"); const c = @import(\"c.zig\"); const r = @import(\"../root.zig\");" },
        .{ .path = "low/c.zig", .text = "" },
        .{ .path = "high/b.zig", .text = "const a = @import(\"../low/a.zig\");" },
    };
    try testing.expect(!try check(arena, part, &good, &out));
    try testing.expectEqualStrings("", out.buffered());

    const bad = [_]File{
        .{ .path = "low/a.zig", .text = "" },
        .{ .path = "side/d.zig", .text = "const a = @import(\"../low/a.zig\");" },
        .{ .path = "stray.zig", .text = "" },
    };
    try testing.expect(try check(arena, part, &bad, &out));
    try testing.expectEqualStrings(
        \\x/src/side/d.zig: imports low/a.zig, low (level 0) above side (level 0)
        \\x/src/stray.zig: in no layer
        \\x/src/low/a.zig: imports high/b.zig no longer against the order; drop it from tools/layers.zig's known
        \\
    , out.buffered());
}
