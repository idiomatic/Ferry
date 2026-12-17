//! The command-line app, a prototype's: Ferry's command-line frame
//! (`ferry.cli`) with Ferry's and Freight's commands (people, the library,
//! devices, syncing, sources, crawling, downloads, and serving folders),
//! and Phonotheque's own: books, and tracks read on their own (`probe`);
//! `phonotheque -h` lists them all.

const std = @import("std");
const Io = std.Io;
const core = @import("core");
const fcli = core.ferry_cli;
const Context = fcli.Context;
const Command = fcli.Command;
const Source = core.sources.Source;

pub const app_name = "command-line app";

/// Logs through Ferry's filter (`ferry.cli.logFn`), as what's logged comes from
/// other devices and files.
pub const std_options: std.Options = .{ .logFn = fcli.logFn };

const freight = core.freight_cli.Commands(.{
    .app = core.app.freight_app,
    .words = .{ .item = "BOOK", .variant = "encoding" },
    .settings = .{
        .options = &.{"--skip"},
        .synopsis = "[--skip PREFIX]...",
        .help =
        \\add a source, skipping its folders whose
        \\                               names begin with a PREFIX (each given)
        ,
        .adding = sourceSettings,
        .setting = sourceSettings,
        .shown = sourceShown,
    },
    .crawl = crawl,
    .crawl_flags = &.{"--reread"},
    .crawl_synopsis = " [--reread]",
    .crawl_help =
    \\                               (--reread: every track read afresh)
    \\
    ,
    .downloads = .{ .want = downloadWant, .remove = downloadRemove, .wants = core.keep.wants },
});

const book: fcli.Noun = .{ .name = "book", .kind = .noun, .run = bookRun, .usage =
    \\  book list                    list books, each with its variants
    \\  book show BOOK               show a book: its variants, tracks, and
    \\                               chapters
    \\
};

const progress: fcli.Noun = .{ .name = "progress", .kind = .noun, .run = progressRun, .flags = &.{ "--finished", "--unfinished" }, .usage =
    \\  progress set BOOK POSITION   record how far this person has listened,
    \\                               in seconds into the book as its ranked
    \\                               variant plays it
    \\  progress set BOOK --finished | --unfinished
    \\                               mark a book finished, or unfinished (its
    \\                               place forgotten)
    \\
};

const probe: fcli.Noun = .{ .name = "probe", .kind = .action, .run = probeRun, .usage =
    \\  probe FILE...                read local tracks, showing what they say,
    \\                               their keys, and what reading them took
    \\
};

