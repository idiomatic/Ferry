//! Video's titles on top of Ferry's library: keys derived from parsed
//! paths, titles and their items, their progress (milliseconds in, watched
//! in the last 5%), and a title's detail, as players read them. Sources and
//! copies are Freight's ([sources.zig](../../../../freight/src/sources.zig)), names
//! Ferry's.

const std = @import("std");
const Fixture = @import("../fixture.zig").Fixture;
const Db = @import("ferry").api.Collection;
const video = @import("video.zig");
const ascii = std.ascii;
const Replica = @import("ferry").testkit.internals.Replica;
const sources_ = @import("freight").sources;
const api_ = @import("ferry").api;
const crawl = @import("freight").crawl;
const naming = @import("naming.zig");
const testkit = @import("ferry").testkit;
/// Freight over a collection, as Cinematheque gives it.
const freightOf = @import("../app/app.zig").freight;
const testing = std.testing;

/// How a source's file is read: the path to parse, less its quality
/// folder, if its quality is a folder's whole name.
pub const Named = struct { path: []const u8, folder: ?[]const u8 };

pub fn named(arena: std.mem.Allocator, layout: video.Layout, rel: []const u8) !Named {
    const whole: Named = .{ .path = rel, .folder = null };
    switch (layout.quality) {
        .path => {
            const file_at = if (std.mem.lastIndexOfScalar(u8, rel, '/')) |s| s + 1 else return whole;
            var scratch: [1024]u8 = undefined;
            // The file's own name first, if it says a resolution: a word
            // such as "Web" alone may be its title's ("Madame Web").
            if (naming.parse(rel[file_at..], &scratch).quality) |q| if (naming.hasResolution(q)) return whole;
            var end = file_at - 1;
            while (true) {
                const start = if (std.mem.lastIndexOfScalar(u8, rel[0..end], '/')) |s| s + 1 else 0;
                const folder = rel[start..end];
                if (naming.namesQuality(folder)) {
                    // A title's folder's quality is its tokens', as the
                    // file's would be (`naming.parse`).
                    if (naming.readsAsTitle(folder)) return whole;
                    return .{ .path = try std.mem.concat(arena, u8, &.{ rel[0..start], rel[end + 1 ..] }), .folder = folder };
                }
                if (start == 0) return whole;
                end = start - 1;
            }
        },
        .named, .unknown => return whole,
    }
}

/// Lowercases ASCII letters, drops apostrophes and periods, turns other
/// ASCII punctuation and spaces into single hyphens, and keeps other bytes
/// (letters with diacritics, other scripts) as they are.
pub fn normalize(arena: std.mem.Allocator, text: []const u8) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    var hyphen = false;
    for (text) |ch| {
        if (ch == '\'' or ch == '.') continue;
        if (ch >= 0x80 or std.ascii.isAlphanumeric(ch)) {
            if (hyphen and out.items.len > 0) try out.append(arena, '-');
            hyphen = false;
            try out.append(arena, std.ascii.toLower(ch));
        } else hyphen = true;
    }
    return out.items;
}

/// The keys a parsed path maps to.
pub const Keys = struct {
    title: []const u8,
    item: []const u8,
};

/// Each folder's series, from the episodes in it or in its season folders,
/// so a special without an episode number can be told from a movie.
pub const SeriesByFolder = std.StringHashMapUnmanaged(struct { title: []const u8, year: ?u16 });

pub fn seriesByFolder(arena: std.mem.Allocator, base: []const u8, layout: video.Layout, entries: []const crawl.Entry) !SeriesByFolder {
    var out: SeriesByFolder = .empty;
    var scratch: [1024]u8 = undefined;
    for (entries) |entry| {
        if (entry.is_dir) continue;
        const rel = (try named(arena, layout, sources_.relativeOrNull(arena, base, entry.url) orelse continue)).path;
        if (!naming.isVideo(rel)) continue;
        const p = naming.parse(rel, &scratch);
        if (p.kind != .episode or p.title.len == 0) continue;
        var dir = std.fs.path.dirname(rel) orelse continue;
        if (naming.isSeasonFolder(std.fs.path.basename(dir))) dir = std.fs.path.dirname(dir) orelse continue;
        const gop = try out.getOrPut(arena, dir);
        if (!gop.found_existing) gop.value_ptr.* = .{ .title = try arena.dupe(u8, p.title), .year = p.year };
    }
    return out;
}

