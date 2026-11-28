//! Freight's API in Zig's types, on a Ferry collection, or Freight over one
//! (`Freight`) where it resolves or adds sources
//! ([freight.h](../include/freight.h) mirrors it in C's): crawling
//! sources' listings for the app to file (`fileCopies`). Results go in the
//! arena a caller passes.

const std = @import("std");
const ferry = @import("ferry");
const freight_root = @import("root.zig");
const api = ferry.api;
const crawl_ = @import("crawl.zig");
const sources_ = @import("sources.zig");
const url_ = @import("url.zig");
const Io = std.Io;
pub const App = @import("app.zig").App;
pub const Freight = @import("app.zig").Freight;

/// Why a crawl skipped a source: crawled lately, crawls only when asked, a
/// device's downloads, or its device away (not saying where it serves, or
/// not answering).
pub const Skipped = sources_.Skip;

/// How a source's crawl went.
pub const CrawlOutcome = union(enum) {
    crawled,
    skipped: Skipped,
    /// What failed, as the crawl met it (`NotFound`, `ConnectionRefused`),
    /// for an app to say; `crawlFailure` names it as the API does.
    failed: anyerror,
};

/// A source's crawl, and, crawled, what it listed.
pub const Crawled = struct {
    source: []const u8,
    url: []const u8,
    outcome: CrawlOutcome,
    listing: Listing = .{ .files = &.{}, .dirs = &.{} },
    crawl_ms: u64 = 0,
    requests: u64 = 0,
    reused: u64 = 0,
};

/// Long: crawls every source a device here can reach, a device's downloads
/// aside.
pub fn crawl(f: Freight, arena: std.mem.Allocator) api.Error![]const Crawled {
    return crawlAll(f, arena, .reuse);
}

/// As `crawl`, every directory listed afresh.
pub fn crawlFully(f: Freight, arena: std.mem.Allocator) api.Error![]const Crawled {
    return crawlAll(f, arena, .afresh);
}

/// As `crawl`, for a refresh not asked for: only sources due.
pub fn crawlDue(f: Freight, arena: std.mem.Allocator) api.Error![]const Crawled {
    const collection = f.collection;
    const all = sources_.sources(f, arena) catch |e| return wrap(e);
    const due = sources_.due(collection, collection.suite.io, arena, collection.now()) catch |e| return wrap(e);
    const out = try arena.alloc(Crawled, all.len);
    for (all, out) |src, *o| {
        if (due.skip(src)) |why| {
            o.* = .{ .source = try arena.dupe(u8, &src.id), .url = src.url, .outcome = .{ .skipped = why } };
            continue;
        }
        o.* = try crawlOne(collection, arena, src, .reuse);
    }
    return out;
}

/// Long: crawls one source, by ID or URL.
pub fn crawlSource(f: Freight, arena: std.mem.Allocator, source: []const u8) api.Error!Crawled {
    const found = sources_.findSource(f, arena, source) catch |e| return wrap(e);
    return crawlOne(f.collection, arena, found, .reuse);
}

/// Whether a crawl reuses the last one's listings where directories haven't
/// changed, or lists every one afresh (as a file rewritten in place leaves
/// its directory's time as it was).
const Listed = enum { reuse, afresh };

/// How many listings a crawl fetches at once.
const workers = 4;

fn crawlAll(f: Freight, arena: std.mem.Allocator, listing: Listed) api.Error![]const Crawled {
    const all = sources_.sources(f, arena) catch |e| return wrap(e);
    const out = try arena.alloc(Crawled, all.len);
    for (all, out) |src, *o| o.* = try crawlOne(f.collection, arena, src, listing);
    return out;
}

/// Crawls a source, noting how it went on this device (`LastCrawl`) but a
/// device's downloads, never crawled.
fn crawlOne(collection: *api.Collection, arena: std.mem.Allocator, src: sources_.Source, listing: Listed) api.Error!Crawled {
    var out: Crawled = .{ .source = try arena.dupe(u8, &src.id), .url = src.url, .outcome = .crawled };
    if (src.managed) {
        out.outcome = .{ .skipped = .downloads };
        return out;
    }
    const listed = listOne(collection, arena, src, listing) catch |e| {
        if (e == error.Canceled) return error.Canceled;
        const outcome = sources_.outcomeOf(src, e);
        sources_.noteCrawl(collection, arena, src.id, outcome) catch |n| return wrap(n);
        out.outcome = switch (outcome) {
            .away => .{ .skipped = .away },
            .crawled, .failed => .{ .failed = e },
        };
        return out;
    };
    sources_.noteCrawl(collection, arena, src.id, .crawled) catch |e| return wrap(e);
    out.listing = crawl_.listing(arena, src.at().?, listed.entries) catch |e| return wrap(e);
    out.crawl_ms = @intCast(@max(0, listed.crawl_ms));
    out.requests = listed.crawl.requests;
    out.reused = listed.crawl.skipped;
    return out;
}

/// Lists a source, `DeviceAway` if its device hasn't said where it serves.
fn listOne(collection: *api.Collection, arena: std.mem.Allocator, src: sources_.Source, listing: Listed) !crawl_.Listed {
    if (src.at() == null) return error.DeviceAway;
    const io = collection.suite.io;
    var client: std.http.Client = .{ .allocator = collection.suite.gpa, .io = io };
    defer client.deinit();
    return switch (listing) {
        .reuse => crawl_.listSource(collection, io, arena, &client, src, workers),
        .afresh => crawl_.listSourceAfresh(collection, io, arena, &client, src, workers),
    };
}

