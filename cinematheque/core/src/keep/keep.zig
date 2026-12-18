//! What video keeps downloaded, as Freight plans it ([keep.zig](../../../../freight/src/keep.zig))
//! and fetches it ([download.zig](../../../../freight/src/download.zig)):
//! a title's, season's, or item's files, in the quality most have; a
//! series' next episodes, as it's watched, or all of them; and watched ones
//! done with. Freight keeps the records, plans the files, and sizes and
//! reports them; video says which files an item's are, and which it keeps.

const std = @import("std");
const Fixture = @import("../fixture.zig").Fixture;
const Db = @import("ferry").api.Collection;
const Io = std.Io;
const sources_ = @import("freight").sources;
const titles = @import("../video/titles.zig");
const tiles = @import("../views/tiles.zig");
const download = @import("freight").download;
const fkeep = @import("freight").keep;
const video = @import("../video/video.zig");
const race = @import("freight").race;
const testkit = @import("freight").testkit;
/// Freight over a collection, as Cinematheque gives it.
const freightOf = @import("../app/app.zig").freight;

/// Items wanted by hand, each in a quality (`downloads/want/<item>`).
pub const wants: fkeep.Wants = .{ .prefix = "downloads/want/" };
/// Series' choices of episodes (`downloads/next/<title>`).
pub const nexts: fkeep.Nexts = .{ .prefix = "downloads/next/" };
/// Which of a series' episodes download, as it's watched: the `next` N
/// after where this person is (and the one in progress), specials aside,
/// or `all` of them, specials too, kept however they're watched.
pub const Choice = fkeep.Choice;
pub const Size = fkeep.Size;

/// How a device picks an item's quality to download where none's given (a
/// series' next episodes; a title downloaded without one), its own setting:
/// the quality most of a title's or season's items have (`commonest`, a
/// Mac's, whose picker gives one); or each item's, ranked as Play ranks
/// (`titles.weight`: there before on a drive unplugged, then in a format
/// Apple's players play, then by resolution, unknown last): the least of at
/// least `smaller` lines, else the least (`smaller`, a phone's); or the
/// most of at most `playing` lines, else the least above, as Play picks
/// (`playing`).
pub const Quality = union(enum) {
    commonest,
    smaller: u32,
    playing: u32,

    /// Its ranking, unless it's `commonest`.
    fn rank(q: Quality) ?titles.Rank {
        return switch (q) {
            .commonest => null,
            .smaller => |n| .{ .smaller = n },
            .playing => |n| .{ .playing = n },
        };
    }
};

/// A device's own download settings (local, never synced): how it picks
/// qualities, and whether a download watched since it came goes, whoever
/// asked for it, unless it's the only copy (`delete_watched`); without, only
/// a series' next episodes go once watched.
pub const Prefs = struct {
    quality: Quality = .commonest,
    delete_watched: bool = false,

    const key = "downloads/prefs";

    /// As kept (`smaller 720`, `playing 1080`, then ` delete-watched`), the
    /// defaults if never set; a word this build doesn't know, ignored.
    pub fn load(db: *Db, arena: std.mem.Allocator) !Prefs {
        const text = db.getLocal(arena, key) catch |err| switch (err) {
            error.NoSuchKey => return .{},
            else => |e| return e,
        };
        var out: Prefs = .{};
        var words = std.mem.tokenizeScalar(u8, text, ' ');
        while (words.next()) |w| {
            if (std.mem.eql(u8, w, "delete-watched")) {
                out.delete_watched = true;
            } else if (std.mem.eql(u8, w, "smaller") or std.mem.eql(u8, w, "playing")) {
                const lines = std.fmt.parseInt(u32, words.next() orelse break, 10) catch continue;
                out.quality = if (w[0] == 's') .{ .smaller = lines } else .{ .playing = lines };
            }
        }
        return out;
    }

    /// Keeps them, writing only if they changed.
    pub fn save(p: Prefs, db: *Db, arena: std.mem.Allocator) !void {
        const quality = switch (p.quality) {
            .commonest => "",
            .smaller => |n| try std.fmt.allocPrint(arena, "smaller {d}", .{n}),
            .playing => |n| try std.fmt.allocPrint(arena, "playing {d}", .{n}),
        };
        const text = try std.mem.join(arena, " ", if (p.delete_watched) &.{ quality, "delete-watched" } else &.{quality});
        const trimmed = std.mem.trim(u8, text, " ");
        if (std.meta.eql(try load(db, arena), p)) return;
        try db.setLocal(key, trimmed);
    }
};

