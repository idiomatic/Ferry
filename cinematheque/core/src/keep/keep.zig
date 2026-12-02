//! What video keeps downloaded, as Freight ([download.zig](../../../../freight/src/download.zig))
//! fetches it: a title's, season's, or item's files, in the quality most
//! have; a series' next episodes, as it's watched, or all of them; watched
//! ones done with; and the sizes and report players show.

const std = @import("std");
const Fixture = @import("../fixture.zig").Fixture;
const Db = @import("ferry").api.Collection;
const Io = std.Io;
const sources_ = @import("freight").sources;
const titles = @import("../video/titles.zig");
const download = @import("freight").download;
const url = @import("ferry").net.url;
const video = @import("../video/video.zig");
const race = @import("freight").race;
const testkit = @import("freight").testkit;
/// Freight over a collection, as Cinematheque gives it.
const freightOf = @import("../app/app.zig").freight;

/// The files of `key`: a title (`t/m/alien/1979`), a season of a series
/// (`t/s/firefly/-/e/s01`), a version (its parts, if it has no whole
/// file), or an item (`t/s/firefly/-/e/s01e02`, that file alone). Each
/// item's file is of `quality` if given (else, as players play it, the
/// nearest at or below its resolution, else above), else of the quality
/// most of them have, so a season comes alike.
pub fn plan(db: *Db, arena: std.mem.Allocator, key: []const u8, quality: ?[]const u8) ![]download.File {
    const title_end = titles.prefixSegments(key, 4) orelse return error.NotFound;
    const planner = try Planner.init(db, arena, key[0..title_end]) orelse return error.NotFound;
    return planner.files(arena, if (title_end < key.len) key[title_end + 1 ..] else "", quality);
}

/// One title's files to plan from, read once (its details, and the
/// sources' URLs), so planning each of a series' episodes doesn't read the
/// whole series again for each.
pub const Planner = struct {
    d: titles.Detail,
    bases: std.StringHashMapUnmanaged(sources_.Source),
    /// This device's own folders' sources on its own disks, by ID: what's
    /// in them is here already, nothing to fetch (`sources.onDisk`).
    here: std.StringHashMapUnmanaged(void),

    /// The title `title` (its key), or null if there's none.
    pub fn init(db: *Db, arena: std.mem.Allocator, title: []const u8) !?Planner {
        const d = try titles.detail(db, arena, title) orelse return null;
        // Copies come from anywhere but a device's downloads, which a
        // player knows it has (and another can't be sure is awake).
        var bases: std.StringHashMapUnmanaged(sources_.Source) = .empty;
        for (try sources_.sources(freightOf(db), arena)) |rp| if (!rp.managed and rp.at() != null) try bases.put(arena, try arena.dupe(u8, &rp.id), rp);
        return .{ .d = d, .bases = bases, .here = try sources_.onDisk(freightOf(db), arena) };
    }

    /// As `plan`, for `below` the title's key (empty for all of it).
    pub fn files(planner: Planner, arena: std.mem.Allocator, below: []const u8, quality: ?[]const u8) ![]download.File {
        return filesOf(arena, planner.d, planner.bases, planner.here, below, quality);
    }

    /// As `ahead`.
    pub fn ahead(planner: Planner, arena: std.mem.Allocator, choice: Choice) ![]const []const u8 {
        return aheadIn(arena, planner.d, choice);
    }
};

/// An item whose planned quality is in one of this device's own folders
/// (`here`, not unavailable) is left out: it's here already.
fn filesOf(arena: std.mem.Allocator, d: titles.Detail, bases: std.StringHashMapUnmanaged(sources_.Source), here: std.StringHashMapUnmanaged(void), below: []const u8, quality: ?[]const u8) ![]download.File {
    var items: std.ArrayList(titles.Item) = .empty;
    const exact = hasItem(d, below);
    for (d.items.items) |item| if (covers(item.key, below, exact)) try items.append(arena, item);
    if (items.items.len == 0) return error.NotFound;
    const label = quality orelse commonest(items.items);

    var files: std.ArrayList(download.File) = .empty;
    for (items.items) |item| {
        const r = for (item.qualities.items) |r| {
            if (std.mem.eql(u8, r.label, label)) break r;
        } else nearest(item.qualities.items, label) orelse if (quality != null) continue else item.qualities.items[0];
        if (for (r.copies.items) |h| {
            if (!h.unavailable and here.contains(h.source)) break true;
        } else false) continue;
        var urls: std.ArrayList([]const u8) = .empty;
        var path: ?[]const u8 = null;
        var size: u64 = 0;
        for ([_]bool{ false, true }) |unavailable| for (r.copies.items) |h| {
            if (h.unavailable != unavailable) continue;
            const source = bases.get(h.source) orelse continue;
            if (!download.safe(h.path) or !video.takes(h.path) or h.size > download.max_size) continue;
            try urls.append(arena, (try source.fileUrl(arena, h.path)) orelse continue);
            if (path == null) {
                path = h.path;
                size = h.size;
            }
        };
        try files.append(arena, .{
            .key = try titles.copyKey(arena, try std.fmt.allocPrint(arena, "{s}/{s}", .{ d.key, item.key }), r.label),
            .path = path orelse continue,
            .size = size,
            .urls = urls.items,
        });
    }
    return files.items;
}

/// Whether a title has an item of exactly this key (below the title's).
fn hasItem(d: titles.Detail, below: []const u8) bool {
    for (d.items.items) |item| if (std.mem.eql(u8, item.key, below)) return true;
    return false;
}

