//! The app's state commands, a function per noun, and crawling.

const std = @import("std");
const video = @import("core").video;
const Io = std.Io;
const core = @import("core");
const lib = core.sources;
const main = @import("main.zig");
const network = @import("network.zig");
const web = @import("web/web.zig");
/// Freight over a collection, as Cinematheque gives it.
const freightOf = core.app.freight;
const App = main.App;
const Command = main.Command;

pub fn person(app: *App, c: Command) !void {
    if (c.is("show", 0, &.{})) {
        try app.out.print("{s}\n", .{try app.person()});
    } else if (c.is("pair", 0, &.{})) {
        try network.offerPairing(app);
    } else if (c.is("pair", 1, &.{}) or c.is("pair", 2, &.{})) {
        _ = try pairWith(app, c, .own);
    } else if (c.is("set", 0, &.{"--name"}) and c.args.get("--name") != null) {
        // The name everyone in the library sees this person by.
        try (try app.suite()).namePerson(try app.person(), c.args.get("--name").?);
        try app.out.print("named this person {s}\n", .{c.args.get("--name").?});
    } else return error.Usage;
}

/// Whom a new device pairs as: another of this person's devices, or a new
/// person's, added as a member.
const Pairing = enum { own, new_person };

/// Pairs the new device showing the code `c.rest[0]` (found nearby, or at
/// `c.rest[1]`), as `kind` makes it, and names it as it advertised itself;
/// returns its person's ID.
fn pairWith(app: *App, c: Command, kind: Pairing) ![]const u8 {
    const suite = try app.suite();
    const new: Offering = if (c.rest.len == 2) .{ .url = c.rest[1], .name = null } else try offering(app);
    const paired = switch (kind) {
        .own => try suite.pairOwnDevice(app.arena, new.url, c.rest[0]),
        .new_person => try suite.pairNewPerson(app.arena, try app.library(), new.url, c.rest[0]),
    };
    if (new.name) |name| if (name.len > 0) try suite.nameDevice(paired.device, name);
    try app.out.print("paired {s}\n", .{new.url});
    return paired.person;
}

const Offering = struct { url: []const u8, name: ?[]const u8 };

/// The one new device nearby offering to pair.
fn offering(app: *App) !Offering {
    var found: ?Offering = null;
    for (try (try app.suite()).nearby(app.arena)) |n| {
        if (n.relation != .offering) continue;
        if (found != null) return error.SeveralOffering;
        found = .{ .url = n.url, .name = n.device };
    }
    return found orelse error.NoneOffering;
}

pub fn library(app: *App, c: Command) !void {
    if (c.is("show", 0, &.{})) {
        const db = try app.db();
        const status = try db.status(app.arena);
        try app.out.print("library  {s}\ncreator  {s}\nmembers  {d}\ndigest   {s}\n", .{
            status.library,
            status.creator,
            (try (try app.suite()).members(app.arena, status.library)).len,
            try db.digest(app.arena),
        });
        if (try lib.crawlEvery(db, app.arena)) |hours|
            try app.out.print("crawl    every {d} hours\n", .{hours})
        else
            try app.out.print("crawl    manually\n", .{});
    } else if (c.is("set", 0, &.{"--crawl"}) and c.args.get("--crawl") != null) {
        // How often refreshes not asked for look in the sources: hours, or
        // only when asked.
        const every = c.args.get("--crawl").?;
        const hours: u64 = if (std.mem.eql(u8, every, "manually")) 0 else std.fmt.parseInt(u64, every, 10) catch return error.Usage;
        if (hours != 0 and hours != 1 and hours != 3 and hours != 24 and hours != 168) return error.Usage;
        const db = try app.db();
        try lib.setCrawlEvery(db, hours);
        if (hours == 0) try app.out.print("sources are crawled only when asked\n", .{}) else try app.out.print("sources are crawled every {d} hours\n", .{hours});
    } else if (c.is("join", 0, &.{})) {
        try network.offerPairing(app);
    } else if (c.is("create", 0, &.{})) {
        const id = (try app.suite()).createLibrary(app.arena, "") catch |err| return if (err == error.TooMany) error.LibraryExists else err;
        try app.out.print("created library {s}\n", .{id});
    } else if (c.is("leave", 0, &.{})) {
        // As the apps' Leave This Library does: this device removed and
        // synced, so another device takes the removal, then the library
        // and this device's identity forgotten, to pair again as a new
        // device; with no one else in it, or once removed, only forgotten.
        app.closeCollection();
        try (try app.suite()).forgetIdentity();
        try app.out.print("left the library; this device will pair again as a new one\n", .{});
    } else return error.Usage;
}

