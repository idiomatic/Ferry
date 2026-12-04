//! The C interface (see ../capi.zig): long operations, each on a connection of its own.

const std = @import("std");
const Db = @import("ferry").api.Collection;
const Io = std.Io;
const capi = @import("../capi.zig");
const sources_ = @import("freight").sources;
const art = @import("../art/art.zig");
/// Freight over a collection, as Cinematheque gives it.
const freightOf = @import("../app/app.zig").freight;
const gpa = capi.gpa;
const Library = capi.Library;
const status = capi.status;
const c = capi.c;

/// A connection of its own, on any thread, once there's a library: counted
/// first, so closing or leaving (which then refuses) can't take the library
/// away between the check and the opening.
pub fn connection(lib: *Library, arena: std.mem.Allocator) !*Db {
    _ = arena;
    try counted(lib);
    errdefer uncount(lib);
    return Db.open(lib.suite orelse return error.NoLibrary, &lib.library);
}

/// Closes a connection `connection` opened.
pub fn release(lib: *Library, db: *Db) void {
    db.close();
    uncount(lib);
}

/// The fetcher, counted as a connection so closing can't free it until
/// `releaseFetcher`; null, uncounted, with no library or while closing.
pub fn fetcher(lib: *Library) ?*@import("freight").api.Fetcher {
    counted(lib) catch return null;
    if (lib.fetcher) |f| return f;
    uncount(lib);
    return null;
}

pub fn releaseFetcher(lib: *Library) void {
    uncount(lib);
}

/// Counts a connection, unless the collection is closing (`Busy`) or
/// there's none (`NoLibrary`); what the library holds is then the opener's
/// to read until `uncount`. Closing sets `leaving` before it reads the count,
/// so one of the two sees the other.
fn counted(lib: *Library) !void {
    _ = lib.connections.fetchAdd(1, .seq_cst);
    errdefer uncount(lib);
    if (lib.leaving.load(.seq_cst)) return error.Busy;
    if (!lib.has_library.load(.seq_cst)) return error.NoLibrary;
}

fn uncount(lib: *Library) void {
    _ = lib.connections.fetchSub(1, .seq_cst);
}

/// Long: crawls every source, committing each as it's crawled, then
/// describes what's new (covers and metadata) with concurrent workers,
/// committing as it goes and taking prioritized titles (`cq_prioritize`)
/// first. Returns each source's crawl: what it found, or why it failed or
/// was skipped, with its times and counts.
export fn cq_crawl(lib: *Library) ?*const c.cq_crawls {
    return capi.made(c.cq_crawls, lib, crawlAll, .{});
}

/// Long: as `cq_crawl`, but listing every directory afresh, reusing none
/// of the last crawl's listings, so files rewritten in place (retagged),
/// whose directories' times don't change, are seen (Refresh Library
/// Fully).
export fn cq_crawl_full(lib: *Library) ?*const c.cq_crawls {
    return capi.made(c.cq_crawls, lib, crawlAllAfresh, .{});
}

/// Long: as `cq_crawl`, for one source (by ID or URL), as a Mac crawls its
/// own folder as it comes or goes (a drive plugged in or unplugged), so
/// its copies are known unavailable at once (one field), or available
/// again, rather than at the next refresh.
export fn cq_crawl_source(lib: *Library, source: [*:0]const u8) ?*const c.cq_crawls {
    return capi.made(c.cq_crawls, lib, crawlOne, .{std.mem.span(source)});
}

fn crawlOne(lib: *Library, arena: std.mem.Allocator, out: *c.cq_crawls, which: []const u8) !void {
    const r = try connection(lib, arena);
    defer release(lib, r);
    out.* = try crawlAndDescribe(lib, arena, r, &.{try sources_.findSource(freightOf(r), arena, which)}, .{});
}

/// Long: as `cq_crawl`, but for a refresh not asked for (at launch, or on
/// a timer), once synced: skips sources a device crawled within the
/// library's interval (Ferry's `freight_set_crawl_interval`), give or take a 24th of it
/// (`skipped` `lately` in their results), whose copies syncing brought; or
/// all of them, if it's Manually (`manual`).
export fn cq_crawl_due(lib: *Library) ?*const c.cq_crawls {
    return capi.made(c.cq_crawls, lib, crawlDue, .{});
}

fn crawlAll(lib: *Library, arena: std.mem.Allocator, out: *c.cq_crawls) !void {
    const r = try connection(lib, arena);
    defer release(lib, r);
    out.* = try crawlAndDescribe(lib, arena, r, try sources_.sources(freightOf(r), arena), .{});
}

fn crawlAllAfresh(lib: *Library, arena: std.mem.Allocator, out: *c.cq_crawls) !void {
    const r = try connection(lib, arena);
    defer release(lib, r);
    out.* = try crawlAndDescribe(lib, arena, r, try sources_.sources(freightOf(r), arena), .{ .listing = .afresh });
}

/// Those no device crawled within the library's interval, unless it's
/// Manually; the rest told as skipped, in their places.
fn crawlDue(lib: *Library, arena: std.mem.Allocator, out: *c.cq_crawls) !void {
    const r = try connection(lib, arena);
    defer release(lib, r);
    out.* = try crawlAndDescribe(lib, arena, r, try sources_.sources(freightOf(r), arena), .{ .due = try sources_.due(r, lib.io(), arena, lib.now()) });
}

