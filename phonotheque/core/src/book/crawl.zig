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
const fuzz = @import("../fuzz.zig");

/// Which directories a crawl lists: those changed since the last (by their
/// times), or every one afresh, as a file retagged in place leaves its
/// directory's time as it was.
pub const Listing = enum { changed, afresh };

/// Which tracks a crawl reads: those new or changed (by path, size, and
/// time); every one afresh, its key and description too, as a reader
/// changed; or those new or changed and these paths besides, however they
/// look (a book refreshed, its files retagged in place), what they describe
/// replaced whole, a field their tags no longer give emptied.
pub const Reading = union(enum) {
    changed,
    all,
    also: *const Paths,

    fn readsAnyway(r: Reading, path: []const u8) bool {
        return switch (r) {
            .changed => false,
            .all => true,
            .also => |paths| paths.contains(path),
        };
    }
};

/// Paths within a source.
pub const Paths = std.StringHashMapUnmanaged(void);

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
    /// The books the paths read besides (`Reading.also`) are filed under
    /// now, as their tags say (another name or author moving one).
    refreshed: []const []const u8 = &.{},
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

/// What a source's copies held as its last crawl filed them, by path: each
/// one's key, size, and time.
const Known = std.StringHashMapUnmanaged(struct { key: []const u8, size: ?u64, mtime: []const u8 });