/// Parses a source's file, taking as a series' special (season 0) a
/// "movie" in the series' folder whose title extends the series' (e.g.,
/// "Babylon 5 The Gathering" beside Babylon 5's episodes), or an episode
/// without a number in a "Specials" folder. Strings are the arena's.
pub fn parseFile(arena: std.mem.Allocator, rel: []const u8, series: *const SeriesByFolder) !naming.Parsed {
    var scratch: [1024]u8 = undefined;
    var p = naming.parse(rel, &scratch);
    p.title = try arena.dupe(u8, p.title);
    if (p.quality) |r| p.quality = try arena.dupe(u8, r);
    if (p.edition) |e| p.edition = try arena.dupe(u8, e);
    const dir = std.fs.path.dirname(rel) orelse return p;
    const numberless = p.kind == .episode and p.episode == null and p.date == null and p.season == 0;
    if (!(p.kind == .movie and p.year == null) and !numberless) return p;
    var series_dir = dir;
    if (naming.isSeasonFolder(std.fs.path.basename(dir))) series_dir = std.fs.path.dirname(dir) orelse return p;
    const s = series.get(series_dir) orelse return p;
    // The file's own title, less the series'.
    const own = naming.parse(std.fs.path.basename(rel), &scratch).title;
    const n_own = try normalize(arena, own);
    const n_series = try normalize(arena, s.title);
    if (!std.mem.startsWith(u8, n_own, n_series)) return p;
    const rest = if (ascii.startsWithIgnoreCase(own, s.title)) std.mem.trim(u8, own[s.title.len..], " -:,.") else std.mem.trim(u8, n_own[n_series.len..], "-");
    if (rest.len == 0) return p;
    p.kind = .episode;
    p.title = s.title;
    p.year = s.year;
    p.season = 0;
    p.special = try arena.dupe(u8, rest);
    return p;
}

pub fn keys(arena: std.mem.Allocator, p: naming.Parsed) !Keys {
    const kind: u8 = if (p.kind == .episode) 's' else 'm';
    const year = if (p.year) |y| try std.fmt.allocPrint(arena, "{d}", .{y}) else "-";
    const title = try std.fmt.allocPrint(arena, "t/{c}/{s}/{s}", .{ kind, try normalize(arena, p.title), year });
    var item: std.ArrayList(u8) = .empty;
    try item.appendSlice(arena, title);
    if (p.kind == .episode) {
        if (p.special) |name| {
            try item.print(arena, "/e/s00-{s}", .{try normalize(arena, name)});
        } else if (p.date) |d| {
            // A season a year (see `naming.parse`): `/e/s2024e0312`.
            try item.print(arena, "/e/s{s}e{s}{s}", .{ d[0..4], d[5..7], d[8..10] });
        } else {
            try item.print(arena, "/e/s{d:0>2}e{d:0>2}", .{ p.season orelse 0, p.episode orelse 0 });
            if (p.last_episode) |last| try item.print(arena, "-e{d:0>2}", .{last});
        }
        if (p.edition) |e| try item.print(arena, "/v/{s}", .{try normalize(arena, e)});
    } else {
        try item.print(arena, "/v/{s}", .{if (p.edition) |e| try normalize(arena, e) else "-"});
    }
    if (p.part) |part| try item.print(arena, "/p/{d}", .{part});
    return .{ .title = title, .item = item.items };
}

/// A copy's key, as video files it: its item's key, then `/r/` and its
/// quality (`t/m/alien/1979/v/-/r/1080p`).
pub fn copyKey(arena: std.mem.Allocator, item: []const u8, quality: []const u8) ![]const u8 {
    return std.fmt.allocPrint(arena, "{s}/r/{s}", .{ item, quality });
}

/// A copy's item and quality, from its key: its last `/r/` past its
/// title's key (a quality holds no `/`, though an edition or a title may be
/// `r`); null for one of no quality (an unparsed file's, or an item's), or
/// of no item (`t/m/x/2000/r/1080p`, which another device may write).
pub fn copyOf(key: []const u8) ?struct { item: []const u8, quality: []const u8 } {
    const r = std.mem.lastIndexOf(u8, key, "/r/") orelse return null;
    if (r <= prefixSegments(key, 4) orelse return null) return null;
    return .{ .item = key[0..r], .quality = key[r + "/r/".len ..] };
}

test "a copy's item and quality, whatever its title and edition are named" {
    const film = copyOf("t/m/alien/1979/v/-/r/1080p").?;
    try std.testing.expectEqualStrings("t/m/alien/1979/v/-", film.item);
    try std.testing.expectEqualStrings("1080p", film.quality);
    const edition = copyOf("t/m/x/2000/v/r/r/-").?;
    try std.testing.expectEqualStrings("t/m/x/2000/v/r", edition.item);
    try std.testing.expectEqualStrings("-", edition.quality);
    try std.testing.expect(copyOf("t/m/r/2010/v/-") == null);
    try std.testing.expect(copyOf("u/Hal/Daisy.smp") == null);
}

/// A title's kind, as its key's letter has it (`t/m/...`, `t/s/...`), and
/// as JSON names it (`movie`, `series`).
pub const TitleKind = enum(u8) { movie = 'm', series = 's' };

/// A file's quality label: the folder that says it, if one does; else the
/// source's, if it names one; else what the
/// file's name says (e.g., `2160p-hevc-hdr`); else `-`, unknown.
pub fn qualityOf(arena: std.mem.Allocator, layout: video.Layout, p: naming.Parsed, folder: ?[]const u8) ![]const u8 {
    switch (layout.quality) {
        .path => if (folder) |f| return normalize(arena, f),
        .named => |n| return normalize(arena, n),
        .unknown => {},
    }
    if (p.quality) |r| return normalize(arena, r);
    return "-";
}