/// Whether `key` (below its title's) covers an item: an item's key, that
/// item alone (`exact`), else every item within it.
fn covers(item: []const u8, below: []const u8, exact: bool) bool {
    return if (exact) std.mem.eql(u8, item, below) else within(item, below);
}

/// The quality an item lacking `label` plays in its place: the nearest at
/// or below its resolution, else the nearest above; null if either's
/// resolution is unknown.
fn nearest(qualities: []const titles.Quality, label: []const u8) ?titles.Quality {
    const rank = video.rankQuality;
    const target = rank(label) orelse return null;
    var below: ?titles.Quality = null;
    var above: ?titles.Quality = null;
    for (qualities) |q| {
        const h = rank(q.label) orelse continue;
        if (h <= target) {
            if (below == null or h > rank(below.?.label).?) below = q;
        } else if (above == null or h < rank(above.?.label).?) above = q;
    }
    return below orelse above;
}

/// Whether an item's key (below its title's) is `below`, or within it: a
/// season (`e/s01`) holds its episodes (`e/s01e02`) and their versions.
fn within(item: []const u8, below: []const u8) bool {
    if (below.len == 0) return true;
    if (!std.mem.startsWith(u8, item, below)) return false;
    if (item.len == below.len) return true;
    const next = item[below.len];
    return next == '/' or (std.mem.startsWith(u8, below, "e/s") and std.mem.indexOfAny(u8, below[3..], "e-") == null and (next == 'e' or next == '-'));
}

/// The quality most of `items` have, the first such if tied.
fn commonest(items: []const titles.Item) []const u8 {
    var best: []const u8 = items[0].qualities.items[0].label;
    var best_count: usize = 0;
    for (items) |item| for (item.qualities.items) |r| {
        var count: usize = 0;
        for (items) |other| for (other.qualities.items) |o| {
            if (std.mem.eql(u8, o.label, r.label)) count += 1;
        };
        if (count > best_count) {
            best = r.label;
            best_count = count;
        }
    };
    return best;
}

const next_prefix = "downloads/next/";
/// Wants a title's, season's, or item's files kept (see `plan`), in a
/// quality (empty for the one most of its items have): each item as of
/// now, so one deleted by hand isn't fetched again. They stay, watched or
/// not, until deleted.
pub fn want(db: *Db, arena: std.mem.Allocator, key: []const u8, quality: []const u8) !void {
    for (try plan(db, arena, key, if (quality.len > 0) quality else null)) |f| {
        const c = titles.copyOf(f.key).?;
        try setWanted(db, arena, c.item, c.quality);
    }
}

/// A series' downloads watched since they were fetched, not wanted by hand
/// (nor all of their series chosen), that another source holds alike: done
/// with, to delete. The only copy stays.
pub fn finishedWith(db: *Db, arena: std.mem.Allocator, source: sources_.Source) ![]download.Held {
    const sources = try sources_.sources(freightOf(db), arena);
    const unavailable = try sources_.UnavailableDirs.load(db, arena);
    // Series whose every episode is chosen keep them, watched or not.
    var all: std.StringHashMapUnmanaged(void) = .empty;
    for (try nexts(db, arena)) |n| if (n.choice == .all) try all.put(arena, n.title, {});
    var out: std.ArrayList(download.Held) = .empty;
    for (try download.held(db, arena, source)) |h| {
        const item = (titles.copyOf(h.key) orelse continue).item;
        if (try isWanted(db, arena, item)) continue;
        if (titles.prefixSegments(item, 4)) |end| if (all.contains(item[0..end])) continue;
        const at = try download.fetchedAt(db, arena, h.key);
        const watched_ms = try watchedAt(db, arena, item) orelse continue;
        if (watched_ms <= at or !try download.confirmed(db, arena, sources, &unavailable, h)) continue;
        try out.append(arena, h);
    }
    return out.items;
}

/// When this person marked an item watched (its mark's clock, in ms), if it
/// is.
fn watchedAt(db: *Db, arena: std.mem.Allocator, item: []const u8) !?u64 {
    for (try db.getPrivateFields(arena, item)) |f| {
        if (std.mem.eql(u8, f.name, "finished")) return if (std.mem.eql(u8, f.value, "1")) @intCast(@max(0, f.written_ms)) else null;
    }
    return null;
}

/// A download's item, by its copy's key (`<item>/r/<quality>`), or the key
/// itself if it's of none.
fn itemOf(key: []const u8) []const u8 {
    return if (titles.copyOf(key)) |c| c.item else key;
}

/// Converts this device's own download records from before the files
/// package left quality to its app (each by its item, its quality among its
/// fields) to each by its copy's key, and when each was fetched likewise:
/// once, as a collection opens; a record converted already is left be.
pub fn convertRecords(db: *Db, arena: std.mem.Allocator) !void {
    const file_prefix = download.file_prefix;
    const at_prefix = "downloads/at/";
    for ((try db.localKeys(arena, file_prefix, null, std.math.maxInt(u32))).keys) |k| {
        const value = db.getLocal(arena, k) catch |err| switch (err) {
            error.NoSuchKey => continue,
            else => |e| return e,
        };
        var fields = std.mem.splitScalar(u8, value, '\t');
        const path = fields.next() orelse continue;
        const quality = fields.next() orelse continue;
        const size = fields.next() orelse continue;
        if (fields.next() != null) continue;
        const item = k[file_prefix.len..];
        const copy = try titles.copyKey(arena, item, quality);
        // When it was fetched first, and the old record removed last, so a
        // conversion stopped part way is done again, losing nothing.
        const at = try std.mem.concat(arena, u8, &.{ at_prefix, item });
        if (db.getLocal(arena, at)) |when| {
            try db.setLocal(try std.mem.concat(arena, u8, &.{ at_prefix, copy }), when);
        } else |err| if (err != error.NoSuchKey) return err;
        try db.setLocal(try std.mem.concat(arena, u8, &.{ file_prefix, copy }), try std.fmt.allocPrint(arena, "{s}\t{s}", .{ path, size }));
        db.removeLocal(at) catch |err| if (err != error.NoSuchKey) return err;
        try db.removeLocal(k);
    }
}