/// Video's items, as Freight plans them: a title's (`t/m/alien/1979`), a
/// season's (`t/s/firefly/-/e/s01`), a version's (its parts, if it has no
/// whole file), or an item's (`t/s/firefly/-/e/s01e02`, that file alone)
/// files, each title read once.
const Video = struct {
    db: *Db,
    details: std.StringHashMapUnmanaged(?titles.Detail) = .empty,
    /// How this device picks an item's quality where none's given.
    quality: Quality = .commonest,

    fn items(v: *Video) fkeep.Items {
        return .{ .context = v, .wants = wants, .files = files, .item_of = itemOf, .takes = video.takes };
    }

    /// A title's details, read once.
    fn detail(v: *Video, arena: std.mem.Allocator, title: []const u8) !?titles.Detail {
        if (v.details.get(title)) |d| return d;
        const d = try titles.detail(v.db, arena, title);
        try v.details.put(arena, try arena.dupe(u8, title), d);
        return d;
    }

    /// The copies' keys of `key`'s files, each item's of `quality` if given
    /// (else, as players play it, the nearest at or below its resolution,
    /// else above), else of the quality most of them have, so a season
    /// comes alike.
    fn files(context: *anyopaque, arena: std.mem.Allocator, key: []const u8, quality: []const u8) anyerror![]const []const u8 {
        const v: *Video = @ptrCast(@alignCast(context));
        const title_end = titles.prefixSegments(key, 4) orelse return error.NotFound;
        const d = try v.detail(arena, key[0..title_end]) orelse return error.NotFound;
        return copiesOf(arena, d, if (title_end < key.len) key[title_end + 1 ..] else "", if (quality.len > 0) quality else null, v.quality);
    }
};

/// Freight's planner over video's items, and the `Video` it plans by,
/// whose titles' details a plan reads too.
const Planned = struct {
    planner: fkeep.Planner,
    video: *Video,
};

fn planner(db: *Db, arena: std.mem.Allocator) !Planned {
    const v = try arena.create(Video);
    v.* = .{ .db = db, .quality = (try Prefs.load(db, arena)).quality };
    return .{ .planner = try fkeep.Planner.init(freightOf(db), arena, v.items()), .video = v };
}

/// The files of `key` (see `Video.files`), but those in this device's own
/// folders, here already.
pub fn plan(db: *Db, arena: std.mem.Allocator, key: []const u8, quality: ?[]const u8) ![]const download.File {
    var p = (try planner(db, arena)).planner;
    return p.filesOf(arena, key, quality orelse "");
}

