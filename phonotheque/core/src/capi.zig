//! The C interface (include/phonotheque.h), beside Ferry's and Freight's
//! on one copy of the core. Results are freed whole by `pq_free` (Ferry's
//! `ferry_free`); failures are told by Ferry's error, `pq_error_name`.
//!
//! Threads: functions belong to the app's main thread, on the library's
//! own connection, but long ones (crawling, reconciling downloads, leaving),
//! each on a connection of its own, counted so closing the collection
//! waits for none and refuses while any is open.

const std = @import("std");

/// Warnings and errors alone on the app's stderr, as Cinematheque's, not
/// a Debug build's every line (links made and dropped, say).
pub const std_options: std.Options = .{ .log_level = .warn };
const Io = std.Io;
const ferry = @import("ferry");
const freight = @import("freight");
const sources = freight.sources;
const download = freight.download;
const Collection = ferry.api.Collection;
const c = @import("phonotheque.h");
const cresult = ferry.cresult;
const app = @import("app/app.zig");
const views = @import("book/views.zig");
const crawl_ = @import("book/crawl.zig");
const keep = @import("book/keep.zig");
const keys = @import("book/keys.zig");
const progress_ = @import("book/progress.zig");

comptime {
    _ = @import("ferry_c");
    _ = @import("freight_c");
}

const gpa = std.heap.c_allocator;

const Library = struct {
    threaded: Io.Threaded,
    suite: *ferry.api.Suite,
    /// The main thread's connection, once there's a library.
    collection: ?*Collection = null,
    /// Freight's fetcher, opened with the collection: downloads, on
    /// connections of its own.
    fetcher: ?*freight.api.Fetcher = null,
    /// The library's ID, as other threads open connections on it, set
    /// before `has_library`.
    library: [64]u8 = undefined,
    library_len: usize = 0,
    has_library: std.atomic.Value(bool) = .init(false),
    /// Connections other threads have open, and whether the collection is
    /// closing: closing refuses while any is open, and none opens while it
    /// closes.
    connections: std.atomic.Value(u32) = .init(0),
    leaving: std.atomic.Value(bool) = .init(false),
    /// Reconciling downloads: whether it runs, and whether it's asked to
    /// run again.
    reconciling: std.atomic.Value(bool) = .init(false),
    reconcile_again: std.atomic.Value(bool) = .init(false),
    /// Set to stop a crawl under way (`pq_crawl_stop`).
    crawl_stop: std.atomic.Value(bool) = .init(false),
    /// How far the crawl under way has come (`pq_crawl_progress`).
    crawl_steps: crawl_.Steps = .{},

    fn io(lib: *Library) Io {
        return ferry.net.connecting.of(lib.threaded.io());
    }

    /// The main thread's connection.
    fn db(lib: *Library) !*Collection {
        return lib.collection orelse error.NoLibrary;
    }
};

export fn pq_open(data_dir: ?[*:0]const u8) ?*Library {
    return open(cresult.optional(data_dir)) catch |err| {
        cresult.fail(err);
        return null;
    };
}

fn open(data_dir: ?[]const u8) !*Library {
    const lib = try gpa.create(Library);
    errdefer gpa.destroy(lib);
    lib.* = .{ .threaded = .init(gpa, .{}), .suite = undefined };
    errdefer lib.threaded.deinit();
    lib.suite = try app.openSuite(gpa, lib.io(), data_dir);
    errdefer lib.suite.close();
    try openCollection(lib);
    return lib;
}

/// Opens the collection of the library and its fetcher, once there's one.
fn openCollection(lib: *Library) !void {
    if (lib.collection != null) return;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const libraries = try lib.suite.libraries(arena.allocator());
    if (libraries.len == 0) return;
    const col = try Collection.open(lib.suite, libraries[0].id);
    lib.collection = col;
    errdefer closeCollection(lib);
    if (col.library.len > lib.library.len) return error.Unexpected;
    @memcpy(lib.library[0..col.library.len], col.library);
    lib.library_len = col.library.len;
    lib.fetcher = try freight.api.Fetcher.open(app.freight(col));
    lib.has_library.store(true, .seq_cst);
}

