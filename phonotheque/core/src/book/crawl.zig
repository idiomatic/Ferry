//! Crawling a source: Freight lists it; each audio file none of its copies
//! holds at its path, size, and time is read (its tags and stream, by range
//! requests) for its keys and description; the rest keep their keys; then
//! Freight files them all.

const std = @import("std");
const Io = std.Io;
const ferry = @import("ferry");
const freight = @import("freight");
const Collection = ferry.api.Collection;
const Write = ferry.api.Write;
const sources = freight.sources;
const Source = sources.Source;
const read_ = @import("../audio/read.zig");
const window = freight.window;
const Track = @import("../audio/track.zig").Track;
const keys = @import("keys.zig");

/// Which directories a crawl lists: those changed since the last (by their
/// times), or every one afresh, as a file retagged in place leaves its
/// directory's time as it was.
pub const Listing = enum { changed, afresh };

/// Which tracks a crawl reads: those new or changed (by path, size, and
/// time), or every one afresh, its key and description too, as a reader
/// changed.
pub const Reading = enum { changed, all };

pub const Options = struct {
    workers: usize = 16,
    listing: Listing = .changed,
    reading: Reading = .changed,
    /// Set to stop: each reader finishes the track in hand and takes no
    /// more, and the crawl files nothing (`error.Stopped`), so a track not
    /// yet read isn't filed as unreadable; the next crawl reads it.
    stop: ?*const std.atomic.Value(bool) = null,
};

pub const Failure = struct { path: []const u8, err: anyerror };

pub const Stats = struct {
    files: usize = 0,
    skipped: usize = 0,
    audio: usize = 0,
    reused: usize = 0,
    read: usize = 0,
    failed: usize = 0,
    unparsed: usize = 0,
    bonuses: usize = 0,
    transcripts: usize = 0,
    books: usize = 0,
    requests: u64 = 0,
    fetched: u64 = 0,
    list_ms: i64 = 0,
    read_ms: i64 = 0,
    filed: sources.Filed = .{},
    failures: []const Failure = &.{},
};

/// The prefixes of a source's paths to skip (its `skip` setting, a line
/// each).
pub fn skipsOf(arena: std.mem.Allocator, source: Source) ![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    for (source.settings) |s| if (std.mem.eql(u8, s.name, "skip")) {
        var lines = std.mem.splitScalar(u8, s.value, '\n');
        while (lines.next()) |l| if (l.len > 0) try out.append(arena, l);
    };
    return out.items;
}

fn skipped(path: []const u8, skips: []const []const u8) bool {
    var parts = std.mem.splitScalar(u8, path, '/');
    while (parts.next()) |p| if (p.len > 0 and p[0] == '.') return true;
    for (skips) |s| if (std.mem.startsWith(u8, path, s)) return true;
    return false;
}

const Job = struct {
    path: []const u8,
    size: u64,
    kind: read_.Kind,
    track: ?Track = null,
    err: ?anyerror = null,
    requests: u32 = 0,
    fetched: u64 = 0,
};

/// How a source's crawl went: crawled, with what it found; away, its
/// device not saying where it serves or not answering, which is no
/// failure; or failed, as it met it (`UnknownHostName`).
pub const Outcome = union(enum) {
    crawled: Stats,
    away,
    failed: anyerror,
};

/// Crawls and files a source, its outcome judged as Freight's crawl notes
/// it on this device (`LastCrawl`, which Settings › Sources shows), as it
/// ends: away no failure. Stopped (`error.Stopped`) before listing, it
/// notes nothing, as it neither reached nor failed to; after, crawled.
pub fn crawlOutcome(db: *Collection, io: Io, arena: std.mem.Allocator, client: *std.http.Client, source: Source, options: Options) !Outcome {
    const stats = crawlSource(db, io, arena, client, source, options) catch |err| {
        if (err == error.Stopped or err == error.Canceled) return err;
        return switch (sources.outcomeOf(source, err)) {
            .away => .away,
            .crawled, .failed, .declined => .{ .failed = err },
        };
    };
    return .{ .crawled = stats };
}