/// An error as Ferry's API names it, as Ferry's own are: its own;
/// `Unreachable` for a server not reached; `Refused` for a source's answer
/// that isn't one (a status, a listing, a file of another size, no
/// `INDEX`, or one at this device's own network that another device
/// added); `NoSuchKey` for a source or downloads folder unknown;
/// `InvalidArgument` for a path unfit to fetch to, or a copy filed from a
/// file not listed; else `Storage`, this device's files failing.
pub fn wrap(e: anyerror) api.Error {
    inline for (@typeInfo(api.Error).error_set.error_names.?) |name| if (e == @field(anyerror, name)) return @field(api.Error, name);
    if (ferry.net.client.unreachable_(e)) return error.Unreachable;
    return switch (e) {
        error.DeviceAway => error.Unreachable,
        error.NoSuchSource, error.NoDownloads => error.NoSuchKey,
        error.UnsafePath, error.NotListed => error.InvalidArgument,
        // A source's answer (crawl.zig's `statusError`, download.zig's).
        error.NotFound,
        error.ServerError,
        error.BadStatus,
        error.BadRange,
        error.WrongSize,
        error.Truncated,
        error.NoIndex,
        error.RedirectedElsewhere,
        error.TooManyHttpRedirects,
        error.HttpRedirectLocationMissing,
        error.HttpRedirectLocationInvalid,
        error.HttpHeadersInvalid,
        error.HttpHeadersOversize,
        error.HttpChunkInvalid,
        error.HttpChunkTruncated,
        error.HttpConnectionClosing,
        error.InvalidContentLength,
        error.UnsupportedCompressionMethod,
        error.StreamTooLong,
        error.EndOfStream,
        error.SyntaxError,
        error.UnexpectedEndOfInput,
        error.UnexpectedToken,
        error.TlsFailure,
        error.TlsAlert,
        error.BrokenPipe,
        // Another device's source at this device's own network (reach.zig).
        error.OwnNetwork,
        => error.Refused,
        else => error.Storage,
    };
}

/// A crawl's failure, as `wrap` names it, but never `Storage`: what a
/// crawl does on this device goes through the API, so a failure it doesn't
/// name (a server's refusing access, as `AccessDenied`) is its source's.
pub fn crawlFailure(e: anyerror) api.Error {
    const named = wrap(e);
    return if (named == error.Storage) error.Refused else named;
}

test "a failure, as the API names it" {
    try std.testing.expectEqual(error.Unreachable, wrap(error.ConnectionRefused));
    try std.testing.expectEqual(error.Refused, wrap(error.NotFound));
    try std.testing.expectEqual(error.NoSuchKey, wrap(error.NoSuchSource));
    try std.testing.expectEqual(error.InvalidArgument, wrap(error.UnsafePath));
    try std.testing.expectEqual(error.Canceled, wrap(error.Canceled));
    try std.testing.expectEqual(error.Storage, wrap(error.AccessDenied));
    try std.testing.expectEqual(error.Refused, crawlFailure(error.AccessDenied));
}

test "a source crawled, its listing filed, and its copies read, through the APIs" {
    var threaded: std.Io.Threaded = .init(std.testing.allocator, .{});
    defer threaded.deinit();
    const io = threaded.io();
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const served = try @import("testkit.zig").Served.start(arena, "");
    defer served.stop();
    try served.tmp.dir.createDirPath(std.testing.io, "Hal");
    try served.tmp.dir.writeFile(std.testing.io, .{ .sub_path = "Hal/03 Daisy.smp", .data = "daisy" });

    const suite = try api.Suite.open(std.testing.allocator, io, freight_root.sample_app, try std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}", .{tmp.sub_path}), null, null);
    defer suite.close();
    const c = try api.Collection.open(suite, try suite.createLibrary(arena, "Home"));
    defer c.close();
    const fr: Freight = .{ .collection = c, .app = @import("app.zig").sample };
    try addSource(fr, served.url, &.{.{ .name = "grade", .value = "hq" }});
    const source = (try sources(fr, arena))[0];
    try std.testing.expectEqualStrings("hq", source.settings[0].value);

    try std.testing.expect(source.last == null);
    const crawled = try crawlSource(fr, arena, source.id);
    try std.testing.expect(crawled.outcome == .crawled);
    try std.testing.expect((try sources(fr, arena))[0].last.?.outcome == .crawled);
    try std.testing.expectEqualStrings("Hal/03 Daisy.smp", crawled.listing.files[0].path);
    const filed = try fileCopies(fr, source.id, crawled.listing, &.{.{ .path = "Hal/03 Daisy.smp", .key = "s/hal/03-daisy/hq" }});
    try std.testing.expectEqual(@as(u64, 1), filed.added);
    const got = try copies(fr, arena, "s/hal/03-daisy");
    try std.testing.expectEqualStrings("s/hal/03-daisy/hq", got[0].key);
    try std.testing.expectEqual(@as(u64, 5), got[0].size);
    try std.testing.expect(std.mem.endsWith(u8, got[0].url, "Hal/03%20Daisy.smp"));
    {
        const reader = try c.openReader();
        defer reader.close();
        try std.testing.expectEqual((try sources(fr, arena)).len, (try sources(fr.over(reader), arena)).len);
        try std.testing.expectEqual(@as(usize, 1), (try copies(fr.over(reader), arena, "s/hal/03-daisy")).len);
        // It only reads.
        try std.testing.expectError(error.ReadOnly, addSource(fr.over(reader), "http://hal.example/", &.{}));
    }
    try std.testing.expectEqual(@as(u64, 1), (try sources(fr, arena))[0].copies);
    try std.testing.expectError(error.OutsideTypes, fileCopies(fr, source.id, crawled.listing, &.{.{ .path = "Hal/03 Daisy.smp", .key = "x/elsewhere/hq" }}));
    // Filed again without it: gone.
    _ = try fileCopies(fr, source.id, crawled.listing, &.{});
    try std.testing.expectEqual(@as(usize, 0), (try copies(fr, arena, "s/hal/03-daisy")).len);

    // This device's downloads, filed a copy at a time.
    try tmp.dir.createDirPath(std.testing.io, "kept/Hal");
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "kept/Hal/03 Daisy.smp", .data = "daisy" });
    const downloads_source = try setDownloadsFolder(fr, arena, try std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}/kept", .{tmp.sub_path}));
    try std.testing.expectEqual(SourceOrigin.downloads, downloads_source.origin);
    try fileDownload(fr, .{ .path = "Hal/03 Daisy.smp", .key = "s/hal/03-daisy/hq" });
    try std.testing.expectEqual(@as(u64, 5), (try copies(fr, arena, "s/hal/03-daisy"))[0].size);
    // Nor a path outside the folder, or hidden.
    try std.testing.expectError(error.InvalidArgument, fileDownload(fr, .{ .path = "../03 Daisy.smp", .key = "s/hal/03-daisy/hq" }));
    try std.testing.expectError(error.InvalidArgument, fileDownload(fr, .{ .path = ".ssh/authorized_keys", .key = "s/hal/03-daisy/hq" }));
    try unfileDownload(fr, "Hal/03 Daisy.smp");
    try std.testing.expectEqual(@as(usize, 0), (try copies(fr, arena, "s/hal/03-daisy")).len);
    // Its device removed: its downloads go with it.
    try forgetDevice(fr, &std.fmt.bytesToHex(try suite.store.device(), .lower));
    try std.testing.expectEqual(@as(usize, 1), (try sources(fr, arena)).len);
    // The crawl interval.
    try setCrawlInterval(c, 3);
    try std.testing.expectEqual(@as(u32, 3), try crawlInterval(c, arena));
}