pub const Title = struct {
    key: []const u8,
    kind: TitleKind,
    name: []const u8,
    year: ?u16,
    /// Episodes or versions below it.
    items: usize = 0,
    /// Qualities held by at least one source.
    qualities: usize = 0,
    /// Distinct quality labels held.
    labels: std.ArrayList([]const u8) = .empty,
    /// Whether it has a description of its own (a series', not its
    /// episodes'), for search.
    described: bool = false,
};

/// Every title, with counts of its items and held qualities.
pub fn titles(db: *Db, arena: std.mem.Allocator) ![]Title {
    var out: std.ArrayList(Title) = .empty;
    var last_item: []const u8 = "";
    // A page at a time, what's kept copied out, so a large library's
    // fields aren't all held at once.
    var page_arena: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
    defer page_arena.deinit();
    var after: ?[]const u8 = null;
    while (true) {
        _ = page_arena.reset(.retain_capacity);
        const page = try db.scan(page_arena.allocator(), "t/", &.{}, if (after) |a| try page_arena.allocator().dupe(u8, a) else null, 2048);
        for (page.entries) |e| {
            // Its quality, once for all its fields.
            const copy = copyOf(e.key);
            for (e.fields) |f| {
                const key = e.key;
                const title_len = prefixSegments(key, 4) orelse continue;
                if (out.items.len == 0 or !std.mem.eql(u8, out.items[out.items.len - 1].key, key[0..title_len])) {
                    // A kind this build doesn't know (a newer device's) isn't shown.
                    const kind = std.enums.fromInt(TitleKind, key[2]) orelse continue;
                    const tk = try arena.dupe(u8, key[0..title_len]);
                    try out.append(arena, .{ .key = tk, .kind = kind, .name = "", .year = null });
                }
                const t = &out.items[out.items.len - 1];
                const field = f.name;
                const value = f.value;
                if (key.len == title_len) {
                    if (std.mem.eql(u8, field, "name")) t.name = try arena.dupe(u8, value);
                    if (std.mem.eql(u8, field, "year")) t.year = std.fmt.parseInt(u16, value, 10) catch null;
                    if (std.mem.eql(u8, field, "description") and value.len > 0) t.described = true;
                    continue;
                }
                const item_len = prefixSegments(key, 6) orelse key.len;
                if (!std.mem.eql(u8, last_item, key[0..item_len])) {
                    last_item = try arena.dupe(u8, key[0..item_len]);
                    t.items += 1;
                }
                if (sources_.copyIn(field, value) != null) {
                    if (copy) |c| {
                        t.qualities += 1;
                        const label = c.quality;
                        for (t.labels.items) |l| {
                            if (std.mem.eql(u8, l, label)) break;
                        } else try t.labels.append(arena, try arena.dupe(u8, label));
                    }
                }
            }
        }
        after = try arena.dupe(u8, page.next orelse break);
    }
    return out.items;
}

/// The length of `key`'s first `n` slash-separated segments.
/// Where `needle` (as `/r/`) first falls in a title's key or one below it,
/// past the title's own segments, which may hold it too (a film named "R",
/// `t/m/r/2010`).
pub fn pastTitle(key: []const u8, needle: []const u8) ?usize {
    return std.mem.indexOfPos(u8, key, prefixSegments(key, 4) orelse key.len, needle);
}

test "a copy filed right under its title (another device's) is no copy, and its title still reads; a key not a title's is none" {
    try std.testing.expect(copyOf("t/m/a/2000/r/1080p") == null);
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const fx = try Fixture.open(std.testing.io);
    defer fx.close();
    try fx.c.setField("t/m/a/2000", "name", "A");
    try fx.c.setField("t/m/a/2000/r/1080p", "held:abcd", "A (2000).m4v\t1\t2");
    try std.testing.expectEqual(@as(usize, 0), (try detail(fx.c, arena_state.allocator(), "t/m/a/2000")).?.items.items.len);
    // Nor is a key that isn't a title's one.
    try fx.c.setField("t/m/a/2000/v/-/r/1080p", "held:abcd", "A (2000).m4v\t1\t2");
    try std.testing.expectEqual(@as(usize, 1), (try detail(fx.c, arena_state.allocator(), "t/m/a/2000")).?.items.items.len);
    for ([_][]const u8{ "t/m/a/2000/v/-/r", "t/m/a/2000/v", "t/m", "" }) |key| try std.testing.expect(try detail(fx.c, arena_state.allocator(), key) == null);
}

test "a title's own name isn't taken for what's below it" {
    try std.testing.expectEqual(@as(?usize, 14), pastTitle("t/m/r/2010/v/-/r/-", "/r/"));
    try std.testing.expectEqual(@as(?usize, 10), pastTitle("t/s/e/2010/e/s01e02", "/e/"));
    try std.testing.expectEqual(@as(?usize, null), pastTitle("t/m/v/2010", "/v/"));
}

/// Where `key`'s first `n` segments end (a title's key, of 4), if it has
/// that many.
pub fn prefixSegments(key: []const u8, n: usize) ?usize {
    var count: usize = 0;
    for (key, 0..) |ch, i| if (ch == '/') {
        count += 1;
        if (count == n) return i;
    };
    return if (count == n - 1) key.len else null;
}