pub fn crawlSource(db: *Collection, io: Io, arena: std.mem.Allocator, client: *std.http.Client, source: Source, options: Options) !Stats {
    var stats: Stats = .{};
    if (options.stop) |s| if (s.load(.acquire)) return error.Stopped;
    // Freight's crawl notes how it went, away (`DeviceAway`) too.
    const listed = switch (options.listing) {
        .changed => try freight.crawl.listSource(db, io, arena, client, source, options.workers),
        .afresh => try freight.crawl.listSourceAfresh(db, io, arena, client, source, options.workers),
    };
    // Listed, so it's reached: Freight's listing fails first (`DeviceAway`)
    // for a source whose device hasn't said where it serves.
    const base = source.at().?;
    stats.list_ms = listed.crawl_ms;
    const listing = try freight.crawl.listing(arena, base, listed.entries);
    stats.files = listing.files.len;
    const skips = try skipsOf(arena, source);

    // What this source's copies hold now, by path: its key, if its file is
    // as it was.
    const held_field = try std.mem.concat(arena, u8, &.{ sources.copy_field, &source.id });
    var known: std.StringHashMapUnmanaged(struct { key: []const u8, size: ?u64, mtime: []const u8 }) = .empty;
    for (try db.scanAll(arena, "", &.{held_field})) |e| for (e.fields) |f| {
        const c = sources.copyIn(f.name, f.value) orelse continue;
        try known.put(arena, c.copy.path, .{ .key = e.key, .size = c.copy.size, .mtime = c.copy.mtime });
    };

    var records: std.ArrayList(sources.CopyRecord) = .empty;
    var jobs: std.ArrayList(Job) = .empty;
    var others: std.ArrayList(sources.File) = .empty;
    // Each folder's book, from its tracks, for its bonuses.
    var book_of_dir: std.StringHashMapUnmanaged([]const u8) = .empty;
    for (listing.files) |f| {
        if (skipped(f.path, skips)) {
            stats.skipped += 1;
            continue;
        }
        const kind = read_.kindOf(f.path) orelse {
            try others.append(arena, f);
            continue;
        };
        stats.audio += 1;
        if (options.reading == .changed) if (known.get(f.path)) |k| if (k.size == f.size and std.mem.eql(u8, k.mtime, f.mtime) and std.mem.startsWith(u8, k.key, "a/")) {
            stats.reused += 1;
            try records.append(arena, .{ .path = f.path, .key = k.key });
            try book_of_dir.put(arena, dirOf(f.path), keys.bookOf(k.key));
            continue;
        };
        try jobs.append(arena, .{ .path = f.path, .size = f.size, .kind = kind });
    }

    const read_start = Io.Timestamp.now(io, .awake);
    try readAll(io, client, base, source, try db.suite.store.device(), jobs.items, options.workers, options.stop);
    if (options.stop) |s| if (s.load(.acquire)) return error.Stopped;
    stats.read_ms = read_start.durationTo(Io.Timestamp.now(io, .awake)).toMilliseconds();

    var writes: std.ArrayList(Write) = .empty;
    var described: std.StringHashMapUnmanaged(void) = .empty;
    var failures: std.ArrayList(Failure) = .empty;
    for (jobs.items) |*j| {
        stats.requests += j.requests;
        stats.fetched += j.fetched;
        const t = j.track orelse {
            stats.failed += 1;
            try failures.append(arena, .{ .path = j.path, .err = j.err orelse error.Unread });
            try records.append(arena, .{ .path = j.path, .key = try unparsed(arena, j.path) });
            stats.unparsed += 1;
            continue;
        };
        stats.read += 1;
        const h = keys.hints(j.path);
        const k = try keys.keysOf(arena, t, h) orelse {
            try records.append(arena, .{ .path = j.path, .key = try unparsed(arena, j.path) });
            stats.unparsed += 1;
            continue;
        };
        try records.append(arena, .{ .path = j.path, .key = k.track });
        try book_of_dir.put(arena, dirOf(j.path), k.book);
        try describeTrack(arena, &writes, k, t, h);
        const gop = try described.getOrPut(arena, k.book);
        if (!gop.found_existing) try describeBook(arena, &writes, k.book, t, h, &source.id, j.path);
    }
    stats.failures = failures.items;

    // Transcripts (`.vtt.gz`): beside a book's tracks, its; elsewhere, by
    // their path as a transcripts folder lays them out
    // (`<author>/<title>.vtt.gz`, its key's parts). Bonuses beside a book's
    // tracks; anything else unparsed.
    for (others.items) |f| {
        if (try transcriptOf(arena, f.path, &book_of_dir)) |book| {
            stats.transcripts += 1;
            try records.append(arena, .{ .path = f.path, .key = try std.mem.concat(arena, u8, &.{ book, "/", keys.transcript_part }) });
        } else if (book_of_dir.get(dirOf(f.path))) |book| {
            stats.bonuses += 1;
            try records.append(arena, .{ .path = f.path, .key = try std.mem.concat(arena, u8, &.{ book, "/b/", try keys.normalize(arena, std.fs.path.basename(f.path)) }) });
        } else {
            stats.unparsed += 1;
            try records.append(arena, .{ .path = f.path, .key = try unparsed(arena, f.path) });
        }
    }

    // Each variant's size, of its tracks in this source.
    var sizes: std.StringArrayHashMapUnmanaged(u64) = .empty;
    var size_of: std.StringHashMapUnmanaged(u64) = .empty;
    for (listing.files) |f| try size_of.put(arena, f.path, f.size);
    var books: std.StringHashMapUnmanaged(void) = .empty;
    for (records.items) |r| {
        if (!std.mem.startsWith(u8, r.key, "a/") or std.mem.indexOf(u8, r.key, "/b/") != null or std.mem.endsWith(u8, r.key, "/" ++ keys.transcript_part)) continue;
        try books.put(arena, keys.bookOf(r.key), {});
        const variant = std.fs.path.dirnamePosix(r.key) orelse continue;
        const gop = try sizes.getOrPut(arena, variant);
        if (!gop.found_existing) gop.value_ptr.* = 0;
        gop.value_ptr.* += size_of.get(r.path) orelse 0;
    }
    stats.books = books.count();
    var it = sizes.iterator();
    while (it.next()) |e| try writes.append(arena, .{ .key = e.key_ptr.*, .field = "bytes", .value = try std.fmt.allocPrint(arena, "{d}", .{e.value_ptr.*}) });

    try db.writeAll(writes.items);
    stats.filed = try sources.fileCopies(db, arena, source, listing, records.items);
    return stats;
}

