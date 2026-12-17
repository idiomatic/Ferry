//! Covers and metadata, for browsing by cover art.
//!
//! Fields, beside titles' (../video/titles.zig) and Freight's
//! copies:
//! * on a title's key: `art`, its cover; for a series, `art:s01`, `art:s02`,
//!   and so on, its seasons'; `shape` (and `shape:s01`...), each cover's
//!   width and height (`667x1000`), for players to lay it out before it
//!   loads (`-` if its image isn't a JPEG they can be read from);
//!   `description`, `genre`, `released`, `network`, and `rating`; a
//!   movie's `artist` and credits (`directors`, `cast`, `producers`,
//!   `screenwriters`, each its names a line), and its `audio` and
//!   `subtitles` tracks (tracks.zig, a line each).
//! * on an item's key: `title` (an episode's), `description`, and
//!   `duration` (milliseconds); an episode's `artist`, credits, and
//!   tracks.
//!
//! A cover is a byte range of a file in a source, `<source> TAB
//! <path> TAB <offset> TAB <length> TAB <stamp>`, where the stamp is what
//! describing read it from (see `readStamp`), so a title is described
//! again only when that changes. A cover is a sidecar image beside the video, by Plex,
//! Jellyfin, and Kodi convention, or else the one an MP4 embeds. Images
//! don't replicate: players fetch them from sources by range request.

const std = @import("std");
const Fixture = @import("../fixture.zig").Fixture;
const Db = @import("ferry").api.Collection;
const deadline = @import("ferry").net.deadline;
const Io = std.Io;
const sources_ = @import("freight").sources;
const titles = @import("../video/titles.zig");
const naming = @import("../video/naming.zig");
const video = @import("../video/video.zig");
const Count = @import("ferry").api.Count;
const crawl = @import("freight").crawl;
const mp4 = @import("mp4.zig");
const url = @import("ferry").net.url;
const jpeg = @import("jpeg.zig");
const client_ = @import("ferry").net.client;
const reach = @import("freight").reach;
const testkit = @import("freight").testkit;
/// Freight over a collection, as Cinematheque gives it.
const freightOf = @import("../app/app.zig").freight;

pub const Cover = struct {
    source: []const u8,
    path: []const u8,
    offset: u64,
    length: u64,
    stamp: []const u8,

    pub fn parse(value: []const u8) ?Cover {
        var parts = std.mem.splitScalar(u8, value, '\t');
        const source = parts.next() orelse return null;
        const path = parts.next() orelse return null;
        const offset = std.fmt.parseInt(u64, parts.next() orelse return null, 10) catch return null;
        const length = std.fmt.parseInt(u64, parts.next() orelse return null, 10) catch return null;
        return .{ .source = source, .path = path, .offset = offset, .length = length, .stamp = parts.rest() };
    }

    pub fn format(c: Cover, arena: std.mem.Allocator) ![]u8 {
        return std.fmt.allocPrint(arena, "{s}\t{s}\t{d}\t{d}\t{s}", .{ c.source, c.path, c.offset, c.length, c.stamp });
    }
};

pub const Stats = struct {
    covers: usize = 0,
    described: usize = 0,
    unchanged: usize = 0,
    failed: usize = 0,
    /// Passed by, their source's texts at its budget, for its next crawl.
    waiting: usize = 0,
};

/// What describes one movie or season: the file to read, and where its
/// cover and metadata go.
pub const Target = struct {
    title_key: []const u8,
    item_key: []const u8,
    /// `art` or `art:s01`.
    field: []const u8,
    path: []const u8,
    stamp: []const u8,
    episode: u32,
    is_episode: bool,
};

pub fn isImage(path: []const u8) bool {
    const ext = std.fs.path.extension(path);
    return std.ascii.eqlIgnoreCase(ext, ".jpg") or std.ascii.eqlIgnoreCase(ext, ".jpeg") or std.ascii.eqlIgnoreCase(ext, ".png");
}

/// A source and its crawl's listing.
pub const Crawled = struct {
    source: sources_.Source,
    entries: []const crawl.Entry,
};

const ImageFile = struct { path: []const u8, stamp: []const u8 };

/// Describing one movie or season: its target, and the file to read.
pub const Job = struct {
    target: Target,
    source: sources_.Source,
    sidecar: ?ImageFile,
    /// An unchanged cover still without its shape, to read it for alone
    /// (one request, for covers described before shapes were).
    shape_for: ?Cover = null,
    /// Other MP4s of its title or season, tried in turn (`max_tries` in
    /// all) if its own has no cover, as one episode's or quality's file may
    /// have none where another's has.
    others: []const Job = &.{},
    /// Its item alone, not its title's cover (`planItems`, the sweep of
    /// items no describing read).
    item_only: bool = false,
    /// A cover whose source is gone from the library, its file unchanged
    /// at this job's (a source moved, the old removed once the new was
    /// crawled): recorded at this one, nothing read.
    carried: ?Cover = null,

    /// The file the cover comes from.
    fn imageFile(j: Job) ImageFile {
        return j.sidecar orelse .{ .path = j.target.path, .stamp = j.target.stamp };
    }

    /// What describing read it from: the cover's file's size and time; the
    /// video's too, if the cover is a sidecar, as its metadata is read all
    /// the same (a sort name a tool adds later, say); and what describing
    /// reads (`reads`), so a title described before it read more is
    /// described again, once, by whichever device crawls it first.
    fn readStamp(j: Job, arena: std.mem.Allocator) ![]const u8 {
        if (j.sidecar) |s| return std.fmt.allocPrint(arena, "{s}\t{s}\t{s}", .{ s.stamp, j.target.stamp, reads });
        return std.fmt.allocPrint(arena, "{s}\t{s}", .{ j.target.stamp, reads });
    }
};

/// What describing reads, by version: `r2`, an MP4's sort names too;
/// `r3`, its credits, artist, and rating; `r4`, its audio and subtitle
/// tracks.
const reads = "r4";

/// Marks a cover recorded as none from an MP4 once its title's other MP4s
/// were tried (`Job.others`), so it isn't tried again until its file
/// changes; one without it (recorded before they were tried) is.
const tried = "\ttried";

/// How many MP4s of a title or season are read for a cover, at most.
const max_tries = 4;

pub const Plan = struct {
    jobs: []Job,
    unchanged: usize,
};

/// Plans describing the movies and seasons the `crawled` sources hold:
/// one file for each, keeping the one already described while its file
/// is unchanged, else a sidecar image, else an MP4, else any file; jobs for
/// those to describe, in title order. A title held in several sources
/// (e.g., one per quality) is described from one of them; one described
/// from a source not crawled now (another drive, a NAS crawled lately)
/// stays while that source does, unless a better file is crawled (an
/// image, then an MP4): else a drive's MKVs, crawled alone as it's plugged
/// in, replaced a NAS's MP4s' covers with none. One whose source is gone
/// from the library, its file unchanged at one crawled (a source moved), is
/// carried there, nothing read (`Job.carried`).
pub fn plan(db: *Db, arena: std.mem.Allocator, crawled: []const Crawled) !Plan {
    var candidates: std.StringArrayHashMapUnmanaged(std.ArrayList(Job)) = .empty;
    for (crawled) |c| {
        const source = c.source;
        // Its entries are as crawled, where it's reached.
        const base = source.at() orelse continue;
        // Images by their path, lowercased, for sidecars.
        var images: std.StringHashMapUnmanaged(ImageFile) = .empty;
        var targets: std.StringArrayHashMapUnmanaged(Target) = .empty;
        // Every MP4 of each, for a cover if the target's has none.
        var mp4s: std.StringHashMapUnmanaged(std.ArrayList(Target)) = .empty;
        // How many titles each directory holds, so a `poster.jpg` is taken
        // as a movie's only where it's the only one there.
        var titles_in: std.StringHashMapUnmanaged(std.StringHashMapUnmanaged(void)) = .empty;
        const series = try titles.seriesByFolder(arena, base, video.layoutOf(source), c.entries);
        for (c.entries) |entry| {
            if (entry.is_dir or !std.mem.startsWith(u8, entry.url, base)) continue;
            const rel = url.decode(try arena.dupe(u8, entry.url[base.len..])) catch continue;
            const stamp = try std.fmt.allocPrint(arena, "{d}\t{s}", .{ entry.size, entry.mtime });
            if (isImage(rel)) {
                try images.put(arena, try std.ascii.allocLowerString(arena, rel), .{ .path = rel, .stamp = stamp });
                continue;
            }
            if (!video.takes(rel) or video.skipped(rel, video.layoutOf(source).skip)) continue;
            const p = try titles.parseFile(arena, (try titles.named(arena, video.layoutOf(source), rel)).path, &series);
            if (p.kind == .extra or p.title.len == 0) continue;
            const k = try titles.keys(arena, p);
            const is_episode = p.kind == .episode;
            if (is_episode and p.season == null) continue;
            const field = if (is_episode) try std.fmt.allocPrint(arena, "art:s{d:0>2}", .{p.season.?}) else "art";
            const id = try std.fmt.allocPrint(arena, "{s}#{s}", .{ k.title, field });
            // A season's first episode; a movie's standard version (its
            // editions after it); then the first file by name.
            const episode: u32 = if (p.episode) |e| e else if (p.edition != null) 1 else 0;
            const target: Target = .{ .title_key = k.title, .item_key = k.item, .field = field, .path = rel, .stamp = stamp, .episode = episode, .is_episode = is_episode };
            const gop = try targets.getOrPut(arena, id);
            if (!gop.found_existing or episode < gop.value_ptr.episode or (episode == gop.value_ptr.episode and std.mem.lessThan(u8, rel, gop.value_ptr.path)))
                gop.value_ptr.* = target;
            if (isMp4(rel)) {
                const m = try mp4s.getOrPut(arena, id);
                if (!m.found_existing) m.value_ptr.* = .empty;
                try m.value_ptr.append(arena, target);
            }
            const dir = std.fs.path.dirname(rel) orelse "";
            const t = try titles_in.getOrPut(arena, dir);
            if (!t.found_existing) t.value_ptr.* = .empty;
            try t.value_ptr.put(arena, k.title, {});
        }
        for (targets.keys(), targets.values()) |id, t| {
            const gop = try candidates.getOrPut(arena, id);
            if (!gop.found_existing) gop.value_ptr.* = .empty;
            // Its source's other MP4s of it: the same item's (another
            // quality's) first, then the next items', a few at most.
            var others: std.ArrayList(Job) = .empty;
            if (mp4s.get(id)) |all| {
                std.mem.sort(Target, all.items, t, struct {
                    fn less(first: Target, a: Target, b: Target) bool {
                        const a_same = std.mem.eql(u8, a.item_key, first.item_key);
                        const b_same = std.mem.eql(u8, b.item_key, first.item_key);
                        if (a_same != b_same) return a_same;
                        if (a.episode != b.episode) return a.episode < b.episode;
                        return std.mem.lessThan(u8, a.path, b.path);
                    }
                }.less);
                for (all.items) |o| {
                    if (others.items.len == max_tries - 1) break;
                    if (!std.mem.eql(u8, o.path, t.path)) try others.append(arena, .{ .target = o, .source = source, .sidecar = null });
                }
            }
            try gop.value_ptr.append(arena, .{ .target = t, .source = source, .sidecar = findSidecar(arena, &images, &titles_in, t) catch null, .others = others.items });
        }
    }
    var jobs: std.ArrayList(Job) = .empty;
    var unchanged: usize = 0;
    var crawled_ids: std.StringHashMapUnmanaged(void) = .empty;
    // By pointer: a by-value capture's address is one slot every iteration
    // overwrites, so every key would read as the last source's ID.
    for (crawled) |*c| try crawled_ids.put(arena, &c.source.id, {});
    var known: ?std.StringHashMapUnmanaged(sources_.Source) = null;
    next: for (candidates.values()) |list| {
        const first = list.items[0];
        var best = first;
        for (list.items) |j| if (rank(j) > rank(best)) {
            best = j;
        };
        if (try fieldValue(db, arena, first.target.title_key, first.target.field)) |old| if (Cover.parse(old)) |c| {
            // The candidates, and the other MP4s each would try: a cover
            // taken from one of those is as current while it's unchanged.
            var considered: std.ArrayList(Job) = .empty;
            for (list.items) |j| {
                try considered.append(arena, j);
                for (j.others) |o| try considered.append(arena, o);
            }
            for (considered.items) |j| {
                const src = j.imageFile();
                // Kept while unchanged, unless a better file's here now
                // (an MP4 beside the MKV it was described from).
                if (rank(j) < rank(best)) continue;
                // None from an MP4, its title's others not yet tried: again.
                if (c.length == 0 and isMp4(c.path) and !std.mem.endsWith(u8, c.stamp, tried) and considered.items.len > 1) continue;
                const stamp = if (std.mem.endsWith(u8, c.stamp, tried)) c.stamp[0 .. c.stamp.len - tried.len] else c.stamp;
                if (!std.mem.eql(u8, c.path, src.path) or !std.mem.eql(u8, stamp, try j.readStamp(arena))) continue;
                // The same file at another source, its own gone from the
                // library (moved): carried here, nothing read.
                if (!std.mem.eql(u8, c.source, &j.source.id)) {
                    if ((try knownSources(db, arena, &known)).contains(c.source)) continue;
                    var carried = j;
                    carried.carried = c;
                    try jobs.append(arena, carried);
                    continue :next;
                }
                if (c.length > 0 and try fieldValue(db, arena, j.target.title_key, try shapeField(arena, j.target.field)) == null) {
                    var again = j;
                    again.shape_for = c;
                    try jobs.append(arena, again);
                } else unchanged += 1;
                continue :next;
            }
        };
        // Other MP4s to try for a cover, if its own has none: its own
        // source's (gathered above), then other sources' candidates.
        if (best.sidecar == null and isMp4(best.target.path)) {
            var others: std.ArrayList(Job) = .empty;
            try others.appendSlice(arena, best.others);
            for (list.items) |j| if (!std.mem.eql(u8, &j.source.id, &best.source.id) and isMp4(j.target.path)) try others.append(arena, j);
            best.others = others.items[0..@min(others.items.len, max_tries - 1)];
        } else best.others = &.{};
        // Described from a source not crawled now, still in the library,
        // from a file as good: kept.
        if (try fieldValue(db, arena, first.target.title_key, first.target.field)) |old| if (Cover.parse(old)) |c| {
            if (!crawled_ids.contains(c.source)) {
                if ((try knownSources(db, arena, &known)).get(c.source)) |at| if (fileRank(c.path) * 2 + @intFromBool(steady(at)) >= rank(best)) {
                    unchanged += 1;
                    continue :next;
                };
            }
        };
        try jobs.append(arena, best);
    }
    std.mem.sort(Job, jobs.items, {}, struct {
        fn less(_: void, a: Job, b: Job) bool {
            const order = std.mem.order(u8, a.target.title_key, b.target.title_key);
            return order == .lt or (order == .eq and std.mem.lessThan(u8, a.target.field, b.target.field));
        }
    }.less);
    return .{ .jobs = jobs.items, .unchanged = unchanged };
}

