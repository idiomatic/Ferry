//! Cinematheque's own commands, a noun's each (titles, progress,
//! placeholders) and carrying to another library; and what Freight's
//! commands ask of it: sources' settings, crawling and describing, and
//! downloads.

const std = @import("std");
const video = @import("core").video;
const Io = std.Io;
const core = @import("core");
const lib = core.sources;
const fcli = core.ferry_cli;
const Shown = core.freight_cli.Shown;
/// Freight over a collection, as Cinematheque gives it.
const freightOf = core.app.freight;
const App = fcli.Context;
const Command = fcli.Command;
const Noun = fcli.Noun;

pub const title: Noun = .{ .name = "title", .kind = .noun, .run = titleRun, .usage =
    \\  title list [TEXT]            list titles, or those whose names hold
    \\                               the text (shortcut: ls)
    \\  title show TITLE             show a title: its episodes or versions,
    \\                               and where each quality is
    \\                               (shortcut: show)
    \\
};

pub const progress: Noun = .{ .name = "progress", .kind = .noun, .run = progressRun, .flags = &.{ "--watched", "--unwatched" }, .usage =
    \\  progress list [TITLE]        list this person's progress
    \\  progress set ITEM POSITION DURATION
    \\                               record how far this person has played, in
    \\                               seconds
    \\  progress set ITEM --watched | --unwatched
    \\                               mark an item watched, or not
    \\  progress remove ITEM         forget this person's progress in an item
    \\
};

pub const want: Noun = .{ .name = "want", .kind = .noun, .run = wantRun, .usage =
    \\  want list                    list placeholders on this person's lists
    \\                               (titles not in the library yet): the list,
    \\                               key, name, and note, tab-separated
    \\  want add LIST NAME [--year YEAR] [--season SEASON] [--note NOTE]
    \\                               put a title not in the library yet on a
    \\                               list (by name or ID), as a placeholder its
    \\                               file takes the place of when it comes: a
    \\                               movie, or with --season a series' season
    \\  want remove LIST KEY         take a placeholder off a list, by its key
    \\
};

pub const exportTo: Noun = .{ .name = "export", .kind = .action, .run = exportRun, .usage =
    \\  export FILE                  write this person's progress, watched marks,
    \\                               and lists, and the library's sources on
    \\                               servers, to FILE (JSON), to carry to another
    \\                               library
    \\
};

pub const importFrom: Noun = .{ .name = "import", .kind = .action, .run = importRun, .usage =
    \\  import FILE                  read an export into this library: progress
    \\                               and marks, lists (made or found by name),
    \\                               and sources not here yet
    \\
};

fn titleRun(app: *App, c: Command) anyerror!void {
    const out = app.out;
    if (c.is("list", 0, &.{}) or c.is("list", 1, &.{})) {
        const db = try app.db();
        const filter: []const u8 = if (c.rest.len > 0) c.rest[0] else "";
        var shown: usize = 0;
        var unheld: usize = 0;
        for (try core.titles.titles(db, app.arena)) |t| {
            if (filter.len > 0 and std.ascii.findIgnoreCase(t.name, filter) == null) continue;
            if (t.qualities == 0) {
                unheld += 1;
                continue;
            }
            shown += 1;
            try out.print("{f}", .{fcli.value(t.name)});
            if (t.year) |y| try out.print(" ({d})", .{y});
            try out.print(" {s}: {d} {s}, {d} {s} [", .{ @tagName(t.kind), t.items, switch (t.kind) {
                .movie => "versions",
                .series => "episodes",
            }, t.qualities, if (t.qualities == 1) "quality" else "qualities" });
            for (t.labels.items, 0..) |l, i| try out.print("{s}{f}", .{ if (i > 0) ", " else "", fcli.value(l) });
            try out.print("]  {f}\n", .{fcli.value(t.key)});
        }
        try out.print("{d} titles", .{shown});
        if (unheld > 0) try out.print(" ({d} more held by no source)", .{unheld});
        try out.print("\n", .{});
    } else if (c.is("show", 1, &.{})) {
        const db = try app.db();
        const d = try core.titles.detail(db, app.arena, c.rest[0]) orelse return error.NoSuchTitle;
        var urls: std.StringHashMapUnmanaged([]const u8) = .empty;
        for (try lib.sources(freightOf(db), app.arena)) |rp| try urls.put(app.arena, try app.arena.dupe(u8, &rp.id), rp.at() orelse continue);
        try printDetail(out, app.arena, d, urls);
    } else return error.Usage;
}