const transcript_suffix = ".vtt.gz";

/// A transcript's book, if `path` is one: the book whose tracks are beside
/// it, else `a/<author>/<title>` by its folder's name and its own, as its
/// key's parts (normalized as keys are).
fn transcriptOf(arena: std.mem.Allocator, path: []const u8, book_of_dir: *const std.StringHashMapUnmanaged([]const u8)) !?[]const u8 {
    if (!std.ascii.endsWithIgnoreCase(path, transcript_suffix)) return null;
    if (book_of_dir.get(dirOf(path))) |book| return book;
    const dir = dirOf(path);
    if (dir.len == 0) return null;
    const base = std.fs.path.basenamePosix(path);
    const author = try keys.normalize(arena, std.fs.path.basenamePosix(dir));
    const title = try keys.normalize(arena, base[0 .. base.len - transcript_suffix.len]);
    if (author.len == 0 or title.len == 0) return null;
    return try std.mem.concat(arena, u8, &.{ "a/", author, "/", title });
}

fn dirOf(path: []const u8) []const u8 {
    return std.fs.path.dirnamePosix(path) orelse "";
}

fn unparsed(arena: std.mem.Allocator, path: []const u8) ![]const u8 {
    return std.mem.concat(arena, u8, &.{ "x/", path });
}

fn describeTrack(arena: std.mem.Allocator, writes: *std.ArrayList(Write), k: keys.Keys, t: Track, h: keys.Hints) !void {
    try put(arena, writes, k.track, "title", t.title orelse h.title orelse "");
    if (t.duration_ms) |d| try put(arena, writes, k.track, "duration", try std.fmt.allocPrint(arena, "{d}", .{d}));
    if (t.markers.len > 0) {
        var lines: std.ArrayList(u8) = .empty;
        for (t.markers) |m| {
            if (lines.items.len > 0) try lines.append(arena, '\n');
            try lines.print(arena, "{d}\t{s}", .{ m.ms, oneLine(m.title) });
        }
        try put(arena, writes, k.track, "markers", lines.items);
    }
}