/// The library's sources by ID, read once a plan (`known`).
fn knownSources(db: *Db, arena: std.mem.Allocator, known: *?std.StringHashMapUnmanaged(sources_.Source)) !*std.StringHashMapUnmanaged(sources_.Source) {
    if (known.* == null) {
        known.* = .empty;
        for (try sources_.sources(freightOf(db), arena)) |s| try known.*.?.put(arena, try arena.dupe(u8, &s.id), s);
    }
    return &known.*.?;
}

fn isMp4(path: []const u8) bool {
    const ext = std.fs.path.extension(path);
    return std.ascii.eqlIgnoreCase(ext, ".mp4") or std.ascii.eqlIgnoreCase(ext, ".m4v") or std.ascii.eqlIgnoreCase(ext, ".mov");
}

/// How good a job's file is for a cover: an image, then an MP4, then
/// another; of each, a server's (a NAS, always there) over a device's own
/// folder's (often a drive that's unplugged, its covers unreachable).
fn rank(j: Job) u8 {
    const kind: u8 = if (j.sidecar != null) 2 else fileRank(j.target.path);
    return kind * 2 + @intFromBool(steady(j.source));
}

/// A cover's file's kind, as `rank` counts it: an image, an MP4, else
/// another.
fn fileRank(path: []const u8) u8 {
    if (isImage(path)) return 2;
    return if (isMp4(path)) 1 else 0;
}

/// Whether a source is a server's, not a device's own folder.
fn steady(source: sources_.Source) bool {
    return !source.device;
}

pub const Write = struct { key: []const u8, field: []const u8, value: []const u8 };

/// Writes what describing found, as one batch.
fn writeAll(db: *Db, arena: std.mem.Allocator, writes: []const Write) !void {
    const batch = try arena.alloc(@import("ferry").api.Write, writes.len);
    for (writes, batch) |w, *b| b.* = .{ .key = w.key, .field = w.field, .value = w.value };
    try db.writeAll(batch);
}

/// `key`'s `field`, if it's held and not empty.
fn fieldValue(db: *Db, arena: std.mem.Allocator, key: []const u8, field: []const u8) !?[]const u8 {
    for (try db.getFields(arena, key)) |f| if (std.mem.eql(u8, f.name, field)) return f.value;
    return null;
}

/// Describes one job, appending what it found to `writes`, as this device
/// (`device`) reaches its sources (Freight's reach.zig).
fn describeJob(arena: std.mem.Allocator, client: *std.http.Client, device: [32]u8, job: Job, writes: *std.ArrayList(Write), stats: *Stats) !void {
    if (job.item_only) return describeItemJob(arena, client, device, job, writes, stats);
    const t = job.target;
    const source = job.source;
    const scope = reach.scopeOf(source, device);
    // A device's own source whose device hasn't said where: next crawl.
    if (source.at() == null) return;
    if (job.carried) |c| {
        var moved = c;
        moved.source = &source.id;
        return writes.append(arena, .{ .key = t.title_key, .field = t.field, .value = try moved.format(arena) });
    }
    if (job.shape_for) |c| {
        const shape = fetchShape(client, scope, try urlOf(arena, source, c.path), c.offset, c.length) catch |err| {
            try passCanceled(err);
            if (unreachable_(err)) return; // to try again next crawl
            return writeShape(arena, writes, t, null);
        };
        return writeShape(arena, writes, t, shape);
    }
    const stamp = try job.readStamp(arena);
    if (job.sidecar) |s| {
        const size = std.fmt.parseInt(u64, s.stamp[0 .. std.mem.indexOfScalar(u8, s.stamp, '\t') orelse 0], 10) catch 0;
        const shape = fetchShape(client, scope, try urlOf(arena, source, s.path), 0, size) catch |err| blk: {
            try passCanceled(err);
            if (unreachable_(err)) return; // to try again next crawl
            break :blk null;
        };
        try writes.append(arena, .{ .key = t.title_key, .field = t.field, .value = try (Cover{ .source = &source.id, .path = s.path, .offset = 0, .length = size, .stamp = stamp }).format(arena) });
        try writeShape(arena, writes, t, shape);
        stats.covers += 1;
    }
    if (!isMp4(t.path)) {
        // Remember the file was looked at, without a cover.
        if (job.sidecar == null)
            try writes.append(arena, .{ .key = t.title_key, .field = t.field, .value = try (Cover{ .source = &source.id, .path = t.path, .offset = 0, .length = 0, .stamp = stamp }).format(arena) });
        return;
    }
    const info = mp4.read(arena, client, scope, try urlOf(arena, source, t.path)) catch |err| {
        try passCanceled(err);
        stats.failed += 1;
        if (unreachable_(err)) return; // to try again next crawl
        // A file that can't be read as an MP4 is remembered as without a
        // cover, so it isn't read again until it changes.
        if (job.sidecar == null)
            try writes.append(arena, .{ .key = t.title_key, .field = t.field, .value = try (Cover{ .source = &source.id, .path = t.path, .offset = 0, .length = 0, .stamp = stamp }).format(arena) });
        return;
    };
    stats.described += 1;
    // No cover in it: another MP4 of its title's that has one, if any.
    if (job.sidecar == null and info.cover == null and job.others.len > 0) {
        for (job.others) |other| {
            const found = mp4.read(arena, client, reach.scopeOf(other.source, device), (try other.source.fileUrl(arena, other.target.path)) orelse continue) catch |err| {
                try passCanceled(err);
                continue;
            };
            if (found.cover == null) continue;
            return record(arena, writes, other, found, try other.readStamp(arena), stats);
        }
        return record(arena, writes, job, info, try std.fmt.allocPrint(arena, "{s}{s}", .{ stamp, tried }), stats);
    }
    return record(arena, writes, job, info, stamp, stats);
}

/// Records what describing read from a job's MP4: its item's `read`, its
/// cover (none if it has none), and its metadata.
fn record(arena: std.mem.Allocator, writes: *std.ArrayList(Write), job: Job, info: mp4.Info, stamp: []const u8, stats: *Stats) !void {
    const t = job.target;
    const source = job.source;
    // Its item, as read, so it isn't read again on demand until it changes.
    {
        const size = std.fmt.parseInt(u64, t.stamp[0 .. std.mem.indexOfScalar(u8, t.stamp, '\t') orelse t.stamp.len], 10) catch 0;
        const mtime = if (std.mem.indexOfScalar(u8, t.stamp, '\t')) |i| t.stamp[i + 1 ..] else "";
        try writes.append(arena, .{ .key = t.item_key, .field = "read", .value = try itemRead(arena, &source.id, t.path, size, mtime) });
    }
    if (job.sidecar == null) {
        const c = info.cover orelse mp4.Cover{ .offset = 0, .length = 0, .image = .jpeg };
        try writes.append(arena, .{ .key = t.title_key, .field = t.field, .value = try (Cover{ .source = &source.id, .path = t.path, .offset = c.offset, .length = c.length, .stamp = stamp }).format(arena) });
        if (info.cover) |found| {
            stats.covers += 1;
            try writeShape(arena, writes, t, found.shape);
        }
    }
    try appendInfo(arena, writes, t, info);
}