pub const Copy = struct {
    source: []const u8,
    path: []const u8,
    size: u64,
    mtime: []const u8,
    /// Under an unavailable directory of its source.
    unavailable: bool = false,
};

pub const Quality = struct {
    label: []const u8,
    copies: std.ArrayList(Copy) = .empty,

    /// What a device weighs in it (`weight`), its resolution's lines as
    /// given.
    pub fn weighed(q: Quality, height: ?u16) Weighed {
        var out: Weighed = .{ .height = height, .plays = false, .present = false };
        for (q.copies.items) |c| {
            out.plays = out.plays or playsNatively(c.path);
            out.present = out.present or !c.unavailable;
        }
        return out;
    }
};

/// What a device weighs in a quality to play or download it: its
/// resolution's lines, if said; whether Apple's players play one of its
/// copies (`playsNatively`); and whether one's there (not on a drive
/// unplugged).
pub const Weighed = struct { height: ?u16, plays: bool, present: bool };

/// How a device ranks a quality: the least of at least `smaller` lines,
/// else the least (a phone's download); the most of at most `playing`
/// lines, else the least above (what Play plays on a display of that many,
/// and a download the same).
pub const Rank = union(enum) { smaller: u32, playing: u32 };

/// How much `rule` wants a quality, the most first: one there before one on
/// a drive unplugged, then one Apple's players play, then by its
/// resolution, unknown least. The one ranking of Play's choice
/// (`cq_play_rank`) and of a download's (keep.zig's `pick`).
pub fn weight(rule: Rank, q: Weighed) i64 {
    const tier: i64 = @as(i64, @intFromBool(q.present)) * 2 + @intFromBool(q.plays);
    const h: i64 = q.height orelse return tier * tier_step;
    const score: i64 = switch (rule) {
        .smaller => |n| if (h >= n) 3_000_000 - h else 1_000_000 - h,
        .playing => |n| if (h <= n) 3_000_000 + h else 2_000_000 - h,
    };
    return tier * tier_step + score;
}

/// Above any resolution's score, so a tier outweighs it.
const tier_step = 10_000_000;

/// Whether Apple's players play a file, by its name's extension: MP4, M4V,
/// or MOV, not MKV or ISO.
pub fn playsNatively(path: []const u8) bool {
    const ext = std.fs.path.extension(path);
    for ([_][]const u8{ ".mp4", ".m4v", ".mov" }) |e| if (std.ascii.eqlIgnoreCase(ext, e)) return true;
    return false;
}

pub const Item = struct {
    /// The key below the title's (e.g., `e/s03e17`, `v/directors-cut`).
    key: []const u8,
    qualities: std.ArrayList(Quality) = .empty,
    /// This person's.
    progress: Progress = .{},
    /// Metadata: an episode's `title`, `description`, and `duration`.
    fields: std.StringArrayHashMapUnmanaged([]const u8) = .empty,
};

/// Positions before this aren't kept as progress.
pub const kept_after_ms = 10_000;

pub const Progress = struct {
    position_ms: u64 = 0,
    duration_ms: u64 = 0,
    watched: bool = false,

    /// Takes one of its stored fields, ignoring any other.
    fn read(p: *Progress, field: []const u8, value: []const u8) void {
        if (std.mem.eql(u8, field, "position")) p.position_ms = std.fmt.parseInt(u64, value, 10) catch 0;
        if (std.mem.eql(u8, field, "duration")) p.duration_ms = std.fmt.parseInt(u64, value, 10) catch 0;
        if (std.mem.eql(u8, field, "finished")) p.watched = std.mem.eql(u8, value, "1");
    }
};

/// Records how far this person has played an item (its full key, e.g.,
/// `t/m/alien/1979/v/-`). Reaching the last 5% marks it watched, since end
/// credits aren't known yet; a position in the first 10 seconds isn't kept,
/// clearing any earlier one (but not the watched mark), so the item plays
/// from the start.
pub fn setProgress(db: *Db, item_key: []const u8, position_ms: u64, duration_ms: u64) !void {
    if (position_ms < kept_after_ms)
        return writeProgress(db, item_key, &.{ .{ "position", "" }, .{ "duration", "" } });
    var position_buf: [20]u8 = undefined;
    var duration_buf: [20]u8 = undefined;
    const position = std.fmt.bufPrint(&position_buf, "{d}", .{position_ms}) catch unreachable;
    const duration = std.fmt.bufPrint(&duration_buf, "{d}", .{duration_ms}) catch unreachable;
    if (inLast5(position_ms, duration_ms))
        try writeProgress(db, item_key, &.{ .{ "position", position }, .{ "duration", duration }, .{ "finished", "1" } })
    else
        try writeProgress(db, item_key, &.{ .{ "position", position }, .{ "duration", duration } });
}

/// Whether a position is in an item's last 5%: in 128 bits, as either
/// may be any 64-bit number a caller gives.
fn inLast5(position_ms: u64, duration_ms: u64) bool {
    return duration_ms > 0 and @as(u128, position_ms) * 100 >= @as(u128, duration_ms) * 95;
}