/// Crawls `list`'s sources, then describes what's new; a result per source.
fn crawlAndDescribe(lib: *Library, arena: std.mem.Allocator, r: *Db, list: []const sources_.Source, options: art.Options) !c.cq_crawls {
    defer lib.steps.finish();
    var with = options;
    with.writer = &lib.writer;
    with.steps = &lib.steps;
    with.priority = &lib.priority;
    const refreshed = try art.crawlAndDescribe(lib.io(), gpa, r, arena, list, with);
    const out = try arena.alloc(c.cq_crawled, list.len);
    for (refreshed.sources, out) |result, *o| {
        o.* = std.mem.zeroes(c.cq_crawled);
        o.url = try capi.z(arena, result.source.url);
        switch (result.outcome) {
            .skipped => |why| {
                o.outcome = c.CQ_CRAWL_SKIPPED;
                o.skipped = @backingInt(why);
            },
            .failed => |err| {
                o.outcome = c.CQ_CRAWL_FAILED;
                o.@"error" = @errorName(err);
            },
            .declined => |why| {
                o.outcome = c.CQ_CRAWL_DECLINED;
                o.@"error" = @errorName(why);
            },
            .crawled => |s| {
                o.outcome = c.CQ_CRAWL_CRAWLED;
                o.files = s.ingest.files;
                o.titles = s.ingest.titles_added;
                o.crawl_ms = s.crawl_ms;
                o.total_ms = s.total_ms;
                o.requests = s.crawl.requests;
                o.reused = s.crawl.skipped;
                o.changed = s.ingest.copies_added + s.ingest.copies_changed + s.ingest.copies_removed;
            },
        }
    }
    return .{ .items = out.ptr, .count = out.len };
}

comptime {
    // The header's reasons to skip are Freight's, in order.
    for (@typeInfo(sources_.Skip).@"enum".field_names, 0..) |name, i| {
        var upper: [name.len]u8 = undefined;
        _ = std.ascii.upperString(&upper, name);
        if (@field(c, "CQ_SKIP_" ++ upper) != i) @compileError("cq_skip differs from Skip at " ++ name);
    }
}

/// Sets the titles to describe first, `count` title keys (e.g., the tiles
/// on screen); any thread.
export fn cq_prioritize(lib: *Library, title_keys: ?[*]const ?[*:0]const u8, count: usize) c_int {
    return status(lib, prioritize, .{ title_keys, count });
}

fn prioritize(lib: *Library, arena: std.mem.Allocator, title_keys: ?[*]const ?[*:0]const u8, count: usize) !void {
    try lib.priority.set(lib.io(), try capi.cresult.spans(arena, title_keys, count));
}

/// Long: describes every item no describing has read (an episode's title,
/// description, and duration), as a sweep after a refresh, so they're
/// there before they're opened: titles this person has begun first, then
/// the rest; titles on screen (`cq_prioritize`) before all; 4 workers,
/// none beginning while a stream plays (`cq_downloads_hold`), committing as
/// it goes. It runs beside other long operations, its progress apart
/// (`cq_describe_steps`), until done or stopped (`cq_describe_stop`).
/// Returns how many were described and how many failed; one that couldn't
/// be reached is tried at the next sweep.
export fn cq_describe_all(lib: *Library) ?*const c.cq_described {
    return capi.made(c.cq_described, lib, describeAll, .{});
}

fn describeAll(lib: *Library, arena: std.mem.Allocator, out: *c.cq_described) !void {
    const r = try connection(lib, arena);
    defer release(lib, r);
    const jobs = try art.planItems(r, arena);
    var client: std.http.Client = .{ .allocator = gpa, .io = lib.io() };
    defer client.deinit();
    // Cleared as it ends, not as it begins, so a stop asked just before it
    // (as leaving does) isn't lost.
    defer lib.sweep_stop.store(false, .release);
    lib.sweep.start(.episodes, jobs.len);
    defer lib.sweep.finish();
    const s = try art.run(lib.io(), r, arena, &client, jobs, .{ .workers = 4, .priority = &lib.priority, .writer = &lib.writer, .done = &lib.sweep.count.done, .hold = &lib.hold, .stop = &lib.sweep_stop });
    out.* = .{ .described = s.described, .failed = s.failed };
}

/// How far the sweep (`cq_describe_all`) has come, as `cq_steps` tells
/// other long operations (its phase `episodes`, else idle). Any thread.
export fn cq_describe_steps(lib: *Library) capi.c.cq_steps_state {
    return capi.stepsOf(&lib.sweep);
}

/// Stops the sweep under way: no more items begin, and it returns once
/// those under way are described, as before leaving. Any thread.
export fn cq_describe_stop(lib: *Library) void {
    lib.sweep_stop.store(true, .release);
}

/// Long: reads an item's metadata (an episode's title, description, and
/// duration) from its first copy, if an MP4.
export fn cq_describe(lib: *Library, item_key: [*:0]const u8) c_int {
    return status(lib, describeItem, .{std.mem.span(item_key)});
}

fn describeItem(lib: *Library, arena: std.mem.Allocator, item_key: []const u8) !void {
    const r = try connection(lib, arena);
    defer release(lib, r);
    var client: std.http.Client = .{ .allocator = gpa, .io = lib.io() };
    defer client.deinit();
    try art.describeItem(r, arena, &client, &lib.writer, item_key);
}