fn closeCollection(lib: *Library) void {
    lib.has_library.store(false, .seq_cst);
    if (lib.fetcher) |f| f.close();
    lib.fetcher = null;
    if (lib.collection) |col| col.close();
    lib.collection = null;
}

export fn pq_close(lib: ?*Library) void {
    const l = lib orelse return;
    closeCollection(l);
    l.suite.close();
    l.threaded.deinit();
    gpa.destroy(l);
}

export fn pq_ferry_suite(lib: *Library) *ferry.api.Suite {
    return lib.suite;
}

export fn pq_ferry_collection(lib: *Library) ?*Collection {
    return lib.collection;
}

const freight_app: @import("freight_c").header.FreightApp = .{ .device_scheme = app.device_scheme };

export fn pq_freight_app() *const @import("freight_c").header.FreightApp {
    return &freight_app;
}

/// What this build is (`ferry.build`); static. Any thread: the first call
/// fills it, its version and revision the stamp object's C strings, others
/// meanwhile spinning the moment it takes.
export fn pq_version() *const c.pq_build {
    while (build_state.load(.acquire) != .filled) {
        if (build_state.cmpxchgStrong(.empty, .filling, .acquire, .monotonic) == null) {
            const info = ferry.build.of(app.app_name);
            build = .{ .app = app.app_name ++ "", .version = info.version.ptr, .revision = info.revision.ptr, .mode = @tagName(@import("builtin").mode), .zig = @import("builtin").zig_version_string };
            build_state.store(.filled, .release);
        } else std.atomic.spinLoopHint();
    }
    return &build;
}

var build: c.pq_build = undefined;
var build_state: std.atomic.Value(enum(u8) { empty, filling, filled }) = .init(.empty);

test pq_version {
    const v = pq_version();
    try std.testing.expectEqualStrings(app.app_name, std.mem.span(v.app));
    try std.testing.expect(std.mem.span(v.version).len > 0);
    try std.testing.expect(std.mem.span(v.revision).len > 0);
    try std.testing.expectEqualStrings(@tagName(@import("builtin").mode), std.mem.span(v.mode));
    try std.testing.expectEqualStrings(@import("builtin").zig_version_string, std.mem.span(v.zig));
    try std.testing.expectEqual(v, pq_version());
}

export fn pq_open_collection(lib: *Library) c_int {
    return status(openCollection, .{lib});
}

export fn pq_close_collection(lib: *Library) c_int {
    return status(closeCollectionChecked, .{lib});
}

fn closeCollectionChecked(lib: *Library) !void {
    // Set before reading the count, as a connection counts itself before
    // reading this (`counted`).
    lib.leaving.store(true, .seq_cst);
    defer lib.leaving.store(false, .seq_cst);
    if (lib.connections.load(.seq_cst) > 0) return error.Busy;
    closeCollection(lib);
}

export fn pq_leave(lib: *Library) c_int {
    return status(leave, .{lib});
}

fn leave(lib: *Library) !void {
    lib.leaving.store(true, .seq_cst);
    defer lib.leaving.store(false, .seq_cst);
    if (lib.connections.load(.seq_cst) > 0) return error.Busy;
    const was_open = lib.collection != null;
    closeCollection(lib);
    lib.suite.forgetIdentity() catch |err| {
        if (was_open) openCollection(lib) catch {};
        return err;
    };
}

/// Runs `f(args...)`: 0, or -1 with Ferry's error set.
fn status(comptime f: anytype, args: anytype) c_int {
    @call(.auto, f, args) catch |err| {
        cresult.fail(err);
        return -1;
    };
    return 0;
}

/// A connection of its own, on any thread, once there's a library: counted
/// first, so closing can't take the library away meanwhile.
fn connection(lib: *Library) !*Collection {
    try counted(lib);
    errdefer uncount(lib);
    return Collection.open(lib.suite, lib.library[0..lib.library_len]);
}

fn release(lib: *Library, col: *Collection) void {
    col.close();
    uncount(lib);
}