test "the last 5%, for any position and duration" {
    try std.testing.expect(inLast5(95, 100));
    try std.testing.expect(!inLast5(94, 100));
    try std.testing.expect(!inLast5(5, 0));
    const max = std.math.maxInt(u64);
    try std.testing.expect(inLast5(max, max));
    try std.testing.expect(!inLast5(max / 2, max));
    try std.testing.expect(inLast5(max, 1));
}

/// Writes this person's progress fields on an item, as one batch.
fn writeProgress(db: *Db, item_key: []const u8, fields: []const [2][]const u8) !void {
    var writes: [3]@import("ferry").api.Write = undefined;
    for (fields, writes[0..fields.len]) |f, *w| w.* = .{ .key = item_key, .field = f[0], .value = f[1] };
    try db.writePrivateFields(writes[0..fields.len]);
}

/// Marks an item watched, by hand.
pub fn markWatched(db: *Db, item_key: []const u8) !void {
    try writeProgress(db, item_key, &.{.{ "finished", "1" }});
}

/// Marks an item unwatched, emptying where this person stopped too, so it
/// plays from the beginning.
pub fn markUnwatched(db: *Db, item_key: []const u8) !void {
    try writeProgress(db, item_key, &.{ .{ "position", "" }, .{ "duration", "" }, .{ "finished", "0" } });
}

/// Removes this person's progress in an item: its position and watched mark.
pub fn removeProgress(db: *Db, item_key: []const u8) !void {
    try writeProgress(db, item_key, &.{ .{ "position", "" }, .{ "duration", "" }, .{ "finished", "" } });
}

pub const ItemProgress = struct { item: []const u8, progress: Progress };

/// This person's progress, in progress or watched, by full item key, under
/// `title_key` if given.
pub fn progressOf(db: *Db, arena: std.mem.Allocator, title_key: ?[]const u8) ![]ItemProgress {
    var out: std.ArrayList(ItemProgress) = .empty;
    for (try db.scanAllPrivate(arena, title_key orelse "", &.{})) |e| {
        const item = e.key;
        if (title_key) |k| if (item.len <= k.len or item[k.len] != '/') continue;
        try out.append(arena, .{ .item = item, .progress = .{} });
        for (e.fields) |f| out.items[out.items.len - 1].progress.read(f.name, f.value);
    }
    var kept: std.ArrayList(ItemProgress) = .empty;
    for (out.items) |e| if (e.progress.watched or e.progress.position_ms > 0) try kept.append(arena, e);
    return kept.items;
}

/// This person's progress under a title, by item key below the title's.
fn titleProgress(db: *Db, arena: std.mem.Allocator, title_key: []const u8) !std.StringHashMapUnmanaged(Progress) {
    var out: std.StringHashMapUnmanaged(Progress) = .empty;
    for (try db.scanAllPrivate(arena, try std.fmt.allocPrint(arena, "{s}/", .{title_key}), &.{})) |e| {
        const gop = try out.getOrPut(arena, e.key[title_key.len + 1 ..]);
        if (!gop.found_existing) gop.value_ptr.* = .{};
        for (e.fields) |f| gop.value_ptr.read(f.name, f.value);
    }
    return out;
}

pub const Detail = struct {
    key: []const u8,
    name: []const u8 = "",
    year: ?u16 = null,
    items: std.ArrayList(Item) = .empty,
    /// Metadata and covers (see art.zig): `description`, `genre`,
    /// `released`, `network`, `art`, `art:s01`, and so on.
    fields: std.StringArrayHashMapUnmanaged([]const u8) = .empty,
};

/// Everything the library holds about one title; null if there's none, or
/// `key` isn't a title's (as a browser or command line may give).
pub fn detail(db: *Db, arena: std.mem.Allocator, key: []const u8) !?Detail {
    if (prefixSegments(key, 4) != key.len) return null;
    var d: Detail = .{ .key = key };
    var found = false;
    const unavailable = try sources_.UnavailableDirs.load(db, arena);
    var item_fields: std.StringHashMapUnmanaged(std.StringArrayHashMapUnmanaged([]const u8)) = .empty;
    for (try db.scanAll(arena, key, &.{})) |e| for (e.fields) |f| {
        const k = e.key;
        // Its own and those below it, not another's its key begins.
        if (k.len != key.len and k[key.len] != '/') continue;
        found = true;
        const field = f.name;
        const value = f.value;
        if (k.len == key.len) {
            if (std.mem.eql(u8, field, "name")) d.name = try arena.dupe(u8, value) //
            else if (std.mem.eql(u8, field, "year")) d.year = std.fmt.parseInt(u16, value, 10) catch null //
            else if (value.len > 0) try d.fields.put(arena, try arena.dupe(u8, field), try arena.dupe(u8, value));
            continue;
        }
        const c = copyOf(k) orelse {
            if (value.len > 0) {
                const gop = try item_fields.getOrPut(arena, try arena.dupe(u8, k[key.len + 1 ..]));
                if (!gop.found_existing) gop.value_ptr.* = .empty;
                try gop.value_ptr.put(arena, try arena.dupe(u8, field), try arena.dupe(u8, value));
            }
            continue;
        };
        const held = sources_.copyIn(field, value) orelse continue;
        const item_key = c.item[key.len + 1 ..];
        if (d.items.items.len == 0 or !std.mem.eql(u8, d.items.items[d.items.items.len - 1].key, item_key))
            try d.items.append(arena, .{ .key = try arena.dupe(u8, item_key) });
        const item = &d.items.items[d.items.items.len - 1];
        const label = c.quality;
        if (item.qualities.items.len == 0 or !std.mem.eql(u8, item.qualities.items[item.qualities.items.len - 1].label, label))
            try item.qualities.append(arena, .{ .label = try arena.dupe(u8, label) });
        const copy = held.copy;
        const source = held.source;
        try item.qualities.items[item.qualities.items.len - 1].copies.append(arena, .{
            .source = try arena.dupe(u8, source),
            .path = try arena.dupe(u8, copy.path),
            .size = copy.size orelse 0,
            .mtime = try arena.dupe(u8, copy.mtime),
            .unavailable = unavailable.has(source, value),
        });
    };
    if (!found) return null;
    const heads = try titleProgress(db, arena, key);
    for (d.items.items) |*item| {
        if (heads.get(item.key)) |h| item.progress = h;
        if (item_fields.get(item.key)) |f| item.fields = f;
    }
    return d;
}