/// `shape` for `art`, `shape:s01` for `art:s01`.
pub fn shapeField(arena: std.mem.Allocator, art_field: []const u8) ![]const u8 {
    return std.fmt.allocPrint(arena, "shape{s}", .{art_field[3..]});
}

/// Records a cover's shape, `<width>x<height>`, or `-` if it can't be read
/// (so it isn't tried again until the cover changes).
fn writeShape(arena: std.mem.Allocator, writes: *std.ArrayList(Write), t: Target, size: ?jpeg.Size) !void {
    const value = if (size) |z| try std.fmt.allocPrint(arena, "{d}x{d}", .{ z.width, z.height }) else "-";
    try writes.append(arena, .{ .key = t.title_key, .field = try shapeField(arena, t.field), .value = value });
}

/// A cover's shape, from its bytes (`fetch`'s), held only until it's read
/// (in the client's allocator), not until the job ends.
fn fetchShape(client: *std.http.Client, scope: reach.Scope, target: []const u8, offset: u64, length: u64) !?jpeg.Size {
    var scratch: std.heap.ArenaAllocator = .init(client.allocator);
    defer scratch.deinit();
    return jpeg.size(try fetch(scratch.allocator(), client, scope, target, offset, length)) catch |err| switch (err) {
        error.NotJpeg, error.Corrupt => null,
    };
}

/// A file's bytes, or the range of them given; at most 16 MB.
/// Within a minute, as `mp4.read`'s requests are.
fn fetch(arena: std.mem.Allocator, client: *std.http.Client, scope: reach.Scope, target: []const u8, offset: u64, length: u64) ![]const u8 {
    return deadline.within(client.io, 60 * 1000, fetchNow, .{ arena, client, scope, target, offset, length });
}

fn fetchNow(arena: std.mem.Allocator, client: *std.http.Client, scope: reach.Scope, target: []const u8, offset: u64, length: u64) ![]const u8 {
    if (length > 16 << 20) return error.TooLarge;
    // Whole, only if the file is no more than what was asked for.
    const got = try reach.getRange(arena, client, scope, try std.Uri.parse(target), offset, length, .{ .partial = length, .whole = if (offset == 0) length else 0 });
    if (got.status != .partial_content and !(got.status == .ok and offset == 0)) return mp4.statusError(got.status);
    return got.body;
}

/// A cancelation, passed on rather than recorded as the file's fault.
fn passCanceled(err: anyerror) error{Canceled}!void {
    if (err == error.Canceled) return error.Canceled;
}

/// Whether an error is the network's, worth trying again later.
fn unreachable_(err: anyerror) bool {
    return client_.unreachable_(err) or switch (err) {
        error.EndOfStream, error.ReadFailed, error.WriteFailed, error.HttpConnectionClosing, error.ServerUnavailable => true,
        else => false,
    };
}

/// Titles to describe first, such as those on screen; set from any thread.
pub const Priority = struct {
    mutex: Io.Mutex = .init,
    arena: std.heap.ArenaAllocator = .init(std.heap.page_allocator),
    keys: []const []const u8 = &.{},

    /// Replaces the titles to put first (by title key).
    pub fn set(p: *Priority, io: Io, keys: []const []const u8) !void {
        try p.mutex.lock(io);
        defer p.mutex.unlock(io);
        _ = p.arena.reset(.retain_capacity);
        const copy = try p.arena.allocator().alloc([]const u8, keys.len);
        for (keys, copy) |k, *c| c.* = try p.arena.allocator().dupe(u8, k);
        p.keys = copy;
    }

    pub fn deinit(p: *Priority) void {
        p.arena.deinit();
    }
};

pub const RunOptions = struct {
    workers: usize = 16,
    /// Titles to describe first.
    priority: ?*Priority = null,
    /// Held while writing, if other connections write as this device too.
    writer: ?*Io.Mutex = null,
    /// Counts the jobs done, for another thread to read.
    done: ?*std.atomic.Value(u32) = null,
    /// While set (a stream playing), no job begins, as for downloads.
    hold: ?*const std.atomic.Value(bool) = null,
    /// Once set, no more jobs begin, and it returns when those under way
    /// end.
    stop: ?*const std.atomic.Value(bool) = null,
    /// How many movies and seasons to describe between commits, at most,
    /// and how long, so what's found shows as it's found.
    batch: usize = 24,
    batch_ms: i64 = 750,
    /// The most text a run writes from one source (`max_source_text`).
    text_budget: usize = max_source_text,
};

/// The most text (titles, descriptions, genres, and the like: `text_fields`)
/// one run of describing writes from a source, charged to each job's
/// source; once it's spent, that source's remaining jobs wait for its next
/// crawl. A real title's texts come to about a kilobyte, so it's some
/// 16,000 titles' worth, a large library's first describing finishing over
/// a few crawls; a hostile server, its texts written into the replicated
/// library for every device, adds at most this a crawl.
pub const max_source_text = 16 << 20;

/// The fields describing writes texts read from files to (`appendInfo`).
const text_fields = [_][]const u8{ "genre", "network", "sort", "title", "description", "released", "rating", "artist", "directors", "cast", "producers", "screenwriters", "audio", "subtitles" };

/// The fields holding names, one a line (`artist` and the credits), as a
/// command line shows them on one.
pub const name_lists = [_][]const u8{ "artist", "directors", "cast", "producers", "screenwriters" };

fn isText(field: []const u8) bool {
    for (text_fields) |f| if (std.mem.eql(u8, f, field)) return true;
    return false;
}

/// Describes the planned jobs with concurrent workers, committing as it
/// goes, and taking prioritized titles first.
pub fn run(io: Io, db: *Db, arena: std.mem.Allocator, client: *std.http.Client, jobs: []const Job, options: RunOptions) !Stats {
    var runner: Runner = .{
        .io = io,
        .db = db,
        .device = try db.suite.store.device(),
        .arena = arena,
        .client = client,
        .jobs = jobs,
        .done = try arena.alloc(bool, jobs.len),
        .options = options,
        .last_flush = Io.Timestamp.now(io, .awake),
    };
    @memset(runner.done, false);
    for (jobs, 0..) |j, i| {
        const gop = try runner.by_title.getOrPut(arena, j.target.title_key);
        if (!gop.found_existing) gop.value_ptr.* = .empty;
        try gop.value_ptr.append(arena, i);
    }
    var group: Io.Group = .init;
    errdefer group.cancel(io);
    for (0..@max(1, @min(options.workers, jobs.len))) |_| try group.concurrent(io, Runner.work, .{&runner});
    try group.await(io);
    try runner.mutex.lock(io);
    defer runner.mutex.unlock(io);
    try runner.flush();
    if (runner.err) |err| return err;
    return runner.stats;
}

const Runner = struct {
    io: Io,
    db: *Db,
    /// This device, as it reaches sources.
    device: [32]u8,
    arena: std.mem.Allocator,
    client: *std.http.Client,
    jobs: []const Job,
    done: []bool,
    options: RunOptions,
    by_title: std.StringHashMapUnmanaged(std.ArrayList(usize)) = .empty,
    next: usize = 0,
    mutex: Io.Mutex = .init,
    pending: std.ArrayList(Write) = .empty,
    last_flush: Io.Timestamp,
    stats: Stats = .{},
    err: ?anyerror = null,
    /// Jobs whose findings are pending since the last commit.
    batched: usize = 0,
    /// Text written from each source this run (`RunOptions.text_budget`).
    texts: std.AutoHashMapUnmanaged([16]u8, usize) = .empty,

    /// The next job: a prioritized title's, else the next in order; one
    /// whose source has spent its text budget is passed by, done, for its
    /// next crawl.
    fn pick(r: *Runner) Io.Cancelable!?usize {
        try r.mutex.lock(r.io);
        defer r.mutex.unlock(r.io);
        if (r.err != null) return null;
        if (r.options.stop) |s| if (s.load(.acquire)) return null;
        if (r.options.priority) |p| {
            try p.mutex.lock(r.io);
            defer p.mutex.unlock(r.io);
            for (p.keys) |k| if (r.by_title.get(k)) |list| for (list.items) |i| if (!r.done[i]) {
                r.done[i] = true;
                if (r.spent(i)) continue;
                return i;
            };
        }
        while (r.next < r.jobs.len) : (r.next += 1) if (!r.done[r.next]) {
            r.done[r.next] = true;
            if (r.spent(r.next)) continue;
            return r.next;
        };
        return null;
    }

    /// Whether job `i`'s source has spent its text budget, counting the
    /// job done if so.
    fn spent(r: *Runner, i: usize) bool {
        if ((r.texts.get(r.jobs[i].source.id) orelse 0) < r.options.text_budget) return false;
        r.stats.waiting += 1;
        if (r.options.done) |d| _ = d.fetchAdd(1, .monotonic);
        return true;
    }

    fn work(r: *Runner) Io.Cancelable!void {
        while (true) {
            if (r.options.hold) |h| while (h.load(.acquire) and !(if (r.options.stop) |s| s.load(.acquire) else false)) try r.io.sleep(.fromSeconds(1), .awake);
            const i = try r.pick() orelse return;
            // What a job reads (an MP4's `udta`, a sidecar cover) is freed
            // as it's parsed; this holds what it found, its texts
            // `mp4.max_text` each.
            var job_arena: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
            defer job_arena.deinit();
            var writes: std.ArrayList(Write) = .empty;
            var stats: Stats = .{};
            describeJob(job_arena.allocator(), r.client, r.device, r.jobs[i], &writes, &stats) catch |err| {
                try passCanceled(err);
                stats.failed += 1;
                std.log.warn("describing {s}: {t}", .{ r.jobs[i].target.title_key, err });
            };
            try r.mutex.lock(r.io);
            defer r.mutex.unlock(r.io);
            r.add(r.jobs[i].source, writes.items, stats) catch |err| {
                r.err = err;
            };
        }
    }

    /// Takes a job's findings, charging their texts to its source; commits
    /// once enough have gathered.
    fn add(r: *Runner, source: sources_.Source, writes: []const Write, stats: Stats) !void {
        const texts = try r.texts.getOrPut(r.arena, source.id);
        if (!texts.found_existing) texts.value_ptr.* = 0;
        for (writes) |w| if (isText(w.field)) {
            texts.value_ptr.* += w.value.len;
        };
        for (writes) |w| try r.pending.append(r.arena, .{
            .key = try r.arena.dupe(u8, w.key),
            .field = try r.arena.dupe(u8, w.field),
            .value = try r.arena.dupe(u8, w.value),
        });
        r.stats.covers += stats.covers;
        r.stats.described += stats.described;
        r.stats.failed += stats.failed;
        if (r.options.done) |d| _ = d.fetchAdd(1, .monotonic);
        r.batched += 1;
        const elapsed = r.last_flush.durationTo(Io.Timestamp.now(r.io, .awake)).toMilliseconds();
        if (r.batched >= r.options.batch or elapsed >= r.options.batch_ms) try r.flush();
    }

    fn flush(r: *Runner) !void {
        defer {
            r.batched = 0;
            r.last_flush = Io.Timestamp.now(r.io, .awake);
        }
        if (r.pending.items.len == 0) return;
        if (r.options.writer) |w| try w.lock(r.io);
        defer if (r.options.writer) |w| w.unlock(r.io);
        try writeAll(r.db, r.arena, r.pending.items);
        r.pending.clearRetainingCapacity();
    }
};

