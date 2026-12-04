//! Video, Cinematheque's content type: what's video's of a crawl, as Ferry
//! leaves it to its app ([Ferry's CONTRACT.md](../../../../ferry/CONTRACT.md)):
//! the files it takes, parsing a listing to its items' copies and fields,
//! and its qualities' order, by the parsing, keys, and qualities in
//! [naming.zig](naming.zig), unchanged. Ferry's Freight lists a source
//! and files the copies video names (`crawl.listSource`,
//! `sources_.fileCopies`, [sources.zig](../../../../freight/src/sources.zig)).

const std = @import("std");
const Db = @import("ferry").api.Collection;
const Io = std.Io;
const crawl = @import("freight").crawl;
const sources_ = @import("freight").sources;
const titles = @import("titles.zig");
const naming = @import("naming.zig");
/// Freight over a collection, as Cinematheque gives it.
const freightOf = @import("../app/app.zig").freight;

/// The key prefixes only video writes (`app.video_prefixes`).
pub const prefixes = @import("../app/app.zig").video_prefixes;

/// Extensions taken, lowercase, without the dot.
pub const extensions = [_][]const u8{ "mkv", "mp4", "m4v", "avi", "mov", "ts", "m2ts", "iso", "wmv", "webm", "mpg" };

/// Whether a file's name has a video's extension, without case: a hidden
/// file (`._Movie.m4v`, the AppleDouble a Mac leaves on a NAS) never does.
pub fn takes(path: []const u8) bool {
    const name = path[if (std.mem.lastIndexOfScalar(u8, path, '/')) |s| s + 1 else 0..];
    if (name.len == 0 or name[0] == '.') return false;
    const dot = std.mem.lastIndexOfScalar(u8, name, '.') orelse return false;
    for (extensions) |e| if (std.ascii.eqlIgnoreCase(e, name[dot + 1 ..])) return true;
    return false;
}

/// One write of a field where it's unset.
pub const Default = struct {
    key: []const u8,
    field: []const u8,
    value: []const u8,
};

/// What parsing a source's file gives.
pub const Parsed = union(enum) {
    /// One of video's items: its key, the quality its copy is filed under,
    /// the title it's grouped under (stamped `added` when first seen), and
    /// fields to write where unset (a title's name and year).
    item: struct {
        key: []const u8,
        title: []const u8,
        quality: []const u8,
        defaults: []const Default,
    },
    /// Video's, but not understood: kept under this key, of `u/`.
    unparsed: []const u8,
    /// Taken by extension, but not an item (an extra, a sample).
    ignored,
};

/// How video reads a source's files: where their quality comes from, and
/// the names its crawls skip, both video's settings on the source.
pub const Layout = struct {
    /// Where its files' quality comes from: by default, the nearest of the
    /// file's name and its folders that says one.
    quality: QualityFrom = .path,
    /// Names starting with this are skipped (e.g., housekeeping folders), or
    /// none if empty, as by default: a prefix skips titles that start with
    /// it too, so no default suits every library. Stored as the source's
    /// `skip`.
    skip: []const u8 = "",
};

/// Where a source's files' quality comes from: video's settings on the
/// source, its `quality-by` (`path`, or empty for a name) and `rendition`
/// (the name), which the core keeps unread.
pub const QualityFrom = union(enum) {
    /// The nearest that says one, of the file's name and its folders up to
    /// the source (`D/C/B/A.m4v`: A, then B, C, D): the name by its tokens,
    /// canonically (`2160p hevc hdr`); a folder by its whole name
    /// (`HQ 1080p30 Surround`, `1080p`), which isn't read as part of the
    /// file's, unless it reads as a title's (`30 Rock (2006) 1080p`), which
    /// gives its tokens alone. The name counts only if it says a resolution,
    /// as a word such as "Web" may be its title's. The default.
    path,
    /// One name for every file (e.g., a HandBrake preset's).
    named: []const u8,
    /// A `quality-by` a newer device wrote, which this one can't apply (as
    /// reading the files' own, to come), so it doesn't crawl the source
    /// rather than record its copies under other qualities.
    unknown,

    /// As stored: its `quality-by` and `rendition`.
    fn fromFields(by: []const u8, rendition: []const u8) QualityFrom {
        if (std.mem.eql(u8, by, "path")) return .path;
        if (by.len > 0) return .unknown;
        return if (rendition.len > 0) .{ .named = rendition } else .path;
    }

    /// Its `quality-by` and `rendition` settings, to store.
    pub fn fields(q: QualityFrom) ?[2]sources_.Setting {
        return switch (q) {
            .path => .{ .{ .name = "quality-by", .value = "path" }, .{ .name = "rendition", .value = "" } },
            .named => |n| .{ .{ .name = "quality-by", .value = "" }, .{ .name = "rendition", .value = n } },
            .unknown => null,
        };
    }
};

