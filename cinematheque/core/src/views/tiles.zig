//! The grid's tiles, as every player shows them: titles some source holds,
//! a series' by season, each with its cover (a season without one taking
//! its series'), this person's progress in it, how many items it holds,
//! and what its shelves sort it by (order.zig).

const std = @import("std");
const Db = @import("ferry").api.Collection;
const Fixture = @import("../fixture.zig").Fixture;
const titles = @import("../video/titles.zig");
const art = @import("../art/art.zig");
const Cover = art.Cover;
const shapeField = art.shapeField;
const crawl = @import("freight").crawl;
const sources_ = @import("freight").sources;
/// Freight over a collection, as Cinematheque gives it.
const freightOf = @import("../app/app.zig").freight;

/// One tile of the grid: a movie, or a season of a series.
pub const Tile = struct {
    key: []const u8,
    name: []const u8,
    year: ?u16,
    kind: titles.TitleKind,
    season: ?u16 = null,
    cover: ?Cover = null,
    /// The cover's width over its height, if known.
    aspect: ?f64 = null,
    /// This person's: whether every item is watched; how much of its running
    /// time has been played, in milliseconds (each watched item whole, so
    /// one stopped in its last 5% counts in full, and each item partway to
    /// its position), of how much (`total`, an item of unknown length
    /// taking the average of those known), and the share (`progress`); and
    /// whether any item has progress.
    watched: bool = false,
    progress: f64 = 0,
    played: u64 = 0,
    total: u64 = 0,
    started: bool = false,
    /// How many items it holds: a movie's versions and parts, or a season's
    /// episodes (an episode's versions and parts counting once).
    items: usize = 0,
    /// Every copy it has is under an unavailable directory (an unplugged drive's).
    unavailable: bool = false,
    /// For ordering (see order.zig), in Unix milliseconds where times: what
    /// the title sorts as, if its file says (`sort`); when it was released,
    /// as written (`released`); when it came (its `added`, written as a
    /// later crawl first found it, else its files' earliest modification
    /// time, else the earliest of its copies' records); its files' latest
    /// modification time; and when this person's progress in it last
    /// changed.
    sort: ?[]const u8 = null,
    released: ?[]const u8 = null,
    added_ms: ?u64 = null,
    modified_ms: ?u64 = null,
    watched_ms: ?u64 = null,
    /// Its copies, for its cover's other places (views.zig's `coverJson`).
    holders: []const Holder = &.{},
    /// What a search finds it by beside its name, one a line, each once,
    /// `<field> TAB <value>`: first its facts, `year` (a movie's release's,
    /// a season's, else its key's), and, with no value, `released`, `description`, and `read` or
    /// `unread` (whether describing read its file); then its title's
    /// `detail_fields`, a line of one each (an artist's or a credit's name,
    /// a track's `<language> TAB <name>`), then a season's episodes'; of
    /// those, at most `max_details`.
    details: []const u8 = "",
};

/// The fields a tile's details come from, beside its facts.
const detail_fields = [_][]const u8{ "genre", "network", "rating" } ++ art.name_lists ++ [_][]const u8{ "audio", "subtitles" };

/// The most lines of details a tile keeps: a long season's episodes each
/// crediting others stop there.
pub const max_details = 256;

/// A copy, as a cover's other places are found by: its source, its path
/// in it, and whether it's under an unavailable directory.
pub const Holder = struct { source: []const u8, path: []const u8, unavailable: bool };

