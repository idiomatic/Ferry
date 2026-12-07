//! This person's progress in a book: its place, Ferry's progress
//! (`<position>\t<duration>`, in ms), and `finished` ("1"), set as its
//! last 30 seconds are reached or by hand, kept as its place moves on, and
//! emptied with its place by marking it unfinished. A place in the first
//! 10 seconds isn't kept, as Cinematheque's isn't.

const std = @import("std");
const ferry = @import("ferry");
const Collection = ferry.api.Collection;

/// The end a place within finishes a book.
pub const finishing_ms = 30_000;

/// Places before this aren't kept: the book plays from its beginning.
pub const kept_after_ms = 10_000;

const finished_field = "finished";

pub const Place = struct {
    /// Its place, in ms; null if none.
    ms: ?u64 = null,
    /// When its place was written (wall ms), as it was last played; 0 if
    /// never.
    written_ms: i64 = 0,
    finished: bool = false,
};

/// This person's place in `key`, and whether they've finished it: marked
/// so, or a place in its last 30 seconds (as written before `finished`
/// was).
pub fn of(db: *Collection, arena: std.mem.Allocator, key: []const u8) !Place {
    var out: Place = .{};
    const p = try db.progress(arena, key);
    if (p.place != null and p.place.?.len > 0) {
        const place = p.place.?;
        const tab = std.mem.indexOfScalar(u8, place, '\t') orelse place.len;
        out.ms = std.fmt.parseInt(u64, place[0..tab], 10) catch null;
        out.written_ms = p.written_ms;
        const duration = if (tab < place.len) std.fmt.parseInt(u64, place[tab + 1 ..], 10) catch 0 else 0;
        if (out.ms) |ms| out.finished = atEnd(ms, duration);
    }
    for (try db.getPrivateFields(arena, key)) |f| {
        if (std.mem.eql(u8, f.name, finished_field) and std.mem.eql(u8, f.value, "1")) out.finished = true;
    }
    return out;
}

/// Records this person's place in `key`, as of its variant's length:
/// finished, too, once it's in the last 30 seconds. A place in the first
/// 10 seconds isn't kept, emptying any earlier one (but not `finished`),
/// so the book plays from its beginning.
pub fn set(db: *Collection, key: []const u8, position_ms: u64, duration_ms: u64) !void {
    if (position_ms < kept_after_ms) return db.clearProgress(key);
    var buf: [48]u8 = undefined;
    const place = std.fmt.bufPrint(&buf, "{d}\t{d}", .{ position_ms, duration_ms }) catch unreachable;
    try db.setProgress(key, place);
    if (atEnd(position_ms, duration_ms)) try db.setPrivateField(key, finished_field, "1");
}

/// Marks `key` finished, by hand, its place kept.
pub fn markFinished(db: *Collection, key: []const u8) !void {
    try db.setPrivateField(key, finished_field, "1");
}

/// Marks `key` unfinished, forgetting its place too, so it plays from the
/// beginning.
pub fn markUnfinished(db: *Collection, key: []const u8) !void {
    try db.clearProgress(key);
    try db.clearPrivateField(key, finished_field);
}

fn atEnd(position_ms: u64, duration_ms: u64) bool {
    return duration_ms > 0 and position_ms +| finishing_ms >= duration_ms;
}

test "finished in the last 30 seconds or by hand; unfinished forgets the place; none kept in the first 10 seconds" {
    const app = @import("../app/app.zig");
    var threaded: std.Io.Threaded = .init(std.testing.allocator, .{});
    defer threaded.deinit();
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const suite = try ferry.api.Suite.open(std.testing.allocator, threaded.io(), app.ferry_app, try std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}", .{tmp.sub_path}), null, null);
    defer suite.close();
    const db = try Collection.open(suite, try suite.createLibrary(arena, "Home"));
    defer db.close();
    const book = "a/andy-weir/the-martian";

    try std.testing.expectEqual(Place{}, try of(db, arena, book));
    try set(db, book, 60_000, 100_000);
    try std.testing.expect(!(try of(db, arena, book)).finished);
    try std.testing.expectEqual(@as(?u64, 60_000), (try of(db, arena, book)).ms);

    // By hand: finished, its place kept, and kept as it moves on.
    try markFinished(db, book);
    try std.testing.expect((try of(db, arena, book)).finished);
    try std.testing.expectEqual(@as(?u64, 60_000), (try of(db, arena, book)).ms);
    try set(db, book, 61_000, 100_000);
    try std.testing.expect((try of(db, arena, book)).finished);

    // Unfinished: from the beginning.
    try markUnfinished(db, book);
    try std.testing.expectEqual(Place{}, try of(db, arena, book));

    // The first 10 seconds: no place, an earlier one emptied, the mark
    // kept.
    try set(db, book, 60_000, 100_000);
    try set(db, book, 9_999, 100_000);
    try std.testing.expectEqual(@as(?u64, null), (try of(db, arena, book)).ms);
    try set(db, book, 10_000, 100_000);
    try std.testing.expectEqual(@as(?u64, 10_000), (try of(db, arena, book)).ms);
    try markFinished(db, book);
    try set(db, book, 0, 100_000);
    try std.testing.expectEqual(@as(?u64, null), (try of(db, arena, book)).ms);
    try std.testing.expect((try of(db, arena, book)).finished);
    try markUnfinished(db, book);

    // The last 30 seconds.
    try set(db, book, 70_000, 100_000);
    try std.testing.expect((try of(db, arena, book)).finished);
    try std.testing.expect(atEnd(std.math.maxInt(u64), std.math.maxInt(u64)));
    try std.testing.expect(!atEnd(5, 0));
}
