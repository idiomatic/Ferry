//! Freight's commands' tests, with a fake app on Ferry's frame: the sample
//! app's suite in a test's own directory, a source setting of its own
//! (`--grade`), a crawl that lists alone (skipping what isn't due), a hook
//! as a refresh has crawled, and downloads wanted by hand.

const std = @import("std");
const Io = std.Io;
const ferry = @import("ferry");
const fcli = ferry.cli;
const commands = @import("commands.zig");
const sources = @import("../sources.zig");
const crawl_ = @import("../crawl.zig");
const testkit = @import("../testkit.zig");

var data_root: []const u8 = "";

fn open(io: Io, gpa: std.mem.Allocator, data_dir: ?[]const u8) anyerror!*ferry.api.Suite {
    var buffer: [512]u8 = undefined;
    const dir = data_dir orelse data_root;
    const common = try std.fmt.bufPrint(&buffer, "{s}/shared", .{dir});
    return ferry.api.Suite.open(gpa, io, @import("../root.zig").sample_app, dir, common, ferry.testkit.serviceType("ft"));
}

fn version(_: std.mem.Allocator) anyerror![]const u8 {
    return "fake 1.0";
}

/// Adding, the grade given, else none.
fn adding(c: *fcli.Context, cmd: fcli.Command) anyerror![]const sources.Setting {
    return c.arena.dupe(sources.Setting, &.{.{ .name = "grade", .value = cmd.args.get("--grade") orelse "" }});
}

fn setting(c: *fcli.Context, cmd: fcli.Command) anyerror![]const sources.Setting {
    const grade = cmd.args.get("--grade") orelse return &.{};
    return c.arena.dupe(sources.Setting, &.{.{ .name = "grade", .value = grade }});
}

fn shown(arena: std.mem.Allocator, s: sources.Source) anyerror![]const commands.Shown {
    for (s.settings) |x| if (std.mem.eql(u8, x.name, "grade")) return arena.dupe(commands.Shown, &.{.{ .label = "grade", .value = x.value }});
    return &.{};
}

/// Lists each source due, as Freight's crawl notes it, afresh or reusing as
/// asked (saying which), filing nothing; a source at `/broken/` fails the
/// crawl itself (`Broken`), as a storage failure would.
fn crawl(c: *fcli.Context, list: []const sources.Source, options: commands.Crawl) anyerror!void {
    var client: std.http.Client = .{ .allocator = c.gpa, .io = c.io };
    defer client.deinit();
    var failed = false;
    for (list) |s| {
        if (std.mem.endsWith(u8, s.url, "/broken/")) return error.Broken;
        if (options.due) |due| if (due.skip(s)) |why| {
            try c.out.print("{s}: skipped, {t}\n", .{ s.url, why });
            continue;
        };
        try c.out.print("{s}: listing, {t}\n", .{ s.url, options.listing });
        const lister = switch (options.listing) {
            .reuse => &crawl_.listSource,
            .afresh => &crawl_.listSourceAfresh,
        };
        const listed = lister(try c.db(), c.io, c.arena, &client, s, options.workers) catch |err| {
            failed = true;
            c.warn(s.url, err);
            continue;
        };
        _ = listed;
        // As filing the listing would.
        try sources.markCrawled(try c.db(), c.arena, s);
        try c.out.print("{s}: listed\n", .{s.url});
    }
    if (failed) return error.SourceFailed;
}

/// Whether a refresh's hook ran.
var refreshes: usize = 0;

fn refreshed(_: *fcli.Context) anyerror!void {
    refreshes += 1;
}

const wants: @import("../keep.zig").Wants = .{ .prefix = "fake/want/" };

fn want(c: *fcli.Context, item: []const u8, variant: []const u8) anyerror!void {
    try wants.set(try c.db(), c.arena, item, variant);
}

fn remove(c: *fcli.Context, item: []const u8) anyerror!usize {
    try wants.unset(try c.db(), c.arena, item);
    return 0;
}

const F = commands.Commands(.{
    .app = @import("../app.zig").sample,
    .words = .{ .item = "NOTE", .variant = "grade" },
    .settings = .{
        .options = &.{"--grade"},
        .synopsis = "[--grade GRADE]",
        .help = "add a source, its notes of GRADE",
        .adding = adding,
        .setting = setting,
        .shown = shown,
    },
    .crawl = crawl,
    .refreshed = refreshed,
    .downloads = .{ .want = want, .remove = remove, .wants = wants },
});