/// The grid's tiles: titles some source holds, a series' by season,
/// each with its cover, a season without one taking its series'.
pub fn tiles(db: *Db, arena: std.mem.Allocator) ![]Tile {
    var out: std.ArrayList(Tile) = .empty;
    var seasons: std.StringHashMapUnmanaged(std.ArrayList(u16)) = .empty;
    // Held items, by title key and season (0 for a movie's), for progress;
    // and the tiles with a copy that isn't unavailable.
    var items: std.StringHashMapUnmanaged(std.ArrayList([]const u8)) = .empty;
    var present: std.StringHashMapUnmanaged(void) = .empty;
    // Items' lengths, as their files' metadata gives them.
    var durations: std.StringHashMapUnmanaged(u64) = .empty;
    // Titles' covers and their shapes (`art`, `art:s01`, `shape`...), and
    // what they sort as and when they were released, by their key and field
    // (`<key> <field>`).
    var covers: std.StringHashMapUnmanaged([]const u8) = .empty;
    // Each tile's files' earliest and latest times (else, for the earliest,
    // its copies' earliest record).
    var first: std.StringHashMapUnmanaged(u64) = .empty;
    var modified: std.StringHashMapUnmanaged(u64) = .empty;
    // Each tile's copies.
    var holders: std.StringHashMapUnmanaged(std.ArrayList(Holder)) = .empty;
    // Details' values, by title key (a title's own) and by tile ID (its
    // episodes').
    var details: std.StringHashMapUnmanaged(std.ArrayList(Detail)) = .empty;
    {
        // In one pass over the titles' keys, by range (as `LIKE` can't use
        // the key's index), as this runs on each reload, every second of a
        // crawl: copies, lengths, and covers.
        const unavailable = try sources_.UnavailableDirs.load(db, arena);
        // Devices' downloads, whose copies' times are when they were
        // fetched, not when their files last changed.
        var fetched: std.StringHashMapUnmanaged(void) = .empty;
        for (try sources_.sources(freightOf(db), arena)) |source| if (source.managed) try fetched.put(arena, try arena.dupe(u8, &source.id), {});
        var seen: std.StringHashMapUnmanaged(void) = .empty;
        for (try db.scanAll(arena, "t/", &([_][]const u8{ "duration", sources_.copy_field, "art", "shape", "sort", "released", "added" } ++ detail_fields))) |e| for (e.fields) |f| {
            const whole = e.key;
            const field = f.name;
            if (std.mem.eql(u8, field, "duration")) {
                const ms = std.fmt.parseInt(u64, f.value, 10) catch continue;
                if (ms > 0) try durations.put(arena, whole, ms);
                continue;
            }
            if (isDetail(field)) {
                const of = if (titles.prefixSegments(whole, 4) == whole.len) whole else try tileId(arena, whole) orelse continue;
                const d = try details.getOrPut(arena, of);
                if (!d.found_existing) d.value_ptr.* = .empty;
                try d.value_ptr.append(arena, .{ .field = field, .value = f.value });
                continue;
            }
            const copy = sources_.copyIn(field, f.value) orelse {
                if (titles.prefixSegments(whole, 4) == whole.len) try covers.put(arena, try std.fmt.allocPrint(arena, "{s} {s}", .{ whole, field }), f.value);
                continue;
            };
            const here = !unavailable.has(copy.source, f.value);
            const held = (titles.copyOf(whole) orelse continue).item;
            if (tileOf(held)) |id| {
                const tile = try std.fmt.allocPrint(arena, "{s}#{d}", .{ id.title, id.season });
                const h = try holders.getOrPut(arena, tile);
                if (!h.found_existing) h.value_ptr.* = .empty;
                try h.value_ptr.append(arena, .{ .source = copy.source, .path = copy.copy.path, .unavailable = !here });
                const file_ms = crawl.timeMs(copy.copy.mtime);
                const at = file_ms orelse @as(u64, @intCast(@max(0, f.written_ms)));
                const g = try first.getOrPut(arena, tile);
                if (!g.found_existing or at < g.value_ptr.*) g.value_ptr.* = at;
                if (file_ms) |ms| if (!fetched.contains(copy.source)) {
                    const m = try modified.getOrPut(arena, tile);
                    if (!m.found_existing or ms > m.value_ptr.*) m.value_ptr.* = ms;
                };
            }
            if (seen.contains(held)) {
                if (here) if (tileOf(held)) |id| try present.put(arena, try std.fmt.allocPrint(arena, "{s}#{d}", .{ id.title, id.season }), {});
                continue;
            }
            const item = try arena.dupe(u8, held);
            try seen.put(arena, item, {});
            const place = tileOf(item) orelse continue;
            const id = try std.fmt.allocPrint(arena, "{s}#{d}", .{ place.title, place.season });
            if (here) try present.put(arena, id, {});
            const gop = try items.getOrPut(arena, id);
            if (!gop.found_existing) {
                gop.value_ptr.* = .empty;
                if (titles.pastTitle(item, "/e/s") != null) {
                    const sg = try seasons.getOrPut(arena, place.title);
                    if (!sg.found_existing) sg.value_ptr.* = .empty;
                    try sg.value_ptr.append(arena, place.season);
                }
            }
            try gop.value_ptr.append(arena, item);
        };
    }
    var heads: std.StringHashMapUnmanaged(titles.Progress) = .empty;
    for (try titles.progressOf(db, arena, null)) |h| try heads.put(arena, h.item, h.progress);
    // When this person's progress in each tile last changed.
    var watched: std.StringHashMapUnmanaged(u64) = .empty;
    for (try progressChanged(db, arena)) |c| if (tileOf(c.item)) |id| {
        const g = try watched.getOrPut(arena, try std.fmt.allocPrint(arena, "{s}#{d}", .{ id.title, id.season }));
        if (!g.found_existing or c.at_ms > g.value_ptr.*) g.value_ptr.* = c.at_ms;
    };
    for (try titles.titles(db, arena)) |t| {
        if (t.qualities == 0) continue;
        const own = coverOf(try coverField(arena, &covers, t.key, "art"));
        const sort = try coverField(arena, &covers, t.key, "sort");
        const released = try coverField(arena, &covers, t.key, "released");
        const came = if (try coverField(arena, &covers, t.key, "added")) |v| std.fmt.parseInt(u64, v, 10) catch null else null;
        const own_aspect = if (own != null) aspectOf(try coverField(arena, &covers, t.key, "shape")) else null;
        switch (t.kind) {
            .movie => {
                const id = try std.fmt.allocPrint(arena, "{s}#0", .{t.key});
                const facts: Facts = .{ .year = yearOf(released) orelse t.year, .released = released != null, .described = t.described, .cover = try coverField(arena, &covers, t.key, "art") };
                var tile: Tile = .{ .key = t.key, .name = t.name, .year = t.year, .kind = t.kind, .cover = own, .aspect = own_aspect, .unavailable = !present.contains(id), .sort = sort, .released = released, .added_ms = came orelse first.get(id), .modified_ms = modified.get(id), .watched_ms = watched.get(id), .holders = if (holders.get(id)) |l| l.items else &.{}, .details = try detailsOf(arena, facts, &details, t.key, null) };
                progress(&tile, &items, &heads, &durations, id);
                try out.append(arena, tile);
            },
            .series => {
                const list = (seasons.get(t.key) orelse std.ArrayList(u16).empty).items;
                std.mem.sort(u16, list, {}, std.sort.asc(u16));
                for (list) |n| {
                    const field = try std.fmt.allocPrint(arena, "art:s{d:0>2}", .{n});
                    const cover = coverOf(try coverField(arena, &covers, t.key, field));
                    const id = try std.fmt.allocPrint(arena, "{s}#{d}", .{ t.key, n });
                    // A season's year: its own release's, else a dated
                    // one's number, else its series'.
                    const season_released = try coverField(arena, &covers, t.key, try std.fmt.allocPrint(arena, "released:s{d:0>2}", .{n}));
                    const year = yearOf(season_released) orelse if (n >= 1000) n else yearOf(released) orelse t.year;
                    const facts: Facts = .{ .year = year, .released = season_released != null, .described = t.described, .cover = try coverField(arena, &covers, t.key, field) };
                    var tile: Tile = .{ .key = t.key, .name = t.name, .year = t.year, .kind = t.kind, .season = n, .cover = cover orelse own, .aspect = if (cover != null) aspectOf(try coverField(arena, &covers, t.key, try shapeField(arena, field))) else own_aspect, .unavailable = !present.contains(id), .sort = sort, .released = released, .added_ms = came orelse first.get(id), .modified_ms = modified.get(id), .watched_ms = watched.get(id), .holders = if (holders.get(id)) |l| l.items else &.{}, .details = try detailsOf(arena, facts, &details, t.key, id) };
                    progress(&tile, &items, &heads, &durations, id);
                    try out.append(arena, tile);
                }
            },
        }
    }
    return out.items;
}