/// The fetcher, counted as a connection until `uncount`; null with no
/// library or while closing.
fn fetcherOf(lib: *Library) ?*freight.api.Fetcher {
    counted(lib) catch return null;
    if (lib.fetcher) |f| return f;
    uncount(lib);
    return null;
}

fn counted(lib: *Library) !void {
    _ = lib.connections.fetchAdd(1, .seq_cst);
    errdefer uncount(lib);
    if (lib.leaving.load(.seq_cst)) return error.Busy;
    if (!lib.has_library.load(.seq_cst)) return error.NoLibrary;
}

fn uncount(lib: *Library) void {
    _ = lib.connections.fetchSub(1, .seq_cst);
}

export fn pq_free(result: ?*const anyopaque) void {
    cresult.freeResult(result orelse return);
}

extern fn ferry_error_name() [*:0]const u8;

export fn pq_error_name() [*:0]const u8 {
    return ferry_error_name();
}

export fn pq_list_books(lib: *Library) ?*const c.pq_books {
    return cresult.made(c.pq_books, listBooks, .{lib});
}

/// Any thread, on a connection of its own, so an app reads the books off
/// its main thread while a sync or crawl commits.
fn listBooks(arena: std.mem.Allocator, out: *c.pq_books, lib: *Library) !void {
    const db = try connection(lib);
    defer release(lib, db);
    const all = try views.books(db, arena);
    var wanted: std.StringHashMapUnmanaged([]const u8) = .empty;
    for (try keep.wants.all(db, arena)) |w| try wanted.put(arena, w.item, w.variant);
    const here = try freight.keep.heldHere(db, arena);
    const on_disk = try keep.onDisk(db, arena);
    const only = try onlyCopies(arena, db, &here);
    const books = try arena.alloc(c.pq_book, all.len);
    for (all, books) |b, *o| {
        o.* = try bookOf(arena, db, b, wanted.get(b.key), &here, &on_disk);
        o.only_copy = only.contains(b.key);
    }
    out.* = .{ .books = books.ptr, .count = books.len };
}

/// The books some file this device holds of is the only copy of: held by
/// no other source alike (Freight's `Only`), so deleting it loses it.
fn onlyCopies(arena: std.mem.Allocator, db: *Collection, here: *const freight.keep.Here) !std.StringHashMapUnmanaged(void) {
    var out: std.StringHashMapUnmanaged(void) = .empty;
    if (here.count() == 0) return out;
    const only = try freight.keep.Only.load(app.freight(db), arena);
    var it = here.valueIterator();
    while (it.next()) |f| {
        if (!try only.is(db, arena, f.key, f.size)) continue;
        try out.put(arena, keys.bookOf(f.key), {});
    }
    return out;
}

fn bookOf(arena: std.mem.Allocator, db: *Collection, b: views.Book, wanted: ?[]const u8, here: *const freight.keep.Here, on_disk: *const keep.OnDisk) !c.pq_book {
    const place = try progress_.of(db, arena, b.key);
    const plays = keep.variantOf(b, wanted);
    return .{
        .key = try cresult.z(arena, b.key),
        .name = try cresult.z(arena, b.name),
        .name_sort = try cresult.z(arena, views.withoutArticle(b.name)),
        .authors = try cresult.z(arena, b.authors),
        .narrators = try cresult.z(arena, b.narrators),
        .series = try cresult.z(arena, b.series),
        .series_sort = try cresult.z(arena, views.withoutArticle(b.series)),
        .place = try cresult.z(arena, b.place),
        .art = try cresult.z(arena, b.art),
        .duration_ms = if (plays) |v| int64(v.duration_ms) else -1,
        .position_ms = if (place.ms) |p| int64(p) else -1,
        .played_ms = place.written_ms,
        .finished = place.finished,
        .download = @backingInt(keep.stateOf(b, wanted, here, on_disk)),
        .only_copy = false,
        .on_disk = if (plays) |v| keep.whollyOnDisk(v, on_disk) else false,
        .transcript = b.transcript,
    };
}