const fake: fcli.App = .{
    .name = "fake",
    .head = "Usage: fake [--data DIR] NOUN VERB [ARGUMENTS]\n\n",
    .commands = &.{ fcli.commands.person, fcli.commands.library, F.library, F.source, F.download, F.crawl, F.refresh, fcli.commands.sync },
    .version = version,
    .open = open,
    .explain = &.{commands.explain},
    .library_lines = &.{F.libraryLine},
    .device_removed = &.{F.deviceRemoved},
};

const Run = struct {
    status: fcli.Status,
    out: []const u8,
    err: []const u8,
};

fn runIn(arena: std.mem.Allocator, argv: []const []const u8) !Run {
    var out: Io.Writer.Allocating = .init(arena);
    var err: Io.Writer.Allocating = .init(arena);
    // Filtered, as `main` writes standard output and error.
    var out_buffer: [64]u8 = undefined;
    var err_buffer: [64]u8 = undefined;
    var fo: fcli.Filtered = .init(&out.writer, &out_buffer);
    var fe: fcli.Filtered = .init(&err.writer, &err_buffer);
    const status = fcli.run(&fake, std.testing.io, std.testing.allocator, arena, argv, &fo.interface, &fe.interface);
    return .{ .status = status, .out = out.written(), .err = err.written() };
}

fn contains(haystack: []const u8, needle: []const u8) bool {
    return std.mem.indexOf(u8, haystack, needle) != null;
}

test "Freight's commands' usage: the app's words, and a command line that isn't one exiting 2" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var r = try runIn(arena, &.{"-h"});
    try std.testing.expectEqual(fcli.Status.ok, r.status);
    try std.testing.expect(contains(r.out, "  source add URL [--grade GRADE]\n                               add a source, its notes of GRADE\n"));
    try std.testing.expect(contains(r.out, "  download want NOTE [--grade GRADE]\n"));
    // Ferry's `library` and Freight's, one noun's usage.
    r = try runIn(arena, &.{ "library", "-h" });
    try std.testing.expect(contains(r.out, "  library show") and contains(r.out, "  library set --crawl EVERY"));
    for ([_][]const []const u8{
        &.{ "source", "add" },
        &.{ "source", "add", "u", "--full" },
        &.{ "source", "set", "s" },
        &.{ "crawl", "a", "b" },
        &.{ "crawl", "--workers", "none" },
        &.{ "crawl", "--full" },
        &.{ "download", "want" },
        &.{ "library", "set", "--crawl", "5" },
        &.{ "refresh", "--jitter", "-1" },
        &.{ "refresh", "--jitter", "0" },
        // Past what a wait can be, in milliseconds, or a number.
        &.{ "refresh", "--jitter", "9223372036854776" },
        &.{ "refresh", "--jitter", "18446744073709551616" },
        &.{ "refresh", "extra" },
    }) |argv| {
        r = try runIn(arena, argv);
        try std.testing.expectEqual(fcli.Status.usage, r.status);
        try std.testing.expectEqualStrings("", r.out);
        try std.testing.expect(contains(r.err, "Run fake -h for every command."));
    }
    r = try runIn(arena, &.{ "source", "add" });
    try std.testing.expect(contains(r.err, "  source add URL") and !contains(r.err, "download"));
}