fn isDetail(field: []const u8) bool {
    for (detail_fields) |d| if (std.mem.eql(u8, field, d)) return true;
    return false;
}

/// A detail field's value, by the key that holds it.
const Detail = struct { field: []const u8, value: []const u8 };

/// A tile's facts, as its details begin (see `Tile.details`): its year, whether it has a release date and a description, and its
/// cover's field, saying whether describing read its file.
const Facts = struct {
    year: ?u16,
    released: bool,
    described: bool,
    cover: ?[]const u8,
};

/// A release's year, its first four digits ("1979-05-25").
fn yearOf(released: ?[]const u8) ?u16 {
    const r = released orelse return null;
    return if (r.len >= 4) std.fmt.parseInt(u16, r[0..4], 10) catch null else null;
}

/// A tile's details (see `Tile.details`): its facts, then its title's
/// fields, then its own episodes' (`season`, its ID), each line once, at
/// most `max_details` of those.
fn detailsOf(arena: std.mem.Allocator, facts: Facts, details: *const std.StringHashMapUnmanaged(std.ArrayList(Detail)), key: []const u8, season: ?[]const u8) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    if (facts.year) |year| try out.print(arena, "year\t{d}\n", .{year});
    if (facts.released) try out.appendSlice(arena, "released\t\n");
    if (facts.described) try out.appendSlice(arena, "description\t\n");
    // Described: read, or not (`art.isUnread`); else neither, yet.
    if (facts.cover) |v| if (Cover.parse(v)) |c| try out.appendSlice(arena, if (art.isUnread(c)) "unread\t\n" else "read\t\n");
    var seen: std.StringHashMapUnmanaged(void) = .empty;
    for ([_]?[]const u8{ key, season }) |of| {
        for ((details.get(of orelse continue) orelse continue).items) |d| {
            var lines = std.mem.tokenizeScalar(u8, d.value, '\n');
            while (lines.next()) |value| {
                if (seen.count() == max_details) return std.mem.trimEnd(u8, out.items, "\n");
                const line = try std.fmt.allocPrint(arena, "{s}\t{s}", .{ d.field, value });
                if ((try seen.getOrPut(arena, line)).found_existing) continue;
                try out.appendSlice(arena, line);
                try out.append(arena, '\n');
            }
        }
    }
    return std.mem.trimEnd(u8, out.items, "\n");
}