const app: fcli.App = .{
    .name = "phonotheque",
    .head =
    \\Usage: phonotheque [--data DIR] NOUN VERB [ARGUMENTS]
    \\       phonotheque [--data DIR] probe | crawl | sync | serve | refresh
    \\       phonotheque --version
    \\
    \\The app keeps this device's identity and its copy of the library in its
    \\data directory: ~/Library/Application Support/Phonotheque on macOS (the
    \\Mac app's too), and $XDG_DATA_HOME/phonotheque on Linux, unless --data
    \\or $PHONOTHEQUE_DATA names another directory.
    \\
    \\NOUN -h (or NOUN alone) shows only that noun's commands.
    \\
    \\PERSON is a person's ID, as person show and member list print them;
    \\BOOK is a book's key, as book list prints it; SOURCE is a source's ID
    \\or URL; DEVICE, a device's ID, as device list prints it.
    \\
    \\
    ,
    .commands = &.{
        fcli.commands.person,
        fcli.commands.library,
        freight.library,
        fcli.commands.member,
        fcli.commands.device,
        freight.source,
        book,
        progress,
        freight.download,
        probe,
        freight.crawl,
        fcli.commands.sync,
        freight.serve,
        freight.refresh,
    },
    .version = version,
    .open = open,
    .explain = &.{ explainOwn, core.freight_cli.explain },
    .device_removed = &.{freight.deviceRemoved},
    .library_lines = &.{freight.libraryLine},
};

pub fn main(init: std.process.Init) void {
    fcli.main(&app, init);
}

fn version(arena: std.mem.Allocator) anyerror![]const u8 {
    const v = core.build.of(app_name);
    return std.fmt.allocPrint(arena, "phonotheque {s} ({s}, {s}, Zig {s})", .{ v.version, v.revision, v.mode, v.zig });
}

fn open(io: Io, gpa: std.mem.Allocator, data_dir: ?[]const u8) anyerror!*core.ferry_api.Suite {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    return core.ferry_api.Suite.open(gpa, io, try core.app.ferryApp(arena.allocator()), data_dir, null, null);
}

fn explainOwn(err: anyerror) ?[]const u8 {
    return switch (err) {
        error.NoSuchBook => "there's no such book, or it has no such variant (book list shows them)",
        else => null,
    };
}

/// A source's settings: its prefixes to skip, each `--skip` given.
fn sourceSettings(c: *Context, cmd: Command) anyerror![]const core.sources.Setting {
    const skips = try cmd.args.all(c.arena, "--skip");
    if (skips.len == 0) return &.{};
    return c.arena.dupe(core.sources.Setting, &.{.{ .name = "skip", .value = try std.mem.join(c.arena, "\n", skips) }});
}

fn sourceShown(arena: std.mem.Allocator, s: Source) anyerror![]const core.freight_cli.Shown {
    var quoted: std.ArrayList(u8) = .empty;
    for (try core.crawl.skipsOf(arena, s), 0..) |p, i| try quoted.print(arena, "{s}\"{s}\"", .{ if (i > 0) ", " else "", p });
    return arena.dupe(core.freight_cli.Shown, &.{.{ .label = "skip", .value = if (quoted.items.len > 0) quoted.items else "none" }});
}

fn downloadWant(c: *Context, key: []const u8, encoding: []const u8) anyerror!void {
    core.keep.wantIn(try c.db(), c.arena, key, encoding) catch |err| return if (err == error.NoSuchKey) error.NoSuchBook else err;
}

fn downloadRemove(c: *Context, key: []const u8) anyerror!usize {
    return core.keep.remove(c.io, c.arena, try c.db(), key);
}

/// Freight's crawl, as audiobooks': each source's new tracks read and
/// filed, its outcome noted; one failing said on stderr, the rest crawled
/// still.
fn crawl(c: *Context, list: []const Source, options: core.freight_cli.Crawl) anyerror!void {
    const db = try c.db();
    var client: std.http.Client = .{ .allocator = c.gpa, .io = c.io };
    defer client.deinit();
    const reread = if (options.command) |cmd| cmd.args.has("--reread") else false;
    var failed = false;
    for (list) |s| {
        if (s.managed) {
            try c.out.print("{f}: a device's downloads, not crawled\n", .{fcli.value(s.url)});
            continue;
        }
        if (options.due) |d| if (d.skip(s)) |why| {
            try c.out.print("{f}: {s}\n", .{ fcli.value(s.url), switch (why) {
                .downloads => "a device's downloads, not crawled",
                .away => "its device hasn't said where it serves it, or doesn't answer: away, not crawled",
                .manual => "crawled only when asked (crawl), not now",
                .lately => try std.fmt.allocPrint(c.arena, "crawled within the last {d} hours, not again", .{d.every.?}),
            } });
            continue;
        };
        try c.out.print("crawling {f}\n", .{fcli.value(s.url)});
        try c.out.flush();
        const st = switch (try core.crawl.crawlOutcome(db, c.io, c.arena, &client, s, .{
            .workers = options.workers,
            .listing = switch (options.listing) {
                .reuse => .changed,
                .afresh => .afresh,
            },
            .reading = if (reread) .all else .changed,
        })) {
            .crawled => |st| st,
            .away => {
                try c.out.writeAll("  away: its device hasn't said where it serves it, or didn't answer\n");
                continue;
            },
            .failed => |err| {
                failed = true;
                c.warn(s.url, err);
                continue;
            },
        };
        try c.out.print(
            \\  listed {d} files in {d} ms ({d} skipped)
            \\  {d} tracks: {d} unchanged, {d} read in {d} ms ({d} requests, {d} bytes, {d} failed)
            \\  {d} books; {d} bonuses; {d} unparsed
            \\  copies: {d} added, {d} changed, {d} removed, {d} duplicates{s}{f}
            \\
        , .{
            st.files,                                                  st.list_ms,          st.skipped,
            st.audio,                                                  st.reused,           st.read,
            st.read_ms,                                                st.requests,         st.fetched,
            st.failed,                                                 st.books,            st.bonuses,
            st.unparsed,                                               st.filed.added,      st.filed.changed,
            st.filed.removed,                                          st.filed.duplicates, if (st.filed.duplicate_example != null) " (as " else "",
            fcli.value(if (st.filed.duplicate_example) |e| e else ""),
        });
        if (st.filed.duplicate_example != null) try c.out.writeAll(")\n");
        for (st.failures[0..@min(st.failures.len, 20)]) |f| try c.out.print("  failed: {f}: {t}\n", .{ fcli.value(f.path), f.err });
    }
    if (failed) return error.SourceFailed;
}

fn bookRun(c: *Context, cmd: Command) anyerror!void {
    if (cmd.is("list", 0, &.{})) return bookList(c);
    if (cmd.is("show", 1, &.{})) return bookShow(c, cmd.rest[0]);
    return error.Usage;
}

/// This person's place in a book, set as the apps set it (`progress.set`,
/// as of its ranked variant's length), or the book marked finished or
/// unfinished.
fn progressRun(c: *Context, cmd: Command) anyerror!void {
    const finished = cmd.args.has("--finished");
    if (cmd.is("set", 2, &.{})) {
        const db = try c.db();
        const ms = try millisecondsOf(cmd.rest[1]);
        const b = try core.views.book(db, c.arena, cmd.rest[0]) orelse return error.NoSuchBook;
        const v = core.keep.ranked(b) orelse return error.NoSuchBook;
        try core.progress.set(db, b.key, ms, v.duration_ms);
    } else if (cmd.is("set", 1, &.{ "--finished", "--unfinished" }) and finished != cmd.args.has("--unfinished")) {
        const db = try c.db();
        _ = try core.views.book(db, c.arena, cmd.rest[0]) orelse return error.NoSuchBook;
        if (finished) try core.progress.markFinished(db, cmd.rest[0]) else try core.progress.markUnfinished(db, cmd.rest[0]);
    } else return error.Usage;
    try c.out.print("set {s}\n", .{cmd.rest[0]});
}

/// Seconds given as a number (`90.5`), in milliseconds; anything else
/// (negative, not a number, or past 64 bits of them) isn't a command line.
fn millisecondsOf(text: []const u8) !u64 {
    const seconds = std.fmt.parseFloat(f64, text) catch return error.Usage;
    if (!(seconds >= 0) or seconds * 1000 >= 0x1p64) return error.Usage;
    return @intFromFloat(seconds * 1000);
}

test "seconds given, in milliseconds, or not a command line" {
    try std.testing.expectEqual(@as(u64, 90_500), try millisecondsOf("90.5"));
    try std.testing.expectEqual(@as(u64, 0), try millisecondsOf("0"));
    for ([_][]const u8{ "-1", "nan", "inf", "1e300", "ten" }) |bad| try std.testing.expectError(error.Usage, millisecondsOf(bad));
}

fn probeRun(c: *Context, cmd: Command) anyerror!void {
    if (cmd.rest.len == 0) return error.Usage;
    try cmd.args.only(&.{});
    for (cmd.rest) |path| {
        const kind = core.read.kindOf(path) orelse {
            try c.out.print("{f}: not a track\n", .{fcli.value(path)});
            continue;
        };
        var file = try Io.Dir.cwd().openFile(c.io, path, .{});
        defer file.close(c.io);
        const size = (try file.stat(c.io)).size;
        var local: core.window.Local = .{ .io = c.io, .file = file };
        var w: core.window.Window = .{ .arena = c.arena, .fetcher = local.fetcher(), .size = size };
        const t = core.read.read(&w, kind) catch |err| {
            try c.out.print("{f}: {t}\n", .{ fcli.value(path), err });
            continue;
        };
        const k = try core.keys.keysOf(c.arena, t, core.keys.hints(path));
        try c.out.print("{f}\n  key: {f}\n", .{ fcli.value(path), fcli.value(if (k) |kk| kk.track else "(unparsed)") });
        try c.out.print("  {t}, {d} ms, {d} bytes of audio, {d} bps; {d} requests, {d} bytes read\n", .{ t.codec, t.duration_ms orelse 0, t.audio_bytes orelse 0, core.track.rate(t) orelse 0, w.requests, w.fetched });
        inline for (.{ "album", "album_artist", "artist", "composer", "title", "date", "genre", "series", "place", "publisher" }) |name| {
            if (@field(t, name)) |v| try c.out.print("  {s}: {f}\n", .{ name, fcli.value(v) });
        }
        if (t.track) |n| try c.out.print("  track: {d}\n", .{n});
        if (t.disc) |n| try c.out.print("  disc: {d}\n", .{n});
        if (t.cover) |cv| try c.out.print("  cover: {d} bytes at {d}\n", .{ cv.length, cv.offset });
        for (t.markers) |m| try c.out.print("  marker {f}: {f}\n", .{ Clock{ .ms = m.ms }, fcli.value(m.title) });
    }
}

fn bookList(c: *Context) !void {
    const db = try c.db();
    for (try core.views.books(db, c.arena)) |b| {
        try c.out.print("{f}  {f}", .{ fcli.value(b.key), fcli.value(b.name) });
        if (b.series.len > 0) try c.out.print("  ({f}{s}{f})", .{ fcli.value(b.series), if (b.place.len > 0) " " else "", fcli.value(b.place) });
        try c.out.writeAll("\n");
        for (b.variants) |v| {
            try c.out.print("    {f} · {d} tracks · {f} · {f}", .{ fcli.value(v.encoding), v.tracks.len, Clock{ .ms = v.duration_ms }, Size{ .bytes = v.bytes } });
            // Tracks two files claimed (Freight's `~2`): two recordings in one
            // encoding, or a track's number given twice.
            var twice: usize = 0;
            for (v.tracks) |t| twice += @intFromBool(std.mem.indexOfScalar(u8, t.key, '~') != null);
            if (twice > 0) try c.out.print(" · {d} twice", .{twice});
            try c.out.writeAll("\n");
        }
    }
}

fn bookShow(c: *Context, key: []const u8) !void {
    const db = try c.db();
    const b = try core.views.book(db, c.arena, key) orelse return error.NoSuchBook;
    try printBook(c.out, b);
}

/// `book show`'s lines: the book, its variants, and their tracks and
/// chapters, each value on its line (`fcli.value`).
fn printBook(out: *Io.Writer, b: core.views.Book) !void {
    try out.print("{f}\n  {f}\n  by {f}\n", .{ fcli.value(b.key), fcli.value(b.name), fcli.value(b.authors) });
    if (b.narrators.len > 0) try out.print("  read by {f}\n", .{fcli.value(b.narrators)});
    if (b.series.len > 0) try out.print("  series: {f} {f}\n", .{ fcli.value(b.series), fcli.value(b.place) });
    if (b.year.len > 0) try out.print("  year: {f}\n", .{fcli.value(b.year)});
    for (b.bonuses) |x| try out.print("  bonus: {f}\n", .{fcli.value(x)});
    for (b.variants) |v| {
        try out.print("\n  {f} · {f} · {f}\n", .{ fcli.value(v.encoding), Clock{ .ms = v.duration_ms }, Size{ .bytes = v.bytes } });
        for (v.tracks) |t| try out.print("    {f}  {f}  ({f}, {d} {s})\n", .{ Clock{ .ms = t.start_ms }, fcli.value(t.title), Clock{ .ms = t.duration_ms }, t.copies, if (t.copies == 1) "copy" else "copies" });
        if (v.chapters.len != v.tracks.len) {
            try out.writeAll("    chapters:\n");
            for (v.chapters) |ch| try out.print("      {f}  {f}\n", .{ Clock{ .ms = ch.start_ms }, fcli.value(ch.title) });
        }
    }
}

test "book show: each value on its line, what others wrote filtered" {
    var out: Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    var buffer: [64]u8 = undefined;
    var f: fcli.Filtered = .init(&out.writer, &buffer);
    const tracks = [_]core.views.TrackView{.{ .key = "1", .order = .{ 1, 1 }, .title = "One\nTwo\x1b[2J", .start_ms = 0, .duration_ms = 61_000, .copies = 1 }};
    const variants = [_]core.views.Variant{.{ .key = "v", .encoding = "MP3\t128", .bytes = 2_000_000, .duration_ms = 61_000, .tracks = &tracks, .chapters = &.{} }};
    try printBook(&f.interface, .{
        .key = "b/dune",
        .name = "Dune\u{202e}\xff",
        .authors = "Frank Herbert\nby forged",
        .variants = &variants,
    });
    try f.interface.flush();
    try std.testing.expectEqualStrings(
        \\b/dune
        \\  Dune??
        \\  by Frank Herbert\nby forged
        \\
        \\  MP3\t128 · 0:01:01 · 2 MB
        \\    0:00:00  One\nTwo?[2J  (0:01:01, 1 copy)
        \\    chapters:
        \\
    , out.written());
}

const Clock = struct {
    ms: u64,
    pub fn format(c: Clock, w: *Io.Writer) Io.Writer.Error!void {
        const s = c.ms / 1000;
        try w.print("{d}:{d:0>2}:{d:0>2}", .{ s / 3600, s / 60 % 60, s % 60 });
    }
};

const Size = struct {
    bytes: u64,
    pub fn format(s: Size, w: *Io.Writer) Io.Writer.Error!void {
        const gb = @as(f64, @floatFromInt(s.bytes)) / 1e9;
        if (gb >= 1) return w.print("{d:.1} GB", .{gb});
        try w.print("{d:.0} MB", .{@as(f64, @floatFromInt(s.bytes)) / 1e6});
    }
};

test {
    _ = core;
}

test "Phonotheque's usage: every command, Ferry's and Freight's among its own" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const text = try fcli.usageText(&app, arena_state.allocator());
    for ([_][]const u8{ "  library create [NAME]", "  source add URL [--skip PREFIX]...", "  book show BOOK", "  progress set BOOK POSITION", "  download want BOOK [--encoding ENCODING]", "  crawl [SOURCE] [--workers WORKERS] [--reread]", "  serve [--media DIR]", "  probe FILE..." }) |line|
        try std.testing.expect(std.mem.indexOf(u8, text, line) != null);
}
