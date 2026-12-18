//! A series' whole, as its page ends with it, the TV app's show page's
//! Information and Cast & Crew: the years its seasons span, its counts,
//! its running time, its size in each quality, the episodes its numbers
//! skip, and who's credited most. Computed once with its detail (`title`),
//! from the items that already holds, so no player counts them its own way.

const std = @import("std");
const views = @import("views.zig");
const ItemJson = views.ItemJson;

/// What `of` gives (see each field).
pub const Summary = struct {
    /// The years its seasons came out, first and last: a season's
    /// `released:sNN`, a dated one's own year; else the series' `released`,
    /// else its key's year. Null if none says.
    first_year: ?u16,
    last_year: ?u16,
    /// Numbered seasons held, and specials (episodes of season 0).
    seasons: u32,
    specials: u32,
    /// Episodes held, specials aside.
    episodes: u32,
    /// Its episodes' (specials too) median length, and their lengths in
    /// all, each unknown one counted at the median, in milliseconds; 0 if
    /// none's known.
    typical_ms: u64,
    total_ms: u64,
    /// Its size in each quality, highest resolution first.
    sizes: []const QualitySize,
    /// Episodes missing by number, in order, the first `max_gaps`; how
    /// many more there are.
    gaps: []const Gap,
    more_gaps: usize,
    /// Its most credited, each with how many episodes credit them (see
    /// `ranked`).
    starring: []const Credited,
    directors: []const Credited,
    writers: []const Credited,
};

/// A quality's `label` and `short` name, its resolution's `height`, its
/// copies' `size` (each item's first copy's, as a download's), and how
/// many `episodes` it holds (specials too).
pub const QualitySize = struct { label: []const u8, short: []const u8, height: ?u16, size: u64, episodes: u32 };

/// Within `season`, numbers `first` to `last` missing; both null, the
/// whole season.
pub const Gap = struct { season: u16, first: ?u16, last: ?u16 };

pub const Credited = struct { name: []const u8, episodes: u32 };

/// Gaps listed, at most; the rest counted.
pub const max_gaps = 10;
/// Cast listed, and directors and writers each, at most.
pub const max_starring = 10;
pub const max_crew = 5;
/// Episodes a name needs to be listed, unless the series has fewer.
pub const least_episodes = 3;

/// `items` in order (as `title` sorts them), and the series' `fields`.
pub fn of(arena: std.mem.Allocator, items: []const ItemJson, fields: std.StringArrayHashMapUnmanaged([]const u8), year: ?u16) !Summary {
    // Each episode's items (parts, versions), by its own key (`e/s03e17`,
    // `e/s00-<title>`), in order.
    var episodes: std.StringArrayHashMapUnmanaged(std.ArrayList(*const ItemJson)) = .empty;
    for (items) |*item| {
        if (item.season == null) continue;
        const entry = try episodes.getOrPut(arena, episodeKey(item.key));
        if (!entry.found_existing) entry.value_ptr.* = .empty;
        try entry.value_ptr.append(arena, item);
    }
    var out: Summary = .{ .first_year = null, .last_year = null, .seasons = 0, .specials = 0, .episodes = 0, .typical_ms = 0, .total_ms = 0, .sizes = &.{}, .gaps = &.{}, .more_gaps = 0, .starring = &.{}, .directors = &.{}, .writers = &.{} };
    // Numbered seasons' numbers, for years and gaps.
    var seasons: std.AutoArrayHashMapUnmanaged(u16, std.ArrayList(u16)) = .empty;
    var lengths: std.ArrayList(u64) = .empty;
    var unknown: u64 = 0;
    for (episodes.values()) |list| {
        const first = list.items[0];
        const season = first.season.?;
        if (season == 0) out.specials += 1 else {
            out.episodes += 1;
            const entry = try seasons.getOrPut(arena, season);
            if (!entry.found_existing) entry.value_ptr.* = .empty;
            if (first.number) |n| try entry.value_ptr.append(arena, n);
        }
        // Its first whole's parts, summed.
        const whole = views.wholeKey(first.key);
        var length: u64 = 0;
        for (list.items) |it| if (std.mem.eql(u8, views.wholeKey(it.key), whole)) {
            length += duration(it.*);
        };
        if (length > 0) try lengths.append(arena, length) else unknown += 1;
    }
    out.seasons = @intCast(seasons.count());
    if (lengths.items.len > 0) {
        std.mem.sort(u64, lengths.items, {}, std.sort.asc(u64));
        const n = lengths.items.len;
        out.typical_ms = if (n % 2 == 1) lengths.items[n / 2] else (lengths.items[n / 2 - 1] + lengths.items[n / 2]) / 2;
        for (lengths.items) |l| out.total_ms += l;
        out.total_ms += unknown * out.typical_ms;
    }
    try years(&out, seasons.keys(), fields, year);
    out.sizes = try sizes(arena, episodes.values());
    try gaps(arena, &out, &seasons);
    const total: u32 = @intCast(episodes.count());
    out.starring = try ranked(arena, episodes.values(), "cast", max_starring, total);
    out.directors = try ranked(arena, episodes.values(), "directors", max_crew, total);
    out.writers = try ranked(arena, episodes.values(), "screenwriters", max_crew, total);
    return out;
}