const ProgressChange = struct { item: []const u8, at_ms: u64 };

/// When this person's progress in each item (its full key) last changed, in
/// wall milliseconds: playing it, or marking it.
fn progressChanged(db: *Db, arena: std.mem.Allocator) ![]const ProgressChange {
    var out: std.ArrayList(ProgressChange) = .empty;
    // Titles' progress alone, not this person's lists beside it.
    for (try db.scanAllPrivate(arena, "t/", &.{})) |e| {
        var latest: u64 = 0;
        for (e.fields) |f| latest = @max(latest, f.written_ms);
        try out.append(arena, .{ .item = e.key, .at_ms = latest });
    }
    return out.items;
}

/// A title's cover field, as `tiles` gathered them.
fn coverField(arena: std.mem.Allocator, covers: *const std.StringHashMapUnmanaged([]const u8), key: []const u8, field: []const u8) !?[]const u8 {
    return covers.get(try std.fmt.allocPrint(arena, "{s} {s}", .{ key, field }));
}

/// A season's number from the digits that start `rest` (after `/e/s`), of
/// any count up to the `e` or `-` that follows.
fn seasonNumber(rest: []const u8) ?u16 {
    var n: usize = 0;
    while (n < rest.len and std.ascii.isDigit(rest[n])) n += 1;
    return std.fmt.parseInt(u16, rest[0..n], 10) catch null;
}

test "season numbers of any width" {
    try std.testing.expectEqual(@as(?u16, 3), seasonNumber("03e17"));
    try std.testing.expectEqual(@as(?u16, 2024), seasonNumber("2024e05"));
    try std.testing.expectEqual(@as(?u16, 0), seasonNumber("00-special"));
    try std.testing.expectEqual(@as(?u16, null), seasonNumber("e05"));
}

/// An item's tile: its title's key, and its season (0 for a movie's).
fn tileOf(item: []const u8) ?struct { title: []const u8, season: u16 } {
    const e = titles.pastTitle(item, "/e/s");
    const title_key = item[0 .. e orelse (titles.pastTitle(item, "/v/") orelse item.len)];
    const n: u16 = if (e) |i| seasonNumber(item[i + 4 ..]) orelse return null else 0;
    return .{ .title = title_key, .season = n };
}