fn appendInfo(arena: std.mem.Allocator, writes: *std.ArrayList(Write), t: Target, info: mp4.Info) !void {
    const W = Write;
    const title_fields = .{ .{ "genre", info.genre }, .{ "network", info.network }, .{ "rating", info.rating } };
    inline for (title_fields) |f| if (f[1]) |v| try writes.append(arena, W{ .key = t.title_key, .field = f[0], .value = v });
    // Who made it and is in it: a movie's, or an episode's own.
    const credited = if (t.is_episode) t.item_key else t.title_key;
    if (info.artist) |v| try writes.append(arena, W{ .key = credited, .field = "artist", .value = v });
    inline for (comptime std.enums.values(mp4.Role)) |role| {
        const names = info.credits.names.get(role);
        if (names.len > 0) try writes.append(arena, W{ .key = credited, .field = @tagName(role), .value = names });
    }
    // Its tracks, on what's credited: a movie's, or an episode's own.
    inline for (comptime std.enums.values(mp4.TrackKind)) |kind| {
        const lines = info.tracks.get(kind);
        if (lines.len > 0) try writes.append(arena, W{ .key = credited, .field = @tagName(kind), .value = lines });
    }
    // What the title sorts as: a show's, from an episode; a movie's own.
    if (if (t.is_episode) info.sort_show else info.sort_name) |v| try writes.append(arena, W{ .key = t.title_key, .field = "sort", .value = v });
    if (t.is_episode) {
        if (info.title) |v| try writes.append(arena, W{ .key = t.item_key, .field = "title", .value = v });
        if (info.description) |v| try writes.append(arena, W{ .key = t.item_key, .field = "description", .value = v });
    } else {
        if (info.description) |v| try writes.append(arena, W{ .key = t.title_key, .field = "description", .value = v });
        if (info.released) |v| try writes.append(arena, W{ .key = t.title_key, .field = "released", .value = v });
    }
    if (info.duration_ms) |d| try writes.append(arena, W{ .key = t.item_key, .field = "duration", .value = try std.fmt.allocPrint(arena, "{d}", .{d}) });
}

/// A sidecar image for a target, by Plex, Jellyfin, and Kodi convention.
fn findSidecar(arena: std.mem.Allocator, images: anytype, titles_in: anytype, t: Target) !?ImageFile {
    const dir = std.fs.path.dirname(t.path) orelse "";
    const prefix = if (dir.len > 0) try std.fmt.allocPrint(arena, "{s}/", .{dir}) else "";
    const base = std.fs.path.stem(std.fs.path.basename(t.path));
    var names: std.ArrayList([]const u8) = .empty;
    if (!t.is_episode) {
        for ([_][]const u8{ "-poster.jpg", "-poster.png", ".jpg", ".png" }) |suffix|
            try names.append(arena, try std.fmt.allocPrint(arena, "{s}{s}{s}", .{ prefix, base, suffix }));
        // A folder's poster is the movie's only if it's the folder's only title.
        if (dir.len > 0 and (titles_in.get(dir) orelse return null).count() == 1) {
            for ([_][]const u8{ "poster", "folder", "cover" }) |n| for ([_][]const u8{ ".jpg", ".png" }) |e|
                try names.append(arena, try std.fmt.allocPrint(arena, "{s}{s}{s}", .{ prefix, n, e }));
        }
    } else {
        const season = t.field["art:s".len..];
        const leaf = std.fs.path.basename(dir);
        const in_season_folder = std.ascii.findIgnoreCase(leaf, "season") != null or std.ascii.findIgnoreCase(leaf, "specials") != null;
        const series_dir = if (in_season_folder) (std.fs.path.dirname(dir) orelse "") else dir;
        const series_prefix = if (series_dir.len > 0) try std.fmt.allocPrint(arena, "{s}/", .{series_dir}) else "";
        if (in_season_folder) for ([_][]const u8{ "poster", "folder", "cover" }) |n| for ([_][]const u8{ ".jpg", ".png" }) |e|
            try names.append(arena, try std.fmt.allocPrint(arena, "{s}{s}{s}", .{ prefix, n, e }));
        for ([_][]const u8{ ".jpg", ".png" }) |e| {
            try names.append(arena, try std.fmt.allocPrint(arena, "{s}season{s}-poster{s}", .{ series_prefix, season, e }));
            try names.append(arena, try std.fmt.allocPrint(arena, "{s}season{s}{s}", .{ series_prefix, season, e }));
        }
        // The series' own poster, if its seasons have none.
        if (series_dir.len > 0) for ([_][]const u8{ "poster", "folder", "cover" }) |n| for ([_][]const u8{ ".jpg", ".png" }) |e|
            try names.append(arena, try std.fmt.allocPrint(arena, "{s}{s}{s}", .{ series_prefix, n, e }));
    }
    for (names.items) |n| if (images.get(try std.ascii.allocLowerString(arena, n))) |found| return .{ .path = found.path, .stamp = found.stamp };
    return null;
}

/// What describing an item read, its `read` field: the file's source,
/// path, size, and time, so it's read again once that file changes (as
/// retagging it does), as a title's cover is (see `readStamp`).
pub fn itemRead(arena: std.mem.Allocator, source: []const u8, path: []const u8, size: u64, mtime: []const u8) ![]const u8 {
    return std.fmt.allocPrint(arena, "{s}\t{s}\t{d}\t{s}", .{ source, path, size, mtime });
}

/// Describes an item alone, for the sweep (`planItems`): what its MP4 says
/// of it (title, description, duration; its title's fields, which the
/// title's own describing writes, left out), and what it read.
fn describeItemJob(arena: std.mem.Allocator, client: *std.http.Client, device: [32]u8, job: Job, writes: *std.ArrayList(Write), stats: *Stats) !void {
    const t = job.target;
    if (job.source.at() == null) return;
    const info = mp4.read(arena, client, reach.scopeOf(job.source, device), try urlOf(arena, job.source, t.path)) catch |err| blk: {
        try passCanceled(err);
        stats.failed += 1;
        if (unreachable_(err)) return; // to try again next sweep
        // Read as nothing, so it isn't read again until it changes.
        break :blk mp4.Info{};
    };
    var found: std.ArrayList(Write) = .empty;
    try appendInfo(arena, &found, t, info);
    for (found.items) |w| if (std.mem.eql(u8, w.key, t.item_key)) try writes.append(arena, w);
    const tab = std.mem.indexOfScalar(u8, t.stamp, '\t') orelse t.stamp.len;
    const size = std.fmt.parseInt(u64, t.stamp[0..tab], 10) catch 0;
    const mtime = if (tab < t.stamp.len) t.stamp[tab + 1 ..] else "";
    try writes.append(arena, .{ .key = t.item_key, .field = "read", .value = try itemRead(arena, &job.source.id, t.path, size, mtime) });
    stats.described += 1;
}

/// The items no describing has read (no `read`, or none of their copies'
/// files the one read), each with an MP4 to read: one whose source is
/// reached and isn't unavailable there, a server's first. Those of titles
/// this person has begun come first, then the rest by key; one with no
/// such MP4 is left, as nothing could be read of it.
pub fn planItems(db: *Db, arena: std.mem.Allocator) ![]Job {
    var sources: std.StringHashMapUnmanaged(sources_.Source) = .empty;
    for (try sources_.sources(freightOf(db), arena)) |s| if (s.at() != null and !s.managed) try sources.put(arena, try arena.dupe(u8, &s.id), s);
    const unavailable = try sources_.UnavailableDirs.load(db, arena);
    var read_of: std.StringHashMapUnmanaged([]const u8) = .empty;
    for (try db.scanAll(arena, "t/", &.{"read"})) |e| for (e.fields) |f| {
        if (std.mem.eql(u8, f.name, "read")) try read_of.put(arena, e.key, f.value);
    };
    var begun: std.StringHashMapUnmanaged(void) = .empty;
    for (try db.scanAllPrivate(arena, "t/", &.{})) |e| {
        const end = titles.pastTitle(e.key, "/e/") orelse titles.pastTitle(e.key, "/v/") orelse e.key.len;
        try begun.put(arena, e.key[0..end], {});
    }
    var first: std.ArrayList(Job) = .empty;
    var rest: std.ArrayList(Job) = .empty;
    const held = try db.scanAll(arena, "t/", &.{sources_.copy_field});
    var item: []const u8 = "";
    var read_already = false;
    var best: ?Job = null;
    var at: usize = 0;
    var in_entry: usize = 0;
    while (true) {
        // Each held copy in key order, as one row: its key, source, value.
        while (at < held.len and in_entry == held[at].fields.len) {
            at += 1;
            in_entry = 0;
        }
        const more = at < held.len;
        const key = if (more) held[at].key else "";
        const field = if (more) held[at].fields[in_entry] else undefined;
        in_entry += 1;
        const copy_of = titles.copyOf(key);
        const this = if (copy_of) |c| c.item else key;
        // The item before is done: planned if nothing read it.
        if (item.len > 0 and (!more or !std.mem.eql(u8, this, item))) {
            if (!read_already) if (best) |j| {
                try (if (begun.contains(j.target.title_key)) &first else &rest).append(arena, j);
            };
            item = "";
        }
        if (!more) break;
        if (copy_of == null) continue;
        if (item.len == 0) {
            item = this;
            read_already = false;
            best = null;
        }
        const held_copy = sources_.copyIn(field.name, field.value) orelse continue;
        const source_id = held_copy.source;
        const value = field.value;
        const copy = held_copy.copy;
        if (read_of.get(item)) |read| if (std.mem.eql(u8, read, try itemRead(arena, source_id, copy.path, copy.size orelse 0, copy.mtime))) {
            read_already = true;
        };
        if (!isMp4(copy.path)) continue;
        const source = sources.get(source_id) orelse continue;
        if (unavailable.has(source_id, value)) continue;
        if (best) |b| if (steady(b.source) or !steady(source)) continue;
        const end = titles.pastTitle(item, "/e/") orelse titles.pastTitle(item, "/v/") orelse item.len;
        best = .{
            .target = .{ .title_key = item[0..end], .item_key = item, .field = "", .path = try arena.dupe(u8, copy.path), .stamp = try std.fmt.allocPrint(arena, "{d}\t{s}", .{ copy.size orelse 0, copy.mtime }), .episode = 0, .is_episode = titles.pastTitle(item, "/e/") != null },
            .source = source,
            .sidecar = null,
            .item_only = true,
        };
    }
    try first.appendSlice(arena, rest.items);
    return first.items;
}