test "sources added, listed, crawled, shown, set, moved, and removed; the crawl interval; downloads wanted" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const dir = try std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    const d = [_][]const u8{ "--data", dir };
    const nas = try testkit.Served.start(arena, "nas");
    defer nas.stop();
    try nas.tmp.dir.writeFile(std.testing.io, .{ .sub_path = "nas/daisy.smp", .data = "daisy" });
    const moved = try testkit.Served.start(arena, "moved");
    defer moved.stop();

    var r = try runIn(arena, &(d ++ [_][]const u8{ "source", "list" }));
    try std.testing.expect(contains(r.err, "has no library"));
    _ = try runIn(arena, &(d ++ [_][]const u8{ "library", "create" }));
    r = try runIn(arena, &(d ++ [_][]const u8{ "source", "add", nas.url, "--grade", "hq" }));
    try std.testing.expectEqual(fcli.Status.ok, r.status);
    const id = r.out["added source ".len..][0..16];
    r = try runIn(arena, &(d ++ [_][]const u8{ "source", "list" }));
    try std.testing.expectEqualStrings(try std.fmt.allocPrint(arena, "{s}  {s}  grade: hq, copies: 0\n", .{ id, nas.url }), r.out);
    r = try runIn(arena, &(d ++ [_][]const u8{ "source", "show", id }));
    try std.testing.expect(contains(r.out, "grade      hq\n"));
    r = try runIn(arena, &(d ++ [_][]const u8{"crawl"}));
    try std.testing.expectEqual(fcli.Status.ok, r.status);
    r = try runIn(arena, &(d ++ [_][]const u8{ "source", "show", id }));
    try std.testing.expect(contains(r.out, "grade      hq\ncopies     0\nlast       crawled\n"));
    r = try runIn(arena, &(d ++ [_][]const u8{ "source", "set", nas.url, "--grade", "lq" }));
    try std.testing.expectEqualStrings(try std.fmt.allocPrint(arena, "{s}  grade: lq; crawl to apply\n", .{id}), r.out);
    // A setting's control characters, bidirectional override, and bytes
    // that aren't UTF-8 as `?`, its newline and tab escaped, forging no row.
    r = try runIn(arena, &(d ++ [_][]const u8{ "source", "set", id, "--grade", "l\x1b[2J\u{202e}\xffq\nlast\tforged" }));
    try std.testing.expectEqualStrings(try std.fmt.allocPrint(arena, "{s}  grade: l?[2J??q\\nlast\\tforged; crawl to apply\n", .{id}), r.out);
    r = try runIn(arena, &(d ++ [_][]const u8{ "source", "show", id }));
    try std.testing.expect(contains(r.out, "grade      l?[2J??q\\nlast\\tforged\ncopies     0\n"));
    r = try runIn(arena, &(d ++ [_][]const u8{ "source", "list" }));
    try std.testing.expect(contains(r.out, "grade: l?[2J??q\\nlast\\tforged, copies: 0") and std.mem.count(u8, r.out, "\n") == 1);
    _ = try runIn(arena, &(d ++ [_][]const u8{ "source", "set", id, "--grade", "lq" }));

    // Moved to where nothing answers: kept where it was.
    r = try runIn(arena, &(d ++ [_][]const u8{ "source", "move", id, "http://127.0.0.1:1/" }));
    try std.testing.expectEqual(fcli.Status.failed, r.status);
    try std.testing.expect(contains(r.err, "error: http://127.0.0.1:1/: ") and contains(r.err, "error: the new address couldn't be crawled"));
    r = try runIn(arena, &(d ++ [_][]const u8{ "source", "list" }));
    try std.testing.expect(std.mem.startsWith(u8, r.out, id) and std.mem.count(u8, r.out, "\n") == 1);
    // Moved onto another source, one whose server doesn't answer: refused
    // before anything's written, both kept as they were.
    r = try runIn(arena, &(d ++ [_][]const u8{ "source", "add", "http://127.0.0.1:1/", "--grade", "hq" }));
    const other = r.out["added source ".len..][0..16];
    r = try runIn(arena, &(d ++ [_][]const u8{ "source", "move", id, "http://127.0.0.1:1/" }));
    try std.testing.expectEqual(fcli.Status.failed, r.status);
    try std.testing.expectEqualStrings("error: another source is already at that address: remove it first, or keep it\n", r.err);
    r = try runIn(arena, &(d ++ [_][]const u8{ "source", "list" }));
    try std.testing.expect(contains(r.out, try std.fmt.allocPrint(arena, "{s}  {s}  grade: lq", .{ id, nas.url })));
    try std.testing.expect(contains(r.out, try std.fmt.allocPrint(arena, "{s}  http://127.0.0.1:1/  grade: hq", .{other})));
    _ = try runIn(arena, &(d ++ [_][]const u8{ "source", "remove", other }));
    // Moved where the crawl itself fails, not the source: that error, the
    // new removed.
    r = try runIn(arena, &(d ++ [_][]const u8{ "source", "move", id, "http://127.0.0.1:1/broken/" }));
    try std.testing.expectEqualStrings("error: Broken\n", r.err);
    r = try runIn(arena, &(d ++ [_][]const u8{ "source", "list" }));
    try std.testing.expect(std.mem.startsWith(u8, r.out, id) and std.mem.count(u8, r.out, "\n") == 1);
    r = try runIn(arena, &(d ++ [_][]const u8{ "source", "move", id, moved.url }));
    try std.testing.expectEqual(fcli.Status.ok, r.status);
    r = try runIn(arena, &(d ++ [_][]const u8{ "source", "list" }));
    try std.testing.expect(contains(r.out, moved.url) and contains(r.out, "grade: lq") and !contains(r.out, id));
    r = try runIn(arena, &(d ++ [_][]const u8{ "source", "remove", moved.url }));
    try std.testing.expect(std.mem.startsWith(u8, r.out, "removed "));
    r = try runIn(arena, &(d ++ [_][]const u8{ "source", "show", id }));
    try std.testing.expectEqualStrings("error: there's no such source (source list shows them)\n", r.err);

    // A crawl failing says so on stderr, exiting 1.
    _ = try runIn(arena, &(d ++ [_][]const u8{ "source", "add", "http://127.0.0.1:1/" }));
    r = try runIn(arena, &(d ++ [_][]const u8{"crawl"}));
    try std.testing.expectEqual(fcli.Status.failed, r.status);
    try std.testing.expect(std.mem.startsWith(u8, r.err, "error: http://127.0.0.1:1/: ") and std.mem.endsWith(u8, r.err, "error: a source couldn't be crawled, as said above\n"));

    r = try runIn(arena, &(d ++ [_][]const u8{ "library", "show" }));
    try std.testing.expect(std.mem.endsWith(u8, r.out, "crawl    every 24 hours\n"));
    _ = try runIn(arena, &(d ++ [_][]const u8{ "library", "set", "--crawl", "manually" }));
    r = try runIn(arena, &(d ++ [_][]const u8{ "library", "show" }));
    try std.testing.expect(std.mem.endsWith(u8, r.out, "crawl    manually\n"));

    r = try runIn(arena, &(d ++ [_][]const u8{ "download", "want", "s/hal", "--grade", "hq" }));
    try std.testing.expectEqualStrings("wanted s/hal\n", r.out);
    r = try runIn(arena, &(d ++ [_][]const u8{ "download", "list" }));
    try std.testing.expect(std.mem.startsWith(u8, r.out, "folder     none") and contains(r.out, "wanted     s/hal  hq\n"));
    const folder = try std.fmt.allocPrint(arena, "{s}/downloads", .{dir});
    try Io.Dir.cwd().createDirPath(std.testing.io, folder);
    r = try runIn(arena, &(d ++ [_][]const u8{ "download", "folder", folder }));
    try std.testing.expect(std.mem.startsWith(u8, r.out, "downloads kept in "));
    r = try runIn(arena, &(d ++ [_][]const u8{ "download", "list" }));
    try std.testing.expect(contains(r.out, "free       ") and contains(r.out, "GB kept free\n"));
    r = try runIn(arena, &(d ++ [_][]const u8{ "download", "remove", "s/hal" }));
    try std.testing.expectEqualStrings("removed s/hal: 0 files deleted\n", r.out);
    r = try runIn(arena, &(d ++ [_][]const u8{ "download", "list" }));
    try std.testing.expect(!contains(r.out, "wanted"));
}