/// An item's tile's ID, as players key tiles: its title's key for a
/// movie's (`t/m/alien/1979`), else its season's (`t/s/firefly/-#1`,
/// specials `#0`); null for a key no tile holds.
pub fn tileId(arena: std.mem.Allocator, item: []const u8) !?[]const u8 {
    const id = tileOf(item) orelse return null;
    if (titles.pastTitle(item, "/e/s") == null) return id.title;
    return try std.fmt.allocPrint(arena, "{s}#{d}", .{ id.title, id.season });
}

test "an item's tile's ID: a movie's title, an episode's season" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    try std.testing.expectEqualStrings("t/m/alien/1979", (try tileId(arena, "t/m/alien/1979/v/-")).?);
    try std.testing.expectEqualStrings("t/s/firefly/-#1", (try tileId(arena, "t/s/firefly/-/e/s01e02")).?);
    try std.testing.expectEqualStrings("t/s/firefly/-#0", (try tileId(arena, "t/s/firefly/-/e/s00-pilot")).?);
}

fn progress(tile: *Tile, items: anytype, heads: anytype, durations: anytype, id: []const u8) void {
    const list = (items.get(id) orelse return).items;
    tile.items = distinctItems(list);
    // An item of unknown length takes the average of those known (else half
    // an hour, an episode's usual length).
    var known_ms: u64 = 0;
    var known: u64 = 0;
    for (list) |item| if (itemLength(item, heads, durations)) |ms| {
        known_ms += ms;
        known += 1;
    };
    const average = if (known > 0) known_ms / known else 30 * 60 * 1000;
    var watched: usize = 0;
    for (list) |item| {
        const ms = itemLength(item, heads, durations) orelse average;
        tile.total += ms;
        const h = heads.get(item) orelse continue;
        tile.started = true;
        if (h.watched) {
            watched += 1;
            tile.played += ms;
        } else if (h.duration_ms > 0) {
            tile.played += ms * @min(h.position_ms, h.duration_ms) / h.duration_ms;
        }
    }
    tile.watched = list.len > 0 and watched == list.len;
    if (tile.total > 0) tile.progress = @as(f64, @floatFromInt(tile.played)) / @as(f64, @floatFromInt(tile.total));
}

/// How many items: an episode's versions and parts count as one.
fn distinctItems(list: []const []const u8) usize {
    var n: usize = 0;
    for (list, 0..) |item, i| {
        const here = withoutVersion(item);
        const seen = for (list[0..i]) |before| {
            if (std.mem.eql(u8, withoutVersion(before), here)) break true;
        } else false;
        if (!seen) n += 1;
    }
    return n;
}

/// An episode's item key without its version or part (`.../e/s01e02`).
fn withoutVersion(item: []const u8) []const u8 {
    const e = titles.pastTitle(item, "/e/") orelse return item;
    const end = std.mem.indexOfScalarPos(u8, item, e + 3, '/') orelse return item;
    return item[0..end];
}

/// An item's length: its progress's, else its file's metadata's, if known.
fn itemLength(item: []const u8, heads: anytype, durations: anytype) ?u64 {
    if (heads.get(item)) |h| if (h.duration_ms > 0) return h.duration_ms;
    return durations.get(item);
}

/// `667x1000` as 0.667; null for `-`, or none.
fn aspectOf(value: ?[]const u8) ?f64 {
    const v = value orelse return null;
    const x = std.mem.indexOfScalar(u8, v, 'x') orelse return null;
    const w = std.fmt.parseInt(u16, v[0..x], 10) catch return null;
    const h = std.fmt.parseInt(u16, v[x + 1 ..], 10) catch return null;
    return if (w == 0 or h == 0) null else @as(f64, @floatFromInt(w)) / @as(f64, @floatFromInt(h));
}

fn coverOf(value: ?[]const u8) ?Cover {
    const c = Cover.parse(value orelse return null) orelse return null;
    return if (c.length > 0) c else null;
}