/// Describes one item from its first held copy (e.g., an episode the
/// season's describing didn't read), if it's an MP4; taking `writer`, if
/// given, only to write what it read, not as it reads the file.
pub fn describeItem(db: *Db, arena: std.mem.Allocator, client: *std.http.Client, writer: ?*std.Io.Mutex, item_key: []const u8) !void {
    // Copied out and finalized before the network, so no read snapshot is
    // held open across it and the write after.
    const source_id, const value = blk: {
        const page = try db.scan(arena, try std.fmt.allocPrint(arena, "{s}/r/", .{item_key}), &.{sources_.copy_field}, null, 1);
        if (page.entries.len == 0) return error.NotHeld;
        const f = page.entries[0].fields[0];
        const held = sources_.copyIn(f.name, f.value) orelse return error.NotHeld;
        break :blk .{ held.source, f.value };
    };
    const copy = sources_.CopyValue.parse(value);
    const path = copy.path;
    const read = try itemRead(arena, source_id, path, copy.size orelse 0, copy.mtime);
    const source = try sources_.findSource(freightOf(db), arena, source_id);
    // A file that isn't an MP4, or can't be read, is marked described too,
    // so it isn't read again; a network failure is tried again later.
    const info = mp4.read(arena, client, reach.scopeOf(source, try db.suite.store.device()), try urlOf(arena, source, path)) catch |err| if (err == error.Canceled or unreachable_(err)) return err else mp4.Info{};
    const title_end = titles.pastTitle(item_key, "/e/") orelse titles.pastTitle(item_key, "/v/") orelse item_key.len;
    var writes: std.ArrayList(Write) = .empty;
    try appendInfo(arena, &writes, .{
        .title_key = item_key[0..title_end],
        .item_key = item_key,
        .field = "",
        .path = path,
        .stamp = "",
        .episode = 0,
        .is_episode = titles.pastTitle(item_key, "/e/") != null,
    }, info);
    // A version's file speaks for itself alone, not its movie (whose
    // description and release its standard version's file gave).
    if (titles.pastTitle(item_key, "/v/") != null) {
        var kept: usize = 0;
        for (writes.items) |w| if (std.mem.eql(u8, w.key, item_key)) {
            writes.items[kept] = w;
            kept += 1;
        };
        writes.shrinkRetainingCapacity(kept);
    }
    // Described even if the file says nothing, as of what was read.
    try writes.append(arena, .{ .key = item_key, .field = "read", .value = read });
    if (writer) |m| try m.lock(client.io);
    defer if (writer) |m| m.unlock(client.io);
    try writeAll(db, arena, writes.items);
}

/// How far a long operation has come, in steps of its phase; read from
/// any thread.
pub const Steps = struct {
    phase: std.atomic.Value(Phase) = .init(.idle),
    /// Of the phase, the core's runs (sync's) counting it too.
    count: Count = .{},

    pub const Phase = enum(u8) { idle, crawling, describing, episodes, syncing };

    pub fn start(p: *Steps, phase: Phase, total: usize) void {
        p.count.start(total);
        p.phase.store(phase, .release);
    }

    pub fn step(p: *Steps) void {
        p.count.step();
    }

    pub fn finish(p: *Steps) void {
        p.phase.store(.idle, .release);
    }
};

/// Whether a crawl reuses the listings of directories whose files' times
/// are unchanged (a refresh not asked for), or lists every one afresh (one
/// asked for, as a file retagged in place leaves its directory's time).
pub const Listing = enum { reuse, afresh };

pub const Result = struct {
    source: sources_.Source,
    /// Declined, video's choosing not to crawl it (`video.Declined`), its
    /// reason: no failure.
    outcome: union(enum) { crawled: video.CrawlStats, failed: anyerror, skipped: sources_.Skip, declined: anyerror },
};

pub const Options = struct {
    listing: Listing = .reuse,
    workers: usize = 16,
    /// Taken for each source's crawl and describing's writes.
    writer: ?*Io.Mutex = null,
    steps: ?*Steps = null,
    priority: ?*Priority = null,
    /// For a refresh not asked for: those not due are skipped.
    due: ?sources_.Due = null,
};

pub const Refreshed = struct { sources: []const Result, plan: Plan, described: Stats, describe_ms: i64 };

/// Crawls `sources`, committing each, then describes what's new, as every
/// player refreshes.
pub fn crawlAndDescribe(io: Io, gpa: std.mem.Allocator, db: *Db, arena: std.mem.Allocator, sources: []const sources_.Source, options: Options) !Refreshed {
    var client: std.http.Client = .{ .allocator = gpa, .io = io };
    defer client.deinit();
    const out = try arena.alloc(Result, sources.len);
    var crawled: std.ArrayList(Crawled) = .empty;
    var due = sources.len;
    if (options.due) |d| for (sources) |s| {
        if (d.skip(s) != null) due -= 1;
    };
    if (options.steps) |s| s.start(.crawling, due);
    for (sources, out) |source, *o| {
        o.source = source;
        if (options.due) |d| if (d.skip(source)) |why| {
            o.outcome = .{ .skipped = why };
            continue;
        };
        defer if (options.steps) |s| s.step();
        o.outcome = try crawlOne(io, db, arena, &client, source, options);
        if (o.outcome == .crawled) try crawled.append(arena, .{ .source = source, .entries = o.outcome.crawled.entries });
    }
    const start = Io.Timestamp.now(io, .awake);
    const planned = try plan(db, arena, crawled.items);
    if (options.steps) |s| s.start(.describing, planned.jobs.len);
    const described = try run(io, db, arena, &client, planned.jobs, .{
        .workers = options.workers,
        .priority = options.priority,
        .writer = options.writer,
        .done = if (options.steps) |s| &s.count.done else null,
    });
    return .{ .sources = out, .plan = planned, .described = described, .describe_ms = start.durationTo(Io.Timestamp.now(io, .awake)).toMilliseconds() };
}

/// Crawls and files a source (Freight's crawl noting how it went on this
/// device, its `LastCrawl`): away, its device not saying where it serves or
/// not answering, is no failure, nor is video's declining it.
fn crawlOne(io: Io, db: *Db, arena: std.mem.Allocator, client: *std.http.Client, source: sources_.Source, options: Options) !@FieldType(Result, "outcome") {
    if (source.managed) return .{ .skipped = .downloads };
    if (options.writer) |w| try w.lock(io);
    defer if (options.writer) |w| w.unlock(io);
    const crawler = switch (options.listing) {
        .reuse => &video.crawlSource,
        .afresh => &video.crawlSourceAfresh,
    };
    const stats = crawler(db, io, arena, client, source, options.workers) catch |err| {
        if (err == error.Canceled) return err;
        if (video.declined(err)) return .{ .declined = err };
        return switch (sources_.outcomeOf(source, err)) {
            .away => .{ .skipped = .away },
            .crawled, .failed, .declined => .{ .failed = err },
        };
    };
    return .{ .crawled = stats };
}

/// A copy's URL, `path` within `source`; refused if it can't be reached.
fn urlOf(arena: std.mem.Allocator, source: sources_.Source, path: []const u8) ![]const u8 {
    return (try source.fileUrl(arena, path)) orelse error.ConnectionRefused;
}

pub fn now(io: Io) u64 {
    return @intCast(Io.Timestamp.now(io, .real).toMilliseconds());
}

test "a refresh asked for sees a file retagged in place, its folder's time unchanged; one not asked for, reusing listings, doesn't" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var threaded: std.Io.Threaded = .init(std.testing.allocator, .{});
    defer threaded.deinit();
    const io = threaded.io();
    // Without an INDEX, so listings are the folders' own, as a NAS's.
    const served = try testkit.Served.startWithoutIndex(arena, "");
    defer served.stop();
    const dir = served.tmp.dir;
    try dir.createDirPath(io, "Movies");
    try dir.writeFile(io, .{ .sub_path = "Movies/Alien (1979).mkv", .data = "x" });
    const fx = try Fixture.open(io);
    defer fx.close();
    _ = try video.addSource(fx.c, served.url, .{});
    const all = try sources_.sources(freightOf(fx.c), arena);
    // As cq_crawl (Refresh Library), as cq_crawl_due and cq_crawl_source.
    const asked: Options = .{ .listing = .afresh, .workers = 1 };
    const unasked: Options = .{ .listing = .reuse, .workers = 1 };
    _ = try crawlAndDescribe(io, std.testing.allocator, fx.c, arena, all, asked);
    // Retagged: rewritten in place, another size, its folder's time as it was.
    try dir.writeFile(io, .{ .sub_path = "Movies/Alien (1979).mkv", .data = "xyz" });
    const reused = (try crawlAndDescribe(io, std.testing.allocator, fx.c, arena, all, unasked)).sources[0].outcome.crawled;
    try std.testing.expectEqual(@as(usize, 1), reused.crawl.skipped);
    try std.testing.expectEqual(@as(usize, 0), reused.ingest.copies_changed);
    const full = (try crawlAndDescribe(io, std.testing.allocator, fx.c, arena, all, asked)).sources[0].outcome.crawled;
    try std.testing.expectEqual(@as(usize, 0), full.crawl.skipped);
    try std.testing.expectEqual(@as(usize, 1), full.ingest.copies_changed);
}

test "a refresh notes each source's last crawl here: a server not answering failed, a device's folder away" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var threaded: std.Io.Threaded = .init(std.testing.allocator, .{});
    defer threaded.deinit();
    const io = threaded.io();
    const fx = try Fixture.open(io);
    defer fx.close();
    // Served where nothing listens now: a port taken, then let go.
    const port = port: {
        var server = try (std.Io.net.IpAddress{ .ip4 = .loopback(0) }).listen(io, .{});
        defer server.deinit(io);
        break :port server.socket.address.getPort();
    };
    const server = try video.addSource(fx.c, try std.fmt.allocPrint(arena, "http://127.0.0.1:{d}/Movies/", .{port}), .{});
    const device = try video.addSource(fx.c, try @import("freight").url.deviceSource(arena, "cqdevice", try fx.suite.store.device(), "/Movies/"), .{});
    const done = try crawlAndDescribe(io, std.testing.allocator, fx.c, arena, try sources_.sources(freightOf(fx.c), arena), .{});
    for (done.sources) |r| try std.testing.expect(if (std.mem.eql(u8, &r.source.id, &server)) r.outcome == .failed else r.outcome.skipped == .away);
    const failed = (try sources_.lastCrawl(fx.c, arena, server)).?.outcome.failed;
    try std.testing.expectEqual(error.Unreachable, failed.err);
    try std.testing.expectEqualStrings("ConnectionRefused", failed.cause);
    try std.testing.expect((try sources_.lastCrawl(fx.c, arena, device)).?.outcome == .away);
}

test "a source whose quality a newer device set isn't crawled, its last crawl here declined, saying why" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const fx = try Fixture.open(std.testing.io);
    defer fx.close();
    const id = try video.addSource(fx.c, "http://nas.local/Movies/", .{});
    try fx.replica().write(4000, try std.fmt.allocPrint(arena, "sources/{s}", .{&id}), "quality-by", "file");
    const done = try crawlAndDescribe(std.testing.io, std.testing.allocator, fx.c, arena, try sources_.sources(freightOf(fx.c), arena), .{});
    try std.testing.expectEqual(error.UnknownQualitySetting, done.sources[0].outcome.declined);
    try std.testing.expectEqualStrings("UnknownQualitySetting", (try sources_.lastCrawl(fx.c, arena, id)).?.outcome.declined.cause);
}