/// A person's or device's ID, given in hex: checked, as Ferry takes it.
fn keyOf(text: []const u8) ![]const u8 {
    return web.checkKey(text);
}

pub fn member(app: *App, c: Command) !void {
    if (c.is("list", 0, &.{})) {
        for (try (try app.suite()).members(app.arena, try app.library())) |m| {
            try app.out.print("{s}", .{m.id});
            if (m.you) try app.out.print("  you", .{});
            try app.out.print("\n", .{});
        }
    } else if (c.is("pair", 1, &.{}) or c.is("pair", 2, &.{})) {
        const joining = try pairWith(app, c, .new_person);
        try app.out.print("added {s}\n", .{joining});
    } else if (c.is("remove", 1, &.{})) {
        try (try app.suite()).removeMember(try app.library(), try keyOf(c.rest[0]));
        try app.out.print("removed {s}\n", .{c.rest[0]});
    } else return error.Usage;
}

/// This person's devices, by name; removing one cuts it off, its downloads
/// forgotten with it.
pub fn device(app: *App, c: Command) !void {
    if (c.is("list", 0, &.{})) {
        for (try (try app.suite()).devices(app.arena, try app.library())) |d|
            try app.out.print("{s}  {s}{s}\n", .{ d.id, d.name orelse "(unnamed)", if (d.you) "  this device" else "" });
        try network.listNearby(app);
    } else if (c.is("add", 1, &.{})) {
        try network.addAddress(app, c.rest[0]);
    } else if (c.is("forget", 1, &.{})) {
        try network.forgetAddress(app, c.rest[0]);
    } else if (c.is("remove", 1, &.{})) {
        const key = try keyOf(c.rest[0]);
        try (try app.suite()).removeDevice(try app.library(), key);
        // Its downloads too, as no one would serve them again.
        try core.freight_api.forgetDevice(freightOf(try app.db()), key);
        try app.out.print("removed {s}\n", .{c.rest[0]});
    } else if ((c.is("set", 0, &.{"--name"}) or c.is("set", 1, &.{"--name"})) and c.args.get("--name") != null) {
        // The name everyone in the library sees one of this person's
        // devices by: this one, unless another is given.
        const which = if (c.rest.len == 1) try keyOf(c.rest[0]) else try app.device();
        const mine = for (try (try app.suite()).devices(app.arena, try app.library())) |d| {
            if (std.mem.eql(u8, d.id, which)) break true;
        } else false;
        if (!mine) return error.NotYourDevice;
        try (try app.suite()).nameDevice(which, c.args.get("--name").?);
        try app.out.print("named {s} {s}\n", .{ which, c.args.get("--name").? });
    } else return error.Usage;
}

/// A source's quality setting, as listed: by path, or a name.
fn qualitySetting(arena: std.mem.Allocator, layout: video.Layout) ![]const u8 {
    return switch (layout.quality) {
        .path => "by path",
        .named => |n| std.fmt.allocPrint(arena, "\"{s}\"", .{n}),
        .unknown => "set by a newer version",
    };
}

/// Where a source's quality comes from, as `--quality` says: a name, or by
/// path if empty; null if it says nothing.
fn qualityFrom(c: Command) ?video.QualityFrom {
    const n = c.args.get("--quality") orelse return null;
    return if (n.len > 0) .{ .named = n } else .path;
}