test "covers round-trip, and a season without one takes its series'" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const c: Cover = .{ .source = "0123456789abcdef", .path = "TV/Firefly/Firefly 101.m4v", .offset = 12345, .length = 200000, .stamp = "907600000\t2026-01-01" };
    const back = Cover.parse(try c.format(arena)).?;
    try std.testing.expectEqualStrings(c.path, back.path);
    try std.testing.expectEqual(c.offset, back.offset);
    try std.testing.expectEqualStrings(c.stamp, back.stamp);

    const fx = try Fixture.open(std.testing.io);
    defer fx.close();
    const r = fx.replica();
    try r.write(1, "t/s/firefly/-", "name", "Firefly");
    try r.write(1, "t/s/firefly/-/e/s01e01/r/-", "held:0123456789abcdef", "Firefly/Firefly 101.m4v\t1\t-");
    try r.write(1, "t/s/firefly/-/e/s02e01/r/-", "held:0123456789abcdef", "Firefly/Firefly 201.m4v\t1\t-");
    try r.write(1, "t/s/firefly/-", "art", try c.format(arena));
    try r.write(1, "t/s/firefly/-", "art:s02", try (Cover{ .source = c.source, .path = "Firefly/season02.jpg", .offset = 0, .length = 9, .stamp = "9\t-" }).format(arena));
    const all = try tiles(fx.c, arena);
    try std.testing.expectEqual(@as(usize, 2), all.len);
    try std.testing.expectEqual(@as(?u16, 1), all[0].season);
    try std.testing.expectEqualStrings(c.path, all[0].cover.?.path);
    try std.testing.expectEqualStrings("Firefly/season02.jpg", all[1].cover.?.path);

    try titles.markWatched(fx.c, "t/s/firefly/-/e/s01e01");
    const after = try tiles(fx.c, arena);
    try std.testing.expect(after[0].watched and after[0].progress == 1 and after[0].started);
    try std.testing.expect(!after[1].watched and after[1].progress == 0 and !after[1].started);
    // An episode begun starts its season, and counts to its position.
    try titles.setProgress(fx.c, "t/s/firefly/-/e/s02e01", 600_000, 2_400_000);
    const begun = try tiles(fx.c, arena);
    try std.testing.expect(!begun[1].watched and begun[1].progress == 0.25 and begun[1].started);
    try std.testing.expectEqual(@as(u64, 600_000), begun[1].played);

    // By time, not by episode: a short episode watched, and a long one,
    // of known length, a quarter played.
    try r.write(4, "t/s/firefly/-/e/s01e02/r/-", "held:0123456789abcdef", "Firefly/Firefly 102.m4v\t1\t-");
    try r.write(4, "t/s/firefly/-/e/s01e01", "duration", "1200000");
    try r.write(4, "t/s/firefly/-/e/s01e02", "duration", "3600000");
    try titles.setProgress(fx.c, "t/s/firefly/-/e/s01e02", 900_000, 3_600_000);
    const timed = try tiles(fx.c, arena);
    try std.testing.expectEqual(@as(u64, 1_200_000 + 900_000), timed[0].played);
    try std.testing.expectEqual(@as(u64, 4_800_000), timed[0].total);
    try std.testing.expectEqual(@as(usize, 2), timed[0].items);
    try std.testing.expect(!timed[0].watched);
}