test "a title in several sources is described once, from its best file, and kept while unchanged" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const fx = try Fixture.open(std.testing.io);
    defer fx.close();
    const r = fx.replica();
    const a: sources_.Source = .{ .id = "aaaaaaaaaaaaaaaa".*, .url = "http://nas/720/" };
    const b: sources_.Source = .{ .id = "bbbbbbbbbbbbbbbb".*, .url = "http://nas/4k/" };
    const crawled = [_]Crawled{
        .{ .source = a, .entries = &.{.{ .url = "http://nas/720/Network%20Effect%20(2020).mkv", .parent = "http://nas/720/", .is_dir = false, .size = 1, .mtime = "t" }} },
        .{ .source = b, .entries = &.{.{ .url = "http://nas/4k/Network%20Effect%20(2020).m4v", .parent = "http://nas/4k/", .is_dir = false, .size = 2, .mtime = "t" }} },
    };
    const first = try plan(fx.c, arena, &crawled);
    try std.testing.expectEqual(@as(usize, 1), first.jobs.len);
    try std.testing.expectEqualStrings(&b.id, &first.jobs[0].source.id);
    // Described before describing read what it reads now, it's described
    // again.
    try r.write(1, "t/m/network-effect/2020", "art", try (Cover{ .source = &b.id, .path = "Network Effect (2020).m4v", .offset = 9, .length = 9, .stamp = "2\tt" }).format(arena));
    try r.write(1, "t/m/network-effect/2020", "shape", "-");
    const older = try plan(fx.c, arena, &crawled);
    try std.testing.expectEqual(@as(usize, 1), older.jobs.len);
    try std.testing.expectEqual(@as(?Cover, null), older.jobs[0].shape_for);
    try r.write(1, "t/m/network-effect/2020", "shape", "");
    // Once described from b, it's unchanged, whichever source's crawl
    // comes first.
    try r.write(1, "t/m/network-effect/2020", "art", try (Cover{ .source = &b.id, .path = "Network Effect (2020).m4v", .offset = 9, .length = 9, .stamp = "2\tt\t" ++ reads }).format(arena));
    // Without its shape, it's planned for that alone, from that cover.
    const again = try plan(fx.c, arena, &crawled);
    try std.testing.expectEqual(@as(usize, 1), again.jobs.len);
    try std.testing.expectEqual(@as(u64, 9), again.jobs[0].shape_for.?.offset);
    try r.write(1, "t/m/network-effect/2020", "shape", "-");
    const settled = try plan(fx.c, arena, &crawled);
    try std.testing.expectEqual(@as(usize, 0), settled.jobs.len);
    try std.testing.expectEqual(@as(usize, 1), settled.unchanged);
}

test "a cover from a source not crawled now stays, unless a better file is crawled" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const fx = try Fixture.open(std.testing.io);
    defer fx.close();
    const r = fx.replica();
    const nas_id = try video.addSource(fx.c, "http://nas/tv/", .{});
    const drive: sources_.Source = .{ .id = "dddddddddddddddd".*, .url = "http://mac/drive/" };
    // Described from the NAS's MP4.
    try r.write(2, "t/m/network-effect/2020", "art", try (Cover{ .source = &nas_id, .path = "Network Effect (2020).m4v", .offset = 9, .length = 9, .stamp = "2\tt\t" ++ reads }).format(arena));
    try r.write(2, "t/m/network-effect/2020", "shape", "-");
    // The drive crawled alone: its MKV is no better, so the cover stays.
    const mkv = [_]Crawled{.{ .source = drive, .entries = &.{.{ .url = "http://mac/drive/Network%20Effect%20(2020).mkv", .parent = "http://mac/drive/", .is_dir = false, .size = 1, .mtime = "t" }} }};
    const kept = try plan(fx.c, arena, &mkv);
    try std.testing.expectEqual(@as(usize, 0), kept.jobs.len);
    try std.testing.expectEqual(@as(usize, 1), kept.unchanged);
    // Its own poster is better: described from it.
    const poster = [_]Crawled{.{ .source = drive, .entries = &.{
        .{ .url = "http://mac/drive/Network%20Effect%20(2020).mkv", .parent = "http://mac/drive/", .is_dir = false, .size = 1, .mtime = "t" },
        .{ .url = "http://mac/drive/Network%20Effect%20(2020)-poster.jpg", .parent = "http://mac/drive/", .is_dir = false, .size = 1, .mtime = "t" },
    } }};
    try std.testing.expectEqual(@as(usize, 1), (try plan(fx.c, arena, &poster)).jobs.len);
    // Crawled together, once described from the drive's MKV, the NAS's MP4
    // is better: described from it, though the MKV's unchanged.
    try r.write(4, "t/m/network-effect/2020", "art", try (Cover{ .source = &drive.id, .path = "Network Effect (2020).mkv", .offset = 0, .length = 0, .stamp = "1\tt\t" ++ reads }).format(arena));
    const nas = (try sources_.sources(freightOf(fx.c), arena))[0];
    const both = [_]Crawled{ mkv[0], .{ .source = nas, .entries = &.{.{ .url = "http://nas/tv/Network%20Effect%20(2020).m4v", .parent = "http://nas/tv/", .is_dir = false, .size = 2, .mtime = "t" }} } };
    const better = try plan(fx.c, arena, &both);
    try std.testing.expectEqual(@as(usize, 1), better.jobs.len);
    try std.testing.expectEqualStrings(&nas_id, &better.jobs[0].source.id);
    // Described from the NAS again, then the NAS gone from the library:
    // described from what's crawled.
    try r.write(5, "t/m/network-effect/2020", "art", try (Cover{ .source = &nas_id, .path = "Network Effect (2020).m4v", .offset = 9, .length = 9, .stamp = "2\tt\t" ++ reads }).format(arena));
    _ = try sources_.removeSource(freightOf(fx.c), arena, &nas_id);
    try std.testing.expectEqual(@as(usize, 1), (try plan(fx.c, arena, &mkv)).jobs.len);
}

test "a moved source's covers are carried to the new once the old is gone, nothing read" {
    const io = std.testing.io;
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const fx = try Fixture.open(io);
    defer fx.close();
    const r = fx.replica();
    const old_id = try video.addSource(fx.c, "http://nas/tv/", .{});
    const new_id = try video.addSource(fx.c, "http://nas2/tv/", .{});
    const new = try sources_.findSource(freightOf(fx.c), arena, &new_id);
    try r.write(2, "t/m/network-effect/2020", "art", try (Cover{ .source = &old_id, .path = "Network Effect (2020).m4v", .offset = 9, .length = 9, .stamp = "2\tt\t" ++ reads }).format(arena));
    try r.write(2, "t/m/network-effect/2020", "shape", "667x1000");
    // The move's crawl of the new, the old still there: kept as it is.
    const crawled = [_]Crawled{.{ .source = new, .entries = &.{.{ .url = "http://nas2/tv/Network%20Effect%20(2020).m4v", .parent = "http://nas2/tv/", .is_dir = false, .size = 2, .mtime = "t" }} }};
    const moving = try plan(fx.c, arena, &crawled);
    try std.testing.expectEqual(@as(usize, 0), moving.jobs.len);
    try std.testing.expectEqual(@as(usize, 1), moving.unchanged);
    // The old removed: carried to the new, its range and shape as they were.
    _ = try sources_.removeSource(freightOf(fx.c), arena, &old_id);
    const moved = try plan(fx.c, arena, &crawled);
    try std.testing.expectEqual(@as(usize, 1), moved.jobs.len);
    try std.testing.expect(moved.jobs[0].carried != null);
    var client: std.http.Client = .{ .allocator = std.testing.allocator, .io = io };
    defer client.deinit();
    const stats = try run(io, fx.c, arena, &client, moved.jobs, .{ .workers = 1 });
    try std.testing.expectEqual(@as(usize, 0), stats.described + stats.covers + stats.failed);
    const reads_ = @import("ferry").testkit.internals.reads;
    const now_ = Cover.parse((try reads_.fieldValue(r, arena, "t/m/network-effect/2020", "art")).?).?;
    try std.testing.expectEqualStrings(&new_id, now_.source);
    try std.testing.expectEqual(@as(u64, 9), now_.offset);
    try std.testing.expectEqualStrings("667x1000", (try reads_.fieldValue(r, arena, "t/m/network-effect/2020", "shape")).?);
    const settled = try plan(fx.c, arena, &crawled);
    try std.testing.expectEqual(@as(usize, 0), settled.jobs.len);
    try std.testing.expectEqual(@as(usize, 1), settled.unchanged);
}

test "a movie with a poster is described again when its video changes, as a tool adding a sort name changes it" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const fx = try Fixture.open(std.testing.io);
    defer fx.close();
    const r = fx.replica();
    const a: sources_.Source = .{ .id = "aaaaaaaaaaaaaaaa".*, .url = "http://nas/" };
    const entries = struct {
        fn of(video_mtime: []const u8) [2]crawl.Entry {
            return .{
                .{ .url = "http://nas/Alien%20(1979)/Alien%20(1979).m4v", .parent = "http://nas/Alien%20(1979)/", .is_dir = false, .size = 7, .mtime = video_mtime },
                .{ .url = "http://nas/Alien%20(1979)/poster.jpg", .parent = "http://nas/Alien%20(1979)/", .is_dir = false, .size = 3, .mtime = "p" },
            };
        }
    }.of;
    const before = entries("t1");
    const first = try plan(fx.c, arena, &.{.{ .source = a, .entries = &before }});
    try std.testing.expectEqualStrings("Alien (1979)/poster.jpg", first.jobs[0].sidecar.?.path);
    try r.write(1, "t/m/alien/1979", "art", try (Cover{ .source = &a.id, .path = "Alien (1979)/poster.jpg", .offset = 0, .length = 3, .stamp = try first.jobs[0].readStamp(arena) }).format(arena));
    try r.write(1, "t/m/alien/1979", "shape", "-");
    try std.testing.expectEqual(@as(usize, 0), (try plan(fx.c, arena, &.{.{ .source = a, .entries = &before }})).jobs.len);
    const retagged = entries("t2");
    try std.testing.expectEqual(@as(usize, 1), (try plan(fx.c, arena, &.{.{ .source = a, .entries = &retagged }})).jobs.len);
}

