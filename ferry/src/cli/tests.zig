//! The frame's and Ferry's commands' tests, with a fake app: the sample
//! app's suite in a test's own directory, a noun of its own (`note`), an
//! alias, a hook on `library show`, and one on `device remove`.

const std = @import("std");
const Io = std.Io;
const api = @import("../api/api.zig");
const cli = @import("cli.zig");
const sample = @import("../app/sample.zig").app;
const testkit = @import("../testkit.zig");

var data_root: []const u8 = "";

fn open(io: Io, gpa: std.mem.Allocator, data_dir: ?[]const u8) anyerror!*api.Suite {
    var buffer: [512]u8 = undefined;
    const dir = data_dir orelse data_root;
    const common = try std.fmt.bufPrint(&buffer, "{s}/shared", .{dir});
    return api.Suite.open(gpa, io, sample, dir, common, testkit.serviceType("ft"));
}

fn version(_: std.mem.Allocator) anyerror![]const u8 {
    return "fake 1.0";
}

fn noteRun(c: *cli.Context, cmd: cli.Command) anyerror!void {
    if (cmd.is("list", 0, &.{ "--all", "--name" })) return c.out.print("notes{s}{s}\n", .{ if (cmd.args.has("--all")) ", all" else "", if (cmd.args.has("--name")) ", by name" else "" });
    if (cmd.is("add", 1, &.{})) {
        if (std.mem.eql(u8, cmd.rest[0], "bad")) return error.NoSuchNote;
        return c.out.print("added \x1b[2J{s}\n", .{cmd.rest[0]});
    }
    return error.Usage;
}

fn explainFake(err: anyerror) ?[]const u8 {
    return if (err == error.NoSuchNote) "there's no such note" else null;
}

/// The device `device remove`'s hook was last given.
var removed: [64]u8 = @splat(' ');

fn deviceRemoved(_: *cli.Context, device: []const u8) anyerror!void {
    @memcpy(&removed, device);
}

fn notesLine(c: *cli.Context) anyerror!void {
    try c.out.print("notes    0\n", .{});
}

const note: cli.Noun = .{ .name = "note", .kind = .noun, .run = noteRun, .flags = &.{ "--all", "--name" }, .usage =
    \\  note list [--all] [--name]   list notes (shortcut: ls)
    \\  note add TEXT                add a note
    \\
};

const fake: cli.App = .{
    .name = "fake",
    .head = "Usage: fake [--data DIR] NOUN VERB [ARGUMENTS]\n\n",
    .commands = &(cli.commands.nouns ++ [_]cli.Noun{ note, cli.commands.sync }),
    .aliases = &.{.{ .word = "ls", .noun = "note", .verb = "list" }},
    .version = version,
    .open = open,
    .explain = &.{explainFake},
    .library_lines = &.{notesLine},
    .device_removed = &.{deviceRemoved},
};

const Run = struct {
    status: cli.Status,
    out: []const u8,
    err: []const u8,
};

fn runIn(arena: std.mem.Allocator, argv: []const []const u8) !Run {
    var out: Io.Writer.Allocating = .init(arena);
    var err: Io.Writer.Allocating = .init(arena);
    var out_buffer: [64]u8 = undefined;
    var err_buffer: [64]u8 = undefined;
    var fo: cli.Filtered = .init(&out.writer, &out_buffer);
    var fe: cli.Filtered = .init(&err.writer, &err_buffer);
    const status = cli.run(&fake, std.testing.io, std.testing.allocator, arena, argv, &fo.interface, &fe.interface);
    return .{ .status = status, .out = out.written(), .err = err.written() };
}

fn contains(haystack: []const u8, needle: []const u8) bool {
    return std.mem.indexOf(u8, haystack, needle) != null;
}