test "a tile's details: its title's genre, network, and names, a season's episodes' too, each once" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const fx = try Fixture.open(std.testing.io);
    defer fx.close();
    const r = fx.replica();
    try r.write(1, "t/m/alien/1979", "name", "Alien");
    try r.write(1, "t/s/devs/-", "name", "Devs");
    try r.write(1, "t/m/alien/1979/v/-/r/-", "held:0123456789abcdef", "Alien (1979).m4v\t1\t-");
    try r.write(1, "t/m/alien/1979", "genre", "Horror");
    try r.write(1, "t/m/alien/1979", "cast", "Sigourney Weaver\nTom Skerritt");
    try r.write(1, "t/m/alien/1979", "directors", "Ridley Scott");
    try r.write(1, "t/m/alien/1979", "description", "In space, no one can hear you scream.");
    try r.write(1, "t/s/devs/-/e/s01e01/r/-", "held:0123456789abcdef", "Devs/Devs S01E01.m4v\t1\t-");
    try r.write(1, "t/s/devs/-/e/s01e02/r/-", "held:0123456789abcdef", "Devs/Devs S01E02.m4v\t1\t-");
    try r.write(1, "t/s/devs/-/e/s02e01/r/-", "held:0123456789abcdef", "Devs/Devs S02E01.m4v\t1\t-");
    try r.write(1, "t/s/devs/-", "network", "FX");
    try r.write(1, "t/s/devs/-/e/s01e01", "cast", "Sonoya Mizuno\nNick Offerman");
    try r.write(1, "t/s/devs/-/e/s01e02", "cast", "Sonoya Mizuno");
    try r.write(1, "t/s/devs/-/e/s02e01", "directors", "Alex Garland");
    const all = try tiles(fx.c, arena);
    try std.testing.expectEqual(@as(usize, 3), all.len);
    for (all) |t| {
        // In any order.
        const want: []const []const u8 = if (t.kind == .movie) &.{ "cast\tSigourney Weaver", "cast\tTom Skerritt", "description\t", "directors\tRidley Scott", "genre\tHorror" } else if (t.season == 1) &.{ "cast\tNick Offerman", "cast\tSonoya Mizuno", "network\tFX" } else &.{ "directors\tAlex Garland", "network\tFX" };
        var got: std.ArrayList([]const u8) = .empty;
        var lines = std.mem.splitScalar(u8, t.details, '\n');
        while (lines.next()) |line| try got.append(arena, line);
        std.mem.sort([]const u8, got.items, {}, struct {
            fn less(_: void, a: []const u8, b: []const u8) bool {
                return std.mem.lessThan(u8, a, b);
            }
        }.less);
        try std.testing.expectEqual(want.len, got.items.len);
        for (want, got.items) |w, g| try std.testing.expectEqualStrings(w, g);
    }

    // A season's episodes past `max_details` names stop there.
    var e: usize = 0;
    while (e < 30) : (e += 1) {
        var names: std.ArrayList(u8) = .empty;
        for (0..10) |n| try names.print(arena, "{s}Actor {d}", .{ if (n == 0) "" else "\n", e * 10 + n });
        const key = try std.fmt.allocPrint(arena, "t/s/devs/-/e/s01e{d:0>2}", .{e + 3});
        try r.write(2, try std.fmt.allocPrint(arena, "{s}/r/-", .{key}), "held:0123456789abcdef", "Devs/x.m4v\t1\t-");
        try r.write(2, key, "cast", names.items);
    }
    for (try tiles(fx.c, arena)) |t| if (t.season == 1) try std.testing.expectEqual(@as(usize, max_details), std.mem.count(u8, t.details, "\n") + 1);
}

test "a tile's facts: its year, a season's its release's or a dated one's number, whether it has a release and a description, and whether describing read its file" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const fx = try Fixture.open(std.testing.io);
    defer fx.close();
    const r = fx.replica();
    const held = "held:0123456789abcdef";
    try r.write(1, "t/m/alien/1979", "name", "Alien");
    try r.write(1, "t/m/alien/1979/v/-/r/-", held, "Alien (1979).m4v\t1\t-");
    try r.write(1, "t/m/alien/1979", "released", "1979-05-25");
    try r.write(1, "t/m/alien/1979", "art", "s\tAlien (1979).m4v\t0\t0\t1\tt\tr4");
    try r.write(1, "t/m/brazil/1985", "name", "Brazil");
    try r.write(1, "t/m/brazil/1985", "year", "1985");
    try r.write(1, "t/m/brazil/1985/v/-/r/-", held, "Brazil (1985).mkv\t1\t-");
    try r.write(1, "t/m/brazil/1985", "art", "s\tBrazil (1985).mkv\t0\t0\t1\tt\tr4\tunread");
    try r.write(1, "t/s/devs/2020", "name", "Devs");
    try r.write(1, "t/s/devs/2020", "year", "2020");
    try r.write(1, "t/s/devs/2020/e/s01e01/r/-", held, "Devs/Devs S01E01.m4v\t1\t-");
    try r.write(1, "t/s/devs/2020/e/s02e01/r/-", held, "Devs/Devs S02E01.m4v\t1\t-");
    try r.write(1, "t/s/devs/2020", "released:s02", "2022-03-01");
    try r.write(1, "t/s/devs/2020", "description", "A tech company.");
    try r.write(1, "t/s/news/-", "name", "News");
    try r.write(1, "t/s/news/-/e/s2024e0312/r/-", held, "News/News 2024-03-12.m4v\t1\t-");
    var got: std.StringHashMapUnmanaged([]const u8) = .empty;
    for (try tiles(fx.c, arena)) |t| try got.put(arena, try std.fmt.allocPrint(arena, "{s}#{d}", .{ t.key, t.season orelse 0 }), t.details);
    try std.testing.expectEqualStrings("year\t1979\nreleased\t\nread\t", got.get("t/m/alien/1979#0").?);
    try std.testing.expectEqualStrings("year\t1985\nunread\t", got.get("t/m/brazil/1985#0").?);
    try std.testing.expectEqualStrings("year\t2020\ndescription\t", got.get("t/s/devs/2020#1").?);
    try std.testing.expectEqualStrings("year\t2022\nreleased\t\ndescription\t", got.get("t/s/devs/2020#2").?);
    try std.testing.expectEqualStrings("year\t2024", got.get("t/s/news/-#2024").?);
}