test "another device's source at this device's own network is refused, the crawl saying why; this device's own, crawled" {
    var threaded: std.Io.Threaded = .init(std.testing.allocator, .{});
    defer threaded.deinit();
    const io = threaded.io();
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const served = try @import("testkit.zig").Served.start(arena, "");
    defer served.stop();
    try served.tmp.dir.writeFile(std.testing.io, .{ .sub_path = "03 Daisy.smp", .data = "daisy" });
    const suite = try api.Suite.open(std.testing.allocator, io, freight_root.sample_app, try std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}", .{tmp.sub_path}), null, null);
    defer suite.close();
    const c = try api.Collection.open(suite, try suite.createLibrary(arena, "Home"));
    defer c.close();
    const fr: Freight = .{ .collection = c, .app = @import("app.zig").sample };
    try addSource(fr, served.url, &.{});
    const own = (try sources_.sources(fr, arena))[0];
    try std.testing.expect((try crawlOne(c, arena, own, .reuse)).outcome == .crawled);
    // As another device wrote it.
    var theirs = own;
    theirs.owner = @splat(9);
    const refused = try crawlOne(c, arena, theirs, .reuse);
    try std.testing.expectEqual(error.OwnNetwork, refused.outcome.failed);
    const last = (try sources(fr, arena))[0].last.?.outcome.failed;
    try std.testing.expectEqual(error.Refused, last.err);
    try std.testing.expectEqualStrings("OwnNetwork", last.cause);
}

test "a device's own folder whose device doesn't answer is skipped as away" {
    var threaded: std.Io.Threaded = .init(std.testing.allocator, .{});
    defer threaded.deinit();
    const io = threaded.io();
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const suite = try api.Suite.open(std.testing.allocator, io, freight_root.sample_app, try std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}", .{tmp.sub_path}), null, null);
    defer suite.close();
    const c = try api.Collection.open(suite, try suite.createLibrary(arena, "Home"));
    defer c.close();
    const fr: Freight = .{ .collection = c, .app = @import("app.zig").sample };
    // Served where nothing listens now: a port taken, then let go.
    const port = port: {
        var server = try (std.Io.net.IpAddress{ .ip4 = .loopback(0) }).listen(io, .{});
        defer server.deinit(io);
        break :port server.socket.address.getPort();
    };
    try sources_.recordServed(c, arena, try std.fmt.allocPrint(arena, "http://127.0.0.1:{d}/", .{port}));
    _ = try sources_.addSource(fr, arena, try url_.deviceSource(arena, fr.app.device_scheme, try suite.store.device(), "/Hal/"), &.{});
    const source = (try sources(fr, arena))[0];
    const crawled = try crawlSource(fr, arena, source.id);
    try std.testing.expect(crawled.outcome == .skipped and crawled.outcome.skipped == .away);
    try std.testing.expect((try sources(fr, arena))[0].last.?.outcome == .away);
    // A server not answering failed, as the API names it, its cause kept.
    try addSource(fr, try std.fmt.allocPrint(arena, "http://127.0.0.1:{d}/Hal/", .{port}), &.{});
    for (try sources(fr, arena)) |s| if (s.origin == .server) {
        try std.testing.expect((try crawlSource(fr, arena, s.id)).outcome == .failed);
    };
    for (try sources(fr, arena)) |s| if (s.origin == .server) {
        const failed = s.last.?.outcome.failed;
        try std.testing.expectEqual(error.Unreachable, failed.err);
        try std.testing.expectEqualStrings("ConnectionRefused", failed.cause);
    };
}

// Racing and downloads.

const race_ = @import("race.zig");
const reach_ = @import("reach.zig");
const download_ = @import("download.zig");

/// What a fetcher wants downloaded: a copy's key, as its app filed it.
pub const Wanted = struct {
    key: []const u8,
};

/// What bringing the downloads in line did.
pub const Downloaded = struct {
    fetched: u64 = 0,
    /// Already here, whole.
    kept: u64 = 0,
    /// Done with: deleted, and their copies removed.
    deleted: u64 = 0,
    failed: u64 = 0,
    /// Left as their copies are away for now (a drive unplugged, a server
    /// off), for the next time: no failure.
    away: u64 = 0,
    /// Left for want of room, keeping the free-space floor.
    no_room: u64 = 0,
    /// Left while held (something playing).
    held: u64 = 0,
    /// What's kept changed as it ran (`recheck`): stopped before the next
    /// file, to plan again and download again.
    replan: bool = false,
    /// Why the last that failed did.
    failure: ?api.Error = null,
};

/// A plan of what to keep downloaded, as an app that plans its own files
/// gives it (`Fetcher.run`): the files to keep, in order, and this
/// device's downloads it's done with.
pub const Plan = download_.Plan;
pub const PlannedFile = download_.File;
pub const Held = download_.Held;

/// The download under way: its item, and its bytes so far of its size.
pub const Progress = struct {
    key: []const u8,
    done: u64,
    size: u64,
};