/// An item's episode's key: `e/s03e17/p/1` as `e/s03e17`.
fn episodeKey(key: []const u8) []const u8 {
    const slash = std.mem.indexOfScalarPos(u8, key, 2, '/') orelse key.len;
    return key[0..slash];
}

/// An item's length from its file (`duration`, ms), 0 if unknown.
fn duration(item: ItemJson) u64 {
    const text = item.fields.map.get("duration") orelse return 0;
    return std.fmt.parseInt(u64, text, 10) catch 0;
}

fn years(out: *Summary, seasons: []const u16, fields: std.StringArrayHashMapUnmanaged([]const u8), year: ?u16) !void {
    var buf: [16]u8 = undefined;
    for (seasons) |s| {
        const y = if (s >= 1000) s else yearOf(fields.get(try std.fmt.bufPrint(&buf, "released:s{d:0>2}", .{s}))) orelse continue;
        widen(out, y);
    }
    if (out.first_year == null) if (yearOf(fields.get("released")) orelse year) |y| widen(out, y);
}

fn widen(out: *Summary, y: u16) void {
    out.first_year = @min(out.first_year orelse y, y);
    out.last_year = @max(out.last_year orelse y, y);
}

/// A date's year (`2005-03-24`), if it begins with one.
fn yearOf(date: ?[]const u8) ?u16 {
    const d = date orelse return null;
    if (d.len < 4) return null;
    return std.fmt.parseInt(u16, d[0..4], 10) catch null;
}

fn sizes(arena: std.mem.Allocator, episodes: []const std.ArrayList(*const ItemJson)) ![]const QualitySize {
    var by: std.StringArrayHashMapUnmanaged(QualitySize) = .empty;
    for (episodes) |list| {
        // Each quality counted once an episode, its size every item's.
        var seen: std.StringHashMapUnmanaged(void) = .empty;
        for (list.items) |it| for (it.qualities) |q| {
            const entry = try by.getOrPut(arena, q.label);
            if (!entry.found_existing) entry.value_ptr.* = .{ .label = q.label, .short = q.short, .height = q.height, .size = 0, .episodes = 0 };
            if (q.copies.len > 0) entry.value_ptr.size += q.copies[0].size;
            if (!(try seen.getOrPut(arena, q.label)).found_existing) entry.value_ptr.episodes += 1;
        };
    }
    const out = try arena.dupe(QualitySize, by.values());
    std.mem.sort(QualitySize, out, {}, struct {
        fn lt(_: void, a: QualitySize, b: QualitySize) bool {
            const ha: u32 = a.height orelse 0;
            const hb: u32 = b.height orelse 0;
            if (ha != hb) return ha > hb;
            if (a.size != b.size) return a.size > b.size;
            return std.mem.lessThan(u8, a.label, b.label);
        }
    }.lt);
    return out;
}