export fn pq_playable_book(lib: *Library, key: [*:0]const u8) ?*const c.pq_playable {
    return cresult.made(c.pq_playable, playableBook, .{ lib, std.mem.span(key) });
}

fn playableBook(arena: std.mem.Allocator, out: *c.pq_playable, lib: *Library, key: []const u8) !void {
    const db = try lib.db();
    const b = try views.book(db, arena, key) orelse return error.NoSuchKey;
    const wanted = try keep.wants.of(db, arena, key);
    const v = keep.variantOf(b, wanted) orelse return error.NoSuchKey;
    // Each source, by ID, for its copies' URLs, but this device's
    // downloads, played from their files.
    const settings = try download.settings(app.freight(db), arena);
    var by_id: std.StringHashMapUnmanaged(sources.Source) = .empty;
    for (try sources.sources(app.freight(db), arena)) |s| {
        if (settings) |d| if (std.mem.eql(u8, &s.id, &d.source.id)) continue;
        try by_id.put(arena, try arena.dupe(u8, &s.id), s);
    }
    const here = try freight.keep.heldHere(db, arena);
    var tracks: std.ArrayList(c.pq_track) = .empty;
    var at: u64 = 0;
    for (v.tracks) |t| {
        if (!keep.playable(t)) continue;
        const url = try localUrl(arena, lib, settings, here.get(t.key)) orelse try urlOf(arena, db, &by_id, t.key) orelse continue;
        try tracks.append(arena, .{ .title = try cresult.z(arena, t.title), .url = try cresult.z(arena, url), .start_ms = int64(at), .duration_ms = int64(t.duration_ms) });
        at +|= t.duration_ms;
    }
    const chapters = try arena.alloc(c.pq_chapter, v.chapters.len);
    for (v.chapters, chapters) |ch, *o| o.* = .{ .title = try cresult.z(arena, ch.title), .start_ms = int64(ch.start_ms) };
    var book = try bookOf(arena, db, b, wanted, &here, &try keep.onDisk(db, arena));
    book.duration_ms = int64(at);
    const transcript_key = try keep.transcriptKey(arena, key);
    const transcript_url = if (b.transcript)
        try localUrl(arena, lib, settings, here.get(transcript_key)) orelse try urlOf(arena, db, &by_id, transcript_key) orelse ""
    else
        "";
    out.* = .{
        .chapters_by = try cresult.z(arena, if (v.found_chapters.len > 0 and (try views.parseChapters(arena, v.found_chapters, v.duration_ms)) != null) v.found_by else ""),
        .chapters_named = v.chapters_named,
        .transcript_url = try cresult.z(arena, transcript_url),
        .book = book,
        .encoding = try cresult.z(arena, v.encoding),
        .bytes = int64(v.bytes),
        .tracks = tracks.items.ptr,
        .track_count = tracks.items.len,
        .chapters = chapters.ptr,
        .chapter_count = chapters.len,
    };
}

/// A time or size as the C interface gives it, held to an i64's range, as
/// what's synced (a track's length, a variant's size) may be any u64.
fn int64(v: u64) i64 {
    return @intCast(@min(v, std.math.maxInt(i64)));
}

test "a time or size past an i64's range is held to its largest" {
    try std.testing.expectEqual(@as(i64, 42), int64(42));
    try std.testing.expectEqual(@as(i64, std.math.maxInt(i64)), int64(std.math.maxInt(u64)));
}

/// A downloaded track's file URL, if its file is there whole.
fn localUrl(arena: std.mem.Allocator, lib: *Library, settings: ?download.Settings, file: ?download.LocalFile) !?[]const u8 {
    const d = settings orelse return null;
    const f = file orelse return null;
    const path = try std.fs.path.join(arena, &.{ d.dir, f.path });
    const stat = Io.Dir.cwd().statFile(lib.io(), path, .{}) catch return null;
    if (stat.size != f.size) return null;
    return try keep.fileUrl(arena, d.dir, f.path);
}