/// Racing and downloads for a collection: which servers didn't answer
/// lately, and the download under way, on connections of its own, so it
/// downloads on a thread of its own beside the collection's. Its methods
/// but `run` and `download` take any thread; those, one thread at a time.
pub const Fetcher = struct {
    collection: *api.Collection,
    /// Freight over a collection of the library's own (its own
    /// connections), its app's scheme its own copy.
    own: Freight,
    memory: race_.Memory = .{},
    fetching: download_.Fetching = .{},
    holding: std.atomic.Value(bool) = .init(false),
    /// Of a run, in megabytes: done, and in all of what's left to fetch.
    done_mb: std.atomic.Value(u32) = .init(0),
    total_mb: std.atomic.Value(u32) = .init(0),

    /// On the collection's thread; `freight` isn't kept.
    pub fn open(freight: Freight) api.Error!*Fetcher {
        const collection = freight.collection;
        const gpa = collection.suite.gpa;
        const f = try gpa.create(Fetcher);
        errdefer gpa.destroy(f);
        const scheme = try gpa.dupe(u8, freight.app.device_scheme);
        errdefer gpa.free(scheme);
        f.* = .{ .collection = collection, .own = .{ .collection = try api.Collection.open(collection.suite, collection.library), .app = .{ .device_scheme = scheme } } };
        return f;
    }

    pub fn close(f: *Fetcher) void {
        const gpa = f.collection.suite.gpa;
        f.own.collection.close();
        gpa.free(f.own.app.device_scheme);
        f.memory.deinit(gpa);
        f.fetching.deinit(gpa);
        gpa.destroy(f);
    }

    /// Long (a second and a half at most): `urls`, copies of one item, in
    /// the order to try them: those whose servers answer first, fastest
    /// first, those that didn't answer lately last, and those of another
    /// device's sources at this device's own network asked nothing.
    pub fn race(f: *Fetcher, arena: std.mem.Allocator, urls: []const []const u8) api.Error![]const []const u8 {
        const suite = f.collection.suite;
        // The sources, read on a connection of its own, as any thread races.
        const c = try api.Collection.open(suite, f.collection.library);
        defer c.close();
        const reach = reach_.Reach.load(.{ .collection = c, .app = f.own.app }, arena) catch |e| return wrap(e);
        return race_.order(suite.io, suite.gpa, arena, &f.memory, reach, urls, now(suite.io)) catch |e| wrap(e);
    }

    /// Notes that `url`'s copy didn't load (a player's failure), so its
    /// server goes last for a while.
    pub fn lost(f: *Fetcher, url: []const u8) api.Error!void {
        const suite = f.collection.suite;
        f.memory.lost(suite.io, suite.gpa, url, now(suite.io)) catch |e| return wrap(e);
    }

    /// While set (something playing, which a download would slow), no
    /// download begins; one under way finishes.
    pub fn hold(f: *Fetcher, held: bool) void {
        f.holding.store(held, .release);
    }

    /// Stops the download under way at its next mebibyte (its part kept, to
    /// resume), and any after it, until `start`.
    pub fn stop(f: *Fetcher) void {
        f.fetching.stop();
    }

    pub fn start(f: *Fetcher) void {
        f.fetching.start();
    }

    /// The changes to what's kept so far, to plan by (`run`).
    pub fn mark(f: *Fetcher) u32 {
        return f.fetching.mark();
    }

    /// Notes that what's kept changed (something wanted, an app's choice):
    /// a download under way plans again once its file is done (`replan`).
    pub fn recheck(f: *Fetcher) void {
        f.fetching.recheck();
    }

    /// Notes `key` (an item's, or a key above items) no longer kept: its
    /// file under way stops, its part deleted, and none is begun, until the
    /// download under way ends.
    pub fn unwant(f: *Fetcher, key: []const u8) api.Error!void {
        const suite = f.collection.suite;
        f.fetching.unwant(suite.io, suite.gpa, key) catch |e| return wrap(e);
    }

    pub fn progress(f: *Fetcher, arena: std.mem.Allocator) api.Error!?Progress {
        const got = (f.fetching.get(f.collection.suite.io, arena) catch |e| return wrap(e)) orelse return null;
        return .{ .key = got.key, .done = got.done, .size = got.size };
    }

    /// Long: brings this device's downloads folder (`setDownloadsFolder`) in
    /// line with `plan`, as the app planned it once `planned_at` (`mark`)
    /// was the changes so far: forgets copies whose files are gone, deletes
    /// what's done with, and fetches the files to keep, in order, each from
    /// the first of its copies to give all of it, to `<path>.part` first,
    /// resumed if there, never past its size, outside the folder, or onto a
    /// hidden path, keeping the free-space floor; filing each as fetched,
    /// and recording it here by its copy's key (its path, size, and when). A
    /// download neither kept nor done with stays as it is. `writer`, if
    /// given, is held around each write.
    pub fn run(f: *Fetcher, arena: std.mem.Allocator, plan: Plan, planned_at: u32, writer: ?*Io.Mutex) api.Error!Downloaded {
        const suite = f.collection.suite;
        var client: std.http.Client = .{ .allocator = suite.gpa, .io = suite.io };
        defer client.deinit();
        const done = download_.reconcile(suite.io, suite.gpa, arena, &client, &f.memory, f.own, writer, now(suite.io), plan, planned_at, .{ .done = &f.done_mb, .total = &f.total_mb, .fetching = &f.fetching }, &f.holding) catch |e| return wrap(e);
        return .{
            .fetched = done.fetched,
            .kept = done.kept,
            .deleted = done.deleted,
            .failed = done.failed,
            .away = done.away,
            .no_room = done.no_room,
            .held = done.held,
            .replan = done.replan,
            .failure = if (done.@"error") |e| wrap(e) else null,
        };
    }

    /// Long: as `run`, the files planned here: `wanted`, in the app's order,
    /// each from the copies at its key but this device's own; and `done`,
    /// the keys of copies it's done with, their downloads deleted.
    pub fn download(f: *Fetcher, arena: std.mem.Allocator, wanted: []const Wanted, done: []const []const u8) api.Error!Downloaded {
        const planned_at = f.mark();
        const s = (download_.settings(f.own, arena) catch |e| return wrap(e)) orelse return error.NoSuchKey;
        // Sources read once for every item.
        const resolver = Resolver.load(f.own, arena) catch |e| return wrap(e);
        var files: std.ArrayList(download_.File) = .empty;
        var failed: u64 = 0;
        for (wanted) |w| {
            const file = try fileOf(f.own.collection, &resolver, arena, &s.source.id, w) orelse {
                failed += 1;
                continue;
            };
            try files.append(arena, file);
        }
        var finished: std.ArrayList(download_.Held) = .empty;
        for (download_.held(f.own.collection, arena, s.source) catch |e| return wrap(e)) |h| {
            for (done) |k| if (std.mem.eql(u8, h.key, k)) try finished.append(arena, h);
        }
        var out = try f.run(arena, .{ .files = files.items, .done = finished.items }, planned_at, null);
        if (failed > 0) {
            out.failed += failed;
            out.failure = error.NoSuchKey;
        }
        return out;
    }
};