/// The items wanted by hand, each in a quality, kept in this device's
/// `local` (`downloads/want/<item>`, its quality).
pub const Want = struct { key: []const u8, quality: []const u8 };
const want_prefix = "downloads/want/";

/// Wants an item (its full key) kept, in `quality`, until it's unwanted.
pub fn setWanted(db: *Db, arena: std.mem.Allocator, item: []const u8, quality: []const u8) !void {
    try db.setLocal(try std.fmt.allocPrint(arena, "{s}{s}", .{ want_prefix, item }), quality);
}

/// Whether an item (its full key) is wanted by hand.
pub fn isWanted(db: *Db, arena: std.mem.Allocator, item: []const u8) !bool {
    _ = db.getLocal(arena, try std.fmt.allocPrint(arena, "{s}{s}", .{ want_prefix, item })) catch |err| return if (err == error.NoSuchKey) false else err;
    return true;
}

pub fn unwant(db: *Db, arena: std.mem.Allocator, item: []const u8) !void {
    try db.removeLocal(try std.fmt.allocPrint(arena, "{s}{s}", .{ want_prefix, item }));
}

pub fn wants(db: *Db, arena: std.mem.Allocator) ![]Want {
    var out: std.ArrayList(Want) = .empty;
    for ((try db.localKeys(arena, want_prefix, null, std.math.maxInt(u32))).keys) |k|
        try out.append(arena, .{ .key = k[want_prefix.len..], .quality = db.getLocal(arena, k) catch |err| if (err == error.NoSuchKey) "" else return err });
    return out.items;
}

/// Which of a series' episodes download, as it's watched: the `next` N
/// after where this person is (and the one in progress), specials aside,
/// or `all` of them, specials too, kept however they're watched. Stored as
/// the number, or `all`.
pub const Choice = union(enum) {
    next: u32,
    all,

    /// Null for none (empty, `0`, or one that doesn't read).
    pub fn parse(text: []const u8) ?Choice {
        if (std.mem.eql(u8, text, "all")) return .all;
        const n = std.fmt.parseInt(u32, text, 10) catch return null;
        return if (n == 0) null else .{ .next = @min(n, 1000) };
    }

    pub fn write(c: Choice, arena: std.mem.Allocator) ![]const u8 {
        return switch (c) {
            .next => |n| std.fmt.allocPrint(arena, "{d}", .{n}),
            .all => "all",
        };
    }
};

pub const Next = struct { title: []const u8, choice: Choice };

/// Chooses which of a series' episodes download (see `Choice`); null, none.
pub fn setNext(db: *Db, arena: std.mem.Allocator, title: []const u8, choice: ?Choice) !void {
    const k = try std.fmt.allocPrint(arena, "{s}{s}", .{ next_prefix, title });
    const c = choice orelse return db.removeLocal(k);
    try db.setLocal(k, try c.write(arena));
}

pub fn nexts(db: *Db, arena: std.mem.Allocator) ![]Next {
    var out: std.ArrayList(Next) = .empty;
    for ((try db.localKeys(arena, next_prefix, null, std.math.maxInt(u32))).keys) |k| {
        const c = Choice.parse(db.getLocal(arena, k) catch |err| switch (err) {
            error.NoSuchKey => continue,
            else => |e| return e,
        }) orelse continue;
        try out.append(arena, .{ .title = k[next_prefix.len..], .choice = c });
    }
    return out.items;
}

/// What downloading comes to: the files' total size, and of it, what isn't
/// here yet (`needed`), which is what space it would take.
pub const Size = struct { size: u64 = 0, needed: u64 = 0 };

/// What a size is of: `key`'s `files` (a title's, season's, or item's, in
/// a quality, else the one most have, as `plan`), or the episodes a
/// series' `choice` comes to now (each in the quality most of its files
/// have, as reconciling fetches them).
pub const Measure = union(enum) {
    files: ?[]const u8,
    choice: Choice,
};

/// The size of what `measure` says of `key`.
pub fn sizeOf(db: *Db, arena: std.mem.Allocator, key: []const u8, measure: Measure) !Size {
    return sizeIn(db, arena, try heldHere(db, arena), key, measure);
}

/// The copies' keys of the files this device's downloads hold.
fn heldHere(db: *Db, arena: std.mem.Allocator) !std.StringHashMapUnmanaged(void) {
    var here: std.StringHashMapUnmanaged(void) = .empty;
    if (try download.settings(freightOf(db), arena)) |s| for (try download.held(db, arena, s.source)) |h| try here.put(arena, h.key, {});
    return here;
}