/// Within each numbered season (a dated one's numbers are dates, so
/// none), numbers from 1 to its highest it lacks, as runs; and seasons
/// lacking between its first and last.
fn gaps(arena: std.mem.Allocator, out: *Summary, seasons: *std.AutoArrayHashMapUnmanaged(u16, std.ArrayList(u16))) !void {
    var all: std.ArrayList(Gap) = .empty;
    var numbered: std.ArrayList(u16) = .empty;
    for (seasons.keys()) |s| if (s < 1000) try numbered.append(arena, s);
    std.mem.sort(u16, numbered.items, {}, std.sort.asc(u16));
    var previous: ?u16 = null;
    for (numbered.items) |s| {
        if (previous) |p| {
            var m = p + 1;
            while (m < s) : (m += 1) try all.append(arena, .{ .season = m, .first = null, .last = null });
        }
        previous = s;
        const numbers = seasons.getPtr(s).?.items;
        std.mem.sort(u16, numbers, {}, std.sort.asc(u16));
        var want: u16 = 1;
        for (numbers) |n| {
            if (n > want) try all.append(arena, .{ .season = s, .first = want, .last = n - 1 });
            if (n >= want) want = n +| 1;
        }
    }
    const shown = @min(all.items.len, max_gaps);
    out.gaps = all.items[0..shown];
    out.more_gaps = all.items.len - shown;
}

/// The names `field` credits (one a line), each counted once an episode,
/// most first, ties by name; those of at least `least_episodes` episodes
/// (every one, if the series has fewer), at most `most`.
fn ranked(arena: std.mem.Allocator, episodes: []const std.ArrayList(*const ItemJson), field: []const u8, most: usize, total: u32) ![]const Credited {
    var counts: std.StringArrayHashMapUnmanaged(u32) = .empty;
    for (episodes) |list| {
        var seen: std.StringHashMapUnmanaged(void) = .empty;
        for (list.items) |it| {
            var names = std.mem.splitScalar(u8, it.fields.map.get(field) orelse continue, '\n');
            while (names.next()) |raw| {
                const name = std.mem.trim(u8, raw, " \t\r");
                if (name.len == 0 or (try seen.getOrPut(arena, name)).found_existing) continue;
                const entry = try counts.getOrPut(arena, name);
                entry.value_ptr.* = if (entry.found_existing) entry.value_ptr.* + 1 else 1;
            }
        }
    }
    const least = @min(least_episodes, total);
    var out: std.ArrayList(Credited) = .empty;
    for (counts.keys(), counts.values()) |name, n| if (n >= least) try out.append(arena, .{ .name = name, .episodes = n });
    std.mem.sort(Credited, out.items, {}, struct {
        fn lt(_: void, a: Credited, b: Credited) bool {
            if (a.episodes != b.episodes) return a.episodes > b.episodes;
            return std.ascii.lessThanIgnoreCase(a.name, b.name);
        }
    }.lt);
    return out.items[0..@min(out.items.len, most)];
}

// Tests.

const testing = std.testing;

fn episode(arena: std.mem.Allocator, key: []const u8, season: u16, number: ?u16, fields: []const [2][]const u8, qualities: []const views.QualityJson) !ItemJson {
    var map: std.StringArrayHashMapUnmanaged([]const u8) = .empty;
    for (fields) |f| try map.put(arena, f[0], f[1]);
    return .{ .key = key, .season = season, .number = number, .aired = null, .label = "", .name = "", .fields = .{ .map = map }, .qualities = qualities, .position = 0, .duration = 0, .watched = false, .next = false };
}