pub fn source(app: *App, c: Command) !void {
    const settings = &.{ "--quality", "--skip" };
    if (c.is("list", 0, &.{})) {
        const db = try app.db();
        for (try lib.sources(freightOf(db), app.arena)) |rp|
            try app.out.print("{s}  {s}  quality: {s}, skip: \"{s}\"\n", .{ rp.id, rp.url, try qualitySetting(app.arena, video.layoutOf(rp)), video.layoutOf(rp).skip });
    } else if (c.is("show", 1, &.{})) {
        const db = try app.db();
        const rp = try lib.findSource(freightOf(db), app.arena, c.rest[0]);
        try app.out.print("source     {s}\nurl        {s}\nquality    {s}\nskip       \"{s}\"\ncopies     {d}\n", .{
            rp.id, rp.url, try qualitySetting(app.arena, video.layoutOf(rp)), video.layoutOf(rp).skip, try lib.countCopies(db, app.arena, rp),
        });
        // How this device's last crawl of it went, as Phonotheque's says.
        if (try lib.lastCrawl(db, app.arena, rp.id)) |last| switch (last.outcome) {
            .crawled, .away => try app.out.print("last       {t}\n", .{last.outcome}),
            .failed => |f| try app.out.print("last       failed ({t}: {s})\n", .{ f.err, f.cause }),
            .declined => |d| try app.out.print("last       declined ({s})\n", .{d.cause}),
        };
        for (try lib.unavailableDirs(db, app.arena, &rp.id)) |a|
            try app.out.print("unavailable     /{s}, since {d} days ago\n", .{ a.dir, (app.now() -| a.since_ms) / (24 * 60 * 60 * 1000) });
    } else if (c.is("add", 1, settings)) {
        const db = try app.db();
        var typed: std.ArrayList(u8) = .empty;
        try core.url.escape(app.arena, &typed, c.rest[0]);
        if (!std.mem.endsWith(u8, typed.items, "/")) try typed.append(app.arena, '/');
        var layout: video.Layout = .{};
        if (qualityFrom(c)) |q| layout.quality = q;
        if (c.args.get("--skip")) |v| layout.skip = v;
        try app.out.print("added source {s}\n", .{try video.addSource(db, typed.items, layout)});
    } else if (c.is("set", 1, settings) and c.args.count() > 0) {
        const db = try app.db();
        var rp = try lib.findSource(freightOf(db), app.arena, c.rest[0]);
        if (qualityFrom(c)) |q| rp = try video.setQualityFrom(db, app.arena, c.rest[0], q);
        if (c.args.get("--skip")) |v| rp = try video.setSkip(db, app.arena, c.rest[0], v);
        try app.out.print("{s}  quality: {s}, skip: \"{s}\"; crawl to apply\n", .{ rp.id, try qualitySetting(app.arena, video.layoutOf(rp)), video.layoutOf(rp).skip });
    } else if (c.is("remove", 1, &.{"--unavailable"}) and c.args.get("--unavailable") != null) {
        const db = try app.db();
        const rp = try lib.findSource(freightOf(db), app.arena, c.rest[0]);
        const dir = c.args.get("--unavailable").?;
        const n = try lib.removeUnavailable(db, app.arena, rp, dir);
        try app.out.print("removed /{s}'s {d} copies\n", .{ std.mem.trim(u8, dir, "/"), n });
    } else if (c.is("remove", 1, &.{})) {
        const db = try app.db();
        const n = try lib.removeSource(freightOf(db), app.arena, c.rest[0]);
        try app.out.print("removed {s} and its {d} copies\n", .{ c.rest[0], n });
    } else return error.Usage;
}

