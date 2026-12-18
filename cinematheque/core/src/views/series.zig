//! A series' whole, as its page ends with it, the TV app's show page's
//! Information and Cast & Crew: the years its seasons span, its counts,
//! its running time, its size in each quality, the episodes its numbers
//! skip, and who's credited most. Computed once with its detail (`title`),
//! from the items that already holds, so no player counts them its own way;
//! and each season's alike (`ofSeason`), as its own page ends.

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
    /// Its episodes' (specials too) median length, and the known ones'
    /// in all, in milliseconds; 0 if none's known; and how many are
    /// known (`timed`), as describing reads about one file a season.
    typical_ms: u64,
    total_ms: u64,
    timed: u32,
    /// Episodes (specials too) crediting anyone (cast, directors, or
    /// writers), so a player says what its counts were counted from.
    credited: u32,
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
    var out: Summary = .{ .first_year = null, .last_year = null, .seasons = 0, .specials = 0, .episodes = 0, .typical_ms = 0, .total_ms = 0, .timed = 0, .credited = 0, .sizes = &.{}, .gaps = &.{}, .more_gaps = 0, .starring = &.{}, .directors = &.{}, .writers = &.{} };
    // Numbered seasons' numbers, for years and gaps.
    var seasons: std.AutoArrayHashMapUnmanaged(u16, std.ArrayList(u16)) = .empty;
    var lengths: std.ArrayList(u64) = .empty;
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
        if (length > 0) try lengths.append(arena, length);
        if (credits(list.items)) out.credited += 1;
    }
    out.seasons = @intCast(seasons.count());
    if (lengths.items.len > 0) {
        std.mem.sort(u64, lengths.items, {}, std.sort.asc(u64));
        const n = lengths.items.len;
        out.typical_ms = if (n % 2 == 1) lengths.items[n / 2] else (lengths.items[n / 2 - 1] + lengths.items[n / 2]) / 2;
        for (lengths.items) |l| out.total_ms += l;
        out.timed = @intCast(n);
    }
    try years(&out, seasons.keys(), fields, year);
    out.sizes = try sizes(arena, episodes.values());
    try gaps(arena, &out, &seasons);
    out.starring = try ranked(arena, episodes.values(), "cast", max_starring);
    out.directors = try ranked(arena, episodes.values(), "directors", max_crew);
    out.writers = try ranked(arena, episodes.values(), "screenwriters", max_crew);
    return out;
}

/// One season's (0, its specials), summed as `of` sums a series, from
/// its items alone: its year its `released:sNN`, else the series'; its
/// gaps within it.
pub fn ofSeason(arena: std.mem.Allocator, items: []const ItemJson, fields: std.StringArrayHashMapUnmanaged([]const u8), year: ?u16, season: u16) !Summary {
    var own: std.ArrayList(ItemJson) = .empty;
    for (items) |it| if (it.season == season) try own.append(arena, it);
    return of(arena, own.items, fields, year);
}

/// An item's episode's key: `e/s03e17/p/1` as `e/s03e17`.
fn episodeKey(key: []const u8) []const u8 {
    const slash = std.mem.indexOfScalarPos(u8, key, 2, '/') orelse key.len;
    return key[0..slash];
}

/// Whether any of an episode's items credits anyone.
fn credits(items: []const *const ItemJson) bool {
    for (items) |it| for (crew) |field| {
        if (std.mem.trim(u8, it.fields.map.get(field) orelse "", " \t\r\n").len > 0) return true;
    };
    return false;
}