/// `title show`'s lines: the title, its fields, and each item's, its
/// qualities, and their copies, where (`urls`, a source's ID to its URL);
/// each value on its line (`fcli.value`), a list of names on one
/// (`fcli.names`).
fn printDetail(out: *Io.Writer, arena: std.mem.Allocator, d: core.titles.Detail, urls: std.StringHashMapUnmanaged([]const u8)) !void {
    try out.print("{f}", .{fcli.value(d.name)});
    if (d.year) |y| try out.print(" ({d})", .{y});
    try out.print("  {f}\n", .{fcli.value(d.key)});
    for (d.fields.keys(), d.fields.values()) |k, v| try printField(out, "  ", k, v);
    for (d.items.items) |item| {
        try out.print("  {f}", .{fcli.value(item.key)});
        try printProgress(out, item.progress);
        try out.print("\n", .{});
        for (item.fields.keys(), item.fields.values()) |k, v| try printField(out, "    ", k, v);
        for (item.qualities.items) |quality| {
            try out.print("    {f}\n", .{fcli.value(quality.label)});
            for (quality.copies.items) |h| {
                const base = core.url.decode(try arena.dupe(u8, urls.get(h.source) orelse h.source)) catch h.source;
                try out.print("      {d:.2} GB  {f}  {f}{f}\n", .{ @as(f64, @floatFromInt(h.size)) / 1e9, fcli.value(h.mtime), fcli.value(base), fcli.value(h.path) });
            }
        }
    }
}

/// A field's line: its name, then its value, a list of names joined.
fn printField(out: *Io.Writer, indent: []const u8, name: []const u8, value: []const u8) !void {
    for (core.art.name_lists) |l| {
        if (std.mem.eql(u8, l, name)) return out.print("{s}{s}: {f}\n", .{ indent, name, fcli.names(value) });
    }
    try out.print("{s}{f}: {f}\n", .{ indent, fcli.value(name), fcli.value(value) });
}

test "title show: each field on its line, a list of names on one, what others wrote filtered" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var d: core.titles.Detail = .{ .key = "t/m/alien/1979", .name = "Alien\x1b[2J", .year = 1979 };
    try d.fields.put(arena, "description", "In space.\nNo one\thears\u{202e} you\xff scream.");
    try d.fields.put(arena, "cast", "Sigourney Weaver\nTom Skerritt\x07");
    try d.fields.put(arena, "genre\nforged", "Horror");
    var item: core.titles.Item = .{ .key = "v/-" };
    try item.fields.put(arena, "directors", "Ridley Scott");
    var quality: core.titles.Quality = .{ .label = "1080p" };
    try quality.copies.append(arena, .{ .source = "s1", .path = "Alien\n(1979).mp4", .size = 2_000_000_000, .mtime = "2026-01-01" });
    try item.qualities.append(arena, quality);
    try d.items.append(arena, item);
    var urls: std.StringHashMapUnmanaged([]const u8) = .empty;
    try urls.put(arena, "s1", "http://nas.local/Movies%20HD/");

    var out: Io.Writer.Allocating = .init(arena);
    var buffer: [64]u8 = undefined;
    var f: fcli.Filtered = .init(&out.writer, &buffer);
    try printDetail(&f.interface, arena, d, urls);
    try f.interface.flush();
    try std.testing.expectEqualStrings(
        \\Alien?[2J (1979)  t/m/alien/1979
        \\  description: In space.\nNo one\thears? you? scream.
        \\  cast: Sigourney Weaver, Tom Skerritt?
        \\  genre\nforged: Horror
        \\  v/-
        \\    directors: Ridley Scott
        \\    1080p
        \\      2.00 GB  2026-01-01  http://nas.local/Movies HD/Alien\n(1979).mp4
        \\
    , out.written());
}

