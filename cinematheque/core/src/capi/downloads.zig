//! The C interface (see ../capi.zig): downloads, what video keeps
//! ([keep.zig](../keep/keep.zig)) as Ferry's Freight fetches it.

const std = @import("std");
const Db = @import("ferry").api.Collection;
const video = @import("../video/video.zig");
const capi = @import("../capi.zig");
const long = @import("long.zig");
const connection = long.connection;
const release = long.release;
const sources_ = @import("freight").sources;
const download = @import("freight").download;
const keep = @import("../keep/keep.zig");
/// Freight over a collection, as Cinematheque gives it.
const freightOf = @import("../app/app.zig").freight;
const gpa = capi.gpa;
const Library = capi.Library;
const c = capi.c;
const status = capi.status;
const span = capi.span;

/// Long, on a connection of its own, waiting its turn to write: sets
/// where this device keeps downloads (`dir`), and the URL it serves them
/// at (made a source of its own, which no one crawls).
export fn cq_downloads_configure(lib: *Library, dir: [*:0]const u8, served_at: [*:0]const u8) c_int {
    return status(lib, downloadsConfigure, .{ std.mem.span(dir), std.mem.span(served_at) });
}

fn downloadsConfigure(lib: *Library, arena: std.mem.Allocator, dir: []const u8, served_at: []const u8) !void {
    const r = try connection(lib, arena);
    defer release(lib, r);
    try lib.writer.lock(lib.io());
    defer lib.writer.unlock(lib.io());
    try download.configure(freightOf(r), arena, dir, served_at);
}

/// Wants a title's, a season's (`<title>/e/s01`), or an item's files kept
/// on this device (each item as of now), in `quality` (null or empty:
/// the one most items have), until deleted; `cq_reconcile` fetches them.
export fn cq_download(lib: *Library, key: [*:0]const u8, quality: ?[*:0]const u8) c_int {
    return status(lib, downloadWant, .{ std.mem.span(key), span(quality) orelse "" });
}

fn downloadWant(lib: *Library, arena: std.mem.Allocator, key: []const u8, quality: []const u8) !void {
    try keep.want(try lib.db(), arena, key, quality);
}

/// Long, on a connection of its own, waiting its turn to write: stops
/// keeping a title's, season's, or item's files, deleting those held here,
/// and forgets wanting them.
export fn cq_download_remove(lib: *Library, key: [*:0]const u8) c_int {
    return status(lib, downloadRemove, .{std.mem.span(key)});
}

fn downloadRemove(lib: *Library, arena: std.mem.Allocator, key: []const u8) !void {
    const r = try connection(lib, arena);
    defer release(lib, r);
    // Its file under way stopped, none begun, as its files go: each item it
    // covers (a season's episodes are no keys under its own). The fetcher
    // stays while `r` is counted.
    if (lib.fetcher) |f| {
        try f.unwant(key);
        for (try keep.covered(r, arena, key)) |item| try f.unwant(item);
    }
    _ = try keep.remove(lib.io(), arena, r, &lib.writer, key);
}

/// Stops what's coming of a title's, a season's, or an item's files,
/// leaving what's here: forgets wanting each item not yet here whole, and
/// sets its series' choice to none if it asks for any such; the file under
/// way, if it's one of them, stops.
export fn cq_download_stop(lib: *Library, key: [*:0]const u8) c_int {
    return status(lib, downloadStop, .{std.mem.span(key)});
}

fn downloadStop(lib: *Library, arena: std.mem.Allocator, key: []const u8) !void {
    const stopped = try keep.stop(try lib.db(), arena, key);
    if (lib.fetcher) |f| {
        for (stopped) |item| try f.unwant(item);
        f.recheck();
    }
}

/// Any thread: stops reconciling under way (`cq_reconcile`), the file
/// coming at its next mebibyte (kept, to resume) and none after, as before
/// leaving the library; the next `cq_reconcile` runs afresh.
export fn cq_reconcile_stop(lib: *Library) void {
    const f = long.fetcher(lib) orelse return;
    defer long.releaseFetcher(lib);
    f.stop();
}