/// A track's first copy reachable now.
fn urlOf(arena: std.mem.Allocator, db: *Collection, by_id: *const std.StringHashMapUnmanaged(sources.Source), key: []const u8) !?[]const u8 {
    for (try db.getFields(arena, key)) |f| {
        const copy = sources.copyIn(f.name, f.value) orelse continue;
        const s = by_id.get(copy.source) orelse continue;
        if (try s.fileUrl(arena, copy.copy.path)) |u| return u;
    }
    return null;
}

export fn pq_cover_of(lib: *Library, key: [*:0]const u8) ?*const c.pq_cover {
    return cresult.made(c.pq_cover, coverOf, .{ lib, std.mem.span(key) });
}

/// The book's `art`: its source, path, offset, length, and stamp,
/// tab-separated (no stamp before a build that stamped them).
fn coverOf(arena: std.mem.Allocator, out: *c.pq_cover, lib: *Library, key: []const u8) !void {
    for (try (try lib.db()).getFields(arena, key)) |f| {
        if (!std.mem.eql(u8, f.name, "art")) continue;
        var parts = std.mem.splitScalar(u8, f.value, '\t');
        const source = parts.next() orelse break;
        const path = parts.next() orelse break;
        const offset = std.fmt.parseInt(i64, parts.next() orelse break, 10) catch break;
        const length = std.fmt.parseInt(i64, parts.next() orelse break, 10) catch break;
        const stamp = parts.next() orelse "";
        for (try sources.sources(app.freight(try lib.db()), arena)) |s| {
            if (!std.mem.eql(u8, &s.id, source)) continue;
            const url = try s.fileUrl(arena, path) orelse break;
            out.* = .{ .url = try cresult.z(arena, url), .offset = offset, .length = length, .stamp = try cresult.z(arena, stamp) };
            return;
        }
    }
    return error.NoSuchKey;
}

export fn pq_set_local(lib: *Library, key: [*:0]const u8, bytes: ?[*]const u8, count: usize) c_int {
    const value = cresult.bytesOf(bytes, count) catch |err| {
        cresult.fail(err);
        return -1;
    };
    return status(setLocal, .{ lib, std.mem.span(key), value });
}

fn setLocal(lib: *Library, key: []const u8, value: []const u8) !void {
    try (try lib.db()).setLocal(key, value);
}

export fn pq_get_local(lib: *Library, key: [*:0]const u8) ?*const c.pq_bytes {
    return cresult.made(c.pq_bytes, getLocal, .{ lib, std.mem.span(key) });
}

fn getLocal(arena: std.mem.Allocator, out: *c.pq_bytes, lib: *Library, key: []const u8) !void {
    const value = try (try lib.db()).getLocal(arena, key);
    out.* = .{ .bytes = value.ptr, .count = value.len };
}

export fn pq_remove_local(lib: *Library, key: [*:0]const u8) c_int {
    return status(removeLocal, .{ lib, std.mem.span(key) });
}

fn removeLocal(lib: *Library, key: []const u8) !void {
    try (try lib.db()).removeLocal(key);
}

export fn pq_local_keys(lib: *Library, prefix: [*:0]const u8) ?*const c.pq_keys {
    return cresult.made(c.pq_keys, localKeys, .{ lib, std.mem.span(prefix) });
}

fn localKeys(arena: std.mem.Allocator, out: *c.pq_keys, lib: *Library, prefix: []const u8) !void {
    var found: std.ArrayList([*c]const u8) = .empty;
    var after: ?[]const u8 = null;
    while (true) {
        const page = try (try lib.db()).localKeys(arena, prefix, after, 1000);
        for (page.keys) |k| try found.append(arena, try cresult.z(arena, k));
        after = page.next orelse break;
    }
    out.* = .{ .keys = found.items.ptr, .count = found.items.len };
}

export fn pq_set_position(lib: *Library, key: [*:0]const u8, position_ms: i64, duration_ms: i64) c_int {
    return status(setPosition, .{ lib, std.mem.span(key), @as(u64, @intCast(@max(0, position_ms))), @as(u64, @intCast(@max(0, duration_ms))) });
}