test "help on stdout; a command line that isn't one, its synopsis on stderr, exiting 2" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var r = try runIn(arena, &.{"-h"});
    try std.testing.expectEqual(cli.Status.ok, r.status);
    try std.testing.expect(std.mem.startsWith(u8, r.out, "Usage: fake"));
    try std.testing.expect(contains(r.out, "  person show") and contains(r.out, "  note add TEXT") and contains(r.out, "  sync [URL]"));
    // A noun's alone, then where the rest are.
    r = try runIn(arena, &.{ "member", "--help" });
    try std.testing.expect(contains(r.out, "  member list") and !contains(r.out, "person show"));
    try std.testing.expect(contains(r.out, "Run fake -h for every command."));
    // An alias's command alone.
    r = try runIn(arena, &.{ "ls", "-h" });
    try std.testing.expect(contains(r.out, "  note list") and !contains(r.out, "note add"));
    r = try runIn(arena, &.{"--version"});
    try std.testing.expectEqualStrings("fake 1.0\n", r.out);

    for ([_][]const []const u8{ &.{}, &.{"nonsense"}, &.{ "--data", "d", "--skip" } }) |argv| {
        r = try runIn(arena, argv);
        try std.testing.expectEqual(cli.Status.usage, r.status);
        try std.testing.expectEqualStrings("", r.out);
        try std.testing.expect(std.mem.startsWith(u8, r.err, "Usage: fake"));
    }
    // A noun alone, a verb it hasn't, an option it doesn't take, or one
    // missing its value: its own usage.
    for ([_][]const []const u8{ &.{"note"}, &.{ "note", "remove", "x" }, &.{ "note", "add", "x", "--all" }, &.{ "person", "show", "extra" }, &.{ "note", "--data" } }) |argv| {
        r = try runIn(arena, argv);
        try std.testing.expectEqual(cli.Status.usage, r.status);
        try std.testing.expect(!contains(r.err, "Usage:") and contains(r.err, "Run fake -h"));
    }
    r = try runIn(arena, &.{"note"});
    try std.testing.expect(contains(r.err, "  note add TEXT") and !contains(r.err, "person"));
}

test "Ferry's commands through a fake app: a library made, shown, and named; failures in words" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const dir = try std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    const data = [_][]const u8{ "--data", dir };

    var r = try runIn(arena, &(data ++ [_][]const u8{ "library", "show" }));
    try std.testing.expectEqual(cli.Status.failed, r.status);
    try std.testing.expectEqualStrings("error: this device has no library: create one (library create), or join one (library join)\n", r.err);
    r = try runIn(arena, &(data ++ [_][]const u8{ "library", "create", "Home" }));
    try std.testing.expectEqual(cli.Status.ok, r.status);
    try std.testing.expect(std.mem.startsWith(u8, r.out, "created library "));
    r = try runIn(arena, &(data ++ [_][]const u8{ "library", "create" }));
    try std.testing.expectEqual(cli.Status.failed, r.status);
    try std.testing.expect(contains(r.err, "already has a library"));
    r = try runIn(arena, &(data ++ [_][]const u8{ "library", "show" }));
    try std.testing.expect(std.mem.startsWith(u8, r.out, "library  ") and contains(r.out, "members  1\n") and std.mem.endsWith(u8, r.out, "notes    0\n"));

    // Unnamed until named, as a device is.
    r = try runIn(arena, &(data ++ [_][]const u8{ "member", "list" }));
    try std.testing.expect(std.mem.endsWith(u8, r.out, "  (unnamed)  you\n"));
    r = try runIn(arena, &(data ++ [_][]const u8{ "person", "set", "--name", "Avery" }));
    try std.testing.expectEqualStrings("named this person Avery\n", r.out);
    r = try runIn(arena, &(data ++ [_][]const u8{ "member", "list" }));
    try std.testing.expect(std.mem.endsWith(u8, r.out, "  Avery  you\n"));
    // A name's control characters, bidirectional override, and bytes that
    // aren't UTF-8 as `?`, its newline and tab escaped, on its own line.
    r = try runIn(arena, &(data ++ [_][]const u8{ "person", "set", "--name", "Av\x1b[2J\u{202e}\xffery\nyou\tx" }));
    try std.testing.expectEqualStrings("named this person Av?[2J??ery\\nyou\\tx\n", r.out);
    r = try runIn(arena, &(data ++ [_][]const u8{ "member", "list" }));
    try std.testing.expect(std.mem.endsWith(u8, r.out, "  Av?[2J??ery\\nyou\\tx  you\n"));
    try std.testing.expectEqual(@as(usize, 1), std.mem.count(u8, r.out, "\n"));
    r = try runIn(arena, &(data ++ [_][]const u8{ "device", "set", "--name", "hal" }));
    try std.testing.expect(std.mem.startsWith(u8, r.out, "named ") and std.mem.endsWith(u8, r.out, " hal\n"));
    r = try runIn(arena, &(data ++ [_][]const u8{ "device", "remove", "nope" }));
    try std.testing.expectEqualStrings("error: that isn't an ID (64 hex digits)\n", r.err);
    const other: [64]u8 = @splat('a');
    r = try runIn(arena, &(data ++ [_][]const u8{ "device", "set", &other, "--name", "skynet" }));
    try std.testing.expect(contains(r.err, "isn't one of this person's devices"));

    // A sync with a device that doesn't answer: said on stderr in words,
    // exiting 1.
    r = try runIn(arena, &(data ++ [_][]const u8{ "sync", "http://127.0.0.1:1/" }));
    try std.testing.expectEqual(cli.Status.failed, r.status);
    try std.testing.expectEqualStrings("", r.out);
    try std.testing.expect(std.mem.startsWith(u8, r.err, "error: http://127.0.0.1:1: it couldn't be reached"));
    try std.testing.expect(std.mem.endsWith(u8, r.err, "error: a device couldn't be synced, as said above\n"));

    // The app's own: its words for its errors, and output's control
    // characters as `?`.
    r = try runIn(arena, &(data ++ [_][]const u8{ "note", "add", "bad" }));
    try std.testing.expectEqualStrings("error: there's no such note\n", r.err);
    r = try runIn(arena, &(data ++ [_][]const u8{ "note", "add", "x" }));
    try std.testing.expectEqualStrings("added ?[2Jx\n", r.out);
    r = try runIn(arena, &(data ++ [_][]const u8{ "ls", "--all" }));
    try std.testing.expectEqualStrings("notes, all\n", r.out);
}