test "normalize" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    try testing.expectEqualStrings("house-md", try normalize(a, "House, M.D."));
    try testing.expectEqualStrings("house-md", try normalize(a, "House, MD"));
    try testing.expectEqualStrings("oceans-eleven", try normalize(a, "Ocean's Eleven"));
    try testing.expectEqualStrings("amélie", try normalize(a, "Amélie"));
}

test "keys follow parsed identity" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    var scratch: [256]u8 = undefined;
    const movie = try keys(a, naming.parse("Salt (2010) - Director's Cut.m4v", &scratch));
    try testing.expectEqualStrings("t/m/salt/2010", movie.title);
    try testing.expectEqualStrings("t/m/salt/2010/v/directors-cut", movie.item);
    const episode = try keys(a, naming.parse("Friends/Friends 423 The One with Ross's Wedding.m4v", &scratch));
    try testing.expectEqualStrings("t/s/friends/-/e/s04e23", episode.item);
}

test "a numberless file beside a series' episodes is its special, not a movie" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const base = "http://nas/";
    const entries = [_]crawl.Entry{
        .{ .url = "http://nas/Babylon%205/Babylon%205%20101%20Midnight.m4v", .parent = "http://nas/Babylon%205/", .is_dir = false, .size = 1, .mtime = "" },
        .{ .url = "http://nas/Babylon%205/Babylon%205%20The%20Gathering.m4v", .parent = "http://nas/Babylon%205/", .is_dir = false, .size = 1, .mtime = "" },
        .{ .url = "http://nas/Firefly/Season%2001/Firefly%20-%20S01E01.mkv", .parent = "http://nas/Firefly/Season%2001/", .is_dir = false, .size = 1, .mtime = "" },
    };
    const series = try seriesByFolder(arena, base, .{}, &entries);
    const special = try parseFile(arena, "Babylon 5/Babylon 5 The Gathering.m4v", &series);
    try std.testing.expectEqual(naming.Kind.episode, special.kind);
    try std.testing.expectEqualStrings("The Gathering", special.special.?);
    try std.testing.expectEqualStrings("t/s/babylon-5/-/e/s00-the-gathering", (try keys(arena, special)).item);
    const dated = try parseFile(arena, "Kurzgesagt/Kurzgesagt 2024-03-12 [youtube-ab_2019-xyz].mp4", &series);
    try std.testing.expectEqualStrings("t/s/kurzgesagt/-/e/s2024e0312", (try keys(arena, dated)).item);
    const specials_folder = try parseFile(arena, "Firefly/Specials/Firefly Here Is How It Was.mkv", &series);
    try std.testing.expectEqualStrings("Here Is How It Was", specials_folder.special.?);
    // A movie in its own folder stays one.
    const movie = try parseFile(arena, "Movies/Alien (1979)/Alien (1979).mkv", &series);
    try std.testing.expectEqual(naming.Kind.movie, movie.kind);
}