/// Chooses which of a series' episodes download, as it's watched: the
/// next N after where this person is (`CQ_DOWNLOAD_NEXT`), the watched ones
/// going once another source holds them alike, or all of them
/// (`CQ_DOWNLOAD_ALL`), kept however they're watched; the next 0, none.
export fn cq_download_next(lib: *Library, title_key: [*:0]const u8, choice: c.cq_download_choice) c_int {
    return status(lib, downloadNext, .{ std.mem.span(title_key), choice });
}

fn downloadNext(lib: *Library, arena: std.mem.Allocator, title_key: []const u8, choice: c.cq_download_choice) !void {
    const chosen: ?keep.Choice = switch (try capi.cresult.enumFrom(ChoiceKind, std.math.cast(c_int, choice.kind) orelse return error.InvalidArgument)) {
        .own => return error.InvalidArgument,
        .all => .all,
        .next => if (choice.count == 0) null else .{ .next = @min(choice.count, keep.Choice.most) },
    };
    try keep.nexts.set(try lib.db(), arena, title_key, chosen);
    if (lib.fetcher) |f| f.recheck();
}

/// Sets this device's own download settings (see `keep.Prefs`).
export fn cq_download_prefer(lib: *Library, prefs: c.cq_download_prefs) c_int {
    return status(lib, downloadPrefer, .{prefs});
}

const QualityRule = enum(c_int) { commonest = c.CQ_QUALITY_COMMONEST, smaller = c.CQ_QUALITY_SMALLER, playing = c.CQ_QUALITY_PLAYING };

fn downloadPrefer(lib: *Library, arena: std.mem.Allocator, prefs: c.cq_download_prefs) !void {
    const quality: keep.Quality = switch (try capi.cresult.enumFrom(QualityRule, std.math.cast(c_int, prefs.quality) orelse return error.InvalidArgument)) {
        .commonest => .commonest,
        .smaller => .{ .smaller = prefs.lines },
        .playing => .{ .playing = prefs.lines },
    };
    try (keep.Prefs{ .quality = quality, .delete_watched = prefs.delete_watched }).save(try lib.db(), arena);
    if (lib.fetcher) |f| f.recheck();
}

/// What a download size is of (`cq_download_kind`): `key`'s own files, or
/// a series' choice of episodes (see `keep.Choice`).
const ChoiceKind = enum(c_int) { own = c.CQ_DOWNLOAD_OWN, next = c.CQ_DOWNLOAD_NEXT, all = c.CQ_DOWNLOAD_ALL };

/// What downloading would come to, one per choice of `count`, in order:
/// `size` (bytes, of all its files), and `needed` (of those, what isn't
/// here yet). A choice is a series' (`key` its title's), or `key`'s own
/// files (a title's, season's, or item's) in `quality` (null: the one most
/// have).
export fn cq_download_sizes(lib: *Library, key: [*:0]const u8, choices: ?[*]const c.cq_download_choice, count: usize, quality: ?[*:0]const u8) ?*const c.cq_sizes {
    return capi.made(c.cq_sizes, lib, downloadSizes, .{ std.mem.span(key), choices, count, span(quality) });
}

fn downloadSizes(lib: *Library, arena: std.mem.Allocator, out: *c.cq_sizes, key: []const u8, choices: ?[*]const c.cq_download_choice, count: usize, quality: ?[]const u8) !void {
    const given: []const c.cq_download_choice = if (count == 0) &.{} else if (choices) |p| p[0..count] else return error.InvalidArgument;
    const measures = try arena.alloc(keep.Measure, given.len);
    for (given, measures) |g, *m| m.* = try measureOf(g, quality);
    const sizes = try keep.sizesOf(try lib.db(), arena, key, measures);
    const items = try arena.alloc(c.cq_download_size, sizes.len);
    for (sizes, items) |s, *o| o.* = .{ .size = s.size, .needed = s.needed };
    out.* = .{ .items = items.ptr, .count = items.len };
}