fn setting(source: sources_.Source, name: []const u8) []const u8 {
    for (source.settings) |f| if (std.mem.eql(u8, f.name, name)) return f.value;
    return "";
}

/// How video reads `source`'s files, from its settings.
pub fn layoutOf(source: sources_.Source) Layout {
    return .{ .quality = .fromFields(setting(source, "quality-by"), setting(source, "rendition")), .skip = setting(source, "skip") };
}

/// Whether a path's names skip it: any of its segments starting with
/// `skip`.
pub fn skipped(rel: []const u8, skip: []const u8) bool {
    if (skip.len == 0) return false;
    var segments = std.mem.splitScalar(u8, rel, '/');
    while (segments.next()) |s| if (std.mem.startsWith(u8, s, skip)) return true;
    return false;
}

/// Sets the prefix of names a source's crawls skip, applied at the next.
pub fn setSkip(db: *Db, arena: std.mem.Allocator, which: []const u8, skip: []const u8) !sources_.Source {
    return sources_.setSourceSettings(freightOf(db), arena, which, &.{.{ .name = "skip", .value = skip }});
}

/// Adds a source, as `layout` reads its files.
pub fn addSource(db: *Db, target: []const u8, layout: Layout) ![16]u8 {
    const quality = layout.quality.fields() orelse return error.InvalidArgument;
    var arena_state = std.heap.ArenaAllocator.init(db.suite.gpa);
    defer arena_state.deinit();
    // `quality-by` only if set, as it always was; then the prefix to skip.
    const given: [3]sources_.Setting = .{ quality[0], quality[1], .{ .name = "skip", .value = layout.skip } };
    return sources_.addSource(freightOf(db), arena_state.allocator(), target, if (quality[0].value.len > 0) &given else given[1..]);
}

/// Sets where a source's files' quality comes from. Copies move to their
/// new qualities at the next crawl.
pub fn setQualityFrom(db: *Db, arena: std.mem.Allocator, which: []const u8, quality: QualityFrom) !sources_.Source {
    const stored = quality.fields() orelse return error.InvalidArgument;
    return sources_.setSourceSettings(freightOf(db), arena, which, &stored);
}

/// A source's settings for video, as `parse` takes them: where its files'
/// quality comes from (`QualityFrom`), as bytes the core keeps unread.
pub fn settings(arena: std.mem.Allocator, from: QualityFrom) ![]const u8 {
    return switch (from) {
        .path => "path",
        .named => |n| std.mem.concat(arena, u8, &.{ "named:", n }),
        .unknown => "unknown",
    };
}

fn qualityFrom(bytes: []const u8) QualityFrom {
    if (std.mem.eql(u8, bytes, "path") or bytes.len == 0) return .path;
    if (std.mem.startsWith(u8, bytes, "named:")) return .{ .named = bytes["named:".len..] };
    return .unknown;
}