test "state: sources, progress, and members can be listed, set, and removed" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const replica_ = @import("ferry").testkit.internals.replica;
    const fx = try Fixture.open(std.testing.io);
    defer fx.close();
    const r = fx.replica();

    const id = try video.addSource(fx.c, "http://nas.local/Movies/", .{});
    const changed = try video.setQualityFrom(fx.c, arena, "http://nas.local/Movies", .{ .named = "4K HEVC" });
    try std.testing.expectEqualStrings("4K HEVC", video.layoutOf(changed).quality.named);
    try std.testing.expectEqualStrings("4K HEVC", video.layoutOf(try sources_.findSource(freightOf(fx.c), arena, &id)).quality.named);
    // By path, the name goes; a newer device's setting is kept, unapplied.
    _ = try video.setQualityFrom(fx.c, arena, &id, .path);
    try std.testing.expectEqual(video.QualityFrom.path, video.layoutOf(try sources_.findSource(freightOf(fx.c), arena, &id)).quality);
    try r.write(4000, try std.fmt.allocPrint(arena, "sources/{s}", .{&id}), "quality-by", "file");
    try std.testing.expectEqual(video.QualityFrom.unknown, video.layoutOf(try sources_.findSource(freightOf(fx.c), arena, &id)).quality);
    try std.testing.expectEqualStrings("", @import("video.zig").layoutOf(try sources_.findSource(freightOf(fx.c), arena, &id)).skip);

    try setProgress(fx.c, "t/m/network-effect/2020/v/-", 60_000, 6_000_000);
    try markWatched(fx.c, "t/s/worldhoppers/-/e/s01e02");
    try std.testing.expectEqual(@as(usize, 2), (try progressOf(fx.c, arena, null)).len);
    const one = try progressOf(fx.c, arena, "t/m/network-effect/2020");
    try std.testing.expectEqual(@as(usize, 1), one.len);
    try std.testing.expectEqualStrings("t/m/network-effect/2020/v/-", one[0].item);
    try std.testing.expectEqual(@as(u64, 60_000), one[0].progress.position_ms);
    try std.testing.expectEqual(@as(usize, 0), (try progressOf(fx.c, arena, "t/m/network")).len);
    // Back within the first 10 seconds: the progress isn't kept.
    try setProgress(fx.c, "t/m/network-effect/2020/v/-", 9_000, 6_000_000);
    try std.testing.expectEqual(@as(usize, 0), (try progressOf(fx.c, arena, "t/m/network-effect/2020")).len);
    try removeProgress(fx.c, "t/m/network-effect/2020/v/-");
    try std.testing.expectEqual(@as(usize, 1), (try progressOf(fx.c, arena, null)).len);
    // Marked unwatched: where it stopped is forgotten too.
    try setProgress(fx.c, "t/m/network-effect/2020/v/-", 600_000, 6_000_000);
    try markUnwatched(fx.c, "t/m/network-effect/2020/v/-");
    try std.testing.expectEqual(@as(usize, 0), (try progressOf(fx.c, arena, "t/m/network-effect/2020")).len);

    const other = (try replica_.personKeyPair(&testkit.strings, @splat(2))).public_key.toBytes();
    try r.addMember(8000, other);
    try std.testing.expectEqual(@as(usize, 2), (try r.members(arena)).len);
    try r.removeMember(9000, other);
    try std.testing.expectEqual(@as(usize, 1), (try r.members(arena)).len);
}

/// A placeholder's note's most bytes: a line, or an article's address.
const max_note = 1000;

/// A list as video's players read it (Ferry's, its entries read as
/// video's): movies' title keys and seasons' tiles (`<title key>#<season>`),
/// `1` on it, and the placeholders among them, titles not in the library
/// when put on it, `w<TAB>name<TAB>note`.
pub const List = struct {
    id: []const u8,
    name: []const u8,
    owner: []const u8,
    ownerName: []const u8 = "",
    mine: bool = true,
    mode: @import("ferry").api.Mode = .private,
    /// In key order, placeholders' too.
    titles: []const []const u8,
    wanted: []const Wanted = &.{},
};

pub const Wanted = struct {
    key: []const u8,
    name: []const u8,
    note: []const u8,
};

/// This person's lists, then other members' shared ones, each by name, as
/// video's.
pub fn listsOf(db: *Db, arena: std.mem.Allocator) ![]const List {
    const all = try db.lists(arena);
    const out = try arena.alloc(List, all.len);
    for (all, out) |l, *o| {
        var on: std.ArrayList([]const u8) = .empty;
        var wanted: std.ArrayList(Wanted) = .empty;
        for (l.entries) |e| {
            if (std.mem.eql(u8, e.value, "1")) {
                try on.append(arena, e.key);
            } else if (std.mem.startsWith(u8, e.value, "w\t")) {
                var parts = std.mem.splitScalar(u8, e.value[2..], '\t');
                try on.append(arena, e.key);
                try wanted.append(arena, .{ .key = e.key, .name = parts.first(), .note = parts.next() orelse "" });
            }
        }
        o.* = .{ .id = l.id, .name = l.name, .owner = l.owner, .ownerName = l.owner_name orelse "", .mine = l.mine, .mode = l.mode, .titles = on.items, .wanted = wanted.items };
    }
    return out;
}

/// Puts a movie (its title key) or a season (`<title key>#<season>`) on a
/// list, or takes it off.
pub fn setListed(db: *Db, id: []const u8, title: []const u8, on: bool) !void {
    if (title.len == 0 or title.len > 1024 or !std.mem.startsWith(u8, title, "t/")) return error.InvalidArgument;
    try db.setListEntry(id, title, if (on) "1" else "");
}

/// Puts a title not in the library yet on a list, as a placeholder: a
/// movie, or a series' season (the first, unless another's given), by its
/// name and year as its file will have them, so it's there as it arrives;
/// returns its key.
pub fn want(db: *Db, arena: std.mem.Allocator, id: []const u8, w: WantJson) ![]const u8 {
    const k, const value = try wanting(arena, w);
    try db.setListEntry(id, k, value);
    return k;
}