const Job = struct {
    path: []const u8,
    size: u64,
    mtime: []const u8,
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
    var known: Known = .empty;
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
        if (!options.reading.readsAnyway(f.path)) if (known.get(f.path)) |k| if (k.size == f.size and std.mem.eql(u8, k.mtime, f.mtime) and std.mem.startsWith(u8, k.key, "a/")) {
            stats.reused += 1;
            try records.append(arena, .{ .path = f.path, .key = k.key });
            try book_of_dir.put(arena, dirOf(f.path), keys.bookOf(k.key));
            continue;
        };
        try jobs.append(arena, .{ .path = f.path, .size = f.size, .mtime = f.mtime, .kind = kind });
    }

    const read_start = Io.Timestamp.now(io, .awake);
    try readAll(io, client, base, source, try db.suite.store.device(), jobs.items, options.workers, options.stop);
    if (options.stop) |s| if (s.load(.acquire)) return error.Stopped;
    stats.read_ms = read_start.durationTo(Io.Timestamp.now(io, .awake)).toMilliseconds();

    var writes: std.ArrayList(Write) = .empty;
    // Each book's track read that plays first, which describes it (its
    // cover too), whatever order its server lists them in (a Linux
    // folder's by hash or newest first).
    var described: std.StringHashMapUnmanaged(struct { job: *const Job, track: []const u8 }) = .empty;
    var failures: std.ArrayList(Failure) = .empty;
    // The books and tracks read besides (`Reading.also`), described whole.
    var refreshed_books: std.StringArrayHashMapUnmanaged(void) = .empty;
    var refreshed_tracks: std.StringArrayHashMapUnmanaged(void) = .empty;
    // The books given a cover embedded in the track that described them.
    var embedded: std.StringHashMapUnmanaged(void) = .empty;
    // When this crawl described the covers it found, so a cover read
    // again from a file that looks unchanged is fetched afresh.
    const stamp = db.now();
    for (jobs.items) |*j| {
        stats.requests += j.requests;
        stats.fetched += j.fetched;
        const t = j.track orelse {
            stats.failed += 1;
            const err = j.err orelse error.Unread;
            try failures.append(arena, .{ .path = j.path, .err = err });
            const had = known.get(j.path);
            if (unreadForNow(err)) {
                // Its file as it was keeps the key it had; else it waits
                // unfiled, as filing it at its old key would record its
                // new size and time, so no crawl would read it again.
                if (had) |k| if (k.size == j.size and std.mem.eql(u8, k.mtime, j.mtime)) {
                    try records.append(arena, .{ .path = j.path, .key = k.key });
                    if (std.mem.startsWith(u8, k.key, "a/")) try book_of_dir.put(arena, dirOf(j.path), keys.bookOf(k.key));
                };
                continue;
            }
            // Unreadable: one read again only as it was asked for keeps
            // what it had.
            if (options.reading == .also and options.reading.readsAnyway(j.path)) if (had) |k| if (std.mem.startsWith(u8, k.key, "a/")) {
                try records.append(arena, .{ .path = j.path, .key = k.key });
                try book_of_dir.put(arena, dirOf(j.path), keys.bookOf(k.key));
                continue;
            };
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
        if (!gop.found_existing or firstPlayed(k.track, j.path, gop.value_ptr.track, gop.value_ptr.job.path))
            gop.value_ptr.* = .{ .job = j, .track = k.track };
        if (options.reading == .also and options.reading.readsAnyway(j.path)) {
            try refreshed_books.put(arena, k.book, {});
            try refreshed_tracks.put(arena, k.track, {});
        }
    }
    var it_described = described.iterator();
    while (it_described.next()) |e| {
        const j = e.value_ptr.job;
        try describeBook(arena, &writes, e.key_ptr.*, j.track.?, keys.hints(j.path), &source.id, j.path, stamp);
        if (j.track.?.cover != null) try embedded.put(arena, e.key_ptr.*, {});
    }
    stats.failures = failures.items;
    var unread: Paths = .empty;
    for (failures.items) |f| try unread.put(arena, f.path, {});
    try coverSidecars(db, arena, &writes, &source.id, listing.files, skips, &book_of_dir, &known, &embedded, &refreshed_books, &unread, stamp);
    // What they no longer say, emptied (a field is emptied, never deleted);
    // `art` by `coverSidecars`, as only its source's is this crawl's.
    try emptyUnwritten(arena, &writes, refreshed_books.keys(), &book_fields);
    try emptyUnwritten(arena, &writes, refreshed_tracks.keys(), &track_fields);
    stats.refreshed = refreshed_books.keys();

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

/// How a book's refresh went: the key it's filed under now (its tags may
/// have moved it: another name or author), the sources holding it that
/// were crawled, and the first of those that failed, with why.
pub const Refreshed = struct {
    key: []const u8,
    sources: usize = 0,
    failed: usize = 0,
    failure: ?struct { source: Source, err: anyerror } = null,
};

/// Reads a book's tracks again, wherever a source holds them (but devices'
/// downloads, which are no crawl's), however unchanged their files look,
/// replacing what they describe (its name, authors, narrators, series,
/// cover, tracks' titles, lengths, and markers); each such source crawled
/// as a crawl would, whatever else is new in it filed too. Its variants'
/// chapters found or set by hand, and progress and lists, by its key, are
/// left as they are. `error.NoSuchKey` if no source holds it.
pub fn refreshBook(db: *Collection, io: Io, arena: std.mem.Allocator, client: *std.http.Client, book: []const u8, stop: ?*const std.atomic.Value(bool)) !Refreshed {
    const held = try heldBy(db, arena, book);
    if (held.count() == 0) return error.NoSuchKey;
    var out: Refreshed = .{ .key = book };
    var moved: ?[]const u8 = null;
    var stayed = false;
    for (try sources.sources(@import("../app/app.zig").freight(db), arena)) |s| {
        if (s.managed) continue;
        const paths = held.getPtr(&s.id) orelse continue;
        out.sources += 1;
        const failed: anyerror = if (s.at() == null) error.DeviceAway else failed: switch (try crawlOutcome(db, io, arena, client, s, .{ .reading = .{ .also = paths }, .stop = stop })) {
            .crawled => |stats| {
                for (stats.refreshed) |k| {
                    if (std.mem.eql(u8, k, book)) stayed = true else if (moved == null) moved = k;
                }
                // A track of its read again that failed: the first's why.
                break :failed for (stats.failures) |f| {
                    if (paths.contains(f.path)) break f.err;
                } else continue;
            },
            .away => error.DeviceAway,
            .failed => |err| err,
        };
        out.failed += 1;
        if (out.failure == null) out.failure = .{ .source = s, .err = failed };
    }
    if (!stayed) if (moved) |k| {
        out.key = k;
    };
    return out;
}

/// Whether a book can be refreshed now, as far as this device knows: a
/// source holding its tracks may be reached (`reachable`); sources hold
/// them, but none can be (`out_of_reach`: a device's own source whose device
/// hasn't said where it serves can't; any other may, until it's tried); or
/// none does, but devices' downloads maybe, which no crawl reads
/// (`unheld`), as a book whose files were moved or renamed on its sources.
pub const Refreshable = enum(c_int) { reachable = 0, out_of_reach = 1, unheld = 2 };

pub fn refreshable(db: *Collection, arena: std.mem.Allocator, book: []const u8) !Refreshable {
    const held = try heldBy(db, arena, book);
    var out: Refreshable = .unheld;
    for (try sources.sources(@import("../app/app.zig").freight(db), arena)) |s| {
        if (s.managed or !held.contains(&s.id)) continue;
        if (s.at() != null) return .reachable;
        out = .out_of_reach;
    }
    return out;
}

/// The paths of a book's tracks' copies, by their sources' IDs.
fn heldBy(db: *Collection, arena: std.mem.Allocator, book: []const u8) !std.StringHashMapUnmanaged(Paths) {
    const prefix = try std.mem.concat(arena, u8, &.{ book, "/" });
    var out: std.StringHashMapUnmanaged(Paths) = .empty;
    for (try db.scanAll(arena, prefix, &.{})) |e| {
        // Its tracks alone: not its bonuses or transcript.
        const rest = e.key[prefix.len..];
        if (std.mem.startsWith(u8, rest, "b/") or std.mem.eql(u8, rest, keys.transcript_part)) continue;
        for (e.fields) |f| {
            const copy = sources.copyIn(f.name, f.value) orelse continue;
            const gop = try out.getOrPut(arena, copy.source);
            if (!gop.found_existing) gop.value_ptr.* = .empty;
            try gop.value_ptr.put(arena, copy.copy.path, {});
        }
    }
    return out;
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

/// Whether the track at key `a` (its file at `a_path`) plays before `b`'s,
/// as a variant's tracks play (`keys.order`, then key), variants by key,
/// then path.
fn firstPlayed(a: []const u8, a_path: []const u8, b: []const u8, b_path: []const u8) bool {
    const oa = keys.order(std.fs.path.basenamePosix(a));
    const ob = keys.order(std.fs.path.basenamePosix(b));
    if (oa[0] != ob[0]) return oa[0] < ob[0];
    if (oa[1] != ob[1]) return oa[1] < ob[1];
    return switch (std.mem.order(u8, a, b)) {
        .lt => true,
        .gt => false,
        .eq => std.mem.lessThan(u8, a_path, b_path),
    };
}

fn dirOf(path: []const u8) []const u8 {
    return std.fs.path.dirnamePosix(path) orelse "";
}

fn unparsed(arena: std.mem.Allocator, path: []const u8) ![]const u8 {
    return std.mem.concat(arena, u8, &.{ "x/", path });
}

/// The names a sidecar cover takes, best first: `cover` before `folder`
/// (MusicBrainz Picard writes `cover.jpg`, Windows Media Player
/// `folder.jpg`, and foobar2000 reads both); JPEG before PNG. Any case.
const sidecar_names = [_][]const u8{ "cover.jpg", "cover.jpeg", "cover.png", "folder.jpg", "folder.jpeg", "folder.png" };

/// The largest sidecar taken, as no more is read to show it (FreightKit's
/// `ArtCache.largest`).
const sidecar_largest = 32 << 20;

/// Its place among `sidecar_names`, if `path` names a sidecar cover.
fn sidecarRank(path: []const u8) ?usize {
    const base = std.fs.path.basenamePosix(path);
    for (sidecar_names, 0..) |n, i| if (std.ascii.eqlIgnoreCase(base, n)) return i;
    return null;
}

/// A book's `art` as written: its source, path, offset, length, and stamp.
const Art = struct {
    source: []const u8,
    path: []const u8,
    length: u64,

    fn parse(value: []const u8) ?Art {
        var parts = std.mem.splitScalar(u8, value, '\t');
        const source = parts.next() orelse return null;
        const path = parts.next() orelse return null;
        _ = parts.next() orelse return null;
        const length = std.fmt.parseInt(u64, parts.next() orelse return null, 10) catch return null;
        return .{ .source = source, .path = path, .length = length };
    }
};

/// Covers by sidecar, for the books in this source given none embedded by
/// the track that described them now: a book's best sidecar beside its
/// tracks (`sidecar_names`), as its listing gives it, the whole file its
/// range. One this source's sidecar gave is replaced as that file changes
/// (its size or time), another's taken, or emptied once none is; one
/// embedded, or another source's, stays. A book refreshed (`refreshed`)
/// takes its sidecar afresh (a new stamp), unless its cover is another
/// source's, which stays, as one embedded in its track that failed to be
/// read again (`unread`) does; this source's cover it no longer finds,
/// embedded or beside it, is emptied.
fn coverSidecars(
    db: *Collection,
    arena: std.mem.Allocator,
    writes: *std.ArrayList(Write),
    source_id: []const u8,
    files: []const sources.File,
    skips: []const []const u8,
    book_of_dir: *const std.StringHashMapUnmanaged([]const u8),
    known: *const Known,
    embedded: *const std.StringHashMapUnmanaged(void),
    refreshed: *const std.StringArrayHashMapUnmanaged(void),
    unread: *const Paths,
    stamp: u64,
) !void {
    if (book_of_dir.count() == 0) return;
    // Each book's best sidecar, by rank, then path.
    var best: std.StringHashMapUnmanaged(sources.File) = .empty;
    for (files) |f| {
        const rank = sidecarRank(f.path) orelse continue;
        if (skipped(f.path, skips) or f.size == 0 or f.size > sidecar_largest) continue;
        const book = book_of_dir.get(dirOf(f.path)) orelse continue;
        const gop = try best.getOrPut(arena, book);
        if (gop.found_existing) {
            const was = sidecarRank(gop.value_ptr.path).?;
            if (rank > was or (rank == was and !std.mem.lessThan(u8, f.path, gop.value_ptr.path))) continue;
        }
        gop.value_ptr.* = f;
    }
    var books: std.StringArrayHashMapUnmanaged(void) = .empty;
    var it = book_of_dir.valueIterator();
    while (it.next()) |b| try books.put(arena, b.*, {});
    for (books.keys()) |book| {
        if (embedded.contains(book)) continue;
        const now = best.get(book);
        const afresh = refreshed.contains(book);
        const was: ?Art = was: {
            for (try db.getFields(arena, book)) |f| if (std.mem.eql(u8, f.name, "art")) break :was Art.parse(f.value);
            break :was null;
        };
        if (was) |w| {
            // Another source's stays.
            if (!std.mem.eql(u8, w.source, source_id)) continue;
            // Embedded stays, but as its book's read again found none, its
            // track read.
            if (sidecarRank(w.path) == null) {
                if (!afresh or unread.contains(w.path)) continue;
            } else if (!afresh and now != null) {
                const n = now.?;
                const held = known.get(n.path);
                const same = std.mem.eql(u8, w.path, n.path) and w.length == n.size and
                    held != null and held.?.size == n.size and std.mem.eql(u8, held.?.mtime, n.mtime);
                if (same) continue;
            }
        }
        const n = now orelse {
            if (was != null) try writes.append(arena, .{ .key = book, .field = "art", .value = "" });
            continue;
        };
        try writes.append(arena, .{ .key = book, .field = "art", .value = try std.fmt.allocPrint(arena, "{s}\t{s}\t0\t{d}\t{d}", .{ source_id, n.path, n.size, stamp }) });
    }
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

/// The fields a track's reading describes, of its book and of itself; a
/// variant's `chapters`, found or set by hand, are none of them; nor is a
/// book's `art`, which `coverSidecars` empties, as it may be another
/// source's.
const book_fields = [_][]const u8{ "name", "authors", "narrators", "series", "place", "year", "genre", "description", "publisher" };
const track_fields = [_][]const u8{ "title", "duration", "markers" };

/// Empties each of `fields` of each of `of` that `writes` doesn't write.
fn emptyUnwritten(arena: std.mem.Allocator, writes: *std.ArrayList(Write), of: []const []const u8, fields: []const []const u8) !void {
    if (of.len == 0) return;
    var written: std.StringHashMapUnmanaged(void) = .empty;
    for (writes.items) |w| try written.put(arena, try std.mem.concat(arena, u8, &.{ w.key, "\x00", w.field }), {});
    for (of) |key| for (fields) |field| {
        if (written.contains(try std.mem.concat(arena, u8, &.{ key, "\x00", field }))) continue;
        try writes.append(arena, .{ .key = key, .field = field, .value = "" });
    };
}

fn describeBook(arena: std.mem.Allocator, writes: *std.ArrayList(Write), book: []const u8, t: Track, h: keys.Hints, source_id: []const u8, path: []const u8, stamp: u64) !void {
    try put(arena, writes, book, "name", t.album orelse h.album orelse "");
    try put(arena, writes, book, "authors", t.artist orelse t.album_artist orelse h.author orelse "");
    if (t.composer) |c| try put(arena, writes, book, "narrators", c);
    if (t.series orelse h.series) |s| try put(arena, writes, book, "series", s);
    if (t.place orelse h.place) |p| try put(arena, writes, book, "place", p);
    if (t.date) |d| if (d.len >= 4) try put(arena, writes, book, "year", d[0..4]);
    if (t.genre) |g| try put(arena, writes, book, "genre", g);
    if (t.description) |d| try put(arena, writes, book, "description", d);
    if (t.publisher) |p| try put(arena, writes, book, "publisher", p);
    if (t.cover) |c| try put(arena, writes, book, "art", try std.fmt.allocPrint(arena, "{s}\t{s}\t{d}\t{d}\t{d}", .{ source_id, path, c.offset, c.length, stamp }));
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

/// Whether a track's read failed for now (its source unreachable, slow,
/// or busy, the network failing), not for its file, as Cinematheque's
/// describing tells them apart.
fn unreadForNow(err: anyerror) bool {
    return ferry.net.client.unreachable_(err) or switch (err) {
        error.DeviceAway, error.ServerUnavailable, error.EndOfStream, error.ReadFailed, error.WriteFailed, error.HttpConnectionClosing => true,
        else => false,
    };
}

test "a read failed for the network is for now, as std.http and Freight's window give it on macOS and Linux; a damaged file's isn't" {
    for ([_]anyerror{ error.ConnectionRefused, error.ConnectionResetByPeer, error.ConnectionTimedOut, error.NetworkUnreachable, error.HostUnreachable, error.ReadFailed, error.WriteFailed, error.EndOfStream, error.HttpConnectionClosing, error.Timeout, error.ServerUnavailable, error.DeviceAway }) |err|
        try std.testing.expect(unreadForNow(err));
    for ([_]anyerror{ error.Malformed, error.Truncated, error.NoFrames, error.Unread }) |err|
        try std.testing.expect(!unreadForNow(err));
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

test "fuzz: any transcript's path gives a book's key or none" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    try std.testing.fuzz({}, fuzzTranscript, .{ .corpus = try fuzz.seeds(arena.allocator(), &.{
        "Transcripts/Andy Weir/Project Hail Mary.VTT.GZ",
        "AAC/Andy Weir/The Martian/transcript.vtt.gz",
        "Gabriel Garc\xc3\xada M\xc3\xa1rquez/Cien a\xc3\xb1os.vtt.gz",
        "/\xff\xfe/.vtt.gz",
    }) });
}

fn fuzzTranscript(_: void, smith: *std.testing.Smith) !void {
    var buf: [4096]u8 = undefined;
    const path = fuzz.bytes(smith, &buf);
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var beside: std.StringHashMapUnmanaged([]const u8) = .empty;
    try beside.put(arena, "AAC/Andy Weir/The Martian", "a/andy-weir/the-martian");
    const book = try transcriptOf(arena, path, &beside) orelse return;
    try std.testing.expect(std.mem.startsWith(u8, book, "a/") and std.mem.count(u8, book, "/") >= 2);
}

test "fuzz: any cover's field gives its parts or none" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    try std.testing.fuzz({}, fuzzArt, .{ .corpus = try fuzz.seeds(arena.allocator(), &.{
        "0123456789abcdef\tAAC/Hal/cover.jpg\t0\t48213\t1754000000000",
        "src\tHal/01.m4b\t1024\t18446744073709551615\t0",
    }) });
}

fn fuzzArt(_: void, smith: *std.testing.Smith) !void {
    var buf: [1024]u8 = undefined;
    const value = fuzz.bytes(smith, &buf);
    const art = Art.parse(value) orelse return;
    try std.testing.expect(std.mem.indexOfScalar(u8, art.source, '\t') == null and std.mem.indexOfScalar(u8, art.path, '\t') == null);
}

/// An M4B of one track of *Wool*, as Music tags one, padded with a `free`
/// atom to 4,096 bytes, so a retagging keeps its size.
fn testTrack(ar: std.mem.Allocator, title: []const u8, narrator: []const u8, series: ?[]const u8, cover: ?[]const u8) ![]u8 {
    return testTrackNumbered(ar, 1, title, narrator, series, cover);
}

/// As `testTrack`, its track's number `number` (of 9).
fn testTrackNumbered(ar: std.mem.Allocator, number: u8, title: []const u8, narrator: []const u8, series: ?[]const u8, cover: ?[]const u8) ![]u8 {
    const W = struct {
        fn atom(a: std.mem.Allocator, kind: *const [4]u8, body: []const u8) ![]u8 {
            var size: [4]u8 = undefined;
            std.mem.writeInt(u32, &size, @intCast(8 + body.len), .big);
            return std.mem.concat(a, u8, &.{ &size, kind, body });
        }
        fn item(a: std.mem.Allocator, name: *const [4]u8, kind: u8, v: []const u8) ![]u8 {
            return atom(a, name, try atom(a, "data", try std.mem.concat(a, u8, &.{ &.{ 0, 0, 0, kind, 0, 0, 0, 0 }, v })));
        }
    };
    const items = try std.mem.concat(ar, u8, &.{
        try W.item(ar, "\xa9alb", 1, "Wool"),
        try W.item(ar, "\xa9ART", 1, "Hugh Howey"),
        try W.item(ar, "\xa9nam", 1, title),
        try W.item(ar, "\xa9wrt", 1, narrator),
        try W.item(ar, "trkn", 0, &.{ 0, 0, 0, number, 0, 9, 0, 0 }),
        if (series) |s| try W.item(ar, "\xa9mvn", 1, s) else "",
        if (cover) |c| try W.item(ar, "covr", 13, c) else "",
    });
    const udta = try W.atom(ar, "udta", try W.atom(ar, "meta", try std.mem.concat(ar, u8, &.{ &.{ 0, 0, 0, 0 }, try W.atom(ar, "ilst", items) })));
    var mdhd: [24]u8 = @splat(0);
    std.mem.writeInt(u32, mdhd[12..16], 44_100, .big);
    var hdlr: [25]u8 = @splat(0);
    @memcpy(hdlr[8..12], "soun");
    const stsd = try W.atom(ar, "stsd", try std.mem.concat(ar, u8, &.{ &.{ 0, 0, 0, 0, 0, 0, 0, 1 }, try W.atom(ar, "alac", &@as([28]u8, @splat(0))) }));
    const trak = try W.atom(ar, "trak", try W.atom(ar, "mdia", try std.mem.concat(ar, u8, &.{ try W.atom(ar, "mdhd", &mdhd), try W.atom(ar, "hdlr", &hdlr), try W.atom(ar, "minf", try W.atom(ar, "stbl", stsd)) })));
    var mvhd: [100]u8 = @splat(0);
    std.mem.writeInt(u32, mvhd[12..16], 1000, .big);
    std.mem.writeInt(u32, mvhd[16..20], 257_000, .big);
    const file = try std.mem.concat(ar, u8, &.{
        try W.atom(ar, "ftyp", "M4B \x00\x00\x00\x00"),
        try W.atom(ar, "moov", try std.mem.concat(ar, u8, &.{ try W.atom(ar, "mvhd", &mvhd), trak, udta })),
        try W.atom(ar, "mdat", &@as([1000]u8, @splat(0))),
    });
    const size = 4096;
    if (file.len + 8 > size) return error.TestTrackTooLong;
    return std.mem.concat(ar, u8, &.{ file, try W.atom(ar, "free", try ar.alloc(u8, size - file.len - 8)) });
}

fn testField(db: *Collection, arena: std.mem.Allocator, key: []const u8, name: []const u8) ![]const u8 {
    for (try db.getFields(arena, key)) |f| if (std.mem.eql(u8, f.name, name)) return f.value;
    return "";
}

test "a book refreshed reads its tracks again though their files look unchanged, replacing what they said; its chapters set by hand stay" {
    var threaded: std.Io.Threaded = .init(std.testing.allocator, .{});
    defer threaded.deinit();
    const io = threaded.io();
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const app = @import("../app/app.zig");
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const suite = try ferry.api.Suite.open(std.testing.allocator, io, app.ferry_app, try std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}", .{tmp.sub_path}), null, null);
    defer suite.close();
    const db = try Collection.open(suite, try suite.createLibrary(arena, "Home"));
    defer db.close();
    const served = try freight.testkit.Served.start(arena, "Audiobooks");
    defer served.stop();
    var client: std.http.Client = .{ .allocator = std.testing.allocator, .io = io };
    defer client.deinit();

    const path = "Audiobooks/Hugh Howey/Wool/01 Silo.m4b";
    try served.tmp.dir.createDirPath(io, "Audiobooks/Hugh Howey/Wool");
    try served.tmp.dir.writeFile(io, .{ .sub_path = path, .data = try testTrack(arena, "Silo", "Minnie Goode", "Silo Saga", "\xff\xd8\xff\xe0first cover") });
    _ = try sources.addSource(app.freight(db), arena, served.url, &.{});
    const source = (try sources.sources(app.freight(db), arena))[0];
    _ = try crawlSource(db, io, arena, &client, source, .{});
    const book = "a/hugh-howey/wool";
    const variant = (try @import("views.zig").book(db, arena, book)).?.variants[0];
    try std.testing.expectEqualStrings("Minnie Goode", try testField(db, arena, book, "narrators"));
    const art = try testField(db, arena, book, "art");
    try std.testing.expect(art.len > 0);
    // Chapters split by hand.
    try db.writeFields(&.{
        .{ .key = variant.key, .field = "chapters", .value = "0\tOpening\n60000\tThe Airlock" },
        .{ .key = variant.key, .field = "chapters-by", .value = "hand" },
    });

    // Retagged in place: its size and time as they were.
    const was = try served.tmp.dir.statFile(io, path, .{});
    {
        const retagged = try testTrack(arena, "Holston", "Tim Gerard Reynolds", null, "\xff\xd8\xff\xe0other cover");
        const file = try served.tmp.dir.openFile(io, path, .{ .mode = .read_write });
        defer file.close(io);
        try file.writePositionalAll(io, retagged, 0);
        try file.setTimestamps(io, .{ .modify_timestamp = .{ .new = was.mtime } });
    }
    const now = try served.tmp.dir.statFile(io, path, .{});
    try std.testing.expectEqual(was.size, now.size);
    try std.testing.expectEqual(was.mtime.toSeconds(), now.mtime.toSeconds());

    // A crawl reads it not.
    _ = try crawlSource(db, io, arena, &client, source, .{});
    try std.testing.expectEqualStrings("Minnie Goode", try testField(db, arena, book, "narrators"));

    // Refreshed, it is.
    try std.testing.expectEqual(Refreshable.reachable, try refreshable(db, arena, book));
    const r = try refreshBook(db, io, arena, &client, book, null);
    try std.testing.expectEqualStrings(book, r.key);
    try std.testing.expectEqual(@as(usize, 1), r.sources);
    try std.testing.expectEqual(@as(usize, 0), r.failed);
    try std.testing.expectEqualStrings("Tim Gerard Reynolds", try testField(db, arena, book, "narrators"));
    // A tag it no longer has emptied.
    try std.testing.expectEqualStrings("", try testField(db, arena, book, "series"));
    const v = (try @import("views.zig").book(db, arena, book)).?.variants[0];
    try std.testing.expectEqualStrings("Holston", v.tracks[0].title);
    // Its cover's place as it was, but its stamp new, so it's fetched again.
    const new_art = try testField(db, arena, book, "art");
    try std.testing.expect(!std.mem.eql(u8, art, new_art));
    // The chapters split by hand stand.
    try std.testing.expectEqualStrings("hand", try testField(db, arena, variant.key, "chapters-by"));
    try std.testing.expectEqualStrings("0\tOpening\n60000\tThe Airlock", try testField(db, arena, variant.key, "chapters"));
    try std.testing.expectEqualStrings("The Airlock", v.chapters[1].title);
}

test "a book no source holds can't be refreshed" {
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
    var client: std.http.Client = .{ .allocator = std.testing.allocator, .io = io };
    defer client.deinit();
    try std.testing.expectEqual(Refreshable.unheld, try refreshable(db, arena, "a/hugh-howey/wool"));
    try std.testing.expectError(error.NoSuchKey, refreshBook(db, io, arena, &client, "a/hugh-howey/wool", null));
}

test "a book held by a device's downloads alone is unheld; by this device's own folder, reachable once it says where it serves" {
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
    const f = app.freight(db);
    const me = try suite.store.device();
    const track = "a/martha-wells/fugitive-telemetry/mp3-64/1";
    const path = "MP3/Martha Wells/The Murderbot Diaries/6. Fugitive Telemetry/01 Part 1.mp3";
    const book = "a/martha-wells/fugitive-telemetry";
    // A device's downloads hold it, as its source's files were renamed.
    const downloads = try sources.setDownloadsSource(f, arena, try freight.url.deviceSource(arena, app.device_scheme, me, "/downloads/"));
    try db.writeFields(&.{.{ .key = track, .field = try std.mem.concat(arena, u8, &.{ sources.copy_field, &downloads.id }), .value = path ++ "\t19336252\t1796020537" }});
    try std.testing.expectEqual(Refreshable.unheld, try refreshable(db, arena, book));
    // This device's own folder holds it too: unreachable until it says
    // where it serves, as it does once it serves.
    const own = try sources.addSource(f, arena, try freight.url.deviceSource(arena, app.device_scheme, me, "/MP3/"), &.{});
    try db.writeFields(&.{.{ .key = track, .field = try std.mem.concat(arena, u8, &.{ sources.copy_field, &own }), .value = "Martha Wells/The Murderbot Diaries/6. Fugitive Telemetry/01 Part 1.mp3\t19336252\t1796020537" }});
    try std.testing.expectEqual(Refreshable.out_of_reach, try refreshable(db, arena, book));
    try sources.recordServed(db, arena, "http://hal.local:57260/");
    try std.testing.expectEqual(Refreshable.reachable, try refreshable(db, arena, book));
}

/// A served folder holding *Wool*'s first track, crawled as a source.
const SidecarFixture = struct {
    io: Io,
    arena: std.mem.Allocator,
    db: *Collection,
    served: *freight.testkit.Served,
    client: *std.http.Client,
    source: Source,
    /// The folder's time, set forward as files come and go, as a listing
    /// tells a folder changed by its time, to the second.
    second: i64 = 1_800_000_000,

    const dir = "Audiobooks/Hugh Howey/Wool";
    const book = "a/hugh-howey/wool";

    /// Writes a file, its time and its folder's new, as a track's retagging
    /// keeps its size.
    fn put(f: *SidecarFixture, name: []const u8, data: []const u8) !void {
        const path = try std.mem.concat(f.arena, u8, &.{ dir, "/", name });
        try f.served.tmp.dir.writeFile(f.io, .{ .sub_path = path, .data = data });
        try f.touch();
        try f.served.tmp.dir.setTimestamps(f.io, path, .{ .modify_timestamp = .{ .new = f.time() } });
    }

    fn remove(f: *SidecarFixture, name: []const u8) !void {
        try f.served.tmp.dir.deleteFile(f.io, try std.mem.concat(f.arena, u8, &.{ dir, "/", name }));
        try f.touch();
    }

    fn touch(f: *SidecarFixture) !void {
        f.second += 1;
        try f.served.tmp.dir.setTimestamps(f.io, dir, .{ .modify_timestamp = .{ .new = f.time() } });
    }

    fn time(f: *const SidecarFixture) Io.Timestamp {
        return .fromNanoseconds(@as(i96, f.second) * std.time.ns_per_s);
    }

    fn crawl(f: *SidecarFixture) !void {
        _ = try crawlSource(f.db, f.io, f.arena, f.client, f.source, .{});
    }

    /// The book's cover's path, offset, and length, "" for none.
    fn cover(f: *SidecarFixture) ![]const u8 {
        const art = try testField(f.db, f.arena, book, "art");
        if (art.len == 0) return "";
        var parts = std.mem.splitScalar(u8, art, '\t');
        try std.testing.expectEqualStrings(&f.source.id, parts.next().?);
        return std.fmt.allocPrint(f.arena, "{s} {s} {s}", .{ parts.next().?, parts.next().?, parts.next().? });
    }
};

test "a book's cover: embedded, else a sidecar beside its tracks (cover before folder, any case), as its folder's listing says now" {
    var threaded: std.Io.Threaded = .init(std.testing.allocator, .{});
    defer threaded.deinit();
    const io = threaded.io();
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const app = @import("../app/app.zig");
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const suite = try ferry.api.Suite.open(std.testing.allocator, io, app.ferry_app, try std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}", .{tmp.sub_path}), null, null);
    defer suite.close();
    const db = try Collection.open(suite, try suite.createLibrary(arena, "Home"));
    defer db.close();
    const served = try freight.testkit.Served.start(arena, "Audiobooks");
    defer served.stop();
    var client: std.http.Client = .{ .allocator = std.testing.allocator, .io = io };
    defer client.deinit();
    try served.tmp.dir.createDirPath(io, SidecarFixture.dir);
    _ = try sources.addSource(app.freight(db), arena, served.url, &.{});
    var f: SidecarFixture = .{ .io = io, .arena = arena, .db = db, .served = served, .client = &client, .source = (try sources.sources(app.freight(db), arena))[0] };

    // No embedded image, and none beside it: no cover.
    try f.put("01 Silo.m4b", try testTrack(arena, "Silo", "Minnie Goode", null, null));
    try f.crawl();
    try std.testing.expectEqualStrings("", try f.cover());

    // A folder image added: taken on the next crawl, the whole file.
    try f.put("FOLDER.JPG", "\xff\xd8\xff\xe0folder");
    try f.crawl();
    try std.testing.expectEqualStrings("Hugh Howey/Wool/FOLDER.JPG 0 10", try f.cover());
    // Unchanged, it's left as it was, its stamp too.
    const art = try testField(db, arena, SidecarFixture.book, "art");
    try f.touch();
    try f.crawl();
    try std.testing.expectEqualStrings(art, try testField(db, arena, SidecarFixture.book, "art"));

    // A cover image is better than a folder's, in any case; JPEG's before
    // PNG's.
    try f.put("Cover.png", "\x89PNG\r\n\x1a\ncover png");
    try f.crawl();
    try std.testing.expectEqualStrings("Hugh Howey/Wool/Cover.png 0 17", try f.cover());
    try f.put("cover.JPG", "\xff\xd8\xff\xe0cover");
    try f.crawl();
    try std.testing.expectEqualStrings("Hugh Howey/Wool/cover.JPG 0 9", try f.cover());

    // Changed, it's described again.
    try f.put("cover.JPG", "\xff\xd8\xff\xe0another cover");
    try f.crawl();
    try std.testing.expectEqualStrings("Hugh Howey/Wool/cover.JPG 0 17", try f.cover());

    // Refreshed, it's taken afresh: a new stamp.
    const before = try testField(db, arena, SidecarFixture.book, "art");
    _ = try refreshBook(db, io, arena, &client, SidecarFixture.book, null);
    const after = try testField(db, arena, SidecarFixture.book, "art");
    try std.testing.expectEqualStrings("Hugh Howey/Wool/cover.JPG 0 17", try f.cover());
    try std.testing.expect(!std.mem.eql(u8, before, after));

    // Removed, the next best; none left, no cover.
    try f.remove("cover.JPG");
    try f.remove("Cover.png");
    try f.crawl();
    try std.testing.expectEqualStrings("Hugh Howey/Wool/FOLDER.JPG 0 10", try f.cover());
    try f.remove("FOLDER.JPG");
    try f.crawl();
    try std.testing.expectEqualStrings("", try f.cover());

    // An embedded image wins over a sidecar beside it.
    try f.put("cover.jpg", "\xff\xd8\xff\xe0cover");
    try f.crawl();
    try std.testing.expectEqualStrings("Hugh Howey/Wool/cover.jpg 0 9", try f.cover());
    try f.put("01 Silo.m4b", try testTrack(arena, "Silo", "Minnie Goode", null, "\xff\xd8\xff\xe0embedded"));
    try f.crawl();
    try std.testing.expect(std.mem.startsWith(u8, try f.cover(), "Hugh Howey/Wool/01 Silo.m4b "));
    // And stays, its sidecar changed, as its track's read no more.
    try f.put("cover.jpg", "\xff\xd8\xff\xe0another cover");
    try f.crawl();
    try std.testing.expect(std.mem.startsWith(u8, try f.cover(), "Hugh Howey/Wool/01 Silo.m4b "));
}

/// The keys `source`'s copies are filed at, by path.
fn testFiled(db: *Collection, arena: std.mem.Allocator, source: Source) !std.StringHashMapUnmanaged([]const u8) {
    var out: std.StringHashMapUnmanaged([]const u8) = .empty;
    const held_field = try std.mem.concat(arena, u8, &.{ sources.copy_field, &source.id });
    for (try db.scanAll(arena, "", &.{held_field})) |e| for (e.fields) |f| {
        const c = sources.copyIn(f.name, f.value) orelse continue;
        try out.put(arena, c.copy.path, e.key);
    };
    return out;
}

test "the track that plays first describes its book, its cover too, whatever its server's or its paths' order" {
    var threaded: std.Io.Threaded = .init(std.testing.allocator, .{});
    defer threaded.deinit();
    const io = threaded.io();
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const app = @import("../app/app.zig");
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const suite = try ferry.api.Suite.open(std.testing.allocator, io, app.ferry_app, try std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}", .{tmp.sub_path}), null, null);
    defer suite.close();
    const db = try Collection.open(suite, try suite.createLibrary(arena, "Home"));
    defer db.close();
    var client: std.http.Client = .{ .allocator = std.testing.allocator, .io = io };
    defer client.deinit();
    const served = try freight.testkit.Served.start(arena, "Audiobooks");
    defer served.stop();
    try served.tmp.dir.createDirPath(io, SidecarFixture.dir);
    _ = try sources.addSource(app.freight(db), arena, served.url, &.{});
    var f: SidecarFixture = .{ .io = io, .arena = arena, .db = db, .served = served, .client = &client, .source = (try sources.sources(app.freight(db), arena))[0] };

    // Unpadded, "10 Shift" before "2 Holston" by bytes, and listed first
    // where a folder lists newest first; the cover's in track 2.
    try f.put("2 Holston.m4b", try testTrackNumbered(arena, 2, "Holston", "Minnie Goode", null, "\xff\xd8\xff\xe0embedded"));
    try f.put("10 Shift.m4b", try testTrackNumbered(arena, 10, "Shift", "Minnie Goode", null, null));
    try f.crawl();
    try std.testing.expect(std.mem.startsWith(u8, try f.cover(), "Hugh Howey/Wool/2 Holston.m4b "));
}

test "a track whose read fails for now keeps its key or waits unfiled; only a damaged one is filed unparsed" {
    var threaded: std.Io.Threaded = .init(std.testing.allocator, .{});
    defer threaded.deinit();
    const io = threaded.io();
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const app = @import("../app/app.zig");
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const suite = try ferry.api.Suite.open(std.testing.allocator, io, app.ferry_app, try std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}", .{tmp.sub_path}), null, null);
    defer suite.close();
    const db = try Collection.open(suite, try suite.createLibrary(arena, "Home"));
    defer db.close();
    var client: std.http.Client = .{ .allocator = std.testing.allocator, .io = io };
    defer client.deinit();
    var failing: Failing = .{};
    const served = try freight.testkit.Served.startWith(arena, "Audiobooks", failing.handler());
    defer served.stop();
    try served.tmp.dir.createDirPath(io, SidecarFixture.dir);
    _ = try sources.addSource(app.freight(db), arena, served.url, &.{});
    var f: SidecarFixture = .{ .io = io, .arena = arena, .db = db, .served = served, .client = &client, .source = (try sources.sources(app.freight(db), arena))[0] };
    const silo = "Hugh Howey/Wool/01 Silo.m4b";
    const damaged = "Hugh Howey/Wool/03 Damaged.mp3";

    try f.put("01 Silo.m4b", try testTrack(arena, "Silo", "Minnie Goode", null, null));
    try f.crawl();
    const key = (try testFiled(db, arena, f.source)).get(silo).?;
    try std.testing.expect(std.mem.startsWith(u8, key, "a/hugh-howey/wool/"));

    // Its server busy, read again as it was: it keeps its key.
    failing.what = .first_track;
    _ = try crawlSource(db, io, arena, &client, f.source, .{ .reading = .all });
    try std.testing.expectEqualStrings(key, (try testFiled(db, arena, f.source)).get(silo).?);

    // Retagged while its server's busy: unfiled, not unparsed, and a
    // damaged file beside it unparsed.
    try f.put("01 Silo.m4b", try testTrack(arena, "Silo (Retagged)", "Minnie Goode", null, null));
    try f.put("03 Damaged.mp3", "ID3\x03\x00\x00\x00\x00\x00\x00not a stream");
    const stats = try crawlSource(db, io, arena, &client, f.source, .{});
    try std.testing.expectEqual(@as(usize, 2), stats.failed);
    try std.testing.expectEqual(@as(usize, 1), stats.unparsed);
    const filed = try testFiled(db, arena, f.source);
    try std.testing.expect(filed.get(silo) == null);
    try std.testing.expectEqualStrings("x/" ++ damaged, filed.get(damaged).?);

    // Its server answering again, it's read and filed at its key.
    failing.what = .nothing;
    try f.crawl();
    try std.testing.expectEqualStrings(key, (try testFiled(db, arena, f.source)).get(silo).?);
    try std.testing.expectEqualStrings("Silo (Retagged)", try testField(db, arena, key, "title"));
}

/// A server's failing, as a test sets it: answering every request, or
/// those for a track, 503.
const Failing = struct {
    what: enum { nothing, all, first_track } = .nothing,

    fn handler(f: *Failing) ferry.net.serve.Handler {
        return .{ .context = f, .function = answer };
    }

    fn answer(context: ?*anyopaque, _: Io, _: std.mem.Allocator, request: *std.http.Server.Request, _: Io.net.IpAddress) anyerror!bool {
        const f: *Failing = @ptrCast(@alignCast(context.?));
        const fails = switch (f.what) {
            .nothing => false,
            .all => true,
            .first_track => std.mem.indexOf(u8, request.head.target, "01%20Silo.m4b") != null or std.mem.indexOf(u8, request.head.target, "01 Silo.m4b") != null,
        };
        if (!fails) return false;
        try request.respond("unavailable\n", .{ .status = .service_unavailable });
        return true;
    }
};

test "a refresh keeps a cover another source gave, or one in a track that failed to be read again; its own source's, gone, it drops" {
    var threaded: std.Io.Threaded = .init(std.testing.allocator, .{});
    defer threaded.deinit();
    const io = threaded.io();
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const app = @import("../app/app.zig");
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const suite = try ferry.api.Suite.open(std.testing.allocator, io, app.ferry_app, try std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}", .{tmp.sub_path}), null, null);
    defer suite.close();
    const db = try Collection.open(suite, try suite.createLibrary(arena, "Home"));
    defer db.close();
    var client: std.http.Client = .{ .allocator = std.testing.allocator, .io = io };
    defer client.deinit();
    const book = SidecarFixture.book;

    // Two sources hold Wool, the cover beside its tracks in one alone.
    var failing: Failing = .{};
    const covering = try freight.testkit.Served.startWith(arena, "Audiobooks", failing.handler());
    defer covering.stop();
    const other = try freight.testkit.Served.start(arena, "Audiobooks");
    defer other.stop();
    for ([_]*freight.testkit.Served{ covering, other }) |s| {
        try s.tmp.dir.createDirPath(io, SidecarFixture.dir);
        _ = try sources.addSource(app.freight(db), arena, s.url, &.{});
    }
    const all = try sources.sources(app.freight(db), arena);
    const by_url = std.mem.eql(u8, all[0].url, covering.url);
    var a: SidecarFixture = .{ .io = io, .arena = arena, .db = db, .served = covering, .client = &client, .source = all[if (by_url) 0 else 1] };
    var b: SidecarFixture = .{ .io = io, .arena = arena, .db = db, .served = other, .client = &client, .source = all[if (by_url) 1 else 0] };
    try a.put("01 Silo.m4b", try testTrack(arena, "Silo", "Minnie Goode", null, null));
    try a.put("cover.jpg", "\xff\xd8\xff\xe0cover");
    try b.put("01 Silo.m4b", try testTrack(arena, "Silo", "Minnie Goode", null, null));
    try a.crawl();
    try b.crawl();
    try std.testing.expectEqualStrings("Hugh Howey/Wool/cover.jpg 0 9", try a.cover());

    // Refreshed with the covering source failing: the other's read again
    // gives none, but the cover stays.
    failing.what = .all;
    const r = try refreshBook(db, io, arena, &client, book, null);
    try std.testing.expectEqual(@as(usize, 2), r.sources);
    try std.testing.expectEqual(@as(usize, 1), r.failed);
    try std.testing.expectEqualStrings("Hugh Howey/Wool/cover.jpg 0 9", try a.cover());

    // Refreshed with both: it stays.
    failing.what = .nothing;
    try std.testing.expectEqual(@as(usize, 0), (try refreshBook(db, io, arena, &client, book, null)).failed);
    try std.testing.expectEqualStrings("Hugh Howey/Wool/cover.jpg 0 9", try a.cover());

    // Its sidecar removed, a refresh drops it.
    try a.remove("cover.jpg");
    _ = try refreshBook(db, io, arena, &client, book, null);
    try std.testing.expectEqualStrings("", try testField(db, arena, book, "art"));

    // Embedded in the covering source's first track, a second beside it
    // with none; refreshed with the first failing to be read, it stays.
    try a.put("01 Silo.m4b", try testTrack(arena, "Silo", "Minnie Goode", null, "\xff\xd8\xff\xe0embedded"));
    try a.put("02 Holston.m4b", try testTrackNumbered(arena, 2, "Holston", "Minnie Goode", null, null));
    try a.crawl();
    try std.testing.expect(std.mem.startsWith(u8, try a.cover(), "Hugh Howey/Wool/01 Silo.m4b "));
    failing.what = .first_track;
    _ = try refreshBook(db, io, arena, &client, book, null);
    try std.testing.expect(std.mem.startsWith(u8, try a.cover(), "Hugh Howey/Wool/01 Silo.m4b "));
}

test "a sidecar's names: cover before folder, JPEG before PNG, any case; nothing else" {
    try std.testing.expectEqual(@as(?usize, 0), sidecarRank("A/B/Cover.JPG"));
    try std.testing.expect(sidecarRank("A/cover.png").? < sidecarRank("A/folder.jpg").?);
    try std.testing.expect(sidecarRank("A/folder.jpeg").? < sidecarRank("A/folder.png").?);
    try std.testing.expect(sidecarRank("A/back cover.jpg") == null);
    try std.testing.expect(sidecarRank("A/cover.gif") == null);
    try std.testing.expect(sidecarRank("A/01 Silo.m4b") == null);
}

/// How far a crawl has come, read from any thread (capi's `pq_crawl_progress`):
/// the sources looked in, of those to look in, and the one under way's
/// name as shown, its bytes copied in (cut at a character's edge if longer
/// than its room); all zero while none runs.
pub const Steps = struct {
    guard: Io.Mutex = .init,
    done: usize = 0,
    total: usize = 0,
    source: [256]u8 = undefined,
    source_len: usize = 0,

    pub fn begin(s: *Steps, io: Io, total: usize) void {
        s.guard.lockUncancelable(io);
        defer s.guard.unlock(io);
        s.done = 0;
        s.total = total;
        s.source_len = 0;
    }

    /// In `parts` (a source's shown path) now.
    pub fn in(s: *Steps, io: Io, parts: []const []const u8) void {
        s.guard.lockUncancelable(io);
        defer s.guard.unlock(io);
        var n: usize = 0;
        for (parts, 0..) |part, i| {
            for ([_][]const u8{ if (i > 0) " \u{203A} " else "", part }) |bytes| {
                const room = @min(bytes.len, s.source.len - n);
                @memcpy(s.source[n..][0..room], bytes[0..room]);
                n += room;
            }
        }
        // Cut at a character's edge.
        while (n > 0 and !std.unicode.utf8ValidateSlice(s.source[0..n])) n -= 1;
        s.source_len = n;
    }

    pub fn step(s: *Steps, io: Io) void {
        s.guard.lockUncancelable(io);
        defer s.guard.unlock(io);
        s.done += 1;
        s.source_len = 0;
    }

    pub fn end(s: *Steps, io: Io) void {
        s.begin(io, 0);
    }
};

test "a crawl's source as shown: its parts joined, cut past 256 bytes at a character's edge, and before invalid UTF-8" {
    var threaded: Io.Threaded = .init(std.testing.allocator, .{});
    defer threaded.deinit();
    const io = threaded.io();
    var s: Steps = .{};
    const a254: [254]u8 = @splat('a');
    const a255: [255]u8 = @splat('a');

    s.in(io, &.{ "nas", "Audiobooks" });
    try std.testing.expectEqualStrings("nas \u{203A} Audiobooks", s.source[0..s.source_len]);

    // 255 bytes, then "é" (2 bytes) straddling the 256th: cut before it.
    s.in(io, &.{&a255 ++ "é" ++ "tail"});
    try std.testing.expectEqual(@as(usize, 255), s.source_len);
    try std.testing.expect(std.unicode.utf8ValidateSlice(s.source[0..s.source_len]));

    // "é" ending at the 256th byte: kept, the rest cut.
    s.in(io, &.{&a254 ++ "é" ++ "tail"});
    try std.testing.expectEqual(@as(usize, 256), s.source_len);

    // The joiner, " › " ("›" 3 bytes), straddling the edge: cut before "›".
    s.in(io, &.{ &a254, "b" });
    try std.testing.expectEqualStrings(&a254 ++ " ", s.source[0..s.source_len]);

    // Invalid UTF-8: cut before it.
    s.in(io, &.{"nas\xff\xfeAudiobooks"});
    try std.testing.expectEqualStrings("nas", s.source[0..s.source_len]);

    s.step(io);
    try std.testing.expectEqual(@as(usize, 0), s.source_len);
}