/// As `sizeOf`, given what's held here.
fn sizeIn(db: *Db, arena: std.mem.Allocator, here: std.StringHashMapUnmanaged(void), key: []const u8, measure: Measure) !Size {
    var out: Size = .{};
    const add = struct {
        fn files(h: std.StringHashMapUnmanaged(void), total: *Size, list: []const download.File) void {
            for (list) |f| {
                total.size +|= f.size;
                if (!h.contains(f.key)) total.needed +|= f.size;
            }
        }
    };
    const c = switch (measure) {
        .files => |quality| {
            const files = plan(db, arena, key, quality) catch |err| switch (err) {
                error.NotFound => return out,
                else => |e| return e,
            };
            add.files(here, &out, files);
            return out;
        },
        .choice => |c| c,
    };
    const planner = try Planner.init(db, arena, key) orelse return out;
    for (try planner.ahead(arena, c)) |item| {
        const files = planner.files(arena, item, null) catch |err| switch (err) {
            error.NotFound => continue,
            else => |e| return e,
        };
        add.files(here, &out, files);
    }
    return out;
}

/// The item keys (below the title's) of a series' episodes `choice` comes
/// to for this person. For the next `n`, specials aside: the latest in
/// progress and the `n` unwatched after it, so the next is there before
/// this one ends; else, none in progress, the first `n` unwatched.
pub fn ahead(db: *Db, arena: std.mem.Allocator, title: []const u8, choice: Choice) ![]const []const u8 {
    return aheadIn(arena, try titles.detail(db, arena, title) orelse return &.{}, choice);
}

fn aheadIn(arena: std.mem.Allocator, d: titles.Detail, choice: Choice) ![]const []const u8 {
    const Episode = struct { item: titles.Item, season: u32, number: u32 };
    var episodes: std.ArrayList(Episode) = .empty;
    for (d.items.items) |item| {
        const code = episodeCode(item.key) orelse continue;
        if (choice == .next and code[0] == 0) continue;
        try episodes.append(arena, .{ .item = item, .season = code[0], .number = code[1] });
    }
    std.mem.sort(Episode, episodes.items, {}, struct {
        fn lt(_: void, a: Episode, b: Episode) bool {
            return if (a.season != b.season) a.season < b.season else if (a.number != b.number) a.number < b.number else std.mem.lessThan(u8, a.item.key, b.item.key);
        }
    }.lt);
    var out: std.ArrayList([]const u8) = .empty;
    const n = switch (choice) {
        .next => |n| n,
        .all => {
            for (episodes.items) |e| try out.append(arena, e.item.key);
            return out.items;
        },
    };
    var start: ?usize = null;
    for (episodes.items, 0..) |e, i| if (e.item.progress.position_ms > 0 and !e.item.progress.watched) {
        start = i;
    };
    // The one in progress is kept beyond the `n`.
    const in_progress = start != null;
    if (start == null) for (episodes.items, 0..) |e, i| if (!e.item.progress.watched) {
        start = i;
        break;
    };
    const want_count = if (in_progress) n + 1 else n;
    for (episodes.items[start orelse return &.{} ..]) |e| {
        if (out.items.len == want_count) break;
        if (!e.item.progress.watched) try out.append(arena, e.item.key);
    }
    return out.items;
}

/// An item key's season and episode (`e/s03e17...`), if an episode's.
fn episodeCode(key: []const u8) ?[2]u32 {
    if (!std.mem.startsWith(u8, key, "e/s")) return null;
    const rest = key[3..];
    const e = std.mem.indexOfScalar(u8, rest, 'e') orelse return null;
    const season = std.fmt.parseInt(u32, rest[0..e], 10) catch return null;
    var end = e + 1;
    while (end < rest.len and std.ascii.isDigit(rest[end])) end += 1;
    const number = std.fmt.parseInt(u32, rest[e + 1 .. end], 10) catch return null;
    return .{ season, number };
}

/// What downloading would come to, one per measure of `key`, in order.
pub fn sizesOf(db: *Db, arena: std.mem.Allocator, key: []const u8, measures: []const Measure) ![]Size {
    const out = try arena.alloc(Size, measures.len);
    const here = try heldHere(db, arena);
    for (measures, out) |m, *o| o.* = try sizeIn(db, arena, here, key, m);
    return out;
}

/// This device's downloads, as players show them: `dir` and `source` (its
/// ID), as configured (null if not); `held`, the files held (`item`,
/// `quality`, `size`, and whether it's the `only` copy, no other source holding it
/// alike); `wanted`; `next`, series whose episodes download as they're
/// watched (`title`, and `choice`), and
/// `ahead`, the episodes (full item keys) they come to now; `free` bytes
/// on its volume, if known, and the `floor` kept free; and, from `live`,
/// whether reconciling is `running`, with `done_mb` of `total_mb`, the
/// files its last pass left for want of room (`no_room`), and the file it's
/// `fetching` (`item`, its `size`, and the bytes `done`).
pub const Report = struct {
    dir: ?[]const u8,
    source: ?[]const u8,
    held: []const HeldReport,
    wanted: []const Want,
    next: []const NextReport,
    ahead: []const []const u8,
    free: ?u64,
    floor: u64,
    running: bool,
    done_mb: u32,
    total_mb: u32,
    no_room: u32,
    fetching: ?FetchingReport,
    /// Its downloads by its own records (`LocalFile`), for it to play and
    /// mark from.
    files: []const download.LocalFile,
};
pub const HeldReport = struct { item: []const u8, quality: []const u8, size: u64, only: bool };
pub const NextReport = struct { title: []const u8, choice: Choice };
pub const FetchingReport = struct { item: []const u8, done: u64, size: u64 };

/// What reconciling, under way or not, has come to, for `report`.
pub const Live = struct {
    running: bool = false,
    done_mb: u32 = 0,
    total_mb: u32 = 0,
    no_room: u32 = 0,
    fetching: ?*download.Fetching = null,
};