/// A placeholder's key, as its file will be keyed (a movie by its title, a
/// series by season, as players list them), and its value on a list.
fn wanting(arena: std.mem.Allocator, w: WantJson) !struct { []const u8, []const u8 } {
    const n = try api_.checkListName(w.name);
    const normalized = try normalize(arena, n);
    if (normalized.len == 0) return error.InvalidArgument;
    const t = std.mem.trim(u8, w.note, " \t\r\n");
    if (t.len > max_note or !std.unicode.utf8ValidateSlice(t)) return error.InvalidArgument;
    for (t) |c| if (c < 0x20 or c == 0x7f) return error.InvalidArgument;
    const y = if (w.year) |v| try std.fmt.allocPrint(arena, "{d}", .{v}) else "-";
    const title = try std.fmt.allocPrint(arena, "t/{c}/{s}/{s}", .{ @backingInt(w.kind), normalized, y });
    const k = switch (w.kind) {
        .movie => title,
        .series => try std.fmt.allocPrint(arena, "{s}#{d}", .{ title, w.season orelse 1 }),
    };
    return .{ k, try std.fmt.allocPrint(arena, "w\t{s}\t{s}", .{ n, t }) };
}

/// A placeholder's fields, as the command-line app gives them.
pub const WantJson = struct {
    /// `movie` or `series`; any other is refused.
    kind: TitleKind,
    name: []const u8,
    year: ?u16 = null,
    /// A series' season, the first unless given.
    season: ?u16 = null,
    note: []const u8 = "",
};

test "a placeholder is keyed as its file will be, so it's on the list as it arrives" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const fx = try Fixture.open(std.testing.io);
    defer fx.close();
    const movie = try want(fx.c, arena, api_.first_list_id, .{ .kind = .movie, .name = "Dune: Part Three", .year = 2026, .note = "https://example.com/dune" });
    // As the file `Dune Part Three (2026).m4v` will be keyed.
    var scratch: [256]u8 = undefined;
    try std.testing.expectEqualStrings((try keys(arena, @import("naming.zig").parse("Dune Part Three (2026).m4v", &scratch))).title, movie);
    try std.testing.expectEqualStrings("t/s/the-chair/-#1", try want(fx.c, arena, api_.first_list_id, .{ .kind = .series, .name = "The Chair" }));
    const l = (try listsOf(fx.c, arena))[0];
    try std.testing.expectEqual(@as(usize, 2), l.titles.len);
    try std.testing.expectEqual(@as(usize, 2), l.wanted.len);
    try std.testing.expectEqualStrings("Dune: Part Three", l.wanted[0].name);
    try std.testing.expectEqualStrings("https://example.com/dune", l.wanted[0].note);
    // Taken off as any title is.
    try setListed(fx.c, api_.first_list_id, movie, false);
    try std.testing.expectEqual(@as(usize, 1), (try listsOf(fx.c, arena))[0].wanted.len);
    try std.testing.expectError(error.InvalidArgument, want(fx.c, arena, api_.first_list_id, .{ .kind = .movie, .name = "..." }));
    try std.testing.expectError(error.InvalidArgument, want(fx.c, arena, api_.first_list_id, .{ .kind = .movie, .name = "Alien", .year = 1979, .note = "a\nb" }));
}

test "a placeholder's kind is one the library knows, or refused" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const series = try std.json.parseFromSliceLeaky(WantJson, arena, "{\"kind\":\"series\",\"name\":\"The Chair\"}", .{});
    try std.testing.expectEqual(TitleKind.series, series.kind);
    try std.testing.expectError(error.InvalidEnumTag, std.json.parseFromSliceLeaky(WantJson, arena, "{\"kind\":\"album\",\"name\":\"Kid A\"}", .{}));
}

test "fuzz: any key (another device's) splits within it, and any name normalizes to a key's segment" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    try std.testing.fuzz({}, fuzzKey, .{ .corpus = try @import("../fuzz.zig").seeds(arena_state.allocator(), &.{ "t/m/alien/1979/v/-/r/1080p", "t/m/x/2000/v/r/r/-", "t/m/r/2010/v/-", "u/Hal/Daisy.smp", "t/s/firefly/-/e/s01e01", "Amélie (2001) - Director's Cut" }) });
}

fn fuzzKey(_: void, smith: *std.testing.Smith) !void {
    var buf: [1024]u8 = undefined;
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const key = @import("../fuzz.zig").bytes(smith, &buf);
    if (copyOf(key)) |c| {
        // An item below its title, as callers take what follows the title.
        try std.testing.expect(prefixSegments(c.item, 4).? < c.item.len);
        try std.testing.expect(c.item.len + "/r/".len + c.quality.len == key.len);
        try std.testing.expect(std.mem.indexOf(u8, c.quality, "/r/") == null);
    }
    for (0..8) |n| if (prefixSegments(key, n + 1)) |at| try std.testing.expect(at <= key.len);
    if (pastTitle(key, "/r/")) |at| try std.testing.expect(at < key.len);
    const n = try normalize(arena_state.allocator(), key);
    try std.testing.expect(std.mem.indexOfScalar(u8, n, '/') == null);
    try std.testing.expectEqualStrings(n, try normalize(arena_state.allocator(), n));
}