/// The file to fetch for `w`, from the copies at its key but this device's
/// own downloads: its path and size the first available one's (else the
/// first's), and the URLs of those of its size, the available first, as a
/// copy of another size is another file (or its record wrong). Null if it
/// has none, or its path isn't fit to fetch to.
fn fileOf(r: *api.Collection, resolver: *const Resolver, arena: std.mem.Allocator, downloads_source: []const u8, w: Wanted) api.Error!?download_.File {
    const all = resolver.copies(r, arena, w.key) catch |e| return wrap(e);
    var chosen: ?Copy = null;
    for (all) |copy| {
        if (std.mem.eql(u8, copy.source, downloads_source) or !std.mem.eql(u8, copy.key, w.key)) continue;
        if (chosen == null or (chosen.?.unavailable and !copy.unavailable)) chosen = copy;
    }
    const first = chosen orelse return null;
    if (!download_.safe(first.path) or first.size > download_.max_size) return null;
    var urls: std.ArrayList([]const u8) = .empty;
    var later: std.ArrayList([]const u8) = .empty;
    for (all) |copy| {
        if (std.mem.eql(u8, copy.source, downloads_source) or !std.mem.eql(u8, copy.key, w.key)) continue;
        // One whose source is away now has no URL.
        if (copy.size != first.size or copy.url.len == 0) continue;
        try (if (copy.unavailable) &later else &urls).append(arena, copy.url);
    }
    try urls.appendSlice(arena, later.items);
    return .{ .key = w.key, .path = first.path, .size = first.size, .urls = urls.items };
}

fn now(io: Io) u64 {
    return @intCast(Io.Timestamp.now(io, .real).toMilliseconds());
}

test {
    _ = crawl_;
}

test "a fetcher brings the downloads folder in line with what's wanted, and races copies" {
    var threaded: std.Io.Threaded = .init(std.testing.allocator, .{});
    defer threaded.deinit();
    const io = threaded.io();
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const served = try @import("testkit.zig").Served.start(arena, "");
    defer served.stop();
    try served.tmp.dir.createDirPath(std.testing.io, "Hal");
    try served.tmp.dir.writeFile(std.testing.io, .{ .sub_path = "Hal/03 Daisy.smp", .data = "daisy" });
    try served.tmp.dir.writeFile(std.testing.io, .{ .sub_path = "Hal/04 Bicycle.smp", .data = "bicycle built for two" });

    const root = try std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    const suite = try api.Suite.open(std.testing.allocator, io, freight_root.sample_app, root, try std.fmt.allocPrint(arena, "{s}/shared", .{root}), null);
    defer suite.close();
    const c = try api.Collection.open(suite, try suite.createLibrary(arena, "Home"));
    defer c.close();
    const fr: Freight = .{ .collection = c, .app = @import("app.zig").sample };
    try addSource(fr, served.url, &.{});
    const source = (try sources(fr, arena))[0];
    const crawled = try crawlSource(fr, arena, source.id);
    _ = try fileCopies(fr, source.id, crawled.listing, &.{
        .{ .path = "Hal/03 Daisy.smp", .key = "s/hal/03-daisy/hq" },
        .{ .path = "Hal/04 Bicycle.smp", .key = "s/hal/04-bicycle/hq" },
    });
    const folder = try std.fmt.allocPrint(arena, "{s}/downloads", .{root});
    _ = try setDownloadsFolder(fr, arena, folder);

    const f = try Fetcher.open(fr);
    defer f.close();
    const daisy: Wanted = .{ .key = "s/hal/03-daisy/hq" };
    const bicycle: Wanted = .{ .key = "s/hal/04-bicycle/hq" };

    // Fetched, filed, and served as this device's downloads' copy.
    const first = try f.download(arena, &.{daisy}, &.{});
    try std.testing.expectEqual(@as(u64, 1), first.fetched);
    const bytes = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, try std.fmt.allocPrint(arena, "{s}/Hal/03 Daisy.smp", .{folder}), arena, .limited(64));
    try std.testing.expectEqualStrings("daisy", bytes);
    const filed = (try downloads(fr, arena)).files;
    try std.testing.expectEqual(@as(usize, 1), filed.len);
    try std.testing.expectEqualStrings("s/hal/03-daisy/hq", filed[0].key);
    try std.testing.expectEqual(@as(usize, 2), (try copies(fr, arena, daisy.key)).len);

    // Again: kept. Held: nothing begun.
    try std.testing.expectEqual(@as(u64, 1), (try f.download(arena, &.{daisy}, &.{})).kept);
    f.hold(true);
    const held = try f.download(arena, &.{ daisy, bicycle }, &.{});
    try std.testing.expectEqual(@as(u64, 1), held.held);
    f.hold(false);

    // Neither wanted nor done with: kept as it is.
    try std.testing.expectEqual(@as(u64, 0), (try f.download(arena, &.{}, &.{})).deleted);
    try std.testing.expectEqual(@as(usize, 1), (try downloads(fr, arena)).files.len);

    // Wanted instead, the first done with: the other fetched, the first
    // deleted and unfiled.
    const swapped = try f.download(arena, &.{bicycle}, &.{daisy.key});
    try std.testing.expectEqual(@as(u64, 1), swapped.fetched);
    try std.testing.expectEqual(@as(u64, 1), swapped.deleted);
    try std.testing.expectError(error.FileNotFound, std.Io.Dir.cwd().access(std.testing.io, try std.fmt.allocPrint(arena, "{s}/Hal/03 Daisy.smp", .{folder}), .{}));
    try std.testing.expectEqualStrings(bicycle.key, (try downloads(fr, arena)).files[0].key);
    try std.testing.expectEqual(@as(usize, 1), (try copies(fr, arena, daisy.key)).len);

    // Unwanted before it runs: not begun, nor deleted.
    try f.unwant("s/hal");
    const unwanted = try f.download(arena, &.{bicycle}, &.{});
    try std.testing.expectEqual(@as(u64, 0), unwanted.kept + unwanted.fetched);
    // Changed since it was planned: stopped before the next file, to plan
    // again.
    const planned_at = f.mark();
    const settings = (try download_.settings(f.own, arena)).?;
    const planned = (try fileOf(f.own.collection, &(try Resolver.load(f.own, arena)), arena, &settings.source.id, bicycle)).?;
    f.recheck();
    const changed = try f.run(arena, .{ .files = &.{planned} }, planned_at, null);
    try std.testing.expect(changed.replan);
    try std.testing.expectEqual(@as(u64, 0), changed.kept);
    try std.testing.expectEqual(@as(u64, 1), (try f.run(arena, .{ .files = &.{planned} }, f.mark(), null)).kept);

    // A plan's file outside the folder, hidden, or past any size: failed,
    // nothing written.
    const unsafe = try f.run(arena, .{ .files = &.{
        .{ .key = bicycle.key, .path = "../04 Bicycle.smp", .size = 21, .urls = planned.urls },
        .{ .key = bicycle.key, .path = ".ssh/authorized_keys", .size = 21, .urls = planned.urls },
        .{ .key = bicycle.key, .path = "Hal/04 Bicycle.smp", .size = download_.max_size + 1, .urls = planned.urls },
    } }, f.mark(), null);
    try std.testing.expectEqual(@as(u64, 3), unsafe.failed);
    try std.testing.expectEqual(@as(?api.Error, error.InvalidArgument), unsafe.failure);
    try std.testing.expectError(error.FileNotFound, std.Io.Dir.cwd().access(std.testing.io, try std.fmt.allocPrint(arena, "{s}/04 Bicycle.smp", .{root}), .{}));

    // One with no copies: failed, saying why.
    const none = try f.download(arena, &.{ bicycle, .{ .key = "s/hal/05-pod-bay/hq" } }, &.{});
    try std.testing.expectEqual(@as(u64, 1), none.failed);
    try std.testing.expectEqual(@as(?api.Error, error.NoSuchKey), none.failure);

    // Racing: the server's copy, which answers.
    const got = try copies(fr, arena, daisy.key);
    const raced = try f.race(arena, &.{got[0].url});
    try std.testing.expectEqualStrings(got[0].url, raced[0]);
    try std.testing.expect(try f.progress(arena) == null);

    // A copy recorded at another size than its file's: no copy of it.
    _ = try fileCopies(fr, source.id, .{ .files = &.{.{ .path = "Hal/05 Pod Bay.smp", .size = 22, .mtime = "" }}, .dirs = &.{"Hal"} }, &.{.{ .path = "Hal/05 Pod Bay.smp", .key = "s/hal/05-pod-bay/hq" }});
    try served.tmp.dir.writeFile(std.testing.io, .{ .sub_path = "Hal/05 Pod Bay.smp", .data = "open the pod bay doors" ++ "!" });
    const misrecorded = try f.download(arena, &.{.{ .key = "s/hal/05-pod-bay/hq" }}, &.{});
    try std.testing.expectEqual(@as(u64, 1), misrecorded.failed);
    try std.testing.expectEqual(@as(?api.Error, error.Refused), misrecorded.failure);
}

