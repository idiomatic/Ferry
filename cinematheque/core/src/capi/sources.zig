//! The C interface (see ../capi.zig): sources.

const std = @import("std");
const capi = @import("../capi.zig");
const views = @import("../views/views.zig");
const race = @import("freight").race;
const long = @import("long.zig");
const gpa = capi.gpa;
const Library = capi.Library;

/// Long (up to `race.timeout_ms`), on any thread: copy racing. Takes an
/// item's copies' URLs, `count` of them, in the order a player would try
/// them, and returns them in the order to try: those whose servers answer,
/// at once and briefly, first; a server that didn't lately, last (see
/// race.zig).
export fn cq_race(lib: *Library, urls: ?[*]const ?[*:0]const u8, count: usize) ?*const capi.c.cq_strings {
    return capi.made(capi.c.cq_strings, lib, raceCopies, .{ urls, count });
}

fn raceCopies(lib: *Library, arena: std.mem.Allocator, out: *capi.c.cq_strings, urls: ?[*]const ?[*:0]const u8, count: usize) !void {
    // The sources, on a connection of its own, as any thread races.
    const r = try long.connection(lib, arena);
    defer long.release(lib, r);
    const reach = try @import("freight").reach.Reach.load(@import("../app/app.zig").freight(r), arena);
    out.* = try capi.cresult.strings(capi.c.cq_strings, arena, try race.order(lib.io(), gpa, arena, &lib.racing, reach, try capi.cresult.spans(arena, urls, count), lib.now()));
}

/// Long: looks up the names of the servers of `urls` (`count` of them, such
/// as the sources'), so copy racing's first race finds them answered. Any
/// thread.
export fn cq_race_warm(lib: *Library, urls: ?[*]const ?[*:0]const u8, count: usize) void {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    race.warm(lib.io(), arena, capi.cresult.spans(arena, urls, count) catch return) catch {};
}

/// Notes that a copy didn't load, so its server is raced last for a while.
/// Any thread.
export fn cq_race_lost(lib: *Library, url: [*:0]const u8) void {
    lib.racing.lost(lib.io(), gpa, std.mem.span(url), lib.now()) catch {};
}

/// Notes that this device finished a refresh (synced, then crawled) now,
/// kept on this device alone, for `cq_refreshed`.
export fn cq_note_refreshed(lib: *Library) c_int {
    return capi.status(lib, noteRefreshed, .{});
}

fn noteRefreshed(lib: *Library, _: std.mem.Allocator) !void {
    try video.noteRefreshed(try lib.db());
}

/// When this device last finished a refresh, in wall-clock milliseconds;
/// -1 if it hasn't (or on failure, `ferry_error` saying why).
export fn cq_refreshed(lib: *Library) c_longlong {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const at = video.refreshedAt(lib.db() catch |e| return failed(e), arena_state.allocator()) catch |e| return failed(e);
    return if (at) |ms| @intCast(ms) else -1;
}

fn failed(e: anyerror) c_longlong {
    capi.fail(e);
    return -1;
}

const video = @import("../video/video.zig");