fn setPosition(lib: *Library, key: []const u8, position_ms: u64, duration_ms: u64) !void {
    try progress_.set(try lib.db(), key, position_ms, duration_ms);
}

export fn pq_mark_finished(lib: *Library, key: [*:0]const u8) c_int {
    return status(markFinished, .{ lib, std.mem.span(key) });
}

fn markFinished(lib: *Library, key: []const u8) !void {
    try progress_.markFinished(try lib.db(), key);
}

export fn pq_mark_unfinished(lib: *Library, key: [*:0]const u8) c_int {
    return status(markUnfinished, .{ lib, std.mem.span(key) });
}

fn markUnfinished(lib: *Library, key: []const u8) !void {
    try progress_.markUnfinished(try lib.db(), key);
}

export fn pq_set_chapters(lib: *Library, variant_key: [*:0]const u8, chapters: [*:0]const u8, by: [*:0]const u8) c_int {
    return status(setChapters, .{ lib, std.mem.span(variant_key), std.mem.span(chapters), std.mem.span(by) });
}

fn setChapters(lib: *Library, variant_key: []const u8, chapters: []const u8, by: []const u8) !void {
    const db = try lib.db();
    if (chapters.len == 0) {
        try db.writeFields(&.{
            .{ .key = variant_key, .field = "chapters", .value = "" },
            .{ .key = variant_key, .field = "chapters-by", .value = "" },
        });
        return;
    }
    if (!std.mem.eql(u8, by, "spoken") and !std.mem.eql(u8, by, "hand")) return error.InvalidArgument;
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    if (try views.parseChapters(arena_state.allocator(), chapters, std.math.maxInt(u64)) == null) return error.InvalidArgument;
    try db.writeFields(&.{
        .{ .key = variant_key, .field = "chapters", .value = chapters },
        .{ .key = variant_key, .field = "chapters-by", .value = by },
    });
}

// Crawling.

export fn pq_crawl(lib: *Library) ?*const c.pq_crawled {
    return cresult.made(c.pq_crawled, crawl, .{lib});
}

fn crawl(arena: std.mem.Allocator, out: *c.pq_crawled, lib: *Library) !void {
    const db = try connection(lib);
    defer release(lib, db);
    var client: std.http.Client = .{ .allocator = gpa, .io = lib.io() };
    defer client.deinit();
    out.* = .{ .sources = 0, .failed = 0, .stopped = false, .@"error" = null };
    // A stop asked before it began (as it synced first) stands; cleared as
    // it ends.
    defer lib.crawl_stop.store(false, .release);
    const all = try sources.sources(app.freight(db), arena);
    var crawled: usize = 0;
    for (all) |s| crawled += @intFromBool(!s.managed);
    lib.crawl_steps.begin(lib.io(), crawled);
    defer lib.crawl_steps.end(lib.io());
    for (all) |s| {
        if (s.managed) continue;
        if (lib.crawl_stop.load(.acquire)) {
            out.stopped = true;
            return;
        }
        out.sources += 1;
        lib.crawl_steps.in(lib.io(), sources.shownPath(arena, s) catch &.{});
        defer lib.crawl_steps.step(lib.io());
        // Each source's outcome noted by Freight's crawl (`LastCrawl`),
        // as its Settings show it; away no failure. Asked for (Look for
        // New Books), every folder listed afresh, as a file retagged in
        // place leaves its folder's time.
        switch (crawl_.crawlOutcome(db, lib.io(), arena, &client, s, .{ .listing = .afresh, .stop = &lib.crawl_stop }) catch |err| {
            if (err == error.Stopped) {
                out.stopped = true;
                return;
            }
            out.failed += 1;
            if (out.@"error" == null) out.@"error" = @errorName(err);
            continue;
        }) {
            .crawled => freight.api.markCrawled(app.freight(db), &s.id) catch {},
            .away => {},
            .failed => |err| {
                out.failed += 1;
                if (out.@"error" == null) out.@"error" = @errorName(err);
            },
        }
    }
}