test "Ferry's commands through a fake app: a device paired, added, forgotten, and removed, then the library left" {
    const gpa = std.testing.allocator;
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const dir = try std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}/a", .{tmp.sub_path});
    const data = [_][]const u8{ "--data", dir };
    var r = try runIn(arena, &(data ++ [_][]const u8{ "library", "create" }));
    try std.testing.expectEqual(cli.Status.ok, r.status);

    // Another device of this person's, offering through the API, paired
    // by its code at its URL.
    const b = try open(std.testing.io, gpa, try std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}/b", .{tmp.sub_path}));
    defer b.close();
    const code = (try b.pairOffer(arena, "Hal", "")).offering;
    const url = try std.fmt.allocPrint(arena, "http://127.0.0.1:{d}/", .{b.pairPort().?});
    r = try runIn(arena, &(data ++ [_][]const u8{ "person", "pair", code, url }));
    try std.testing.expectEqual(cli.Status.ok, r.status);
    try std.testing.expectEqualStrings(try std.fmt.allocPrint(arena, "paired {s}\n", .{url}), r.out);
    const other = (try b.status(arena)).device;
    r = try runIn(arena, &(data ++ [_][]const u8{ "device", "list" }));
    try std.testing.expect(contains(r.out, other) and contains(r.out, "  this device\n"));

    // An address added, listed, and forgotten.
    r = try runIn(arena, &(data ++ [_][]const u8{ "device", "add", "http://hal.local:51234/" }));
    try std.testing.expectEqualStrings("added http://hal.local:51234\n", r.out);
    r = try runIn(arena, &(data ++ [_][]const u8{ "device", "list" }));
    try std.testing.expect(contains(r.out, "http://hal.local:51234  added\n"));
    r = try runIn(arena, &(data ++ [_][]const u8{ "device", "forget", "http://hal.local:51234" }));
    try std.testing.expectEqualStrings("forgot http://hal.local:51234\n", r.out);

    // The other device removed, the app's hook given its ID.
    r = try runIn(arena, &(data ++ [_][]const u8{ "device", "remove", other }));
    try std.testing.expectEqual(cli.Status.ok, r.status);
    try std.testing.expectEqualStrings(other, &removed);
    r = try runIn(arena, &(data ++ [_][]const u8{ "device", "list" }));
    try std.testing.expect(!contains(r.out, other));

    // Left, with no one else to tell: forgotten, so it's in no library.
    r = try runIn(arena, &(data ++ [_][]const u8{ "library", "leave" }));
    try std.testing.expectEqual(cli.Status.ok, r.status);
    try std.testing.expect(std.mem.startsWith(u8, r.out, "left the library"));
    r = try runIn(arena, &(data ++ [_][]const u8{ "library", "show" }));
    try std.testing.expect(contains(r.err, "this device has no library"));
}

test "a word one command takes as a flag is another's option taking a value" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const dir = try std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    // `--name` is note's flag, and person set's option taking a name.
    var r = try runIn(arena, &.{ "ls", "--name", "--data", dir });
    try std.testing.expectEqualStrings("notes, by name\n", r.out);
    r = try runIn(arena, &.{ "--data", dir, "person", "set", "--name", "Avery" });
    try std.testing.expectEqual(cli.Status.ok, r.status);
    try std.testing.expectEqualStrings("named this person Avery\n", r.out);
}