/// A source's files, relative to it, each parsed, its series found among its
/// neighbors (`titles.SeriesByFolder`), so a listing is parsed whole.
pub fn parse(arena: std.mem.Allocator, source_settings: []const u8, paths: []const []const u8) ![]const Parsed {
    const layout: Layout = .{ .quality = qualityFrom(source_settings) };
    const named = try arena.alloc(titles.Named, paths.len);
    for (paths, named) |rel, *n| n.* = try titles.named(arena, layout, rel);
    var series: titles.SeriesByFolder = .empty;
    var scratch: [1024]u8 = undefined;
    for (named) |n| {
        if (!naming.isVideo(n.path)) continue;
        const p = naming.parse(n.path, &scratch);
        if (p.kind != .episode or p.title.len == 0) continue;
        var dir = std.fs.path.dirname(n.path) orelse continue;
        if (naming.isSeasonFolder(std.fs.path.basename(dir))) dir = std.fs.path.dirname(dir) orelse continue;
        const gop = try series.getOrPut(arena, dir);
        if (!gop.found_existing) gop.value_ptr.* = .{ .title = try arena.dupe(u8, p.title), .year = p.year };
    }
    const out = try arena.alloc(Parsed, paths.len);
    for (paths, named, out) |rel, n, *o| {
        const p = try titles.parseFile(arena, n.path, &series);
        if (p.kind == .extra) {
            o.* = .ignored;
            continue;
        }
        if (p.title.len == 0 or (p.kind == .episode and p.episode == null and p.date == null and p.special == null)) {
            o.* = .{ .unparsed = try std.fmt.allocPrint(arena, "u/{s}", .{try titles.normalize(arena, rel)}) };
            continue;
        }
        const k = try titles.keys(arena, p);
        var defaults: std.ArrayList(Default) = .empty;
        try defaults.append(arena, .{ .key = k.title, .field = "name", .value = p.title });
        if (p.year) |y| try defaults.append(arena, .{ .key = k.title, .field = "year", .value = try std.fmt.allocPrint(arena, "{d}", .{y}) });
        if (p.kind == .episode) {
            if (p.season) |s| try defaults.append(arena, .{ .key = k.item, .field = "season", .value = try std.fmt.allocPrint(arena, "{d}", .{s}) });
            if (p.episode) |e| try defaults.append(arena, .{ .key = k.item, .field = "episode", .value = try std.fmt.allocPrint(arena, "{d}", .{e}) });
            if (p.special) |name| try defaults.append(arena, .{ .key = k.item, .field = "title", .value = name });
        }
        if (p.edition) |e| try defaults.append(arena, .{ .key = k.item, .field = "edition", .value = e });
        o.* = .{ .item = .{
            .key = k.item,
            .title = k.title,
            .quality = try titles.qualityOf(arena, layout, p, n.folder),
            .defaults = defaults.items,
        } };
    }
    return out;
}

/// A quality's rank, its height in lines (`2160p`, or `4K`), else null, by
/// which downloads take the nearest lower, else higher, quality.
pub fn rankQuality(quality: []const u8) ?u32 {
    return if (height(quality, quality)) |h| h else null;
}

/// A quality's resolution's lines, from its label or name ("1080p",
/// "2160p", "4K"), if either says.
pub fn height(label: []const u8, name: []const u8) ?u16 {
    for ([_][]const u8{ label, name }) |text| {
        var i: usize = 0;
        while (i < text.len) : (i += 1) {
            var j = i;
            while (j < text.len and std.ascii.isDigit(text[j])) j += 1;
            if (j - i >= 3 and j - i <= 4 and j < text.len and (text[j] == 'p' or text[j] == 'P') and (i == 0 or !std.ascii.isDigit(text[i - 1])))
                return std.fmt.parseInt(u16, text[i..j], 10) catch null;
            if (j > i) i = j;
        }
        if (std.ascii.findIgnoreCase(text, "4k") != null) return 2160;
    }
    return null;
}

pub const IngestStats = struct {
    files: usize = 0,
    skipped: usize = 0,
    unparsed: usize = 0,
    extras: usize = 0,
    titles_added: usize = 0,
    copies_added: usize = 0,
    copies_changed: usize = 0,
    copies_removed: usize = 0,
    /// Files whose quality another file of the same source already
    /// had.
    duplicates: usize = 0,
    /// Directories that held files and list none now, their copies kept.
    unavailable: usize = 0,
    duplicate_example: ?[]const u8 = null,
};