fn copiesOf(arena: std.mem.Allocator, d: titles.Detail, below: []const u8, quality: ?[]const u8, rule: Quality) ![]const []const u8 {
    var items: std.ArrayList(titles.Item) = .empty;
    const exact = hasItem(d, below);
    for (d.items.items) |item| if (covers(item.key, below, exact)) try items.append(arena, item);
    if (items.items.len == 0) return error.NotFound;
    const rank = if (quality == null) rule.rank() else null;
    const label = quality orelse if (rank == null) commonest(items.items) else "";

    var out: std.ArrayList([]const u8) = .empty;
    for (items.items) |item| {
        if (rank) |by| {
            const r = pick(item.qualities.items, by) orelse continue;
            try out.append(arena, try titles.copyKey(arena, try std.fmt.allocPrint(arena, "{s}/{s}", .{ d.key, item.key }), r.label));
            continue;
        }
        const r = for (item.qualities.items) |r| {
            if (std.mem.eql(u8, r.label, label)) break r;
        } else nearest(item.qualities.items, label) orelse if (quality != null) continue else item.qualities.items[0];
        try out.append(arena, try titles.copyKey(arena, try std.fmt.allocPrint(arena, "{s}/{s}", .{ d.key, item.key }), r.label));
    }
    return out.items;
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

/// An item's quality by `rank`, null if it has none; of equals, the
/// first. Ranked as Play ranks (`titles.weight`), each quality's height by
/// its label (`video.height`). Limit: Play's height is its label's, else
/// its name's (views.zig), which a download hasn't; they differ only where
/// normalizing a name into its label joined its digits (`5.1.1080p`).
pub fn pick(qualities: []const titles.Quality, rank: titles.Rank) ?titles.Quality {
    var best: ?titles.Quality = null;
    var most: i64 = 0;
    for (qualities) |q| {
        const w = titles.weight(rank, q.weighed(video.height(q.label, q.label)));
        if (best == null or w > most) {
            best = q;
            most = w;
        }
    }
    return best;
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

/// Wants a title's, season's, or item's files kept (see `plan`), in a
/// quality (empty for the one most of its items have): each item as of
/// now, so one deleted by hand isn't fetched again. They stay, watched or
/// not, until deleted.
pub fn want(db: *Db, arena: std.mem.Allocator, key: []const u8, quality: []const u8) !void {
    for (try plan(db, arena, key, if (quality.len > 0) quality else null)) |f| {
        const c = titles.copyOf(f.key).?;
        try wants.set(db, arena, c.item, c.quality);
    }
}

/// Downloads watched since they were fetched that another source holds
/// alike: done with, to delete. Only a series' next episodes (not wanted by
/// hand, nor all of their series chosen), unless this device deletes every
/// download watched (`Prefs.delete_watched`). The only copy stays.
pub fn finishedWith(db: *Db, arena: std.mem.Allocator, source: sources_.Source) ![]download.Held {
    return (try watchedDownloads(db, arena, source)).done;
}

/// Of the downloads done with but for being the only copy, the items (full
/// keys), as a device deleting every download watched says it keeps them.
pub fn keptWatched(db: *Db, arena: std.mem.Allocator, source: sources_.Source) ![]const []const u8 {
    return (try watchedDownloads(db, arena, source)).only;
}

const Watched = struct {
    done: []download.Held,
    only: []const []const u8,
};

fn watchedDownloads(db: *Db, arena: std.mem.Allocator, source: sources_.Source) !Watched {
    const prefs = try Prefs.load(db, arena);
    const only = try fkeep.Only.load(freightOf(db), arena);
    // Series whose every episode is chosen keep them, watched or not.
    var all: std.StringHashMapUnmanaged(void) = .empty;
    for (try nexts.all(db, arena)) |n| if (n.choice == .all) try all.put(arena, n.group, {});
    var out: std.ArrayList(download.Held) = .empty;
    var kept: std.ArrayList([]const u8) = .empty;
    for (try download.held(db, arena, source)) |h| {
        const item = (titles.copyOf(h.key) orelse continue).item;
        if (!prefs.delete_watched) {
            if (try wants.of(db, arena, item) != null) continue;
            if (titles.prefixSegments(item, 4)) |end| if (all.contains(item[0..end])) continue;
        }
        const at = try download.fetchedAt(db, arena, h.key);
        const watched_ms = try watchedAt(db, arena, item) orelse continue;
        if (watched_ms <= at) continue;
        if (try only.is(db, arena, h.key, h.size)) {
            if (prefs.delete_watched) try kept.append(arena, item);
            continue;
        }
        try out.append(arena, h);
    }
    return .{ .done = out.items, .only = kept.items };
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
    var p = try planner(db, arena);
    return sizeIn(&p, arena, key, measure);
}

/// As `sizeOf`, by a planner read once.
fn sizeIn(planned: *Planned, arena: std.mem.Allocator, key: []const u8, measure: Measure) !Size {
    const p = &planned.planner;
    const c = switch (measure) {
        .files => |quality| return p.size(p.filesOf(arena, key, quality orelse "") catch |err| switch (err) {
            error.NotFound => return .{},
            else => |e| return e,
        }),
        .choice => |c| c,
    };
    const v = planned.video;
    var out: Size = .{};
    for (try aheadIn(arena, try v.detail(arena, key) orelse return out, c)) |item| {
        const files = p.filesOf(arena, try std.fmt.allocPrint(arena, "{s}/{s}", .{ key, item }), "") catch |err| switch (err) {
            error.NotFound => continue,
            else => |e| return e,
        };
        const s = p.size(files);
        out.size +|= s.size;
        out.needed +|= s.needed;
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
    var p = try planner(db, arena);
    for (measures, out) |m, *o| o.* = try sizeIn(&p, arena, key, m);
    return out;
}

/// This device's downloads, as players show them: Freight's report
/// (`dir`, `source`, the files `held`, `free`, `floor`, its own records'
/// `files`), each held file's and the one `fetching`'s item and quality;
/// `wanted`; `next`, series whose episodes download as they're watched
/// (`title`, and `choice`), and `ahead`, the episodes (full item keys)
/// they come to now; and, from `live`, whether reconciling is `running`,
/// with `done_mb` of `total_mb`, and the files its last pass left for want
/// of room (`no_room`); and the Downloaded shelf's tiles (`shelf`).
pub const Report = struct {
    dir: ?[]const u8,
    source: ?[]const u8,
    held: []const HeldReport,
    wanted: []const fkeep.Want,
    next: []const fkeep.Next,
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
    /// The Downloaded shelf's tiles (see `shelfOf`).
    shelf: []const ShelfTile,
    /// Items watched that a device deleting what's watched keeps, as they're
    /// the only copies (`keptWatched`).
    kept_watched: []const []const u8,
};
pub const HeldReport = struct { item: []const u8, quality: []const u8, size: u64, only: bool };
pub const FetchingReport = struct { item: []const u8, done: u64, size: u64 };

/// A tile on the Downloaded shelf, by its ID (`t/m/alien/1979`,
/// `t/s/firefly/-#1`): `held`, a file of it here and nothing of it to come;
/// or `coming`, an item of it asked for here (by hand, or its series' next)
/// not yet here whole, waiting its turn or for room or under way, `size`
/// the bytes its items to come come to and `here` those here, the file
/// under way's part too.
pub const ShelfTile = struct {
    id: []const u8,
    state: ShelfState,
    size: u64 = 0,
    here: u64 = 0,
};
pub const ShelfState = enum { held, coming };

/// The Downloaded shelf: every tile with a file here (`held`'s, or this
/// device's own records' `files`), and every one with an item asked for
/// (`wanted`, `ahead`) not yet here whole (see `ShelfTile`), each once, in
/// no order (players sort it as any shelf). An item in this device's own
/// folders, nothing to fetch, or one no title holds any longer, isn't
/// coming. By `planned`, the report's, whose titles' details its `ahead`
/// read already; null only if nothing's asked for.
fn shelfOf(planned: ?*Planned, arena: std.mem.Allocator, held: []const HeldReport, files: []const download.LocalFile, wanted: []const fkeep.Want, ahead_items: []const []const u8, fetching: ?FetchingReport) ![]const ShelfTile {
    var out: std.ArrayList(ShelfTile) = .empty;
    var at: std.StringHashMapUnmanaged(usize) = .empty;
    const Shelf = struct {
        fn tile(o: *std.ArrayList(ShelfTile), a: *std.StringHashMapUnmanaged(usize), ar: std.mem.Allocator, item: []const u8) !?*ShelfTile {
            const id = try tiles.tileId(ar, item) orelse return null;
            const g = try a.getOrPut(ar, id);
            if (!g.found_existing) {
                g.value_ptr.* = o.items.len;
                try o.append(ar, .{ .id = id, .state = .held });
            }
            return &o.items[g.value_ptr.*];
        }
    };
    for (held) |h| _ = try Shelf.tile(&out, &at, arena, h.item);
    for (files) |f| _ = try Shelf.tile(&out, &at, arena, itemOf(f.key));
    if (wanted.len == 0 and ahead_items.len == 0) return out.items;
    // What's asked for, each item once: by hand in its quality, else its
    // series' next in the one most of its files have, as reconciling does.
    const p = &planned.?.planner;
    var seen: std.StringHashMapUnmanaged(void) = .empty;
    const Asked = struct { item: []const u8, quality: []const u8 };
    var asked: std.ArrayList(Asked) = .empty;
    for (wanted) |w| try asked.append(arena, .{ .item = w.item, .quality = w.variant });
    for (ahead_items) |item| try asked.append(arena, .{ .item = item, .quality = "" });
    for (asked.items) |a| {
        if ((try seen.getOrPut(arena, a.item)).found_existing) continue;
        const s = p.size(p.filesOf(arena, a.item, a.quality) catch |err| switch (err) {
            error.NotFound => continue,
            else => |e| return e,
        });
        if (s.needed == 0) continue;
        const t = try Shelf.tile(&out, &at, arena, a.item) orelse continue;
        t.state = .coming;
        t.size +|= s.size;
        var here = s.size - s.needed;
        if (fetching) |f| if (std.mem.eql(u8, f.item, a.item)) {
            here +|= f.done;
        };
        t.here +|= @min(here, s.size);
    }
    return out.items;
}

/// What reconciling, under way or not, has come to, for `report`.
pub const Live = struct {
    running: bool = false,
    done_mb: u32 = 0,
    total_mb: u32 = 0,
    no_room: u32 = 0,
    fetching: ?*download.Fetching = null,
};

pub fn report(io: Io, db: *Db, arena: std.mem.Allocator, live: Live) !Report {
    const r = try fkeep.report(io, freightOf(db), arena, live.fetching);
    const list = try arena.alloc(HeldReport, r.held.len);
    for (r.held, list) |h, *o| o.* = .{ .item = itemOf(h.key), .quality = if (titles.copyOf(h.key)) |c| c.quality else "", .size = h.size, .only = h.only };
    const chosen = try nexts.all(db, arena);
    const wanted = try wants.all(db, arena);
    // One planner, for the shelf, if anything's asked for; its titles'
    // details read once, the next episodes' first.
    var planned: ?Planned = if (chosen.len > 0 or wanted.len > 0) try planner(db, arena) else null;
    // The episodes each series' next ones come to, as of now, by full key.
    var coming: std.ArrayList([]const u8) = .empty;
    if (planned) |*pl| for (chosen) |n| {
        const d = try pl.video.detail(arena, n.group) orelse continue;
        for (try aheadIn(arena, d, n.choice)) |item|
            try coming.append(arena, try std.fmt.allocPrint(arena, "{s}/{s}", .{ n.group, item }));
    };
    const fetching: ?FetchingReport = if (r.fetching) |f| .{ .item = itemOf(f.key), .done = f.done, .size = f.size } else null;
    return .{
        .dir = r.dir,
        .source = r.source,
        .held = list,
        .wanted = wanted,
        .next = chosen,
        .ahead = coming.items,
        .free = r.free,
        .floor = r.floor,
        .running = live.running,
        .done_mb = live.done_mb,
        .total_mb = live.total_mb,
        .no_room = live.no_room,
        .files = r.files,
        .fetching = fetching,
        .shelf = try shelfOf(if (planned) |*pl| pl else null, arena, list, r.files, wanted, coming.items, fetching),
        .kept_watched = if (try download.settings(freightOf(db), arena)) |s| try keptWatched(db, arena, s.source) else &.{},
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
    if (try download.settings(freightOf(db), arena) == null) return error.NoDownloads;
    const title_end = titles.prefixSegments(key, 4) orelse return error.NotFound;
    const below = if (title_end < key.len) key[title_end + 1 ..] else "";
    const exact = if (try titles.detail(db, arena, key[0..title_end])) |d| hasItem(d, below) else false;
    for (try nexts.all(db, arena)) |n| {
        if (!std.mem.eql(u8, n.group, key[0..title_end])) continue;
        for (try ahead(db, arena, n.group, n.choice)) |item| {
            if (!covers(item, below, exact)) continue;
            try nexts.set(db, arena, n.group, null);
            break;
        }
    }
    const scope: Scope = .{ .title = key[0..title_end], .below = below, .exact = exact };
    var v: Video = .{ .db = db };
    return fkeep.remove(io, arena, freightOf(db), writer, v.items(), .{ .context = &scope, .covers = Scope.has });
}

/// Which items a title's, season's, or item's key covers (`below` its
/// title's; `exact`, an item's alone), by their full keys.
const Scope = struct {
    title: []const u8,
    below: []const u8,
    exact: bool,

    fn has(context: *const anyopaque, item: []const u8) bool {
        const sc: *const Scope = @ptrCast(@alignCast(context));
        return sc.holds(item);
    }

    fn holds(sc: *const Scope, item: []const u8) bool {
        const t = sc.title;
        return std.mem.startsWith(u8, item, t) and item.len > t.len and item[t.len] == '/' and covers(item[t.len + 1 ..], sc.below, sc.exact);
    }
};

/// Stops what's coming of a title's, season's, or item's files, leaving
/// what's here (a coming tile's ring): forgets wanting each item it covers
/// not yet here whole, and if its series' choice asks for any such, sets
/// it to none, as choosing Nothing does. Returns the items stopped (full
/// keys), for a file under way to stop.
pub fn stop(db: *Db, arena: std.mem.Allocator, key: []const u8) ![]const []const u8 {
    const title_end = titles.prefixSegments(key, 4) orelse return error.NotFound;
    const title = key[0..title_end];
    var planned = try planner(db, arena);
    const d = try planned.video.detail(arena, title) orelse return error.NotFound;
    const below = if (title_end < key.len) key[title_end + 1 ..] else "";
    const scope: Scope = .{ .title = title, .below = below, .exact = hasItem(d, below) };
    var out: std.ArrayList([]const u8) = .empty;
    for (try wants.all(db, arena)) |w| {
        if (!scope.holds(w.item) or !try isComing(&planned.planner, arena, w.item, w.variant)) continue;
        try wants.unset(db, arena, w.item);
        try out.append(arena, w.item);
    }
    for (try nexts.all(db, arena)) |n| {
        if (!std.mem.eql(u8, n.group, title)) continue;
        var asks = false;
        for (try aheadIn(arena, d, n.choice)) |item| {
            const full = try std.fmt.allocPrint(arena, "{s}/{s}", .{ title, item });
            if (!scope.holds(full) or !try isComing(&planned.planner, arena, full, "")) continue;
            asks = true;
            for (out.items) |o| {
                if (std.mem.eql(u8, o, full)) break;
            } else try out.append(arena, full);
        }
        if (asks) try nexts.set(db, arena, title, null);
    }
    return out.items;
}

/// Whether an item asked for in `quality` (empty: the one most of its
/// files have) isn't here whole, as the shelf has it coming.
fn isComing(p: *fkeep.Planner, arena: std.mem.Allocator, item: []const u8, quality: []const u8) !bool {
    const files = p.filesOf(arena, item, quality) catch |err| switch (err) {
        error.NotFound => return false,
        else => |e| return e,
    };
    return p.size(files).needed > 0;
}

/// What's kept, planned now, for Freight's fetcher: wanted, and kept
/// series' next episodes, but items done with (`finishedWith`), each item
/// once; and this device's downloads done with. A download in neither
/// stays as it is. A wanted item's file with no copy fails the reconcile
/// (`Plan.missing`, `NoSuchKey`), as the person asked for it; a next
/// episode's doesn't, as it's only what may be watched next.
pub fn planNow(db: *Db, arena: std.mem.Allocator) !download.Plan {
    const s = try download.settings(freightOf(db), arena) orelse return error.NoDownloads;
    const done = try finishedWith(db, arena, s.source);
    // Wanted by hand, and watched: no longer wanted, else it'd come again.
    for (done) |h| if (try wants.of(db, arena, itemOf(h.key)) != null) try wants.unset(db, arena, itemOf(h.key));
    var planned = try planner(db, arena);
    const p = &planned.planner;
    for (done) |h| try p.leave(arena, itemOf(h.key));
    try p.keepWanted(arena);
    const v = planned.video;
    for (try nexts.all(db, arena)) |n| {
        const d = try v.detail(arena, n.group) orelse continue;
        for (try aheadIn(arena, d, n.choice)) |item| {
            const full = try std.fmt.allocPrint(arena, "{s}/{s}", .{ n.group, item });
            if (p.has(full)) continue;
            const keys = p.items.files(p.items.context, arena, full, "") catch |err| switch (err) {
                error.NotFound => continue,
                else => |e| return e,
            };
            // Resolved, not `filesOf`: a file with no copy isn't counted missing.
            try p.keep(arena, (try p.resolve(arena, keys)).files);
        }
    }
    return p.plan(done);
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
    try nexts.set(fx.c, arena, "t/s/firefly/-", .{ .next = 2 });
    // Episode 1 watched: 2 and 3 are next.
    try titles.markWatched(fx.c, keys[1]);

    var memory: race.Memory = .{};
    defer memory.deinit(gpa);
    var done = try download.reconcile(io, gpa, arena, &served.client, &memory, freightOf(fx.c), null, 5, try planNow(fx.c, arena), 0, null, null);
    try std.testing.expectEqual(3, done.fetched);
    try std.testing.expectEqual(1, done.away);
    try std.testing.expectEqual(0, done.failed);
    try wants.unset(fx.c, arena, "t/m/brazil/1985/v/-");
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
    try nexts.set(fx.c, arena, "t/s/firefly/-", .all);
    try std.testing.expectEqual(0, (try finishedWith(fx.c, arena, s.source)).len);
    try nexts.set(fx.c, arena, "t/s/firefly/-", .{ .next = 2 });
    try std.testing.expectEqual(1, (try finishedWith(fx.c, arena, s.source)).len);
    // Watched, but the only copy (the NAS lost it): never deleted.
    try r.write(9, try std.fmt.allocPrint(arena, "{s}/r/-", .{keys[3]}), nas_field, "");
    try std.testing.expectEqual(0, (try finishedWith(fx.c, arena, s.source)).len);

    // Deleted by hand: forgotten. Removed: deleted, and no longer wanted.
    try dir.deleteFile(io, "downloads/Firefly/S01E04.mp4");
    try nexts.set(fx.c, arena, "t/s/firefly/-", null);
    _ = try download.reconcile(io, gpa, arena, &served.client, &memory, freightOf(fx.c), null, 10, try planNow(fx.c, arena), 0, null, null);
    try std.testing.expectEqual(2, (try download.held(fx.c, arena, s.source)).len);
    try std.testing.expectEqual(1, try remove(io, arena, fx.c, null, "t/m/alien/1979"));
    try std.testing.expectEqual(0, (try wants.all(fx.c, arena)).len);
    try std.testing.expectEqual(1, (try download.held(fx.c, arena, s.source)).len);
    // A season removed whose series' choice asks for it: the choice is
    // stopped, else reconciling would fetch it again.
    try nexts.set(fx.c, arena, "t/s/firefly/-", .all);
    _ = try remove(io, arena, fx.c, null, "t/s/firefly/-/e/s01");
    try std.testing.expectEqual(0, (try nexts.all(fx.c, arena)).len);
}

test "the Downloaded shelf: what's here, and what's asked for from the moment it is, until it's here or removed" {
    const io = std.testing.io;
    const gpa = std.testing.allocator;
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const served = try testkit.Served.start(arena, "nas");
    defer served.stop();
    const dir = served.tmp.dir;
    const paths = [_][]const u8{ "Alien (1979).mp4", "Brazil (1985).mp4", "Firefly/S01E01.mp4", "Firefly/S01E02.mp4" };
    try dir.createDirPath(io, "nas/Firefly");
    for (paths) |p| try dir.writeFile(io, .{ .sub_path = try std.fmt.allocPrint(arena, "nas/{s}", .{p}), .data = try arena.alloc(u8, 1000) });
    const fx = try Fixture.open(std.testing.io);
    defer fx.close();
    const r = fx.replica();
    const nas = try video.addSource(fx.c, served.url, .{});
    const nas_field = try std.fmt.allocPrint(arena, sources_.copy_field ++ "{s}", .{&nas});
    const keys = [_][]const u8{ "t/m/alien/1979/v/-", "t/m/brazil/1985/v/-", "t/s/firefly/-/e/s01e01", "t/s/firefly/-/e/s01e02" };
    try r.write(2, "t/m/alien/1979", "name", "Alien");
    try r.write(2, "t/m/brazil/1985", "name", "Brazil");
    try r.write(2, "t/s/firefly/-", "name", "Firefly");
    for (keys, paths) |k, p| try r.write(2, try std.fmt.allocPrint(arena, "{s}/r/-", .{k}), nas_field, try std.fmt.allocPrint(arena, "{s}\t1000\t1", .{p}));
    try download.configure(freightOf(fx.c), arena, try std.fmt.allocPrint(arena, "{s}/downloads", .{served.root}), "http://hal.local:8008/downloads/");

    const Shelf = struct {
        fn of(db: *Db, a: std.mem.Allocator) ![]const ShelfTile {
            return (try report(std.testing.io, db, a, .{})).shelf;
        }
        fn find(shelf: []const ShelfTile, id: []const u8) ?ShelfTile {
            for (shelf) |t| if (std.mem.eql(u8, t.id, id)) return t;
            return null;
        }
    };
    try std.testing.expectEqual(0, (try Shelf.of(fx.c, arena)).len);
    // Asked for, nothing here yet: coming, at once.
    try want(fx.c, arena, "t/m/alien/1979", "");
    var shelf = try Shelf.of(fx.c, arena);
    try std.testing.expectEqual(1, shelf.len);
    try std.testing.expectEqual(ShelfState.coming, shelf[0].state);
    try std.testing.expectEqual(1000, shelf[0].size);
    try std.testing.expectEqual(0, shelf[0].here);
    // Here: held.
    var memory: race.Memory = .{};
    defer memory.deinit(gpa);
    _ = try download.reconcile(io, gpa, arena, &served.client, &memory, freightOf(fx.c), null, 5, try planNow(fx.c, arena), 0, null, null);
    shelf = try Shelf.of(fx.c, arena);
    try std.testing.expectEqual(1, shelf.len);
    try std.testing.expectEqualStrings("t/m/alien/1979", shelf[0].id);
    try std.testing.expectEqual(ShelfState.held, shelf[0].state);
    // Another wanted by hand, and a series' next two, a season's tile.
    try want(fx.c, arena, "t/m/brazil/1985", "");
    try nexts.set(fx.c, arena, "t/s/firefly/-", .{ .next = 2 });
    shelf = try Shelf.of(fx.c, arena);
    try std.testing.expectEqual(3, shelf.len);
    try std.testing.expectEqual(ShelfState.held, Shelf.find(shelf, "t/m/alien/1979").?.state);
    try std.testing.expectEqual(ShelfState.coming, Shelf.find(shelf, "t/m/brazil/1985").?.state);
    const season = Shelf.find(shelf, "t/s/firefly/-#1").?;
    try std.testing.expectEqual(ShelfState.coming, season.state);
    try std.testing.expectEqual(2000, season.size);
    // Removed before it came: off the shelf.
    _ = try remove(io, arena, fx.c, null, "t/m/brazil/1985");
    shelf = try Shelf.of(fx.c, arena);
    try std.testing.expectEqual(2, shelf.len);
    try std.testing.expect(Shelf.find(shelf, "t/m/brazil/1985") == null);
    // The season come whole: held.
    _ = try download.reconcile(io, gpa, arena, &served.client, &memory, freightOf(fx.c), null, 6, try planNow(fx.c, arena), 0, null, null);
    try std.testing.expectEqual(ShelfState.held, Shelf.find(try Shelf.of(fx.c, arena), "t/s/firefly/-#1").?.state);
}

test "stopping a coming season stops what's coming and leaves what's here" {
    const io = std.testing.io;
    const gpa = std.testing.allocator;
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const served = try testkit.Served.start(arena, "nas");
    defer served.stop();
    const dir = served.tmp.dir;
    const paths = [_][]const u8{ "Firefly/S01E01.mp4", "Firefly/S01E02.mp4", "Firefly/S01E03.mp4" };
    try dir.createDirPath(io, "nas/Firefly");
    for (paths) |p| try dir.writeFile(io, .{ .sub_path = try std.fmt.allocPrint(arena, "nas/{s}", .{p}), .data = try arena.alloc(u8, 1000) });
    const fx = try Fixture.open(std.testing.io);
    defer fx.close();
    const r = fx.replica();
    const nas = try video.addSource(fx.c, served.url, .{});
    const nas_field = try std.fmt.allocPrint(arena, sources_.copy_field ++ "{s}", .{&nas});
    const keys = [_][]const u8{ "t/s/firefly/-/e/s01e01", "t/s/firefly/-/e/s01e02", "t/s/firefly/-/e/s01e03" };
    try r.write(2, "t/s/firefly/-", "name", "Firefly");
    for (keys, paths) |k, p| try r.write(2, try std.fmt.allocPrint(arena, "{s}/r/-", .{k}), nas_field, try std.fmt.allocPrint(arena, "{s}\t1000\t1", .{p}));
    try download.configure(freightOf(fx.c), arena, try std.fmt.allocPrint(arena, "{s}/downloads", .{served.root}), "http://hal.local:8008/downloads/");

    // The first episode here, wanted by hand; then the next 3 chosen, and
    // the third wanted by hand too: the season coming.
    try want(fx.c, arena, keys[0], "");
    var memory: race.Memory = .{};
    defer memory.deinit(gpa);
    _ = try download.reconcile(io, gpa, arena, &served.client, &memory, freightOf(fx.c), null, 5, try planNow(fx.c, arena), 0, null, null);
    try nexts.set(fx.c, arena, "t/s/firefly/-", .{ .next = 3 });
    try want(fx.c, arena, keys[2], "");
    try std.testing.expectEqual(ShelfState.coming, (try report(io, fx.c, arena, .{})).shelf[0].state);

    // Stopped: the choice none, the third unwanted, the first kept.
    const stopped = try stop(fx.c, arena, "t/s/firefly/-/e/s01");
    try std.testing.expectEqual(2, stopped.len);
    try std.testing.expectEqual(0, (try nexts.all(fx.c, arena)).len);
    const wanted = try wants.all(fx.c, arena);
    try std.testing.expectEqual(1, wanted.len);
    try std.testing.expectEqualStrings(keys[0], wanted[0].item);
    const shelf = (try report(io, fx.c, arena, .{})).shelf;
    try std.testing.expectEqual(1, shelf.len);
    try std.testing.expectEqual(ShelfState.held, shelf[0].state);
    // Reconciling deletes nothing, and fetches nothing.
    const done = try download.reconcile(io, gpa, arena, &served.client, &memory, freightOf(fx.c), null, 6, try planNow(fx.c, arena), 0, null, null);
    try std.testing.expectEqual(0, done.fetched);
    try std.testing.expectEqual(0, done.deleted);
    try std.testing.expectEqual(1, (try download.localFiles(fx.c, arena)).len);
}

test "a wanted item with no copy to fetch fails; a next episode with none doesn't" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const fx = try Fixture.open(std.testing.io);
    defer fx.close();
    const r = fx.replica();
    const nas = try video.addSource(fx.c, "http://127.0.0.1:1/", .{});
    const nas_field = try std.fmt.allocPrint(arena, sources_.copy_field ++ "{s}", .{&nas});
    try r.write(2, "t/m/alien/1979", "name", "Alien");
    try r.write(2, "t/s/firefly/-", "name", "Firefly");
    // The second episode's only copy is on a path unfit to fetch to.
    try r.write(2, "t/m/alien/1979/v/-/r/-", nas_field, "Alien (1979).mp4\t1000\t1");
    try r.write(2, "t/s/firefly/-/e/s01e01/r/-", nas_field, "Firefly/S01E01.mp4\t1001\t1");
    try r.write(2, "t/s/firefly/-/e/s01e02/r/-", nas_field, ".hidden/S01E02.mp4\t1002\t1");
    const downloads = try std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    try download.configure(freightOf(fx.c), arena, downloads, "http://hal.local:8008/downloads/");
    try nexts.set(fx.c, arena, "t/s/firefly/-", .{ .next = 2 });

    var p = try planNow(fx.c, arena);
    try std.testing.expectEqual(0, p.missing);
    try std.testing.expectEqual(1, p.files.len);
    // Alien wanted, then its only copy moved to such a path.
    try want(fx.c, arena, "t/m/alien/1979", "");
    try r.write(3, "t/m/alien/1979/v/-/r/-", nas_field, ".hidden/Alien (1979).mp4\t1000\t1");
    p = try planNow(fx.c, arena);
    try std.testing.expectEqual(1, p.missing);
    try std.testing.expectEqual(1, p.files.len);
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
    try nexts.set(fx.c, arena, "t/s/firefly/-", .all);
    try std.testing.expectEqual(Choice.all, (try nexts.all(fx.c, arena))[0].choice);
    try nexts.set(fx.c, arena, "t/s/firefly/-", null);
    try std.testing.expectEqual(0, (try nexts.all(fx.c, arena)).len);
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

test "fuzz: any episode's key (another device's, or this one's own) reads or is refused" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    try std.testing.fuzz({}, fuzzEpisode, .{ .corpus = try @import("../fuzz.zig").seeds(arena_state.allocator(), &.{ "e/s03e17", "e/s2024e0312/p/1", "e/s00-the-gathering" }) });
}

fn fuzzEpisode(_: void, smith: *std.testing.Smith) !void {
    var buf: [256]u8 = undefined;
    const text = @import("../fuzz.zig").bytes(smith, &buf);
    _ = episodeCode(text);
}