fn describeBook(arena: std.mem.Allocator, writes: *std.ArrayList(Write), book: []const u8, t: Track, h: keys.Hints, source_id: []const u8, path: []const u8) !void {
    try put(arena, writes, book, "name", t.album orelse h.album orelse "");
    try put(arena, writes, book, "authors", t.artist orelse t.album_artist orelse h.author orelse "");
    if (t.composer) |c| try put(arena, writes, book, "narrators", c);
    if (t.series orelse h.series) |s| try put(arena, writes, book, "series", s);
    if (t.place orelse h.place) |p| try put(arena, writes, book, "place", p);
    if (t.date) |d| if (d.len >= 4) try put(arena, writes, book, "year", d[0..4]);
    if (t.genre) |g| try put(arena, writes, book, "genre", g);
    if (t.description) |d| try put(arena, writes, book, "description", d);
    if (t.publisher) |p| try put(arena, writes, book, "publisher", p);
    if (t.cover) |c| try put(arena, writes, book, "art", try std.fmt.allocPrint(arena, "{s}\t{s}\t{d}\t{d}", .{ source_id, path, c.offset, c.length }));
}

fn put(arena: std.mem.Allocator, writes: *std.ArrayList(Write), key: []const u8, field: []const u8, value: []const u8) !void {
    if (value.len == 0) return;
    try writes.append(arena, .{ .key = key, .field = field, .value = value });
}

fn oneLine(s: []const u8) []const u8 {
    return s[0 .. std.mem.indexOfAny(u8, s, "\t\n") orelse s.len];
}

/// Reads `jobs` with `workers` at once.
fn readAll(io: Io, client: *std.http.Client, base: []const u8, source: Source, device: [32]u8, jobs: []Job, workers: usize, stop: ?*const std.atomic.Value(bool)) !void {
    var next: std.atomic.Value(usize) = .init(0);
    const Ctx = struct {
        io: Io,
        client: *std.http.Client,
        base: []const u8,
        source: Source,
        device: [32]u8,
        jobs: []Job,
        next: *std.atomic.Value(usize),
        stop: ?*const std.atomic.Value(bool),

        fn work(c: *const @This()) Io.Cancelable!void {
            while (true) {
                if (c.stop) |s| if (s.load(.acquire)) return;
                const i = c.next.fetchAdd(1, .monotonic);
                if (i >= c.jobs.len) return;
                readOne(c, &c.jobs[i]) catch |err| {
                    if (err == error.Canceled) return error.Canceled;
                    c.jobs[i].err = err;
                };
            }
        }

        fn readOne(c: *const @This(), j: *Job) !void {
            // Each job's own arena: what it keeps is copied out below.
            var scratch: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
            defer scratch.deinit();
            const target = try c.source.fileUrl(scratch.allocator(), j.path) orelse return error.DeviceAway;
            var h: window.Http = .{ .client = c.client, .scope = freight.reach.scopeOf(c.source, c.device), .uri = try std.Uri.parse(target) };
            var w: window.Window = .{ .arena = scratch.allocator(), .fetcher = h.fetcher(), .size = j.size };
            defer {
                j.requests = w.requests;
                j.fetched = w.fetched;
            }
            const t = try read_.read(&w, j.kind);
            j.track = try keep(t);
        }
    };
    const ctx: Ctx = .{ .io = io, .client = client, .base = base, .source = source, .device = device, .jobs = jobs, .next = &next, .stop = stop };
    var group: Io.Group = .init;
    errdefer group.cancel(io);
    for (0..@max(1, @min(workers, jobs.len))) |_| try group.concurrent(io, Ctx.work, .{&ctx});
    try group.await(io);
}