/// What a C choice measures: the key's own files, in `quality`, or a
/// series' choice.
fn measureOf(g: c.cq_download_choice, quality: ?[]const u8) !keep.Measure {
    return switch (try capi.cresult.enumFrom(ChoiceKind, std.math.cast(c_int, g.kind) orelse return error.InvalidArgument)) {
        .own => .{ .files = quality },
        .all => .{ .choice = .all },
        // As `Choice.parse` reads a count.
        .next => if (g.count == 0) error.InvalidArgument else .{ .choice = .{ .next = @min(g.count, keep.Choice.most) } },
    };
}

/// A series' choice as C has it.
fn choiceFor(choice: keep.Choice) c.cq_download_choice {
    return switch (choice) {
        .all => .{ .kind = c.CQ_DOWNLOAD_ALL, .count = 0 },
        .next => |n| .{ .kind = c.CQ_DOWNLOAD_NEXT, .count = n },
    };
}

/// This device's downloads (see `keep.Report`). Any thread, on a
/// connection of its own, as the apps read it each second while
/// reconciling, off the main thread (it plans the Downloaded shelf).
export fn cq_downloads(lib: *Library) ?*const c.cq_downloads_report {
    return capi.made(c.cq_downloads_report, lib, downloads, .{});
}

fn downloads(lib: *Library, arena: std.mem.Allocator, out: *c.cq_downloads_report) !void {
    const z = capi.z;
    const db = try connection(lib, arena);
    defer release(lib, db);
    // Counted, so closing can't free it as it's read.
    const fetcher = long.fetcher(lib);
    defer if (fetcher != null) long.releaseFetcher(lib);
    const r = try keep.report(lib.io(), db, arena, .{
        .running = lib.reconciling.load(.acquire),
        .done_mb = if (fetcher) |f| f.done_mb.load(.monotonic) else 0,
        .total_mb = if (fetcher) |f| f.total_mb.load(.monotonic) else 0,
        .no_room = lib.no_room.load(.monotonic),
        .fetching = if (fetcher) |f| &f.fetching else null,
    });
    const held = try arena.alloc(c.cq_held, r.held.len);
    for (r.held, held) |h, *o| o.* = .{ .item = try z(arena, h.item), .quality = try z(arena, h.quality), .size = h.size, .only = h.only };
    const wanted = try arena.alloc(c.cq_wanted, r.wanted.len);
    for (r.wanted, wanted) |w, *o| o.* = .{ .key = try z(arena, w.item), .quality = try z(arena, w.variant) };
    const next = try arena.alloc(c.cq_next, r.next.len);
    for (r.next, next) |n, *o| o.* = .{ .title = try z(arena, n.group), .choice = choiceFor(n.choice) };
    const files = try arena.alloc(c.cq_download_file, r.files.len);
    for (r.files, files) |f, *o| {
        // Its item and quality, from its copy's key, as video files it.
        const copy = @import("../video/titles.zig").copyOf(f.key);
        o.* = .{ .item = try z(arena, if (copy) |x| x.item else f.key), .path = try z(arena, f.path), .quality = try z(arena, if (copy) |x| x.quality else ""), .size = f.size };
    }
    const fetching: ?*c.cq_fetching = if (r.fetching) |f| blk: {
        const p = try arena.create(c.cq_fetching);
        p.* = .{ .item = try z(arena, f.item), .size = f.size, .done = f.done };
        break :blk p;
    } else null;
    const shelf = try arena.alloc(c.cq_shelf_tile, r.shelf.len);
    for (r.shelf, shelf) |t, *o| o.* = .{ .id = try z(arena, t.id), .state = shelfStateFor(t.state), .size = t.size, .here = t.here };
    out.* = .{
        .dir = if (r.dir) |d| try z(arena, d) else null,
        .source = if (r.source) |d| try z(arena, d) else null,
        .held = held.ptr,
        .held_count = held.len,
        .wanted = wanted.ptr,
        .wanted_count = wanted.len,
        .next = next.ptr,
        .next_count = next.len,
        .ahead = try capi.cresult.strings(capi.c.cq_strings, arena, r.ahead),
        .free = if (r.free) |f| @intCast(f) else -1,
        .floor = r.floor,
        .running = r.running,
        .done_mb = r.done_mb,
        .total_mb = r.total_mb,
        .no_room = r.no_room,
        .fetching = fetching,
        .files = files.ptr,
        .file_count = files.len,
        .shelf = shelf.ptr,
        .shelf_count = shelf.len,
        .kept_watched = try capi.cresult.strings(capi.c.cq_strings, arena, r.kept_watched),
    };
}