pub fn report(io: Io, db: *Db, arena: std.mem.Allocator, live: Live) !Report {
    const s = try download.settings(freightOf(db), arena);
    var list: std.ArrayList(HeldReport) = .empty;
    if (s) |set| {
        const all = try sources_.sources(freightOf(db), arena);
        const unavailable = try sources_.UnavailableDirs.load(db, arena);
        for (try download.held(db, arena, set.source)) |h|
            try list.append(arena, .{ .item = itemOf(h.key), .quality = if (titles.copyOf(h.key)) |c| c.quality else "", .size = h.size, .only = !try download.confirmed(db, arena, all, &unavailable, h) });
    }
    // The episodes each series' next ones come to, as of now, by full key.
    var coming: std.ArrayList([]const u8) = .empty;
    const chosen = try nexts(db, arena);
    const next = try arena.alloc(NextReport, chosen.len);
    for (chosen, next) |n, *j| {
        j.* = .{ .title = n.title, .choice = n.choice };
        for (try ahead(db, arena, n.title, n.choice)) |item|
            try coming.append(arena, try std.fmt.allocPrint(arena, "{s}/{s}", .{ n.title, item }));
    }
    const fetching = if (live.fetching) |f| try f.get(io, arena) else null;
    return .{
        .dir = if (s) |set| set.dir else null,
        .source = if (s) |set| try arena.dupe(u8, &set.source.id) else null,
        .held = list.items,
        .wanted = try wants(db, arena),
        .next = next,
        .ahead = coming.items,
        .free = if (s) |set| download.freeBytes(arena, set.dir) else null,
        .floor = try download.floor(arena, &db.suite.strings),
        .running = live.running,
        .done_mb = live.done_mb,
        .total_mb = live.total_mb,
        .no_room = live.no_room,
        .files = try download.localFiles(db, arena),
        .fetching = if (fetching) |f| .{ .item = itemOf(f.key), .done = f.done, .size = f.size } else null,
    };
}

/// The items (full keys) `key` covers (a title's, a season's, or an
/// item's), as removing it does, for a file under way to stop.
pub fn covered(db: *Db, arena: std.mem.Allocator, key: []const u8) ![]const []const u8 {
    const title_end = titles.prefixSegments(key, 4) orelse return &.{};
    const d = try titles.detail(db, arena, key[0..title_end]) orelse return &.{};
    const below = if (title_end < key.len) key[title_end + 1 ..] else "";
    const exact = hasItem(d, below);
    var out: std.ArrayList([]const u8) = .empty;
    for (d.items.items) |item| if (covers(item.key, below, exact))
        try out.append(arena, try std.fmt.allocPrint(arena, "{s}/{s}", .{ key[0..title_end], item.key }));
    return out.items;
}

/// Stops downloading a title's, season's, or item's files: deletes those this
/// device's downloads hold, and forgets wanting them; and if its series'
/// choice of episodes asks for any of them, sets it to none first, else
/// reconciling would fetch them again.
pub fn remove(io: Io, arena: std.mem.Allocator, db: *Db, writer: ?*Io.Mutex, key: []const u8) !usize {
    const s = try download.settings(freightOf(db), arena) orelse return error.NoDownloads;
    var dir = try Io.Dir.cwd().openDir(io, s.dir, .{});
    defer dir.close(io);
    const title_end = titles.prefixSegments(key, 4) orelse return error.NotFound;
    const below = if (title_end < key.len) key[title_end + 1 ..] else "";
    const exact = if (try titles.detail(db, arena, key[0..title_end])) |d| hasItem(d, below) else false;
    for (try nexts(db, arena)) |n| {
        if (!std.mem.eql(u8, n.title, key[0..title_end])) continue;
        for (try ahead(db, arena, n.title, n.choice)) |item| {
            if (!covers(item, below, exact)) continue;
            try setNext(db, arena, n.title, null);
            break;
        }
    }
    // Whether `key` covers an item, by its full key.
    const scope = struct {
        title: []const u8,
        below: []const u8,
        exact: bool,
        fn has(sc: @This(), item: []const u8) bool {
            const t = sc.title;
            return std.mem.startsWith(u8, item, t) and item.len > t.len and item[t.len] == '/' and covers(item[t.len + 1 ..], sc.below, sc.exact);
        }
    }{ .title = key[0..title_end], .below = below, .exact = exact };
    var out: download.Reconciled = .{};
    for (try download.held(db, arena, s.source)) |h| if (scope.has(itemOf(h.key))) try download.delete(io, arena, dir, db, writer, s.source, h, &out);
    // Those only its own records know (their shared records gone with a
    // source), deleted too.
    for (try download.localFiles(db, arena)) |f| if (scope.has(itemOf(f.key))) {
        try download.deleteFile(io, dir, f.path);
        try download.forget(arena, db, f.key);
        out.deleted += 1;
    };
    // Wanted but not yet fetched, too.
    for (try wants(db, arena)) |w| if (scope.has(w.key)) try unwant(db, arena, w.key);
    return out.deleted;
}

/// What's kept, planned now, for Freight's fetcher: the files to
/// keep, in order, and this device's downloads done with (`finishedWith`);
/// a download in neither stays as it is.
pub fn planNow(db: *Db, arena: std.mem.Allocator) !download.Plan {
    const s = try download.settings(freightOf(db), arena) orelse return error.NoDownloads;
    const done = try finishedWith(db, arena, s.source);
    var keys: std.StringHashMapUnmanaged(void) = .empty;
    for (done) |h| try keys.put(arena, itemOf(h.key), {});
    return .{ .files = try keptFiles(db, arena, &keys), .done = done };
}