/// `t`, its strings copied out of the job's arena, which goes.
fn keep(t: Track) !Track {
    // Workers keep their findings at once, so not in the crawl's arena.
    const a = std.heap.smp_allocator;
    var out = t;
    inline for (.{ "album", "album_artist", "artist", "composer", "title", "date", "genre", "description", "publisher", "series", "place" }) |name| {
        if (@field(t, name)) |s| @field(out, name) = try a.dupe(u8, s);
    }
    const markers = try a.alloc(@import("../audio/track.zig").Marker, t.markers.len);
    for (markers, t.markers) |*m, o| m.* = .{ .ms = o.ms, .title = try a.dupe(u8, o.title) };
    out.markers = markers;
    return out;
}

test "a server that couldn't be reached is noted failed, as the API names it, its cause kept" {
    var threaded: std.Io.Threaded = .init(std.testing.allocator, .{});
    defer threaded.deinit();
    const io = threaded.io();
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const app = @import("../app/app.zig");
    const suite = try ferry.api.Suite.open(std.testing.allocator, io, app.ferry_app, try std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}", .{tmp.sub_path}), null, null);
    defer suite.close();
    const db = try Collection.open(suite, try suite.createLibrary(arena, "Home"));
    defer db.close();
    // Served where nothing listens now: a port taken, then let go.
    const port = port: {
        var server = try (std.Io.net.IpAddress{ .ip4 = .loopback(0) }).listen(io, .{});
        defer server.deinit(io);
        break :port server.socket.address.getPort();
    };
    _ = try sources.addSource(app.freight(db), arena, try std.fmt.allocPrint(arena, "http://127.0.0.1:{d}/Audiobooks/", .{port}), &.{});
    const source = (try sources.sources(app.freight(db), arena))[0];
    try std.testing.expect(try sources.lastCrawl(db, arena, source.id) == null);
    var client: std.http.Client = .{ .allocator = std.testing.allocator, .io = io };
    defer client.deinit();
    const outcome = try crawlOutcome(db, io, arena, &client, source, .{});
    try std.testing.expectEqual(error.ConnectionRefused, outcome.failed);
    const failed = (try sources.lastCrawl(db, arena, source.id)).?.outcome.failed;
    try std.testing.expectEqual(error.Unreachable, failed.err);
    try std.testing.expectEqualStrings("ConnectionRefused", failed.cause);
}

test "a track's book" {
    try std.testing.expectEqualStrings("a/hugh-howey/wool", keys.bookOf("a/hugh-howey/wool/aac-256/4"));
    try std.testing.expect(skipped("AIFF (in progress)/x.aif", &.{"AIFF (in progress)"}));
    try std.testing.expect(skipped("AAC/.DS_Store", &.{}));
    try std.testing.expect(!skipped("AAC/a.m4b", &.{"AIFF (in progress)"}));
}

test "a transcript is its book's: beside its tracks, else by its folder's name and its own" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var beside: std.StringHashMapUnmanaged([]const u8) = .empty;
    try beside.put(arena, "AAC/Andy Weir/The Martian", "a/andy-weir/the-martian");
    // As a transcripts folder lays them out: its key's parts.
    try std.testing.expectEqualStrings("a/andy-weir/project-hail-mary", (try transcriptOf(arena, "andy-weir/project-hail-mary.vtt.gz", &beside)).?);
    // Named as people name them, normalized as keys are.
    try std.testing.expectEqualStrings("a/andy-weir/project-hail-mary", (try transcriptOf(arena, "Transcripts/Andy Weir/Project Hail Mary.VTT.GZ", &beside)).?);
    // Beside a book's tracks: that book, whatever it's named.
    try std.testing.expectEqualStrings("a/andy-weir/the-martian", (try transcriptOf(arena, "AAC/Andy Weir/The Martian/transcript.vtt.gz", &beside)).?);
    // Not one: no folder, or not a .vtt.gz.
    try std.testing.expect((try transcriptOf(arena, "project-hail-mary.vtt.gz", &beside)) == null);
    try std.testing.expect((try transcriptOf(arena, "andy-weir/project-hail-mary.vtt", &beside)) == null);
    try std.testing.expect((try transcriptOf(arena, "AAC/Andy Weir/The Martian/cover.jpg", &beside)) == null);
}