test "refresh: synced first, sources crawled lately skipped, the hook run though one failed, exiting 1" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const dir = try std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    const d = [_][]const u8{ "--data", dir };
    const nas = try testkit.Served.start(arena, "nas");
    defer nas.stop();
    _ = try runIn(arena, &(d ++ [_][]const u8{ "library", "create" }));
    _ = try runIn(arena, &(d ++ [_][]const u8{ "source", "add", nas.url }));
    // Asked for, every folder listed afresh; a refresh, not asked for,
    // reuses what's unchanged.
    var r = try runIn(arena, &(d ++ [_][]const u8{"crawl"}));
    try std.testing.expectEqual(fcli.Status.ok, r.status);
    try std.testing.expect(contains(r.out, try std.fmt.allocPrint(arena, "{s}: listing, afresh\n", .{nas.url})));
    _ = try runIn(arena, &(d ++ [_][]const u8{ "source", "add", "http://127.0.0.1:1/" }));

    const before = refreshes;
    r = try runIn(arena, &(d ++ [_][]const u8{"refresh"}));
    try std.testing.expectEqual(fcli.Status.failed, r.status);
    try std.testing.expect(std.mem.startsWith(u8, r.out, "no devices of this library found or added\n"));
    try std.testing.expect(contains(r.out, try std.fmt.allocPrint(arena, "{s}: skipped, lately\n", .{nas.url})));
    try std.testing.expect(contains(r.out, "http://127.0.0.1:1/: listing, reuse\n"));
    try std.testing.expect(std.mem.startsWith(u8, r.err, "error: http://127.0.0.1:1/: ") and std.mem.endsWith(u8, r.err, "error: a source couldn't be crawled, as said above\n"));
    try std.testing.expectEqual(before + 1, refreshes);

    // Manually: nothing crawled, nothing failing.
    _ = try runIn(arena, &(d ++ [_][]const u8{ "library", "set", "--crawl", "manually" }));
    r = try runIn(arena, &(d ++ [_][]const u8{"refresh"}));
    try std.testing.expectEqual(fcli.Status.ok, r.status);
    try std.testing.expect(contains(r.out, try std.fmt.allocPrint(arena, "{s}: skipped, manual\n", .{nas.url})));
    try std.testing.expectEqual(before + 2, refreshes);
}