/// What's kept: wanted, and kept series' next episodes, but items `done`
/// with, each item once.
fn keptFiles(db: *Db, arena: std.mem.Allocator, done: *std.StringHashMapUnmanaged(void)) ![]const download.File {
    var files: std.ArrayList(download.File) = .empty;
    for (try wants(db, arena)) |w| {
        if (done.contains(w.key)) continue;
        const planned = plan(db, arena, w.key, if (w.quality.len > 0) w.quality else null) catch |err| switch (err) {
            error.NotFound => continue,
            else => |e| return e,
        };
        for (planned) |f| if (!done.contains(itemOf(f.key))) {
            try done.put(arena, itemOf(f.key), {});
            try files.append(arena, f);
        };
    }
    for (try nexts(db, arena)) |k| {
        const planner = try Planner.init(db, arena, k.title) orelse continue;
        for (try planner.ahead(arena, k.choice)) |item| {
            if (done.contains(try std.fmt.allocPrint(arena, "{s}/{s}", .{ k.title, item }))) continue;
            const planned = planner.files(arena, item, null) catch |err| switch (err) {
                error.NotFound => continue,
                else => |e| return e,
            };
            for (planned) |f| {
                try done.put(arena, itemOf(f.key), {});
                try files.append(arena, f);
            }
        }
    }
    return files.items;
}

test "reconciling keeps what's wanted and the next episodes, and deletes watched ones download.held elsewhere" {
    const io = std.testing.io;
    const gpa = std.testing.allocator;
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const served = try testkit.Served.start(arena, "nas");
    defer served.stop();
    const dir = served.tmp.dir;

    // A NAS of small, real files: a movie and four episodes.
    const paths = [_][]const u8{ "Alien (1979).mp4", "Firefly/S01E01.mp4", "Firefly/S01E02.mp4", "Firefly/S01E03.mp4", "Firefly/S01E04.mp4" };
    try dir.createDirPath(io, "nas/Firefly");
    for (paths, 0..) |p, i| try dir.writeFile(io, .{ .sub_path = try std.fmt.allocPrint(arena, "nas/{s}", .{p}), .data = try arena.alloc(u8, 1000 + i) });
    const fx = try Fixture.open(std.testing.io);
    defer fx.close();
    const r = fx.replica();
    const nas = try video.addSource(fx.c, served.url, .{});
    const nas_field = try std.fmt.allocPrint(arena, sources_.copy_field ++ "{s}", .{&nas});
    const keys = [_][]const u8{ "t/m/alien/1979/v/-", "t/s/firefly/-/e/s01e01", "t/s/firefly/-/e/s01e02", "t/s/firefly/-/e/s01e03", "t/s/firefly/-/e/s01e04" };
    try r.write(2, "t/m/alien/1979", "name", "Alien");
    try r.write(2, "t/s/firefly/-", "name", "Firefly");
    for (keys, paths, 0..) |k, p, i|
        try r.write(2, try std.fmt.allocPrint(arena, "{s}/r/-", .{k}), nas_field, try std.fmt.allocPrint(arena, "{s}\t{d}\t1", .{ p, 1000 + i }));

    const downloads = try std.fmt.allocPrint(arena, "{s}/downloads", .{served.root});
    try download.configure(freightOf(fx.c), arena, downloads, "http://hal.local:8008/downloads/");
    const s = (try download.settings(freightOf(fx.c), arena)).?;
    try std.testing.expect(s.source.managed);
    try want(fx.c, arena, "t/m/alien/1979", "");
    // Wanted, its only copy on a drive unplugged: away, not failed.
    try r.write(2, "t/m/brazil/1985", "name", "Brazil");
    try r.write(2, "t/m/brazil/1985/v/-/r/-", nas_field, "Brazil (1985).mp4\t1234\t1");
    try want(fx.c, arena, "t/m/brazil/1985", "");
    try setNext(fx.c, arena, "t/s/firefly/-", .{ .next = 2 });
    // Episode 1 watched: 2 and 3 are next.
    try titles.markWatched(fx.c, keys[1]);

    var memory: race.Memory = .{};
    defer memory.deinit(gpa);
    var done = try download.reconcile(io, gpa, arena, &served.client, &memory, freightOf(fx.c), null, 5, try planNow(fx.c, arena), 0, null, null);
    try std.testing.expectEqual(3, done.fetched);
    try std.testing.expectEqual(1, done.away);
    try std.testing.expectEqual(0, done.failed);
    try unwant(fx.c, arena, "t/m/brazil/1985/v/-");
    const copy = try download.held(fx.c, arena, s.source);
    try std.testing.expectEqual(3, copy.len);
    try std.testing.expectEqualStrings("t/m/alien/1979/v/-", itemOf(copy[0].key));
    try std.testing.expectEqualStrings("t/s/firefly/-/e/s01e02", itemOf(copy[1].key));
    // Again, with nothing to do: nothing written.
    const seq = r.seq;
    done = try download.reconcile(io, gpa, arena, &served.client, &memory, freightOf(fx.c), null, 6, try planNow(fx.c, arena), 0, null, null);
    try std.testing.expectEqual(0, done.fetched);
    try std.testing.expectEqual(3, done.kept);
    try std.testing.expectEqual(seq, r.seq);

    // Episode 2 in progress: it and the 2 after it.
    try titles.setProgress(fx.c, keys[2], 60_000, 600_000);
    try std.testing.expectEqual(3, (try ahead(fx.c, arena, "t/s/firefly/-", .{ .next = 2 })).len);
    // A stream playing holds new files back.
    var held_back: std.atomic.Value(bool) = .init(true);
    done = try download.reconcile(io, gpa, arena, &served.client, &memory, freightOf(fx.c), null, 5, try planNow(fx.c, arena), 0, null, &held_back);
    try std.testing.expectEqual(0, done.fetched);
    try std.testing.expectEqual(1, done.held);

    // Episode 2 watched: deleted, as the NAS holds it alike, and 4 comes.
    try titles.markWatched(fx.c, keys[2]);
    done = try download.reconcile(io, gpa, arena, &served.client, &memory, freightOf(fx.c), null, 7, try planNow(fx.c, arena), 0, null, null);
    try std.testing.expectEqual(1, done.fetched);
    try std.testing.expectEqual(1, done.deleted);
    try std.testing.expectEqual(3, (try download.held(fx.c, arena, s.source)).len);

    // A download by hand stays, watched or not.
    try titles.markWatched(fx.c, keys[0]);
    try std.testing.expectEqual(0, (try finishedWith(fx.c, arena, s.source)).len);
    // A series whose every episode is chosen keeps them, watched or not.
    try titles.markWatched(fx.c, keys[3]);
    try setNext(fx.c, arena, "t/s/firefly/-", .all);
    try std.testing.expectEqual(0, (try finishedWith(fx.c, arena, s.source)).len);
    try setNext(fx.c, arena, "t/s/firefly/-", .{ .next = 2 });
    try std.testing.expectEqual(1, (try finishedWith(fx.c, arena, s.source)).len);
    // Watched, but the only copy (the NAS lost it): never deleted.
    try r.write(9, try std.fmt.allocPrint(arena, "{s}/r/-", .{keys[3]}), nas_field, "");
    try std.testing.expectEqual(0, (try finishedWith(fx.c, arena, s.source)).len);

    // Deleted by hand: forgotten. Removed: deleted, and no longer wanted.
    try dir.deleteFile(io, "downloads/Firefly/S01E04.mp4");
    try setNext(fx.c, arena, "t/s/firefly/-", null);
    _ = try download.reconcile(io, gpa, arena, &served.client, &memory, freightOf(fx.c), null, 10, try planNow(fx.c, arena), 0, null, null);
    try std.testing.expectEqual(2, (try download.held(fx.c, arena, s.source)).len);
    try std.testing.expectEqual(1, try remove(io, arena, fx.c, null, "t/m/alien/1979"));
    try std.testing.expectEqual(0, (try wants(fx.c, arena)).len);
    try std.testing.expectEqual(1, (try download.held(fx.c, arena, s.source)).len);
    // A season removed whose series' choice asks for it: the choice is
    // stopped, else reconciling would fetch it again.
    try setNext(fx.c, arena, "t/s/firefly/-", .all);
    _ = try remove(io, arena, fx.c, null, "t/s/firefly/-/e/s01");
    try std.testing.expectEqual(0, (try nexts(fx.c, arena)).len);
}