/// Whether `key` holds `field`, even emptied.
fn held(db: *Db, arena: std.mem.Allocator, key: []const u8, field: []const u8) !bool {
    _ = db.writer(arena, key, field) catch |err| switch (err) {
        error.NoSuchKey => return false,
        else => |e| return e,
    };
    return true;
}

/// Files a crawl of `source` (`entries`): its videos parsed, their titles'
/// and items' fields written where unset, then their copies filed.
pub fn ingest(db: *Db, arena: std.mem.Allocator, source: Source, entries: []const crawl.Entry) !IngestStats {
    const listed = try crawl.listing(arena, source.at() orelse return error.DeviceAway, entries);
    var stats: IngestStats = .{ .files = listed.files.len };
    const skip = layoutOf(source).skip;
    var paths: std.ArrayList([]const u8) = .empty;
    for (listed.files) |f| {
        if (takes(f.path) and !skipped(f.path, skip)) try paths.append(arena, f.path) else stats.skipped += 1;
    }
    const parsed = try parse(arena, try settings(arena, layoutOf(source).quality), paths.items);
    var records: std.ArrayList(sources_.CopyRecord) = .empty;
    var seen_titles: std.StringArrayHashMapUnmanaged(void) = .empty;
    var defaults: std.ArrayList(Default) = .empty;
    for (parsed, paths.items) |p, path| switch (p) {
        .ignored => stats.extras += 1,
        .unparsed => |key| {
            stats.unparsed += 1;
            try records.append(arena, .{ .path = path, .key = key });
        },
        .item => |item| {
            try records.append(arena, .{ .path = path, .key = try titles.copyKey(arena, item.key, item.quality) });
            try seen_titles.put(arena, item.title, {});
            try defaults.appendSlice(arena, item.defaults);
        },
    };

    // Fields set once: held already, if cleared since, they stay so.
    var writes: std.ArrayList(@import("ferry").api.Write) = .empty;
    const now_ms = db.now();
    for (seen_titles.keys()) |key| {
        if (try held(db, arena, key, "name")) continue;
        stats.titles_added += 1;
        // When it came, for Date Added; a source's first crawl finds what
        // was there all along, so its titles go by their files' times.
        if (source.crawled_ms > 0) try writes.append(arena, .{ .key = key, .field = "added", .value = try std.fmt.allocPrint(arena, "{d}", .{now_ms}) });
    }
    var written: std.StringHashMapUnmanaged(void) = .empty;
    for (defaults.items) |d| {
        const gop = try written.getOrPut(arena, try std.mem.concat(arena, u8, &.{ d.key, "\x00", d.field }));
        if (gop.found_existing or try held(db, arena, d.key, d.field)) continue;
        try writes.append(arena, .{ .key = d.key, .field = d.field, .value = d.value });
    }
    try db.writeAll(writes.items);

    const filed = try sources_.fileCopies(db, arena, source, listed, records.items);
    stats.copies_added = filed.added;
    stats.copies_changed = filed.changed;
    stats.copies_removed = filed.removed;
    stats.duplicates = filed.duplicates;
    stats.duplicate_example = filed.duplicate_example;
    stats.unavailable = filed.unavailable;
    return stats;
}

const Source = sources_.Source;

pub const CrawlStats = struct {
    crawl: crawl.Result,
    ingest: IngestStats,
    /// What the crawl found, for describing (see `art.plan`).
    entries: []const crawl.Entry,
    crawl_ms: i64,
    total_ms: i64,
};

/// Crawls a source (`crawl.listSource`) and files what it found. Describing
/// it is separate (see `art.plan` and `art.run`), so its titles show before
/// their covers.
pub fn crawlSource(db: *Db, io: Io, arena: std.mem.Allocator, client: *std.http.Client, source: Source, workers: usize) !CrawlStats {
    try crawlable(db, arena, source);
    const start = Io.Timestamp.now(io, .awake);
    return withFiled(db, io, arena, source, start, try crawl.listSource(db, io, arena, client, source, workers));
}