test "a retagged MP4 is described again when its source is crawled with others, whichever comes first" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const fx = try Fixture.open(std.testing.io);
    defer fx.close();
    const r = fx.replica();
    const movies_id = try video.addSource(fx.c, "http://nas/movies/", .{});
    _ = try video.addSource(fx.c, "http://nas/tv/", .{});
    const all = try sources_.sources(freightOf(fx.c), arena);
    const movies = if (std.mem.eql(u8, &all[0].id, &movies_id)) all[0] else all[1];
    const tv = if (std.mem.eql(u8, &all[0].id, &movies_id)) all[1] else all[0];
    const entry = struct {
        fn of(mtime: []const u8) [1]crawl.Entry {
            return .{.{ .url = "http://nas/movies/Alien%20(1979).m4v", .parent = "http://nas/movies/", .is_dir = false, .size = 7, .mtime = mtime }};
        }
    }.of;
    const tv_entries = [_]crawl.Entry{.{ .url = "http://nas/tv/Firefly/Firefly%20101%20Serenity.m4v", .parent = "http://nas/tv/Firefly/", .is_dir = false, .size = 5, .mtime = "t" }};
    try r.write(1, "t/m/alien/1979", "art", try (Cover{ .source = &movies_id, .path = "Alien (1979).m4v", .offset = 9, .length = 9, .stamp = "7\tt1\t" ++ reads }).format(arena));
    try r.write(1, "t/m/alien/1979", "shape", "-");
    const retagged = entry("t2");
    const crawled = [_]Crawled{ .{ .source = movies, .entries = &retagged }, .{ .source = tv, .entries = &tv_entries } };
    const planned = try plan(fx.c, arena, &crawled);
    var found = false;
    for (planned.jobs) |j| found = found or std.mem.eql(u8, j.target.title_key, "t/m/alien/1979");
    try std.testing.expect(found);
}

/// A minimal MP4: `ftyp`, then `moov` holding `udta` with a cover, if
/// given, as tagged files have.
fn testMp4(arena: std.mem.Allocator, cover: ?[]const u8) ![]u8 {
    return testMp4Described(arena, cover, null);
}

/// `testMp4`, with a description (`ldes`), if given.
fn testMp4Described(arena: std.mem.Allocator, cover: ?[]const u8, description: ?[]const u8) ![]u8 {
    const covr = if (cover) |c| try testAtom(arena, "covr", try testAtom(arena, "data", try std.mem.concat(arena, u8, &.{ &.{ 0, 0, 0, 13, 0, 0, 0, 0 }, c }))) else "";
    const ldes = if (description) |d| try testText(arena, "ldes", d) else "";
    return testMp4Items(arena, try std.mem.concat(arena, u8, &.{ covr, ldes }));
}

/// A minimal MP4 holding `items`, an `ilst`'s.
fn testMp4Items(arena: std.mem.Allocator, items: []const u8) ![]u8 {
    const ftyp = try testAtom(arena, "ftyp", "M4V \x00\x00\x00\x00");
    const meta = try testAtom(arena, "meta", try std.mem.concat(arena, u8, &.{ &.{ 0, 0, 0, 0 }, try testAtom(arena, "hdlr", &@as([25]u8, @splat(0))), try testAtom(arena, "ilst", items) }));
    return std.mem.concat(arena, u8, &.{ ftyp, try testAtom(arena, "moov", try testAtom(arena, "udta", meta)) });
}

fn testAtom(arena: std.mem.Allocator, kind: []const u8, body: []const u8) ![]u8 {
    var size: [4]u8 = undefined;
    std.mem.writeInt(u32, &size, @intCast(8 + body.len), .big);
    return std.mem.concat(arena, u8, &.{ &size, kind, body });
}

/// A text item, or a freeform one (`----:com.apple.iTunes:<name>`) if
/// `kind` is longer than an atom's.
fn testText(arena: std.mem.Allocator, kind: []const u8, value: []const u8) ![]u8 {
    const data = try testAtom(arena, "data", try std.mem.concat(arena, u8, &.{ &.{ 0, 0, 0, 1, 0, 0, 0, 0 }, value }));
    if (kind.len == 4) return testAtom(arena, kind, data);
    return testAtom(arena, "----", try std.mem.concat(arena, u8, &.{
        try testAtom(arena, "mean", "\x00\x00\x00\x00com.apple.iTunes"),
        try testAtom(arena, "name", try std.mem.concat(arena, u8, &.{ "\x00\x00\x00\x00", kind })),
        data,
    }));
}

test "credits, an artist, and a rating: a movie's on its title, an episode's on it, its series' rating on the series" {
    const io = std.testing.io;
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const served = try testkit.Served.start(arena, "");
    defer served.stop();
    const movi = "<plist><dict><key>directors</key><array><dict><key>name</key><string>Ridley Scott</string></dict></array>" ++
        "<key>cast</key><array><dict><key>name</key><string>Sigourney Weaver</string></dict><dict><key>name</key><string>Tom Skerritt</string></dict></array></dict></plist>";
    try served.tmp.dir.writeFile(io, .{ .sub_path = "Alien (1979).m4v", .data = try testMp4Items(arena, try std.mem.concat(arena, u8, &.{
        try testText(arena, "iTunMOVI", movi),
        try testText(arena, "iTunEXTC", "mpaa|R|400|"),
        try testText(arena, "\xa9ART", "Jerry Goldsmith"),
    })) });
    try served.tmp.dir.createDirPath(io, "Devs");
    try served.tmp.dir.writeFile(io, .{ .sub_path = "Devs/Devs S01E01.m4v", .data = try testMp4Items(arena, try std.mem.concat(arena, u8, &.{
        try testText(arena, "iTunMOVI", movi),
        try testText(arena, "iTunEXTC", "us-tv|TV-MA|600|"),
    })) });
    try served.tmp.dir.writeFile(io, .{ .sub_path = "Brazil (1985).m4v", .data = try testMp4(arena, null) });
    const fx = try Fixture.open(io);
    defer fx.close();
    _ = try video.addSource(fx.c, served.url, .{});
    const source = (try sources_.sources(freightOf(fx.c), arena))[0];
    const crawled = try video.crawlSourceAfresh(fx.c, io, arena, &served.client, source, 1);
    const c = [_]Crawled{.{ .source = source, .entries = crawled.entries }};
    _ = try run(io, fx.c, arena, &served.client, (try plan(fx.c, arena, &c)).jobs, .{ .workers = 1 });
    const reads_ = @import("ferry").testkit.internals.reads;
    const field = struct {
        fn of(f: *Fixture, a: std.mem.Allocator, key: []const u8, name: []const u8) !?[]const u8 {
            return reads_.fieldValue(f.replica(), a, key, name);
        }
    }.of;
    try std.testing.expectEqualStrings("Ridley Scott", (try field(fx, arena, "t/m/alien/1979", "directors")).?);
    try std.testing.expectEqualStrings("Sigourney Weaver\nTom Skerritt", (try field(fx, arena, "t/m/alien/1979", "cast")).?);
    try std.testing.expectEqualStrings("R", (try field(fx, arena, "t/m/alien/1979", "rating")).?);
    try std.testing.expectEqualStrings("Jerry Goldsmith", (try field(fx, arena, "t/m/alien/1979", "artist")).?);
    try std.testing.expectEqual(null, try field(fx, arena, "t/m/alien/1979", "producers"));
    try std.testing.expectEqualStrings("TV-MA", (try field(fx, arena, "t/s/devs/-", "rating")).?);
    try std.testing.expectEqual(null, try field(fx, arena, "t/s/devs/-", "cast"));
    try std.testing.expectEqualStrings("Ridley Scott", (try field(fx, arena, "t/s/devs/-/e/s01e01", "directors")).?);
    // A file saying none of it: nothing written.
    for ([_][]const u8{ "rating", "cast", "directors", "artist" }) |name| try std.testing.expectEqual(null, try field(fx, arena, "t/m/brazil/1985", name));
}

test "audio and subtitle tracks: a movie's on its title, an episode's on it, a line each" {
    const io = std.testing.io;
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const served = try testkit.Served.start(arena, "");
    defer served.stop();
    // ffmpeg's: two sound tracks, named, and two subtitles, one named.
    const file = @embedFile("testdata/tracks.mp4");
    try served.tmp.dir.writeFile(io, .{ .sub_path = "Alien (1979).m4v", .data = file });
    try served.tmp.dir.createDirPath(io, "Devs");
    try served.tmp.dir.writeFile(io, .{ .sub_path = "Devs/Devs S01E01.m4v", .data = file });
    const fx = try Fixture.open(io);
    defer fx.close();
    _ = try video.addSource(fx.c, served.url, .{});
    const source = (try sources_.sources(freightOf(fx.c), arena))[0];
    const crawled = try video.crawlSourceAfresh(fx.c, io, arena, &served.client, source, 1);
    const c = [_]Crawled{.{ .source = source, .entries = crawled.entries }};
    _ = try run(io, fx.c, arena, &served.client, (try plan(fx.c, arena, &c)).jobs, .{ .workers = 1 });
    const reads_ = @import("ferry").testkit.internals.reads;
    for ([_][]const u8{ "t/m/alien/1979", "t/s/devs/-/e/s01e01" }) |key| {
        try std.testing.expectEqualStrings("en\tSurround 5.1\nfr\tCommentary", (try reads_.fieldValue(fx.replica(), arena, key, "audio")).?);
        try std.testing.expectEqualStrings("en\t\nfr\tForced", (try reads_.fieldValue(fx.replica(), arena, key, "subtitles")).?);
    }
    try std.testing.expectEqual(null, try reads_.fieldValue(fx.replica(), arena, "t/s/devs/-", "audio"));
}

test "a season whose first MP4 has no cover takes another's, and one with none anywhere isn't read again" {
    const io = std.testing.io;
    const gpa = std.testing.allocator;
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const served = try testkit.Served.start(arena, "");
    defer served.stop();
    const dir = served.tmp.dir;
    try dir.createDirPath(io, "Black Sails");
    try dir.createDirPath(io, "Devs");
    try dir.writeFile(io, .{ .sub_path = "Black Sails/Black Sails S01E01.m4v", .data = try testMp4(arena, null) });
    try dir.writeFile(io, .{ .sub_path = "Black Sails/Black Sails S01E02.m4v", .data = try testMp4(arena, "\xff\xd8\xff\xe0JPEG") });
    try dir.writeFile(io, .{ .sub_path = "Devs/Devs S01E01.m4v", .data = try testMp4(arena, null) });
    try dir.writeFile(io, .{ .sub_path = "Devs/Devs S01E02.m4v", .data = try testMp4(arena, null) });
    const fx = try Fixture.open(std.testing.io);
    defer fx.close();
    _ = try video.addSource(fx.c, served.url, .{});
    const source = (try sources_.sources(freightOf(fx.c), arena))[0];
    const crawled = try video.crawlSourceAfresh(fx.c, io, arena, &served.client, source, 1);
    const c = [_]Crawled{.{ .source = source, .entries = crawled.entries }};
    _ = try run(io, fx.c, arena, &served.client, (try plan(fx.c, arena, &c)).jobs, .{ .workers = 1 });
    // Black Sails' cover is episode 2's.
    const black = Cover.parse((try @import("ferry").testkit.internals.reads.fieldValue(fx.replica(), arena, "t/s/black-sails/-", "art:s01")).?).?;
    try std.testing.expectEqualStrings("Black Sails/Black Sails S01E02.m4v", black.path);
    try std.testing.expect(black.length > 0);
    // Devs has none anywhere: recorded as none, its others tried, so the
    // next crawl leaves both alone.
    const devs = Cover.parse((try @import("ferry").testkit.internals.reads.fieldValue(fx.replica(), arena, "t/s/devs/-", "art:s01")).?).?;
    try std.testing.expectEqual(@as(u64, 0), devs.length);
    try std.testing.expect(std.mem.endsWith(u8, devs.stamp, tried));
    const again = try plan(fx.c, arena, &c);
    try std.testing.expectEqual(@as(usize, 0), again.jobs.len);
    try std.testing.expectEqual(@as(usize, 2), again.unchanged);
}