/// A shelf tile's state as C has it.
fn shelfStateFor(state: keep.ShelfState) c.cq_shelf_state {
    return switch (state) {
        .held => c.CQ_SHELF_HELD,
        .coming => c.CQ_SHELF_COMING,
    };
}

/// Long, on a connection of its own: brings this device's downloads in line
/// with what it keeps (see download.zig), fetching, recording, and deleting
/// as it goes; if one runs already, asks it to run again and returns at
/// once, busy. Returns files fetched, kept, deleted, failed (and the last
/// failure's name, item, and path), left to keep the floor free, and
/// waiting while downloads are held.
export fn cq_reconcile(lib: *Library) ?*const c.cq_reconciled {
    return capi.made(c.cq_reconciled, lib, reconcile, .{});
}

/// Holds downloads back, as while a stream plays, which they'd slow: none
/// begins, though one under way finishes. Any thread.
export fn cq_downloads_hold(lib: *Library) void {
    lib.hold.store(true, .seq_cst);
    applyHold(lib);
}

/// Lets downloads held back go; then `cq_reconcile` fetches what waited.
/// Any thread.
export fn cq_downloads_resume(lib: *Library) void {
    lib.hold.store(false, .seq_cst);
    applyHold(lib);
}

/// The fetcher held as `lib.hold` says, if it's open; one opening applies
/// it itself.
fn applyHold(lib: *Library) void {
    const f = long.fetcher(lib) orelse return;
    defer long.releaseFetcher(lib);
    f.hold(lib.hold.load(.seq_cst));
}

fn reconcile(lib: *Library, arena: std.mem.Allocator, result: *c.cq_reconciled) !void {
    result.* = std.mem.zeroes(c.cq_reconciled);
    // Counted before it's read, so closing can't free it as it runs.
    const f = long.fetcher(lib) orelse return error.NoLibrary;
    defer long.releaseFetcher(lib);
    lib.reconcile_again.store(true, .release);
    if (lib.reconciling.swap(true, .acq_rel)) {
        result.busy = true;
        return;
    }
    errdefer lib.reconciling.store(false, .release);
    f.start();
    // Planned on a connection of the library's own, the fetcher fetching
    // on its own.
    const r = try connection(lib, arena);
    defer release(lib, r);
    const out = result;
    while (true) {
        // Again while asked again (a download wanted meanwhile, or what's
        // kept changing as it ran), unless stopped.
        while (!f.fetching.stopped() and lib.reconcile_again.swap(false, .acq_rel)) {
            const planned_at = f.mark();
            const done = try f.run(arena, try keep.planNow(r, arena), planned_at, &lib.writer);
            if (done.replan) lib.reconcile_again.store(true, .release);
            out.fetched += done.fetched;
            out.kept = done.kept;
            out.deleted += done.deleted;
            out.failed = done.failed;
            out.no_room = done.no_room;
            out.away = done.away;
            out.away_source = if (done.away_source) |s| try capi.z(arena, s) else null;
            lib.no_room.store(@intCast(@min(done.no_room, std.math.maxInt(u32))), .monotonic);
            out.held = done.held;
            out.@"error" = if (done.failure) |e| @errorName(e) else null;
            // Which file: its item, as video files its copy, and its path
            // in the folder (for PathTaken, the file in the way).
            const failed_copy = if (done.failed_key) |k| @import("../video/titles.zig").copyOf(k) else null;
            out.failed_item = if (done.failed_key) |k| try capi.z(arena, if (failed_copy) |x| x.item else k) else null;
            out.failed_path = if (done.failed_path) |p| try capi.z(arena, p) else null;
        }
        lib.reconciling.store(false, .release);
        // A caller may have asked after the last check and found us still
        // running, so returned busy: take its request up, unless another has.
        if (!lib.reconcile_again.load(.acquire)) break;
        if (lib.reconciling.swap(true, .acq_rel)) break;
    }
}