export fn pq_refresh_book(lib: *Library, key: [*:0]const u8) ?*const c.pq_refreshed {
    return cresult.made(c.pq_refreshed, refreshBook, .{ lib, std.mem.span(key) });
}

fn refreshBook(arena: std.mem.Allocator, out: *c.pq_refreshed, lib: *Library, key: []const u8) !void {
    const db = try connection(lib);
    defer release(lib, db);
    var client: std.http.Client = .{ .allocator = gpa, .io = lib.io() };
    defer client.deinit();
    defer lib.crawl_stop.store(false, .release);
    const r = try crawl_.refreshBook(db, lib.io(), arena, &client, try arena.dupe(u8, key), &lib.crawl_stop);
    out.* = .{
        .key = try cresult.z(arena, r.key),
        .sources = r.sources,
        .failed = r.failed,
        .failed_source = if (r.failure) |f| try cresult.z(arena, try std.mem.join(arena, " › ", try sources.shownPath(arena, f.source))) else null,
        .@"error" = if (r.failure) |f| @errorName(f.err) else null,
    };
}

export fn pq_refreshable(lib: *Library, key: [*:0]const u8) c_int {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const r = crawl_.refreshable(lib.db() catch |err| {
        cresult.fail(err);
        return -1;
    }, arena.allocator(), std.mem.span(key)) catch |err| {
        cresult.fail(err);
        return -1;
    };
    return @backingInt(r);
}

/// Any thread: how far the crawl under way has come.
export fn pq_crawl_progress(lib: *Library) ?*const c.pq_crawl_steps {
    return cresult.made(c.pq_crawl_steps, crawlProgress, .{lib});
}

fn crawlProgress(arena: std.mem.Allocator, out: *c.pq_crawl_steps, lib: *Library) !void {
    const s = &lib.crawl_steps;
    s.guard.lockUncancelable(lib.io());
    defer s.guard.unlock(lib.io());
    out.* = .{
        .done = s.done,
        .total = s.total,
        .source = if (s.source_len > 0) try cresult.z(arena, s.source[0..s.source_len]) else null,
    };
}

/// Any thread: stops the crawl under way, each reader finishing the track in
/// hand, the source being crawled filing nothing.
export fn pq_crawl_stop(lib: *Library) void {
    lib.crawl_stop.store(true, .release);
}

// Downloads.

export fn pq_downloads_folder(lib: *Library, dir: [*:0]const u8) c_int {
    return status(downloadsFolder, .{ lib, std.mem.span(dir) });
}

fn downloadsFolder(lib: *Library, dir: []const u8) !void {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    _ = try freight.api.setDownloadsFolder(app.freight(try lib.db()), arena.allocator(), dir);
}

export fn pq_download(lib: *Library, key: [*:0]const u8) c_int {
    return status(want, .{ lib, std.mem.span(key) });
}

fn want(lib: *Library, key: []const u8) !void {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    try keep.want(try lib.db(), arena.allocator(), key);
    if (lib.fetcher) |f| f.recheck();
}

export fn pq_download_remove(lib: *Library, key: [*:0]const u8) c_int {
    return status(unwant, .{ lib, std.mem.span(key) });
}

fn unwant(lib: *Library, key: []const u8) !void {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const db = try lib.db();
    try keep.unwant(db, arena.allocator(), key);
    // Its track under way stopped, none of its begun.
    if (lib.fetcher) |f| {
        if (try views.book(db, arena.allocator(), key)) |b| for (b.variants) |v| for (v.tracks) |t| try f.unwant(t.key);
        f.recheck();
    }
}

export fn pq_downloads_report(lib: *Library) ?*const c.pq_downloads {
    return cresult.made(c.pq_downloads, downloadsReport, .{lib});
}