// What moved from Ferry: sources and copies, this device's downloads
// folder, and the crawl schedule.

/// A download as filed: its copy's key, path in the downloads folder, and
/// size.
pub const Download = struct {
    key: []const u8,
    path: []const u8,
    size: u64,
};

pub const Downloads = struct {
    /// The downloads source's ID; empty if the folder isn't set.
    source: []const u8,
    files: []const Download,
};

pub const Unavailable = struct {
    /// Relative to its source; empty for all of it.
    dir: []const u8,
    since_ms: i64,
};

/// What serves a source: a server (a NAS's HTTP or WebDAV), a device's own
/// folder, or a device's downloads (served, never crawled).
pub const SourceOrigin = enum { server, device_folder, downloads };

/// A copy: a file at a source.
pub const Copy = struct {
    /// Its key, as its app filed it.
    key: []const u8,
    /// Its source's ID.
    source: []const u8,
    /// Where it's fetched from now, by a range request or a player.
    url: []const u8,
    /// Relative to its source, to show where it is.
    path: []const u8,
    size: u64,
    /// When the file was last modified, as its source's listing said, or
    /// empty.
    mtime: []const u8,
    /// Out of reach for now (its volume ejected), kept till it returns.
    unavailable: bool,
};

/// A file of a source, as a crawl listed it: its path relative to the
/// source, size, and time as the listing gave it.
pub const File = sources_.File;

/// What a crawl of a source listed, by paths relative to it: its files, and
/// its directories, by which Freight tells one unavailable
/// (listed, holding nothing) from one gone. Freight's crawls make it.
pub const Listing = sources_.Listing;

/// One of a source's settings that's its app's, a field Ferry stores and
/// syncs unread.
pub const Setting = sources_.Setting;

/// A file filed as a copy: its path, and the key the copy is filed at, as
/// its app names it (a variant whatever its key says, read by none here).
pub const CopyRecord = sources_.CopyRecord;

/// What filing changed.
pub const Filed = struct {
    added: u64,
    changed: u64,
    removed: u64,
    /// Under unavailable folders, kept.
    kept_unavailable: u64,
};

pub const Source = struct {
    id: []const u8,
    url: []const u8,
    /// What its owner calls it (`nameSource`), else empty.
    name: []const u8,
    /// Where it's reached now, once its device says.
    address: ?[]const u8,
    /// Segments, shown joined.
    path: []const []const u8,
    /// The device that wrote it.
    owner: []const u8,
    /// Its app's settings, set (not empty), by name.
    settings: []const Setting,
    copies: u64,
    origin: SourceOrigin,
    unavailable: []const Unavailable,
    /// How this device's last crawl of it went, and when; null if it
    /// hasn't crawled it.
    last: ?LastCrawl,
};

/// A source's last crawl on this device (local, never synced): when, and
/// crawled, away (no failure), or failed, with why.
pub const LastCrawl = sources_.LastCrawl;

// Sources and copies, on a collection, on its thread (a reader's, from another).

/// On the collection's thread, as every call on it is (a reader's are
/// any thread's).
pub fn sources(f: Freight, arena: std.mem.Allocator) api.Error![]const Source {
    return sourcesOf(f, arena);
}

/// Adds a source as typed, with its app's `settings`.
pub fn addSource(f: Freight, url: []const u8, settings: []const Setting) api.Error!void {
    const self = f.collection;
    var arena_state: std.heap.ArenaAllocator = .init(self.suite.gpa);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    // As typed: escaped, ending in `/`.
    var typed: std.ArrayList(u8) = .empty;
    ferry.net.url.escape(a, &typed, std.mem.trim(u8, url, " \n")) catch |e| return wrap(e);
    if (!std.mem.endsWith(u8, typed.items, "/")) try typed.append(a, '/');
    _ = sources_.addSource(f, a, typed.items, settings) catch |e| return wrap(e);
}

/// Sets some of a source's app's settings, an empty one as none.
pub fn setSourceSettings(f: Freight, source: []const u8, settings: []const Setting) api.Error!void {
    const self = f.collection;
    var arena_state: std.heap.ArenaAllocator = .init(self.suite.gpa);
    defer arena_state.deinit();
    _ = sources_.setSourceSettings(f, arena_state.allocator(), source, settings) catch |e| return wrap(e);
}