fn progressRun(app: *App, c: Command) anyerror!void {
    const watched = c.args.has("--watched");
    if (c.is("list", 0, &.{}) or c.is("list", 1, &.{})) {
        const db = try app.db();
        for (try core.titles.progressOf(db, app.arena, if (c.rest.len > 0) c.rest[0] else null)) |e| {
            try app.out.print("{f}", .{fcli.value(e.item)});
            try printProgress(app.out, e.progress);
            try app.out.print("\n", .{});
        }
    } else if (c.is("set", 3, &.{})) {
        const db = try app.db();
        try core.titles.setProgress(db, c.rest[0], try millisecondsOf(c.rest[1]), try millisecondsOf(c.rest[2]));
        try app.out.print("set {s}\n", .{c.rest[0]});
    } else if (c.is("set", 1, &.{ "--watched", "--unwatched" }) and watched != c.args.has("--unwatched")) {
        const db = try app.db();
        if (watched) try core.titles.markWatched(db, c.rest[0]) else try core.titles.markUnwatched(db, c.rest[0]);
        try app.out.print("set {s}\n", .{c.rest[0]});
    } else if (c.is("remove", 1, &.{})) {
        const db = try app.db();
        try core.titles.removeProgress(db, c.rest[0]);
        try app.out.print("removed progress of {s}\n", .{c.rest[0]});
    } else return error.Usage;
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

/// Placeholders, titles not in the library yet, on this person's lists
/// (see core's lists.zig): listed, added (a movie, or with `--season` a
/// series' season), and removed, by their keys as `want list` prints them.
fn wantRun(app: *App, c: Command) anyerror!void {
    if (c.is("list", 0, &.{})) {
        const db = try app.db();
        for (try core.titles.listsOf(db, app.arena)) |l| {
            if (!l.mine) continue;
            for (l.wanted) |w| try app.out.print("{f}\t{f}\t{f}\t{f}\n", .{ fcli.value(l.name), fcli.value(w.key), fcli.value(w.name), fcli.value(w.note) });
        }
    } else if (c.is("add", 2, &.{ "--year", "--season", "--note" })) {
        const db = try app.db();
        const list = try ownList(db, app.arena, c.rest[0]);
        const year: ?u16 = if (c.args.get("--year")) |y| std.fmt.parseInt(u16, y, 10) catch return error.Usage else null;
        const season: ?u16 = if (c.args.get("--season")) |s| std.fmt.parseInt(u16, s, 10) catch return error.Usage else null;
        const key = core.titles.want(db, app.arena, list.id, .{
            .kind = if (season != null) .series else .movie,
            .name = c.rest[1],
            .year = year,
            .season = season,
            .note = c.args.get("--note") orelse "",
        }) catch |err| return if (err == error.InvalidArgument) error.BadPlaceholder else err;
        try app.out.print("{f}: {f}\n", .{ fcli.value(list.name), fcli.value(key) });
    } else if (c.is("remove", 2, &.{})) {
        const db = try app.db();
        const list = try ownList(db, app.arena, c.rest[0]);
        for (list.wanted) |w| {
            if (!std.mem.eql(u8, w.key, c.rest[1])) continue;
            try core.titles.setListed(db, list.id, w.key, false);
            return app.out.print("{f}: removed {f}\n", .{ fcli.value(list.name), fcli.value(w.key) });
        }
        return error.NoSuchPlaceholder;
    } else return error.Usage;
}

/// One of this person's lists, by its ID or its name (ignoring case).
fn ownList(db: *core.ferry_api.Collection, arena: std.mem.Allocator, which: []const u8) !core.titles.List {
    for (try core.titles.listsOf(db, arena)) |l| {
        if (l.mine and (std.mem.eql(u8, l.id, which) or std.ascii.eqlIgnoreCase(l.name, which))) return l;
    }
    return error.NoSuchList;
}

fn printProgress(out: *Io.Writer, head: core.titles.Progress) !void {
    if (head.watched) try out.print("  watched", .{});
    if (head.position_ms > 0) try out.print("  at {d}:{d:0>2} of {d}:{d:0>2}", .{ head.position_ms / 60000, head.position_ms / 1000 % 60, head.duration_ms / 60000, head.duration_ms / 1000 % 60 });
}

/// A source's settings `source add` gives: where its quality comes from
/// (`--quality`, a name, or by path if empty or not given) and the prefix to
/// skip (none if not given); `quality-by` only if set, as it always was.
/// Each option once, else not a command line (a source skips one prefix).
pub fn sourceAdding(app: *App, c: Command) anyerror![]const lib.Setting {
    var out: std.ArrayList(lib.Setting) = .empty;
    const quality: video.QualityFrom = try qualityFrom(app, c) orelse .path;
    const stored = quality.fields() orelse return error.InvalidArgument;
    for (stored) |f| if (f.value.len > 0 or !std.mem.eql(u8, f.name, "quality-by")) try out.append(app.arena, f);
    try out.append(app.arena, .{ .name = "skip", .value = try once(app, c, "--skip") orelse "" });
    return out.items;
}

/// A source's settings `source set` gives: only those it does, each once.
pub fn sourceSetting(app: *App, c: Command) anyerror![]const lib.Setting {
    var out: std.ArrayList(lib.Setting) = .empty;
    if (try qualityFrom(app, c)) |q| {
        const stored = q.fields() orelse return error.InvalidArgument;
        try out.appendSlice(app.arena, &stored);
    }
    if (try once(app, c, "--skip")) |v| try out.append(app.arena, .{ .name = "skip", .value = v });
    return out.items;
}

/// An option given at most once: its value, or null; given more, not a
/// command line.
fn once(app: *App, c: Command, name: []const u8) !?[]const u8 {
    const all = try c.args.all(app.arena, name);
    if (all.len > 1) return error.Usage;
    return if (all.len == 1) all[0] else null;
}

/// A source's quality setting, as listed: by path, or a name.
fn qualitySetting(arena: std.mem.Allocator, layout: video.Layout) ![]const u8 {
    return switch (layout.quality) {
        .path => "by path",
        .named => |n| std.fmt.allocPrint(arena, "\"{s}\"", .{n}),
        .unknown => "set by a newer version",
    };
}

/// Where a source's quality comes from, as `--quality` says (once): a
/// name, or by path if empty; null if it says nothing.
fn qualityFrom(app: *App, c: Command) !?video.QualityFrom {
    const n = try once(app, c, "--quality") orelse return null;
    return if (n.len > 0) .{ .named = n } else .path;
}

/// A source's settings, as listed and shown.
pub fn sourceShown(arena: std.mem.Allocator, rp: lib.Source) anyerror![]const Shown {
    const layout = video.layoutOf(rp);
    return arena.dupe(Shown, &.{
        .{ .label = "quality", .value = try qualitySetting(arena, layout) },
        .{ .label = "skip", .value = try std.fmt.allocPrint(arena, "\"{s}\"", .{layout.skip}) },
    });
}

/// Freight's crawl, as video's: crawled, then described.
pub fn crawl(app: *App, sources: []const lib.Source, options: core.freight_cli.Crawl) anyerror!void {
    try crawlAndDescribe(app, try app.db(), sources, .{
        .workers = options.workers,
        .listing = switch (options.listing) {
            .reuse => .reuse,
            .afresh => .afresh,
        },
        .due = options.due,
    });
}

/// As a refresh has crawled: noted, as the players' say when.
pub fn refreshed(app: *App) anyerror!void {
    try video.noteRefreshed(try app.db());
}

/// Wants a title's, season's, or item's files kept, in a quality.
pub fn downloadWant(app: *App, key: []const u8, quality: []const u8) anyerror!void {
    core.keep.want(try app.db(), app.arena, key, quality) catch |err| return if (err == error.NotFound) error.NoSuchTitle else err;
}

/// Stops keeping a title's, season's, or item's files: its downloads
/// deleted, its wants forgotten; with no downloads folder, its wants alone.
pub fn downloadRemove(app: *App, key: []const u8) anyerror!usize {
    const db = try app.db();
    if (try core.download.settings(freightOf(db), app.arena) == null) {
        try core.keep.wants.unset(db, app.arena, key);
        for (try core.keep.covered(db, app.arena, key)) |item| try core.keep.wants.unset(db, app.arena, item);
        return 0;
    }
    return core.keep.remove(app.io, app.arena, db, null, key) catch |err| if (err == error.NotFound) error.NoSuchTitle else err;
}

/// Crawls `sources`, then describes what's new, saying how each went, each
/// that failed on stderr as it's told, as Phonotheque's does; fails
/// (`SourceFailed`) if any did.
fn crawlAndDescribe(app: *App, db: *core.ferry_api.Collection, sources: []const lib.Source, options: core.art.Options) !void {
    const done = try core.art.crawlAndDescribe(app.io, app.gpa, db, app.arena, sources, options);
    var failed = false;
    for (done.sources) |result| {
        const url = result.source.url;
        switch (result.outcome) {
            .skipped => |why| try app.out.print("{f}: {s}\n", .{ fcli.value(url), switch (why) {
                .downloads => "a device's downloads, not crawled",
                .away => "its device hasn't said where it serves it, or doesn't answer: away, not crawled",
                .manual => "crawled only when asked (crawl), not now",
                .lately => try std.fmt.allocPrint(app.arena, "crawled within the last {d} hours, not again", .{options.due.?.every.?}),
            } }),
            .failed => |err| {
                failed = true;
                app.warn(url, err);
            },
            // Not crawled, by choice, no failure: why, in words.
            .declined => |why| try app.out.print("{f}: not crawled: {s}\n", .{ fcli.value(url), app.explain(why) }),
            .crawled => |s| {
                const i = s.ingest;
                try app.out.print("{f}: {d} requests ({d} directories reused) in {d} ms; {d} files ({d} skipped, {d} extras, {d} unparsed); {d} titles added; copies {d} added, {d} changed, {d} removed; {d} duplicates; {d} directories unavailable; {d} ms in all\n", .{
                    fcli.value(url), s.crawl.requests, s.crawl.skipped,  s.crawl_ms,       i.files,      i.skipped,     i.extras,   i.unparsed,
                    i.titles_added,  i.copies_added,   i.copies_changed, i.copies_removed, i.duplicates, i.unavailable, s.total_ms,
                });
                if (i.duplicate_example) |e| try app.out.print("  e.g., {f}\n", .{fcli.value(e)});
            },
        }
    }
    const a = done.described;
    try app.out.print("described {d} movies and seasons ({d} unchanged) in {d} ms: {d} covers found, {d} files read, {d} failed, {d} waiting for the next crawl\n", .{
        done.plan.jobs.len, done.plan.unchanged, done.describe_ms, a.covers, a.described, a.failed, a.waiting,
    });
    if (failed) return error.SourceFailed;
}

/// `export FILE`: this person's progress, marks, and lists, and the
/// library's sources, to carry to another library (core.carry).
fn exportRun(app: *App, c: Command) anyerror!void {
    if (c.rest.len != 1) return error.Usage;
    try c.args.only(&.{});
    const db = try app.db();
    var written: Io.Writer.Allocating = .init(app.arena);
    try core.carry.exportTo(db, app.arena, &written.writer);
    try Io.Dir.cwd().writeFile(app.io, .{ .sub_path = c.rest[0], .data = written.written() });
    try app.out.print("exported to {s}\n", .{c.rest[0]});
}

/// `import FILE`: an export read into this library.
fn importRun(app: *App, c: Command) anyerror!void {
    if (c.rest.len != 1) return error.Usage;
    try c.args.only(&.{});
    const db = try app.db();
    const text = try Io.Dir.cwd().readFileAlloc(app.io, c.rest[0], app.arena, .limited(256 << 20));
    const got = try core.carry.importFrom(db, app.arena, text);
    try app.out.print("imported {d} titles' progress and marks, {d} lists ({d} entries), and {d} sources\n", .{ got.keys, got.lists, got.entries, got.sources });
}