test "with no quality given, an item lacking the commonest comes in the nearest lower" {
    const gpa = std.testing.allocator;
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const fx = try Fixture.open(std.testing.io);
    defer fx.close();
    const r = fx.replica();
    const nas = try video.addSource(fx.c, "http://nas/", .{});
    const field = try std.fmt.allocPrint(arena, sources_.copy_field ++ "{s}", .{&nas});
    try r.write(2, "t/s/firefly/-", "name", "Firefly");
    // Two episodes in 1080p, the third in 2160p and 720p alone.
    const copies = [_][3][]const u8{
        .{ "e/s01e01", "1080p", "Firefly/S01E01.mp4" },
        .{ "e/s01e02", "1080p", "Firefly/S01E02.mp4" },
        .{ "e/s01e03", "2160p", "Firefly/S01E03 2160p.mp4" },
        .{ "e/s01e03", "720p", "Firefly/S01E03 720p.mp4" },
    };
    for (copies) |c| try r.write(2, try std.fmt.allocPrint(arena, "t/s/firefly/-/{s}/r/{s}", .{ c[0], c[1] }), field, try std.fmt.allocPrint(arena, "{s}\t1000\t1", .{c[2]}));
    const files = try plan(fx.c, arena, "t/s/firefly/-/e/s01", null);
    try std.testing.expectEqual(3, files.len);
    try std.testing.expectEqualStrings("Firefly/S01E03 720p.mp4", files[2].path);
}

test "what's in this device's own folders isn't planned: it's here already" {
    const gpa = std.testing.allocator;
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const fx = try Fixture.open(std.testing.io);
    defer fx.close();
    const nas = try video.addSource(fx.c, "http://nas/", .{});
    const own = try video.addSource(fx.c, try @import("freight").url.deviceSource(arena, "cqdevice", try fx.suite.store.device(), "/TV%20Shows/"), .{});
    const at_nas = try std.fmt.allocPrint(arena, sources_.copy_field ++ "{s}", .{&nas});
    const at_own = try std.fmt.allocPrint(arena, sources_.copy_field ++ "{s}", .{&own});
    try fx.c.setField("t/s/firefly/-", "name", "Firefly");
    // Both episodes on the NAS; the first in this device's own folder too.
    for ([_][]const u8{ "e/s01e01", "e/s01e02" }) |item|
        try fx.c.setField(try std.fmt.allocPrint(arena, "t/s/firefly/-/{s}/r/1080p", .{item}), at_nas, try std.fmt.allocPrint(arena, "Firefly/{s}.mp4\t1000\t1", .{item[2..]}));
    try fx.c.setField("t/s/firefly/-/e/s01e01/r/1080p", at_own, "Firefly/s01e01.mp4\t1000\t1");
    const files = try plan(fx.c, arena, "t/s/firefly/-/e/s01", null);
    try std.testing.expectEqual(1, files.len);
    try std.testing.expectEqualStrings("t/s/firefly/-/e/s01e02/r/1080p", files[0].key);
    // An item there alone plans nothing.
    try std.testing.expectEqual(0, (try plan(fx.c, arena, "t/s/firefly/-/e/s01e01", null)).len);
    // A NAS's share mounted here is no disk of its own: its copies come.
    try fx.c.setLocal(sources_.network_key, "TV Shows\n");
    try std.testing.expectEqual(2, (try plan(fx.c, arena, "t/s/firefly/-/e/s01", null)).len);
}