/// Names a source as its owner calls it; only its owner's counts.
pub fn nameSource(f: Freight, source: []const u8, name: []const u8) api.Error!void {
    const self = f.collection;
    var arena_state: std.heap.ArenaAllocator = .init(self.suite.gpa);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    const found = sources_.findSource(f, a, source) catch |e| return wrap(e);
    sources_.setSourceName(f, a, &found.id, name) catch |e| return wrap(e);
}

pub fn removeSource(f: Freight, source: []const u8) api.Error!void {
    const self = f.collection;
    var arena_state: std.heap.ArenaAllocator = .init(self.suite.gpa);
    defer arena_state.deinit();
    _ = sources_.removeSource(f, arena_state.allocator(), source) catch |e| return wrap(e);
}

/// Where this device serves its own folders now.
pub fn setServedAddress(self: *api.Collection, served: []const u8) api.Error!void {
    var arena_state: std.heap.ArenaAllocator = .init(self.suite.gpa);
    defer arena_state.deinit();
    sources_.recordServed(self, arena_state.allocator(), served) catch |e| return wrap(e);
}

/// This device's downloads: the folder (`path`) Freight keeps
/// them in, served as this device's downloads source, never crawled, its
/// copies filed as each download is done.
pub fn setDownloadsFolder(f: Freight, arena: std.mem.Allocator, path: []const u8) api.Error!Source {
    const self = f.collection;
    const served_at = @import("url.zig").deviceSource(arena, f.app.device_scheme, self.suite.store.device() catch |e| return wrap(e), "/" ++ downloads_prefix ++ "/") catch |e| return wrap(e);
    download_.configure(f, arena, path, served_at) catch |e| return wrap(e);
    // As it is now, marked as this device's downloads.
    const src = sources_.findSource(f, arena, served_at) catch |e| return wrap(e);
    return sourceOf(self, arena, src, sources_.copyCounts(self, arena) catch |e| return wrap(e)) catch |e| wrap(e);
}

/// Files one copy of this device's downloads source, as it's never
/// crawled to file whole: a done download, its path in the folder, with
/// its size and time as the folder has them.
pub fn fileDownload(f: Freight, record: CopyRecord) api.Error!void {
    const self = f.collection;
    if (!self.inTypes(record.key)) return error.OutsideTypes;
    // Within the folder, hidden nowhere, as a download's is.
    if (!download_.safe(record.path)) return error.InvalidArgument;
    var arena_state: std.heap.ArenaAllocator = .init(self.suite.gpa);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    const source = try downloadsSource(f, a);
    const folder = (try downloadsFolder(f, a)) orelse return error.NoSuchKey;
    const stat = std.Io.Dir.cwd().statFile(self.suite.io, std.fs.path.join(a, &.{ folder, record.path }) catch |e| return wrap(e), .{}) catch |e| return wrap(e);
    const copy = record.key;
    const value = try std.fmt.allocPrint(a, "{s}\t{d}\t{d}", .{ record.path, stat.size, @import("folders.zig").unixSeconds(stat.mtime) });
    sources_.fileDownload(self, source, copy, value) catch |e| return wrap(e);
}

/// Removes the copy of this device's downloads at `path`, once its file's
/// deleted.
pub fn unfileDownload(f: Freight, path: []const u8) api.Error!void {
    const self = f.collection;
    var arena_state: std.heap.ArenaAllocator = .init(self.suite.gpa);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    const source = try downloadsSource(f, a);
    for (sources_.ownCopies(self, a, source) catch |e| return wrap(e)) |c| {
        if (!std.mem.eql(u8, sources_.CopyValue.parse(c.value).path, path)) continue;
        sources_.fileDownload(self, source, c.key, "") catch |e| return wrap(e);
    }
}

/// This device's downloads folder, if it's set.
pub fn downloadsFolder(f: Freight, arena: std.mem.Allocator) api.Error!?[]const u8 {
    const s = (download_.settings(f, arena) catch |e| return wrap(e)) orelse return null;
    return s.dir;
}

/// This device's downloads as filed: each one's copy's key, path in the
/// folder, and size; and its downloads source's ID, whose copies
/// they are. None before the folder is set.
pub fn downloads(f: Freight, arena: std.mem.Allocator) api.Error!Downloads {
    const self = f.collection;
    const source = downloadsSource(f, arena) catch |e| return if (e == error.NoSuchKey) .{ .source = "", .files = &.{} } else e;
    const own = sources_.ownCopies(self, arena, source) catch |e| return wrap(e);
    const out = try arena.alloc(Download, own.len);
    for (own, out) |c, *o| {
        const value = sources_.CopyValue.parse(c.value);
        o.* = .{
            .key = c.key,
            .path = value.path,
            .size = value.size orelse 0,
        };
    }
    return .{ .source = try arena.dupe(u8, &source.id), .files = out };
}

/// This device's downloads source, once its folder's set.
fn downloadsSource(f: Freight, arena: std.mem.Allocator) api.Error!sources_.Source {
    const self = f.collection;
    const served_at = @import("url.zig").deviceSource(arena, f.app.device_scheme, self.suite.store.device() catch |e| return wrap(e), "/" ++ downloads_prefix ++ "/") catch |e| return wrap(e);
    return sources_.findSource(f, arena, served_at) catch |e| return if (e == error.NoSuchSource) error.NoSuchKey else wrap(e);
}

/// Removes an unavailable directory's copies.
pub fn removeUnavailable(f: Freight, source: []const u8, dir: []const u8) api.Error!void {
    const self = f.collection;
    var arena_state: std.heap.ArenaAllocator = .init(self.suite.gpa);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    const found = sources_.findSource(f, a, source) catch |e| return wrap(e);
    _ = sources_.removeUnavailable(self, a, found, dir) catch |e| return wrap(e);
}

/// The copies filed at `key` and under it, as the app filed them, each
/// with its key and its URL resolved (a device's folder at the address it
/// serves now), to play, fetch, or show where it is.
pub fn copies(f: Freight, arena: std.mem.Allocator, key: []const u8) api.Error![]const Copy {
    return copiesOf(f, arena, key) catch |e| wrap(e);
}

/// Files a source's copies, as the app parsed a crawl's `listing`
/// (Freight's). Copies the source held that no record names are
/// removed, but under its unavailable folders, so it takes every record
/// of a crawl at once; and the source is noted crawled (`markCrawled`).
pub fn fileCopies(f: Freight, source: []const u8, listing: Listing, records: []const CopyRecord) api.Error!Filed {
    const self = f.collection;
    var arena_state: std.heap.ArenaAllocator = .init(self.suite.gpa);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    for (records) |rec| if (!self.inTypes(rec.key)) return error.OutsideTypes;
    const found = sources_.findSource(f, a, source) catch |e| return wrap(e);
    // A device's own sources are filed by it alone.
    const this = self.suite.store.device() catch |e| return wrap(e);
    if (found.device and (found.owner == null or !std.mem.eql(u8, &found.owner.?, &this))) return error.Refused;
    const done = sources_.fileCopies(self, a, found, listing, records) catch |e| return wrap(e);
    return .{ .added = done.added, .changed = done.changed, .removed = done.removed, .kept_unavailable = done.unavailable };
}