test "an episode's versions and parts count as one item" {
    const list = [_][]const u8{ "t/s/x/-/e/s01e01", "t/s/x/-/e/s01e01/v/Extended", "t/s/x/-/e/s01e01/p/2", "t/s/x/-/e/s01e02" };
    try std.testing.expectEqual(@as(usize, 2), distinctItems(&list));
}

test "a title comes when a later crawl finds it; one there all along, by its files' times" {
    const video = @import("../video/video.zig");
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const fx = try Fixture.open(std.testing.io);
    defer fx.close();
    const r = fx.replica();
    var source: sources_.Source = .{ .id = "aaaaaaaaaaaaaaaa".*, .url = "http://nas/" };
    const alien: crawl.Entry = .{ .url = "http://nas/Alien%20(1979).m4v", .parent = "http://nas/", .is_dir = false, .size = 1, .mtime = "2001-01-01T00:00:00Z" };
    const zulu: crawl.Entry = .{ .url = "http://nas/Zulu%20(1964).m4v", .parent = "http://nas/", .is_dir = false, .size = 1, .mtime = "Mon, 01 Jan 2024 00:00:00 GMT" };
    // A source's first crawl: no `added`, the file's time instead.
    _ = try video.ingest(fx.c, arena, source, &.{alien});
    try std.testing.expectEqual(@as(?[]const u8, null), try @import("ferry").testkit.internals.reads.fieldValue(fx.replica(), arena, "t/m/alien/1979", "added"));
    // A later one: the time it found the new title.
    source.crawled_ms = 5_000_000_000_000;
    const before = fx.c.now();
    _ = try video.ingest(fx.c, arena, source, &.{ alien, zulu });
    const after = fx.c.now();
    // Downloaded since, here: when it was fetched isn't when it changed.
    const downloads = try video.addSource(fx.c, "http://firefly.local:8008/downloads/", .{});
    try r.write(7, "sources/" ++ downloads, "managed", "1");
    try r.write(7, "t/m/alien/1979/r/-", "held:" ++ downloads, "Alien (1979).m4v\t1\t7000000000");
    const all = try tiles(fx.c, arena);
    for (all) |t| {
        if (std.mem.eql(u8, t.key, "t/m/alien/1979")) {
            try std.testing.expectEqual(@as(?u64, 978_307_200_000), t.added_ms);
            try std.testing.expectEqual(@as(?u64, 978_307_200_000), t.modified_ms);
        } else {
            try std.testing.expect(t.added_ms.? >= before and t.added_ms.? <= after);
            try std.testing.expectEqual(@as(?u64, 1_704_067_200_000), t.modified_ms);
        }
    }
    try std.testing.expectEqual(@as(usize, 2), all.len);
}

test "fuzz: any shape, cover, or season (another device's) reads or is refused" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    try std.testing.fuzz({}, fuzzFields, .{ .corpus = try @import("../fuzz.zig").seeds(arena_state.allocator(), &.{ "667x1000", "-", "03e17", "2024e0312", "a1b2\tAlien (1979)/Alien (1979).m4v\t1234\t5678\t11729\t1700000000" }) });
}

fn fuzzFields(_: void, smith: *std.testing.Smith) !void {
    var buf: [1024]u8 = undefined;
    const value = @import("../fuzz.zig").bytes(smith, &buf);
    if (aspectOf(value)) |a| try std.testing.expect(a > 0 and std.math.isFinite(a));
    _ = seasonNumber(value);
    if (coverOf(value)) |c| try std.testing.expect(c.length > 0);
}