pub fn title(app: *App, c: Command) !void {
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
            try out.print("{s}", .{t.name});
            if (t.year) |y| try out.print(" ({d})", .{y});
            try out.print(" {s}: {d} {s}, {d} {s} [", .{ @tagName(t.kind), t.items, switch (t.kind) {
                .movie => "versions",
                .series => "episodes",
            }, t.qualities, if (t.qualities == 1) "quality" else "qualities" });
            for (t.labels.items, 0..) |l, i| try out.print("{s}{s}", .{ if (i > 0) ", " else "", l });
            try out.print("]  {s}\n", .{t.key});
        }
        try out.print("{d} titles", .{shown});
        if (unheld > 0) try out.print(" ({d} more held by no source)", .{unheld});
        try out.print("\n", .{});
    } else if (c.is("show", 1, &.{})) {
        const db = try app.db();
        const d = try core.titles.detail(db, app.arena, c.rest[0]) orelse return error.NoSuchTitle;
        var urls: std.StringHashMapUnmanaged([]const u8) = .empty;
        for (try lib.sources(freightOf(db), app.arena)) |rp| try urls.put(app.arena, try app.arena.dupe(u8, &rp.id), rp.at() orelse continue);
        try out.print("{s}", .{d.name});
        if (d.year) |y| try out.print(" ({d})", .{y});
        try out.print("  {s}\n", .{d.key});
        for (d.fields.keys(), d.fields.values()) |k, v| try out.print("  {s}: {s}\n", .{ k, v });
        for (d.items.items) |item| {
            try out.print("  {s}", .{item.key});
            try printProgress(out, item.progress);
            try out.print("\n", .{});
            for (item.fields.keys(), item.fields.values()) |k, v| try out.print("    {s}: {s}\n", .{ k, v });
            for (item.qualities.items) |quality| {
                try out.print("    {s}\n", .{quality.label});
                for (quality.copies.items) |h| {
                    const base = core.url.decode(try app.arena.dupe(u8, urls.get(h.source) orelse h.source)) catch h.source;
                    try out.print("      {d:.2} GB  {s}  {s}{s}\n", .{ @as(f64, @floatFromInt(h.size)) / 1e9, h.mtime, base, h.path });
                }
            }
        }
    } else return error.Usage;
}