test "counts, years, running time, and sizes" {
    var a = std.heap.ArenaAllocator.init(testing.allocator);
    defer a.deinit();
    const ar = a.allocator();
    const hd = [_]views.CopyJson{.{ .url = "", .size = 1_000, .mtime = "", .source = "", .unavailable = false }};
    const sd = [_]views.CopyJson{.{ .url = "", .size = 300, .mtime = "", .source = "", .unavailable = false }};
    const both = [_]views.QualityJson{ .{ .label = "sd", .name = "", .short = "480p", .height = 480, .copies = &sd }, .{ .label = "hd", .name = "", .short = "1080p", .height = 1080, .copies = &hd } };
    const one = [_]views.QualityJson{both[1]};
    const items = [_]ItemJson{
        try episode(ar, "e/s01e01", 1, 1, &.{.{ "duration", "1200000" }}, &both),
        try episode(ar, "e/s01e02/p/1", 1, 2, &.{.{ "duration", "600000" }}, &one),
        try episode(ar, "e/s01e02/p/2", 1, 2, &.{.{ "duration", "600000" }}, &one),
        try episode(ar, "e/s02e01", 2, 1, &.{.{ "duration", "1800000" }}, &one),
        try episode(ar, "e/s02e02", 2, 2, &.{}, &one),
        try episode(ar, "e/s00-pilot", 0, null, &.{}, &one),
    };
    var fields: std.StringArrayHashMapUnmanaged([]const u8) = .empty;
    try fields.put(ar, "released:s01", "2005-03-24");
    try fields.put(ar, "released:s02", "2006-09-21");
    const s = try of(ar, &items, fields, null);
    try testing.expectEqual(2005, s.first_year.?);
    try testing.expectEqual(2006, s.last_year.?);
    try testing.expectEqual(2, s.seasons);
    try testing.expectEqual(1, s.specials);
    try testing.expectEqual(4, s.episodes);
    // 20, 20, and 30 minutes known; the median, 20, for the two unknown.
    try testing.expectEqual(1_200_000, s.typical_ms);
    try testing.expectEqual(1_200_000 * 4 + 1_800_000, s.total_ms);
    try testing.expectEqual(2, s.sizes.len);
    try testing.expectEqualStrings("1080p", s.sizes[0].short);
    try testing.expectEqual(6_000, s.sizes[0].size);
    try testing.expectEqual(5, s.sizes[0].episodes);
    try testing.expectEqual(1, s.sizes[1].episodes);
    try testing.expectEqual(0, s.gaps.len);
}

test "unknown durations, and one season's year from the series" {
    var a = std.heap.ArenaAllocator.init(testing.allocator);
    defer a.deinit();
    const ar = a.allocator();
    const items = [_]ItemJson{try episode(ar, "e/s01e01", 1, 1, &.{}, &.{})};
    var fields: std.StringArrayHashMapUnmanaged([]const u8) = .empty;
    try fields.put(ar, "released", "2019-01-01");
    const s = try of(ar, &items, fields, 2018);
    try testing.expectEqual(0, s.typical_ms);
    try testing.expectEqual(0, s.total_ms);
    try testing.expectEqual(2019, s.first_year.?);
    try testing.expectEqual(2019, s.last_year.?);
    try testing.expectEqual(1, s.seasons);
    try testing.expectEqual(null, (try of(ar, &items, .empty, null)).first_year);
    try testing.expectEqual(2018, (try of(ar, &items, .empty, 2018)).first_year.?);
}

test "gaps: runs, whole seasons, specials and dated seasons aside, capped" {
    var a = std.heap.ArenaAllocator.init(testing.allocator);
    defer a.deinit();
    const ar = a.allocator();
    var items: std.ArrayList(ItemJson) = .empty;
    // Season 1: 1, 2, 4 (3 missing); season 2 none; season 4: 1, 2, 5
    // (3–4 missing); a special; a dated season, its numbers dates.
    for ([_][2]u16{ .{ 1, 1 }, .{ 1, 2 }, .{ 1, 4 }, .{ 3, 1 }, .{ 4, 1 }, .{ 4, 2 }, .{ 4, 5 }, .{ 2024, 312 }, .{ 2024, 401 } }) |e|
        try items.append(ar, try episode(ar, try std.fmt.allocPrint(ar, "e/s{d:0>2}e{d:0>2}", .{ e[0], e[1] }), e[0], e[1], &.{}, &.{}));
    try items.append(ar, try episode(ar, "e/s00-x", 0, null, &.{}, &.{}));
    const s = try of(ar, items.items, .empty, null);
    try testing.expectEqualSlices(Gap, &.{
        .{ .season = 1, .first = 3, .last = 3 },
        .{ .season = 2, .first = null, .last = null },
        .{ .season = 4, .first = 3, .last = 4 },
    }, s.gaps);
    try testing.expectEqual(0, s.more_gaps);
    // Every other number of 30: 15 gaps, 10 shown.
    items.clearRetainingCapacity();
    var n: u16 = 2;
    while (n <= 30) : (n += 2) try items.append(ar, try episode(ar, try std.fmt.allocPrint(ar, "e/s01e{d:0>2}", .{n}), 1, n, &.{}, &.{}));
    const capped = try of(ar, items.items, .empty, null);
    try testing.expectEqual(max_gaps, capped.gaps.len);
    try testing.expectEqual(5, capped.more_gaps);
    try testing.expectEqual(Gap{ .season = 1, .first = 1, .last = 1 }, capped.gaps[0]);
}