test "a series' choice of episodes: the next few, or all" {
    const gpa = std.testing.allocator;
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const fx = try Fixture.open(std.testing.io);
    defer fx.close();
    const r = fx.replica();
    const nas = try video.addSource(fx.c, "http://sulaco/", .{});
    const field = try std.fmt.allocPrint(arena, sources_.copy_field ++ "{s}", .{&nas});
    try r.write(2, "t/s/firefly/-", "name", "Firefly");
    const items = [_][]const u8{ "e/s00e01", "e/s01e01", "e/s01e02", "e/s01e03", "e/s02e01", "e/s02e02" };
    for (items) |i| try r.write(2, try std.fmt.allocPrint(arena, "t/s/firefly/-/{s}/r/-", .{i}), field, try std.fmt.allocPrint(arena, "{s}.mp4\t1000\t1", .{i}));
    try titles.markWatched(fx.c, "t/s/firefly/-/e/s01e01");

    const cases = [_]struct { choice: []const u8, want: []const []const u8 }{
        .{ .choice = "1", .want = &.{"e/s01e02"} },
        .{ .choice = "2", .want = &.{ "e/s01e02", "e/s01e03" } },
        .{ .choice = "all", .want = &items },
    };
    for (cases) |c| {
        const choice = Choice.parse(c.choice).?;
        // Each reads back as it was written.
        try std.testing.expectEqualStrings(c.choice, try choice.write(arena));
        const got = try ahead(fx.c, arena, "t/s/firefly/-", choice);
        try std.testing.expectEqual(c.want.len, got.len);
        for (c.want, got) |w, g| try std.testing.expectEqualStrings(w, g);
    }
    for ([_][]const u8{ "", "0", "s02", "unwatched", "none" }) |none| try std.testing.expectEqual(@as(?Choice, null), Choice.parse(none));

    // Sizes: each file is 1,000 bytes, and none is here.
    try std.testing.expectEqual(Size{ .size = 2000, .needed = 2000 }, try sizeOf(fx.c, arena, "t/s/firefly/-", .{ .choice = .{ .next = 2 } }));
    try std.testing.expectEqual(Size{ .size = 6000, .needed = 6000 }, try sizeOf(fx.c, arena, "t/s/firefly/-", .{ .choice = .all }));
    try std.testing.expectEqual(Size{ .size = 3000, .needed = 3000 }, try sizeOf(fx.c, arena, "t/s/firefly/-/e/s01", .{ .files = null }));
    // A season covers its episodes, whose keys aren't under its own.
    try std.testing.expectEqual(@as(usize, 3), (try covered(fx.c, arena, "t/s/firefly/-/e/s01")).len);
    try std.testing.expectEqualStrings("t/s/firefly/-/e/s01e01", (try covered(fx.c, arena, "t/s/firefly/-/e/s01"))[0]);

    // Chosen, then none.
    try setNext(fx.c, arena, "t/s/firefly/-", .all);
    try std.testing.expectEqual(Choice.all, (try nexts(fx.c, arena))[0].choice);
    try setNext(fx.c, arena, "t/s/firefly/-", null);
    try std.testing.expectEqual(0, (try nexts(fx.c, arena)).len);
}

test "a build's download records before, by item and quality, are converted to copies' keys, once" {
    const fx = try Fixture.open(std.testing.io);
    defer fx.close();
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    try fx.c.setLocal("downloads/file/t/m/alien/1979/v/-", "Alien (1979).m4v\t1080p\t7");
    try fx.c.setLocal("downloads/at/t/m/alien/1979/v/-", "5000");
    try convertRecords(fx.c, arena);
    try convertRecords(fx.c, arena);
    const files = try download.localFiles(fx.c, arena);
    try std.testing.expectEqual(@as(usize, 1), files.len);
    try std.testing.expectEqualStrings("t/m/alien/1979/v/-/r/1080p", files[0].key);
    try std.testing.expectEqual(@as(u64, 7), files[0].size);
    try std.testing.expectEqual(@as(u64, 5000), try download.fetchedAt(fx.c, arena, "t/m/alien/1979/v/-/r/1080p"));
}

test "fuzz: any series' choice or item key (another device's, or this one's own) reads or is refused" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    try std.testing.fuzz({}, fuzzChoice, .{ .corpus = try @import("../fuzz.zig").seeds(arena_state.allocator(), &.{ "all", "3", "1000000", "e/s03e17", "e/s2024e0312/p/1", "e/s00-the-gathering" }) });
}

fn fuzzChoice(_: void, smith: *std.testing.Smith) !void {
    var buf: [256]u8 = undefined;
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const text = @import("../fuzz.zig").bytes(smith, &buf);
    if (Choice.parse(text)) |c| {
        if (c == .next) try std.testing.expect(c.next >= 1 and c.next <= 1000);
        try std.testing.expectEqual(c, Choice.parse(try c.write(arena_state.allocator())).?);
    }
    _ = episodeCode(text);
}