/// As `crawlSource`, every directory listed afresh (`crawl.listSourceAfresh`).
pub fn crawlSourceAfresh(db: *Db, io: Io, arena: std.mem.Allocator, client: *std.http.Client, source: Source, workers: usize) !CrawlStats {
    try crawlable(db, arena, source);
    const start = Io.Timestamp.now(io, .awake);
    return withFiled(db, io, arena, source, start, try crawl.listSourceAfresh(db, io, arena, client, source, workers));
}

/// Whether a crawl's error is video's declining it (`crawlable`'s
/// `UnknownQualitySetting`), not a failure.
pub fn declined(err: anyerror) bool {
    return err == error.UnknownQualitySetting;
}

/// `UnknownQualitySetting` for a source whose quality a newer device set,
/// which this one can't apply, so it isn't crawled: noted as its last crawl
/// here, declined (Freight's `declineSource`), for Sources to say why.
fn crawlable(db: *Db, arena: std.mem.Allocator, source: Source) !void {
    if (layoutOf(source).quality != .unknown) return;
    try crawl.declineSource(db, arena, source.id, error.UnknownQualitySetting);
    return error.UnknownQualitySetting;
}

/// When this device last finished a refresh (syncing, then crawling), in
/// wall-clock milliseconds: this device's own (local, never synced), so a
/// player says when its library was updated.
const refreshed_key = "refreshed";

/// Notes that this device finished a refresh now.
pub fn noteRefreshed(db: *Db) !void {
    var buf: [20]u8 = undefined;
    try db.setLocal(refreshed_key, try std.fmt.bufPrint(&buf, "{d}", .{db.now()}));
}

/// When this device last finished a refresh; null if it hasn't.
pub fn refreshedAt(db: *Db, arena: std.mem.Allocator) !?u64 {
    const value = db.getLocal(arena, refreshed_key) catch |e| return if (e == error.NoSuchKey) null else e;
    return std.fmt.parseInt(u64, value, 10) catch null;
}

test "when this device last refreshed, its own" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const fx = try @import("../fixture.zig").Fixture.open(std.testing.io);
    defer fx.close();
    try std.testing.expectEqual(@as(?u64, null), try refreshedAt(fx.c, arena_state.allocator()));
    const before = fx.c.now();
    try noteRefreshed(fx.c);
    try std.testing.expect((try refreshedAt(fx.c, arena_state.allocator())).? >= before);
}

fn withFiled(db: *Db, io: Io, arena: std.mem.Allocator, source: Source, start: Io.Timestamp, listed: crawl.Listed) !CrawlStats {
    const stats = try ingest(db, arena, source, listed.entries);
    return .{
        .crawl = listed.crawl,
        .ingest = stats,
        .entries = listed.entries,
        .crawl_ms = listed.crawl_ms,
        .total_ms = start.durationTo(Io.Timestamp.now(io, .awake)).toMilliseconds(),
    };
}

test "parses a listing as ingest did: a special by its series' episodes, an extra ignored, a puzzle unparsed" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const paths = [_][]const u8{
        "Babylon 5/Babylon 5 S01E01 Midnight on the Firing Line.m4v",
        "Babylon 5/Babylon 5 The Gathering.m4v",
        "Alien (1979)/Alien (1979)-trailer.m4v",
        "Salt (2010) - Director's Cut/1080p/Salt (2010) - Director's Cut.m4v",
        "123.m4v",
    };
    const parsed = try parse(a, "path", &paths);
    try std.testing.expectEqualStrings("t/s/babylon-5/-/e/s01e01", parsed[0].item.key);
    try std.testing.expectEqualStrings("t/s/babylon-5/-/e/s00-the-gathering", parsed[1].item.key);
    try std.testing.expect(parsed[2] == .ignored);
    try std.testing.expectEqualStrings("t/m/salt/2010/v/directors-cut", parsed[3].item.key);
    try std.testing.expectEqualStrings("1080p", parsed[3].item.quality);
    try std.testing.expectEqualStrings("Director's Cut", parsed[3].item.defaults[2].value);
    try std.testing.expectEqualStrings("u/123m4v", parsed[4].unparsed);
}