// Crawling's schedule, which crawls keep to.

/// Notes that this device crawled `source` whole now, so others that sync
/// needn't again soon, as filing a crawl's copies (`fileCopies`) does.
pub fn markCrawled(f: Freight, source: []const u8) api.Error!void {
    const self = f.collection;
    var arena_state: std.heap.ArenaAllocator = .init(self.suite.gpa);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    const found = sources_.findSource(f, a, source) catch |e| return wrap(e);
    sources_.markCrawled(self, a, found) catch |e| return wrap(e);
}

/// Hours between crawls not asked for, for every device; 0 for only when
/// asked. Up to a year (8760) is taken, more read as the default (24);
/// apps offer 0, 1, 3, 24, or 168.
pub fn setCrawlInterval(self: *api.Collection, hours: u32) api.Error!void {
    sources_.setCrawlEvery(self, hours) catch |e| return wrap(e);
}

/// The path this device's server serves its downloads at (`/downloads/`),
/// its downloads source's.
pub const downloads_prefix = "downloads";

fn sourceOf(r: anytype, arena: std.mem.Allocator, src: sources_.Source, counts: std.StringHashMapUnmanaged(i64)) !Source {
    const gone = try sources_.unavailableDirs(r, arena, &src.id);
    const unavailable = try arena.alloc(Unavailable, gone.len);
    for (gone, unavailable) |g, *u| u.* = .{ .dir = g.dir, .since_ms = @intCast(g.since_ms) };
    const id = try arena.dupe(u8, &src.id);
    return .{
        .id = id,
        .url = src.url,
        .name = src.name,
        .address = src.at(),
        .path = try sources_.shownPath(arena, src),
        .owner = if (src.owner) |o| try hex(arena, o) else "",
        .settings = src.settings,
        .copies = @intCast(@max(0, counts.get(id) orelse 0)),
        .origin = if (src.managed) .downloads else if (src.device) .device_folder else .server,
        .unavailable = unavailable,
        .last = try sources_.lastCrawl(r, arena, src.id),
    };
}

/// The copies at `key` and under it, each URL where its source is reached
/// now.
fn copiesOf(f: Freight, arena: std.mem.Allocator, key: []const u8) ![]const Copy {
    const resolver = try Resolver.load(f, arena);
    return resolver.copies(f.collection, arena, key);
}

/// What copies are read by, read once for any number of keys: every
/// source, by ID (a device's own with its token, minted as it's read), and
/// their unavailable directories.
const Resolver = struct {
    by_id: std.StringHashMapUnmanaged(sources_.Source) = .empty,
    unavailable: sources_.UnavailableDirs,

    fn load(f: Freight, arena: std.mem.Allocator) !Resolver {
        var r: Resolver = .{ .unavailable = try sources_.UnavailableDirs.load(f.collection, arena) };
        for (try sources_.sources(f, arena)) |src| try r.by_id.put(arena, try arena.dupe(u8, &src.id), src);
        return r;
    }

    /// The copies at `key` and under it, each URL where its source is
    /// reached now (empty if it can't be).
    fn copies(r: *const Resolver, c: anytype, arena: std.mem.Allocator, key: []const u8) ![]const Copy {
        var out: std.ArrayList(Copy) = .empty;
        const own = try c.getFields(arena, key);
        const filed = (try c.scan(arena, try std.mem.concat(arena, u8, &.{ key, "/" }), &.{sources_.copy_field}, null, std.math.maxInt(u32))).entries;
        const all = try arena.alloc(api.Entry, filed.len + 1);
        all[0] = .{ .key = key, .fields = own };
        @memcpy(all[1..], filed);
        for (all) |e| for (e.fields) |f| {
            const held = sources_.copyIn(f.name, f.value) orelse continue;
            const src = r.by_id.get(held.source) orelse continue;
            try out.append(arena, .{
                .key = e.key,
                .source = held.source,
                .url = try src.fileUrl(arena, held.copy.path) orelse "",
                .path = held.copy.path,
                .size = held.copy.size orelse 0,
                .mtime = held.copy.mtime,
                .unavailable = r.unavailable.has(held.source, f.value),
            });
        };
        return out.items;
    }
};

/// Every source, as the API gives them.
fn sourcesOf(f: Freight, arena: std.mem.Allocator) api.Error![]const Source {
    const r = f.collection;
    const all = sources_.sources(f, arena) catch |e| return wrap(e);
    const counts = sources_.copyCounts(r, arena) catch |e| return wrap(e);
    const out = try arena.alloc(Source, all.len);
    for (all, out) |src, *o| o.* = sourceOf(r, arena, src, counts) catch |e| return wrap(e);
    return out;
}

/// A 32-byte key or 16-byte ID in hex.
fn hex(arena: std.mem.Allocator, bytes: anytype) ![]const u8 {
    return arena.dupe(u8, &std.fmt.bytesToHex(bytes, .lower));
}

/// The hours between crawls not asked for, for every device; 0 for only
/// when asked.
pub fn crawlInterval(self: *api.Collection, arena: std.mem.Allocator) api.Error!u32 {
    const every = sources_.crawlEvery(self, arena) catch |e| return wrap(e);
    // `crawlEvery` takes none past a year.
    return if (every) |h| @intCast(@min(h, sources_.max_crawl_hours)) else 0;
}

/// Removes `device`'s downloads source (its ID in hex), as the device is
/// removed from the library (`Suite.removeDevice`): no one would serve it
/// again.
pub fn forgetDevice(f: Freight, device: []const u8) api.Error!void {
    const self = f.collection;
    var arena_state: std.heap.ArenaAllocator = .init(self.suite.gpa);
    defer arena_state.deinit();
    var key: [32]u8 = undefined;
    if (device.len != 64) return error.InvalidArgument;
    _ = std.fmt.hexToBytes(&key, device) catch return error.InvalidArgument;
    sources_.removeDownloadsOf(f, arena_state.allocator(), key) catch |e| return wrap(e);
}