fn downloadsReport(arena: std.mem.Allocator, out: *c.pq_downloads, lib: *Library) !void {
    const db = try lib.db();
    const settings = try download.settings(app.freight(db), arena);
    const on_disk = try keep.onDisk(db, arena);
    var planner = try keep.planner(db, arena);
    var wanted: std.ArrayList(c.pq_wanted) = .empty;
    for (try keep.wants.all(db, arena)) |w| {
        const b = try views.book(db, arena, w.item) orelse continue;
        const v = keep.variantOf(b, w.variant) orelse continue;
        // On this device's own disks: nothing comes, nothing's kept.
        if (keep.whollyOnDisk(v, &on_disk)) continue;
        // Its files to keep (its tracks and transcript, those here already
        // aside, those with no copy counted), and of them, those held here.
        const size = try keep.sizeOf(&planner, arena, b, v);
        try wanted.append(arena, .{ .book = try cresult.z(arena, w.item), .encoding = try cresult.z(arena, v.encoding), .bytes = @intCast(size.size), .held = @intCast(size.size - size.needed) });
    }
    const progress = if (lib.fetcher) |f| try f.progress(arena) else null;
    out.* = .{
        .dir = if (settings) |d| try cresult.z(arena, d.dir) else null,
        .free = if (settings) |d| if (download.freeBytes(arena, d.dir)) |n| @intCast(n) else -1 else -1,
        .wanted = wanted.items.ptr,
        .wanted_count = wanted.items.len,
        .running = lib.reconciling.load(.acquire),
        .fetching = if (progress) |p| try cresult.z(arena, keys.bookOf(p.key)) else null,
        .fetching_done = if (progress) |p| @intCast(p.done) else 0,
        .fetching_size = if (progress) |p| @intCast(p.size) else 0,
    };
}

export fn pq_reconcile_stop(lib: *Library) void {
    const f = fetcherOf(lib) orelse return;
    defer uncount(lib);
    f.stop();
}

export fn pq_reconcile(lib: *Library) ?*const c.pq_reconciled {
    return cresult.made(c.pq_reconciled, reconcile, .{lib});
}

fn reconcile(arena: std.mem.Allocator, out: *c.pq_reconciled, lib: *Library) !void {
    out.* = std.mem.zeroes(c.pq_reconciled);
    const f = fetcherOf(lib) orelse return error.NoLibrary;
    defer uncount(lib);
    lib.reconcile_again.store(true, .release);
    if (lib.reconciling.swap(true, .acq_rel)) {
        out.busy = true;
        return;
    }
    errdefer lib.reconciling.store(false, .release);
    f.start();
    while (true) {
        // Again while asked again (a book wanted meanwhile), unless stopped.
        while (lib.reconcile_again.swap(false, .acq_rel)) {
            // Planned on the fetcher's own connection, this thread's now.
            const planned_at = f.mark();
            const done = try f.run(arena, try keep.plan(f.own.collection, arena), planned_at, null);
            if (done.replan) lib.reconcile_again.store(true, .release);
            out.fetched += done.fetched;
            out.kept = done.kept;
            out.deleted += done.deleted;
            out.failed = done.failed;
            out.no_room = done.no_room;
            out.away = done.away;
            out.away_source = if (done.away_source) |s| try cresult.z(arena, s) else null;
            out.@"error" = if (done.failure) |e| @errorName(e) else null;
            // Which file: its book, and its path in the folder (for
            // PathTaken, the file in the way).
            out.failed_book = if (done.failed_key) |k| try cresult.z(arena, keys.bookOf(k)) else null;
            out.failed_path = if (done.failed_path) |p| try cresult.z(arena, p) else null;
        }
        lib.reconciling.store(false, .release);
        // Asked after the last check by a caller that found it running.
        if (!lib.reconcile_again.load(.acquire)) break;
        if (lib.reconciling.swap(true, .acq_rel)) break;
    }
}

test {
    _ = keep;
}

test "pq_refreshable's states are the header's" {
    try std.testing.expectEqual(c.PQ_REFRESH_REACHABLE, @backingInt(crawl_.Refreshable.reachable));
    try std.testing.expectEqual(c.PQ_REFRESH_OUT_OF_REACH, @backingInt(crawl_.Refreshable.out_of_reach));
    try std.testing.expectEqual(c.PQ_REFRESH_UNHELD, @backingInt(crawl_.Refreshable.unheld));
}