test "credits: ranked by episodes, ties by name, cut and capped" {
    var a = std.heap.ArenaAllocator.init(testing.allocator);
    defer a.deinit();
    const ar = a.allocator();
    var items: std.ArrayList(ItemJson) = .empty;
    for (0..4) |i| {
        // Steve in all 4 (twice in one, as its two parts), Pam and Dwight
        // in 3, Toby in 2; Ken directs 3.
        const cast: []const u8 = switch (i) {
            0 => "Steve\nPam\nDwight\nToby",
            1 => "Steve\nPam\nDwight\nToby",
            2 => "Steve\nPam\nDwight",
            else => "Steve",
        };
        try items.append(ar, try episode(ar, try std.fmt.allocPrint(ar, "e/s01e{d:0>2}/p/1", .{i + 1}), 1, @intCast(i + 1), &.{ .{ "cast", cast }, .{ "directors", if (i < 3) "Ken" else "Greg" } }, &.{}));
        if (i == 0) try items.append(ar, try episode(ar, "e/s01e01/p/2", 1, 1, &.{.{ "cast", "Steve" }}, &.{}));
    }
    const s = try of(ar, items.items, .empty, null);
    try testing.expectEqual(3, s.starring.len);
    try testing.expectEqualStrings("Steve", s.starring[0].name);
    try testing.expectEqual(4, s.starring[0].episodes);
    try testing.expectEqualStrings("Dwight", s.starring[1].name);
    try testing.expectEqualStrings("Pam", s.starring[2].name);
    try testing.expectEqual(1, s.directors.len);
    try testing.expectEqualStrings("Ken", s.directors[0].name);
    try testing.expectEqual(0, s.writers.len);
    // Of fewer episodes than the cut, every one; at most the cap.
    const two = try of(ar, items.items[0..2], .empty, null);
    try testing.expectEqual(4, two.starring.len);
    var many: std.ArrayList(u8) = .empty;
    for (0..15) |i| try many.print(ar, "Name {d:0>2}\n", .{i});
    const big = [_]ItemJson{try episode(ar, "e/s01e01", 1, 1, &.{.{ "cast", many.items }}, &.{})};
    const capped = try of(ar, &big, .empty, null);
    try testing.expectEqual(max_starring, capped.starring.len);
    try testing.expectEqualStrings("Name 00", capped.starring[0].name);
}

test "at scale: 30 seasons of 50 episodes" {
    var a = std.heap.ArenaAllocator.init(testing.allocator);
    defer a.deinit();
    const ar = a.allocator();
    const copies = [_]views.CopyJson{.{ .url = "", .size = 1_000_000_000, .mtime = "", .source = "", .unavailable = false }};
    const q = [_]views.QualityJson{.{ .label = "hd", .name = "", .short = "1080p", .height = 1080, .copies = &copies }};
    var items: std.ArrayList(ItemJson) = .empty;
    for (1..31) |s| for (1..51) |e| {
        const cast = try std.fmt.allocPrint(ar, "Lead\nSecond\nGuest {d}-{d}\nGuest {d}-{d}b", .{ s, e, s, e });
        try items.append(ar, try episode(ar, try std.fmt.allocPrint(ar, "e/s{d:0>2}e{d:0>2}", .{ s, e }), @intCast(s), @intCast(e), &.{ .{ "duration", "1320000" }, .{ "cast", cast }, .{ "directors", if (e % 7 == 0) "Ken" else "Paul" } }, &q));
    };
    const start = std.Io.Clock.awake.now(testing.io);
    const s = try of(ar, items.items, .empty, null);
    const took = start.durationTo(std.Io.Clock.awake.now(testing.io));
    std.log.debug("summary of 1,500 episodes: {d} µs", .{@divTrunc(took.nanoseconds, 1000)});
    try testing.expectEqual(1500, s.episodes);
    try testing.expectEqual(2, s.starring.len);
    try testing.expectEqual(1_500_000_000_000, s.sizes[0].size);
    try testing.expectEqualStrings("Paul", s.directors[0].name);
}