const crew = [_][]const u8{ "cast", "directors", "screenwriters" };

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
/// most first, at most `most`; ties by billing, a name's best (lowest)
/// place in any file crediting it, so the files' leads come first; then
/// as first credited.
fn ranked(arena: std.mem.Allocator, episodes: []const std.ArrayList(*const ItemJson), field: []const u8, most: usize) ![]const Credited {
    const Ranked = struct { name: []const u8, episodes: u32, billed: usize };
    var by: std.StringArrayHashMapUnmanaged(Ranked) = .empty;
    for (episodes) |list| {
        var seen: std.StringHashMapUnmanaged(void) = .empty;
        for (list.items) |it| {
            var names = std.mem.splitScalar(u8, it.fields.map.get(field) orelse continue, '\n');
            var place: usize = 0;
            while (names.next()) |raw| {
                const name = std.mem.trim(u8, raw, " \t\r");
                if (name.len == 0) continue;
                defer place += 1;
                const entry = try by.getOrPut(arena, name);
                if (!entry.found_existing) entry.value_ptr.* = .{ .name = name, .episodes = 0, .billed = place };
                entry.value_ptr.billed = @min(entry.value_ptr.billed, place);
                if (!(try seen.getOrPut(arena, name)).found_existing) entry.value_ptr.episodes += 1;
            }
        }
    }
    // Stable, so equal billing keeps first-credited order.
    const all = try arena.dupe(Ranked, by.values());
    std.mem.sort(Ranked, all, {}, struct {
        fn lt(_: void, a: Ranked, b: Ranked) bool {
            if (a.episodes != b.episodes) return a.episodes > b.episodes;
            return a.billed < b.billed;
        }
    }.lt);
    const out = try arena.alloc(Credited, @min(all.len, most));
    for (out, all[0..out.len]) |*o, r| o.* = .{ .name = r.name, .episodes = r.episodes };
    return out;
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
    // 20, 20, and 30 minutes known, of 5: the median, 20; the known
    // ones' total, none guessed.
    try testing.expectEqual(1_200_000, s.typical_ms);
    try testing.expectEqual(1_200_000 * 2 + 1_800_000, s.total_ms);
    try testing.expectEqual(3, s.timed);
    try testing.expectEqual(0, s.credited);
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
    try testing.expectEqual(0, s.timed);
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

test "a season's own: its year, counts, and gaps within it; specials" {
    var a = std.heap.ArenaAllocator.init(testing.allocator);
    defer a.deinit();
    const ar = a.allocator();
    var items: std.ArrayList(ItemJson) = .empty;
    // Season 1: 1, 2, 5; season 3: 2 (season 2 and 3's 1 missing); a special.
    for ([_][2]u16{ .{ 1, 1 }, .{ 1, 2 }, .{ 1, 5 }, .{ 3, 2 } }) |e|
        try items.append(ar, try episode(ar, try std.fmt.allocPrint(ar, "e/s{d:0>2}e{d:0>2}", .{ e[0], e[1] }), e[0], e[1], &.{.{ "cast", if (e[0] == 1) "Ann" else "Bo" }}, &.{}));
    try items.append(ar, try episode(ar, "e/s00-x", 0, null, &.{}, &.{}));
    var fields: std.StringArrayHashMapUnmanaged([]const u8) = .empty;
    try fields.put(ar, "released", "2010-01-01");
    try fields.put(ar, "released:s03", "2014-05-01");
    const one = try ofSeason(ar, items.items, fields, null, 1);
    try testing.expectEqual(3, one.episodes);
    // All three credited; of the series' five, four (not the special).
    try testing.expectEqual(3, one.credited);
    try testing.expectEqual(4, (try of(ar, items.items, fields, null)).credited);
    try testing.expectEqual(0, one.specials);
    // No released:s01: the series'.
    try testing.expectEqual(2010, one.first_year.?);
    try testing.expectEqual(2010, one.last_year.?);
    try testing.expectEqualSlices(Gap, &.{.{ .season = 1, .first = 3, .last = 4 }}, one.gaps);
    try testing.expectEqual(1, one.starring.len);
    try testing.expectEqualStrings("Ann", one.starring[0].name);
    // Season 3's gap is its own 1, not season 2.
    const three = try ofSeason(ar, items.items, fields, null, 3);
    try testing.expectEqual(2014, three.first_year.?);
    try testing.expectEqualSlices(Gap, &.{.{ .season = 3, .first = 1, .last = 1 }}, three.gaps);
    try testing.expectEqualStrings("Bo", three.starring[0].name);
    const specials = try ofSeason(ar, items.items, fields, null, 0);
    try testing.expectEqual(1, specials.specials);
    try testing.expectEqual(0, specials.episodes);
    try testing.expectEqual(0, specials.gaps.len);
    // A one-season series: its season's summary is the series'.
    const only = items.items[0..3];
    const whole = try of(ar, only, fields, null);
    const season = try ofSeason(ar, only, fields, null, 1);
    try testing.expectEqual(whole.episodes, season.episodes);
    try testing.expectEqualSlices(Gap, whole.gaps, season.gaps);
    try testing.expectEqual(whole.first_year, season.first_year);
}

test "credits: ranked by episodes, ties by billing, none cut, capped" {
    var a = std.heap.ArenaAllocator.init(testing.allocator);
    defer a.deinit();
    const ar = a.allocator();
    var items: std.ArrayList(ItemJson) = .empty;
    for (0..4) |i| {
        // Steve in all 4 (twice in one, as its two parts), Dwight and Pam
        // in 3 (each billed second at best), Toby in 2, Jan in 1; Ken
        // directs 3.
        const cast: []const u8 = switch (i) {
            0 => "Steve\nDwight\nPam\nToby",
            1 => "Steve\nPam\nDwight\nToby\nJan",
            2 => "Steve\nDwight\nPam",
            else => "Steve",
        };
        try items.append(ar, try episode(ar, try std.fmt.allocPrint(ar, "e/s01e{d:0>2}/p/1", .{i + 1}), 1, @intCast(i + 1), &.{ .{ "cast", cast }, .{ "directors", if (i < 3) "Ken" else "Greg" } }, &.{}));
        if (i == 0) try items.append(ar, try episode(ar, "e/s01e01/p/2", 1, 1, &.{.{ "cast", "Steve" }}, &.{}));
    }
    const s = try of(ar, items.items, .empty, null);
    // Every episode credits someone.
    try testing.expectEqual(4, s.credited);
    // Each name, however few its episodes; Dwight before Pam, billed
    // alike, as credited first.
    const names = [_][]const u8{ "Steve", "Dwight", "Pam", "Toby", "Jan" };
    const counts = [_]u32{ 4, 3, 3, 2, 1 };
    try testing.expectEqual(names.len, s.starring.len);
    for (names, counts, s.starring) |n, c, got| {
        try testing.expectEqualStrings(n, got.name);
        try testing.expectEqual(c, got.episodes);
    }
    try testing.expectEqual(2, s.directors.len);
    try testing.expectEqualStrings("Ken", s.directors[0].name);
    try testing.expectEqualStrings("Greg", s.directors[1].name);
    try testing.expectEqual(0, s.writers.len);
    // Billing decides a tie, not the alphabet: Zoe billed before Al.
    const billed = [_]ItemJson{
        try episode(ar, "e/s01e01", 1, 1, &.{.{ "cast", "Zoe\nAl" }}, &.{}),
        try episode(ar, "e/s01e02", 1, 2, &.{.{ "cast", "Al\nZoe" }}, &.{}),
        try episode(ar, "e/s01e03", 1, 3, &.{.{ "cast", "Bo\nZoe\nAl" }}, &.{}),
    };
    const tie = try of(ar, &billed, .empty, null);
    try testing.expectEqualStrings("Zoe", tie.starring[0].name);
    try testing.expectEqualStrings("Al", tie.starring[1].name);
    try testing.expectEqualStrings("Bo", tie.starring[2].name);
    // One credited episode of many: its names, in its order, at most the
    // caps.
    var many: std.ArrayList(u8) = .empty;
    for (0..15) |i| try many.print(ar, "Name {d:0>2}\n", .{14 - i});
    var staff: std.ArrayList(u8) = .empty;
    for (0..7) |i| try staff.print(ar, "Crew {d}\n", .{6 - i});
    var one: std.ArrayList(ItemJson) = .empty;
    try one.append(ar, try episode(ar, "e/s01e01", 1, 1, &.{ .{ "cast", many.items }, .{ "directors", staff.items }, .{ "screenwriters", staff.items } }, &.{}));
    for (2..25) |n| try one.append(ar, try episode(ar, try std.fmt.allocPrint(ar, "e/s01e{d:0>2}", .{n}), 1, @intCast(n), &.{}, &.{}));
    const capped = try of(ar, one.items, .empty, null);
    try testing.expectEqual(1, capped.credited);
    try testing.expectEqual(max_starring, capped.starring.len);
    try testing.expectEqualStrings("Name 14", capped.starring[0].name);
    try testing.expectEqualStrings("Name 05", capped.starring[9].name);
    try testing.expectEqual(max_crew, capped.directors.len);
    try testing.expectEqual(max_crew, capped.writers.len);
    try testing.expectEqualStrings("Crew 6", capped.writers[0].name);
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
    // And each of its 30 seasons', as a detail read sums them too.
    const seasons_start = std.Io.Clock.awake.now(testing.io);
    for (1..31) |n| try testing.expectEqual(50, (try ofSeason(ar, items.items, .empty, null, @intCast(n))).episodes);
    const seasons_took = seasons_start.durationTo(std.Io.Clock.awake.now(testing.io));
    std.log.debug("30 seasons' summaries: {d} µs", .{@divTrunc(seasons_took.nanoseconds, 1000)});
    try testing.expectEqual(1500, s.episodes);
    // Lead and Second, then guests of one episode each, to the cap.
    try testing.expectEqual(max_starring, s.starring.len);
    try testing.expectEqualStrings("Lead", s.starring[0].name);
    try testing.expectEqualStrings("Guest 1-1", s.starring[2].name);
    try testing.expectEqual(1_500_000_000_000, s.sizes[0].size);
    try testing.expectEqualStrings("Paul", s.directors[0].name);
}