test "a source's texts stop at its budget, its remaining titles described in a later run" {
    const io = std.testing.io;
    const gpa = std.testing.allocator;
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const served = try testkit.Served.start(arena, "");
    defer served.stop();
    const description: [1000]u8 = @splat('a');
    for ([_][]const u8{ "Alien (1979).m4v", "Brazil (1985).m4v", "Contact (1997).m4v" }) |name|
        try served.tmp.dir.writeFile(io, .{ .sub_path = name, .data = try testMp4Described(arena, null, &description) });
    const fx = try Fixture.open(io);
    defer fx.close();
    _ = try video.addSource(fx.c, served.url, .{});
    const source = (try sources_.sources(freightOf(fx.c), arena))[0];
    const crawled = try video.crawlSourceAfresh(fx.c, io, arena, &served.client, source, 1);
    const c = [_]Crawled{.{ .source = source, .entries = crawled.entries }};
    // Two descriptions reach it exactly: the third waits, nothing written.
    const first = try run(io, fx.c, arena, &served.client, (try plan(fx.c, arena, &c)).jobs, .{ .workers = 1, .text_budget = 2 * description.len });
    try std.testing.expectEqual(@as(usize, 2), first.described);
    try std.testing.expectEqual(@as(usize, 1), first.waiting);
    const reads_ = @import("ferry").testkit.internals.reads;
    try std.testing.expectEqual(description.len, (try reads_.fieldValue(fx.replica(), arena, "t/m/brazil/1985", "description")).?.len);
    try std.testing.expectEqual(@as(?[]const u8, null), try reads_.fieldValue(fx.replica(), arena, "t/m/contact/1997", "description"));
    try std.testing.expectEqual(@as(?[]const u8, null), try reads_.fieldValue(fx.replica(), arena, "t/m/contact/1997", "art"));
    // The next run, its budget anew, describes it.
    const next = try plan(fx.c, arena, &c);
    try std.testing.expectEqual(@as(usize, 1), next.jobs.len);
    _ = try run(io, fx.c, arena, &served.client, next.jobs, .{ .workers = 1, .text_budget = 2 * description.len });
    try std.testing.expectEqual(description.len, (try reads_.fieldValue(fx.replica(), arena, "t/m/contact/1997", "description")).?.len);
}

test "an MP4's udta is freed once parsed: what's kept is its texts and its cover's place and shape" {
    const io = std.testing.io;
    const gpa = std.testing.allocator;
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const served = try testkit.Served.start(arena_state.allocator(), "");
    defer served.stop();
    // A real JPEG's header, then 4 MiB besides.
    const pattern = @embedFile("testdata/pattern.jpg");
    const cover = try arena_state.allocator().alloc(u8, pattern.len + (4 << 20));
    @memcpy(cover[0..pattern.len], pattern);
    @memset(cover[pattern.len..], 0);
    try served.tmp.dir.writeFile(io, .{ .sub_path = "Alien (1979).m4v", .data = try testMp4Described(arena_state.allocator(), cover, "A crew") });
    var kept: std.heap.ArenaAllocator = .init(gpa);
    defer kept.deinit();
    const info = try mp4.read(kept.allocator(), &served.client, .any, try std.fmt.allocPrint(arena_state.allocator(), "{s}Alien%20(1979).m4v", .{served.url}));
    try std.testing.expectEqual(@as(u64, cover.len), info.cover.?.length);
    try std.testing.expectEqual(jpeg.Size{ .width = 80, .height = 120 }, info.cover.?.shape.?);
    try std.testing.expectEqualStrings("A crew", info.description.?);
    try std.testing.expect(kept.queryCapacity() < 4 << 10);
}

test "of files alike, a server's describes a title, not a device's own folder's" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const fx = try Fixture.open(std.testing.io);
    defer fx.close();
    const own = "cqdevice://" ++ @as([64]u8, @splat('a')) ++ "/Archive/";
    const drive: sources_.Source = .{ .id = "dddddddddddddddd".*, .url = own, .device = true, .address = "http://mac/Archive/" };
    const nas: sources_.Source = .{ .id = "nnnnnnnnnnnnnnnn".*, .url = "http://nas/tv/" };
    const crawled = [_]Crawled{
        .{ .source = drive, .entries = &.{.{ .url = "http://mac/Archive/Andor%20(2022).mp4", .parent = "http://mac/Archive/", .is_dir = false, .size = 1, .mtime = "t" }} },
        .{ .source = nas, .entries = &.{.{ .url = "http://nas/tv/Andor%20(2022).m4v", .parent = "http://nas/tv/", .is_dir = false, .size = 2, .mtime = "t" }} },
    };
    const p = try plan(fx.c, arena, &crawled);
    try std.testing.expectEqual(@as(usize, 1), p.jobs.len);
    try std.testing.expectEqualStrings(&nas.id, &p.jobs[0].source.id);
}

test "the sweep reads each item no describing read, from an MP4, once" {
    const io = std.testing.io;
    const gpa = std.testing.allocator;
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(io, "Devs");
    try tmp.dir.writeFile(io, .{ .sub_path = "Devs/Devs S01E01.m4v", .data = try testMp4(arena, null) });
    try tmp.dir.writeFile(io, .{ .sub_path = "Devs/Devs S01E02.m4v", .data = try testMp4(arena, null) });
    try tmp.dir.writeFile(io, .{ .sub_path = "Devs/Devs S01E03.mkv", .data = "not an mp4" });
    const root = try std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    var folders: @import("freight").folders.Folders = try .init(io, gpa, &.{.{ .path = root }}, .{});
    defer folders.deinit();
    var server: @import("ferry").net.host.Host = .{ .io = io, .gpa = gpa, .options = .{ .port = 0, .answers = .{ .http = .{ .handler = folders.handler() } } } };
    try server.start();
    defer server.stop();
    const fx = try Fixture.open(io);
    defer fx.close();
    _ = try video.addSource(fx.c, try std.fmt.allocPrint(arena, "http://127.0.0.1:{d}/", .{server.port}), .{});
    var client: std.http.Client = .{ .allocator = gpa, .io = io };
    defer client.deinit();
    _ = try video.crawlSourceAfresh(fx.c, io, arena, &client, (try sources_.sources(freightOf(fx.c), arena))[0], 1);
    // Two MP4s to read; the MKV, nothing could be read of.
    const jobs = try planItems(fx.c, arena);
    try std.testing.expectEqual(@as(usize, 2), jobs.len);
    const stats = try run(io, fx.c, arena, &client, jobs, .{ .workers = 2 });
    try std.testing.expectEqual(@as(usize, 2), stats.described);
    try std.testing.expect(try @import("ferry").testkit.internals.reads.fieldValue(fx.replica(), arena, "t/s/devs/-/e/s01e02", "read") != null);
    // Read, they aren't read again; stopped, none begins.
    try std.testing.expectEqual(@as(usize, 0), (try planItems(fx.c, arena)).len);
    var stop: std.atomic.Value(bool) = .init(true);
    try fx.replica().write(4, "t/s/devs/-/e/s01e02", "read", "");
    const stopped = try run(io, fx.c, arena, &client, try planItems(fx.c, arena), .{ .workers = 2, .stop = &stop });
    try std.testing.expectEqual(@as(usize, 0), stopped.described);
}

test "describing a copy at another device's source on this device's own network is refused, a failed read" {
    const io = std.testing.io;
    const gpa = std.testing.allocator;
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(io, "Devs");
    try tmp.dir.writeFile(io, .{ .sub_path = "Devs/Devs S01E01.m4v", .data = try testMp4(arena, null) });
    const root = try std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    var folders: @import("freight").folders.Folders = try .init(io, gpa, &.{.{ .path = root }}, .{});
    defer folders.deinit();
    var server: @import("ferry").net.host.Host = .{ .io = io, .gpa = gpa, .options = .{ .port = 0, .answers = .{ .http = .{ .handler = folders.handler() } } } };
    try server.start();
    defer server.stop();
    const fx = try Fixture.open(io);
    defer fx.close();
    _ = try video.addSource(fx.c, try std.fmt.allocPrint(arena, "http://127.0.0.1:{d}/", .{server.port}), .{});
    var client: std.http.Client = .{ .allocator = gpa, .io = io };
    defer client.deinit();
    _ = try video.crawlSourceAfresh(fx.c, io, arena, &client, (try sources_.sources(freightOf(fx.c), arena))[0], 1);
    // As if another device had added the source: its copy at 127.0.0.1.
    const jobs = try arena.dupe(Job, try planItems(fx.c, arena));
    try std.testing.expectEqual(@as(usize, 1), jobs.len);
    jobs[0].source.owner = @splat(9);
    const stats = try run(io, fx.c, arena, &client, jobs, .{ .workers = 1 });
    try std.testing.expectEqual(@as(usize, 1), stats.failed);
    // Read as nothing, so it isn't asked again until it changes.
    try std.testing.expect(try @import("ferry").testkit.internals.reads.fieldValue(fx.replica(), arena, "t/s/devs/-/e/s01e01", "read") != null);
    // And Freight's own reading of a range, refused before anything's sent.
    try std.testing.expectError(error.OwnNetwork, reach.getRange(arena, &client, .off_own_network, try std.Uri.parse(try std.fmt.allocPrint(arena, "http://127.0.0.1:{d}/Devs/Devs%20S01E01.m4v", .{server.port})), 0, 8, .{ .partial = 8, .whole = 0 }));
}

test "fuzz: any cover's field (another device's) reads as it was written, or not at all" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    try std.testing.fuzz({}, fuzzCover, .{ .corpus = try @import("../fuzz.zig").seeds(arena_state.allocator(), &.{ "a1b2\tAlien (1979)/Alien (1979).m4v\t1234\t5678\t11729\t1700000000\t3", "a1b2\tAlien (1979)/poster.jpg\t0\t3292\t" }) });
}

fn fuzzCover(_: void, smith: *std.testing.Smith) !void {
    var buf: [1024]u8 = undefined;
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const c = Cover.parse(@import("../fuzz.zig").bytes(smith, &buf)) orelse return;
    const again = Cover.parse(try c.format(arena_state.allocator())).?;
    try std.testing.expectEqualStrings(c.source, again.source);
    try std.testing.expectEqualStrings(c.path, again.path);
    try std.testing.expectEqual(c.offset, again.offset);
    try std.testing.expectEqual(c.length, again.length);
    try std.testing.expectEqualStrings(c.stamp, again.stamp);
}