test "settings carry where quality comes from" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try std.testing.expectEqualStrings("very-fast-720p30", (try parse(a, try settings(a, .{ .named = "Very Fast 720p30" }), &.{"Alien (1979).m4v"}))[0].item.quality);
    try std.testing.expectEqual(@as(?u32, 2160), rankQuality("2160p-hdr"));
    try std.testing.expectEqual(@as(?u32, null), rankQuality("-"));
}

test "fuzz: any listing (a source's paths) parses to well-formed keys" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    // The source's settings on the first line, then its paths.
    try std.testing.fuzz({}, fuzzListing, .{ .corpus = try @import("../fuzz.zig").seeds(arena_state.allocator(), &.{
        "path\nBabylon 5/Babylon 5 S01E01 Midnight on the Firing Line.m4v\nBabylon 5/Babylon 5 The Gathering.m4v\nAlien (1979)/Alien (1979)-trailer.m4v\n123.m4v",
        "path\nSeries/Sanctuary Moon/Season 01/Sanctuary Moon S01E02 1080p.mp4\nSeries/Sanctuary Moon/Specials/Sanctuary Moon S00E01 1080p.mp4\nSeries/Daily/Daily 2024-03-12 720p.mp4",
        "path\nSalt (2010) - Director's Cut/1080p/Salt (2010) - Director's Cut.m4v\nTV Shows/HQ 1080p30 Surround/30 Rock/30 Rock 101 Pilot.m4v\n30 Rock (2006) 1080p/30 Rock 102.m4v",
        "named:Very Fast 720p30\nMovies/Alien (1979).m4v\nMovies/Blade Runner (1982) {edition-Final Cut}.mkv",
        "unknown\nTV/Firefly/Firefly 1x02 The Train Job.avi",
    }) });
}

fn fuzzListing(_: void, smith: *std.testing.Smith) !void {
    var buf: [4096]u8 = undefined;
    const input = @import("../fuzz.zig").bytes(smith, &buf);
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var lines = std.mem.splitScalar(u8, input, '\n');
    const source_settings = lines.first();
    var paths: std.ArrayList([]const u8) = .empty;
    while (lines.next()) |line| try paths.append(arena, line);
    for (try parse(arena, source_settings, paths.items)) |p| switch (p) {
        .item => |item| {
            // A title's key of four segments, its item's below it, and
            // its copy's key giving back its item and quality.
            try std.testing.expectEqual(item.title.len, titles.prefixSegments(item.title, 4));
            try std.testing.expect(std.mem.startsWith(u8, item.key, item.title));
            try std.testing.expect(item.quality.len > 0 and std.mem.indexOfScalar(u8, item.quality, '/') == null);
            const copy = titles.copyOf(try titles.copyKey(arena, item.key, item.quality)).?;
            try std.testing.expectEqualStrings(item.key, copy.item);
            try std.testing.expectEqualStrings(item.quality, copy.quality);
        },
        .unparsed => |key| try std.testing.expect(std.mem.startsWith(u8, key, "u/")),
        .ignored => {},
    };
    for (paths.items) |path| _ = takes(path);
}

test "takes naming's extensions, never a hidden file" {
    var buf: [64]u8 = undefined;
    for (naming.video_extensions) |e| try std.testing.expect(takes(try std.fmt.bufPrint(&buf, "Alien (1979){s}", .{e})));
    try std.testing.expectEqual(naming.video_extensions.len, extensions.len);
    try std.testing.expect(!takes("Alien (1979)/._Alien (1979).m4v"));
    try std.testing.expect(takes("Alien (1979)/Alien (1979).M4V"));
}