pub fn progress(app: *App, c: Command) !void {
    const watched = c.args.has("--watched");
    if (c.is("list", 0, &.{}) or c.is("list", 1, &.{})) {
        const db = try app.db();
        for (try core.titles.progressOf(db, app.arena, if (c.rest.len > 0) c.rest[0] else null)) |e| {
            try app.out.print("{s}", .{e.item});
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
pub fn want(app: *App, c: Command) !void {
    if (c.is("list", 0, &.{})) {
        const db = try app.db();
        for (try core.titles.listsOf(db, app.arena)) |l| {
            if (!l.mine) continue;
            for (l.wanted) |w| try app.out.print("{s}\t{s}\t{s}\t{s}\n", .{ l.name, w.key, w.name, w.note });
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
        try app.out.print("{s}: {s}\n", .{ list.name, key });
    } else if (c.is("remove", 2, &.{})) {
        const db = try app.db();
        const list = try ownList(db, app.arena, c.rest[0]);
        for (list.wanted) |w| {
            if (!std.mem.eql(u8, w.key, c.rest[1])) continue;
            try core.titles.setListed(db, list.id, w.key, false);
            return app.out.print("{s}: removed {s}\n", .{ list.name, w.key });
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

/// `crawl [SOURCE] [--workers WORKERS] [--full]`: crawls every source, or
/// one; with `--full`, listing every directory afresh.
pub fn crawl(app: *App, c: Command) !void {
    if (c.rest.len > 1) return error.Usage;
    try c.args.only(&.{ "--workers", "--full" });
    const workers = try c.args.number("--workers", 16);
    const db = try app.db();
    const sources = if (c.rest.len == 1) &[_]lib.Source{try lib.findSource(freightOf(db), app.arena, c.rest[0])} else try lib.sources(freightOf(db), app.arena);
    try crawlAndDescribe(app, db, sources, .{ .workers = workers, .listing = if (c.args.has("--full")) .afresh else .reuse });
}

/// `refresh [--jitter SECONDS]`: waits a random time up to the jitter (so
/// devices on timers don't refresh together), syncs, then crawls the
/// sources no device crawled within the library's interval (`library set
/// --crawl`), or none if it's manually.
pub fn refresh(app: *App, c: Command) !void {
    if (c.rest.len > 0) return error.Usage;
    try c.args.only(&.{"--jitter"});
    const jitter = if (c.args.get("--jitter") != null) try c.args.number("--jitter", 1) else 0;
    if (jitter > 0) {
        // Within what a wait can be, else not a command line.
        const span_ms = std.math.mul(u64, jitter, 1000) catch return error.Usage;
        if (span_ms > std.math.maxInt(i64)) return error.Usage;
        var n: u64 = undefined;
        app.io.random(std.mem.asBytes(&n));
        try app.io.sleep(.fromMilliseconds(@intCast(n % span_ms)), .awake);
    }
    // Devices' catalog first, already described, so crawling then finds
    // little to do, and sources others crawled lately are skipped.
    try network.syncEvery(app);
    const db = try app.db();
    const crawled = crawlAndDescribe(app, db, try lib.sources(freightOf(db), app.arena), .{ .due = try lib.due(db, app.io, app.arena, app.now()) });
    // Finished, though a source failed (its own last crawl says so).
    try video.noteRefreshed(db);
    return crawled;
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
            .skipped => |why| try app.out.print("{s}: {s}\n", .{ url, switch (why) {
                .downloads => "a device's downloads, not crawled",
                .away => "its device hasn't said where it serves it, or doesn't answer: away, not crawled",
                .manual => "crawled only when asked (crawl), not now",
                .lately => try std.fmt.allocPrint(app.arena, "crawled within the last {d} hours, not again", .{options.due.?.every.?}),
            } }),
            .failed => |err| {
                failed = true;
                try app.out.flush();
                var buffer: [512]u8 = undefined;
                var stderr = Io.File.stderr().writer(app.io, &buffer);
                stderr.interface.print("error: {s}: {s}\n", .{ url, main.explain(err) }) catch {};
                stderr.interface.flush() catch {};
            },
            .crawled => |s| {
                const i = s.ingest;
                try app.out.print("{s}: {d} requests ({d} directories reused) in {d} ms; {d} files ({d} skipped, {d} extras, {d} unparsed); {d} titles added; copies {d} added, {d} changed, {d} removed; {d} duplicates; {d} directories unavailable; {d} ms in all\n", .{
                    url,            s.crawl.requests, s.crawl.skipped,  s.crawl_ms,       i.files,      i.skipped,     i.extras,   i.unparsed,
                    i.titles_added, i.copies_added,   i.copies_changed, i.copies_removed, i.duplicates, i.unavailable, s.total_ms,
                });
                if (i.duplicate_example) |e| try app.out.print("  e.g., {s}\n", .{e});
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
pub fn exportTo(app: *App, c: Command) !void {
    if (c.rest.len != 1) return error.Usage;
    try c.args.only(&.{});
    const db = try app.db();
    var written: Io.Writer.Allocating = .init(app.arena);
    try core.carry.exportTo(db, app.arena, &written.writer);
    try Io.Dir.cwd().writeFile(app.io, .{ .sub_path = c.rest[0], .data = written.written() });
    try app.out.print("exported to {s}\n", .{c.rest[0]});
}

/// `import FILE`: an export read into this library.
pub fn importFrom(app: *App, c: Command) !void {
    if (c.rest.len != 1) return error.Usage;
    try c.args.only(&.{});
    const db = try app.db();
    const text = try Io.Dir.cwd().readFileAlloc(app.io, c.rest[0], app.arena, .limited(256 << 20));
    const got = try core.carry.importFrom(db, app.arena, text);
    try app.out.print("imported {d} titles' progress and marks, {d} lists ({d} entries), and {d} sources\n", .{ got.keys, got.lists, got.entries, got.sources });
}
