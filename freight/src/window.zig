//! A file read through a window, by ranges: each read fetches at least a
//! chunk, so headers near each other cost one request, and what's skipped
//! (a cover, the media) costs none. Fetched by HTTP range requests (a
//! copy's, through `reach`), from a local file, or from memory (tests), for
//! a format's reader (`mp4`, an app's own) to walk.

const std = @import("std");
const Io = std.Io;
const deadline = @import("ferry").net.deadline;
const reach = @import("reach.zig");

/// The least fetched at once.
pub const chunk = 64 << 10;

/// The most one read may ask for (an item's text, a tag's frame).
pub const max_read = 1 << 20;

/// The most fetched of a file, in all: what a file's reader needs of it is
/// a few hundred kilobytes, and a file that asks more is no real one.
pub const max_fetched = 16 << 20;

/// What a fetch got: its bytes, and the file's whole size where it says.
pub const Fetched = struct { bytes: []const u8, size: ?u64 };

/// How a file's bytes are fetched: `length` of them at `offset`, fewer only
/// at its end, in `arena`.
pub const Fetcher = struct {
    ctx: *anyopaque,
    fetch: *const fn (ctx: *anyopaque, arena: std.mem.Allocator, offset: u64, length: u64) anyerror!Fetched,
};

pub const Window = struct {
    /// Holds what's fetched until the caller frees it: `max_fetched` at
    /// most, so a reader's slices stay good.
    arena: std.mem.Allocator,
    fetcher: Fetcher,
    /// The file's size.
    size: u64,
    start: u64 = 0,
    buf: []const u8 = &.{},
    requests: u32 = 0,
    fetched: u64 = 0,

    /// A window on a file of `size`, else (null) of the size its first
    /// fetch (its first chunk, kept) says, a server not saying it refused
    /// (`NoRanges`).
    pub fn open(arena: std.mem.Allocator, fetcher: Fetcher, size: ?u64) !Window {
        if (size) |s| return .{ .arena = arena, .fetcher = fetcher, .size = s };
        var w: Window = .{ .arena = arena, .fetcher = fetcher, .size = chunk };
        const got = try w.fetch(0, chunk);
        w.size = got.size orelse return error.NoRanges;
        if (got.bytes.len > w.size) return error.Malformed;
        return w;
    }

    /// `length` bytes at `offset`, from the window, else fetched; good
    /// while the window's arena is.
    pub fn bytes(w: *Window, offset: u64, length: u64) ![]const u8 {
        if (length > max_read) return error.Malformed;
        if (offset > w.size or length > w.size - offset) return error.Truncated;
        if (offset >= w.start and length <= w.buf.len and offset - w.start <= w.buf.len - length)
            return w.buf[@intCast(offset - w.start)..][0..@intCast(length)];
        const got = try w.fetch(offset, @min(@max(length, chunk), w.size - offset));
        if (got.bytes.len < length) return error.Truncated;
        return got.bytes[0..@intCast(length)];
    }

    pub fn int(w: *Window, comptime T: type, offset: u64) !T {
        return std.mem.readInt(T, (try w.bytes(offset, @sizeOf(T)))[0..@sizeOf(T)], .big);
    }

    fn fetch(w: *Window, offset: u64, n: u64) !Fetched {
        if (n > max_fetched - w.fetched) return error.Malformed;
        w.fetched += n;
        w.requests += 1;
        const got = try w.fetcher.fetch(w.fetcher.ctx, w.arena, offset, n);
        if (got.bytes.len > n) return error.Malformed;
        w.buf = got.bytes;
        w.start = offset;
        return got;
    }
};

/// The longest one range request of a copy's takes: a server can be slow
/// to answer, but not that slow.
pub const request_ms: i64 = 60 * 1000;

/// The longest a copy's file is read for, its requests together, from its
/// first: a reader needs a few, so a server answering each just within
/// `request_ms` (up to `max_fetched`'s 256) holds it minutes, not hours.
/// Past it, `Timeout`, a network failure, so the file's read next time.
pub const read_ms: i64 = 2 * 60 * 1000;

/// A copy at a URL, fetched by range requests within its scope (`reach`),
/// each within `request_ms`, all within `budget_ms`; one ignoring ranges
/// refused (`NoRanges`), rather than downloading the file. One a file.
pub const Http = struct {
    client: *std.http.Client,
    scope: reach.Scope,
    uri: std.Uri,
    /// The whole read's time (`read_ms`; less in tests).
    budget_ms: i64 = read_ms,
    /// When its first request began.
    began: ?Io.Timestamp = null,

    pub fn fetcher(h: *Http) Fetcher {
        return .{ .ctx = h, .fetch = fetch };
    }

    fn fetch(ctx: *anyopaque, arena: std.mem.Allocator, offset: u64, length: u64) anyerror!Fetched {
        const h: *Http = @ptrCast(@alignCast(ctx));
        const io = h.client.io;
        const now = Io.Timestamp.now(io, .awake);
        const began = h.began orelse now;
        h.began = began;
        const left = h.budget_ms - began.durationTo(now).toMilliseconds();
        if (left <= 0) return error.Timeout;
        return deadline.within(io, @min(request_ms, left), fetchNow, .{ h, arena, offset, length });
    }

    fn fetchNow(h: *Http, arena: std.mem.Allocator, offset: u64, length: u64) !Fetched {
        const got = try reach.getRange(arena, h.client, h.scope, h.uri, offset, length, .{ .partial = max_read, .whole = 0 });
        if (got.status != .partial_content) return statusError(got.status);
        return .{ .bytes = got.body, .size = got.size };
    }
};

/// Why a response other than partial content is no use: a server that is
/// busy or waking (5xx, 408, 429) may answer next time, so it isn't a
/// verdict on the file; anything else (a whole body, 404, 416) is.
pub fn statusError(status: std.http.Status) error{ NoRanges, ServerUnavailable } {
    return switch (status.class()) {
        .server_error => error.ServerUnavailable,
        else => if (status == .request_timeout or status == .too_many_requests) error.ServerUnavailable else error.NoRanges,
    };
}

/// A local file.
pub const Local = struct {
    io: Io,
    file: Io.File,

    pub fn fetcher(l: *Local) Fetcher {
        return .{ .ctx = l, .fetch = fetch };
    }

    fn fetch(ctx: *anyopaque, arena: std.mem.Allocator, offset: u64, length: u64) anyerror!Fetched {
        const l: *Local = @ptrCast(@alignCast(ctx));
        const buf = try arena.alloc(u8, @intCast(length));
        const n = try l.file.readPositionalAll(l.io, buf, offset);
        return .{ .bytes = buf[0..n], .size = (try l.file.stat(l.io)).size };
    }
};

/// A file in memory, for tests.
pub const Memory = struct {
    data: []const u8,

    pub fn fetcher(m: *Memory) Fetcher {
        return .{ .ctx = m, .fetch = fetch };
    }

    fn fetch(ctx: *anyopaque, _: std.mem.Allocator, offset: u64, length: u64) anyerror!Fetched {
        const m: *Memory = @ptrCast(@alignCast(ctx));
        if (offset >= m.data.len) return error.Truncated;
        return .{ .bytes = m.data[@intCast(offset)..@intCast(@min(m.data.len, offset +| length))], .size = m.data.len };
    }

    pub fn window(m: *Memory, arena: std.mem.Allocator) Window {
        return .{ .arena = arena, .fetcher = m.fetcher(), .size = m.data.len };
    }
};

test "near reads share a fetch" {
    var data: [200_000]u8 = undefined;
    for (&data, 0..) |*b, i| b.* = @truncate(i);
    var m: Memory = .{ .data = &data };
    var w = m.window(std.testing.allocator);
    _ = try w.bytes(0, 8);
    _ = try w.bytes(1000, 8);
    try std.testing.expectEqual(@as(u32, 1), w.requests);
    _ = try w.bytes(150_000, 8);
    try std.testing.expectEqual(@as(u32, 2), w.requests);
    try std.testing.expectError(error.Truncated, w.bytes(199_999, 8));
    try std.testing.expectError(error.Truncated, w.bytes(std.math.maxInt(u64), 8));
    try std.testing.expectError(error.Malformed, w.bytes(0, max_read + 1));
}

test "a window opened without a size learns it from its first fetch" {
    var data: [100]u8 = @splat(7);
    var m: Memory = .{ .data = &data };
    var w = try Window.open(std.testing.allocator, m.fetcher(), null);
    try std.testing.expectEqual(@as(u64, 100), w.size);
    _ = try w.bytes(90, 10);
    try std.testing.expectEqual(@as(u32, 1), w.requests);
}

test "a copy's read ends once its budget's spent, however each request keeps within its own" {
    const io = std.testing.io;
    const gpa = std.testing.allocator;
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    // Each answer under `/slow/` 150 ms late, well within a request's time.
    const Slow = struct {
        fn answer(_: ?*anyopaque, i: Io, _: std.mem.Allocator, request: *std.http.Server.Request, _: Io.net.IpAddress) anyerror!bool {
            if (std.mem.startsWith(u8, request.head.target, "/slow/")) try i.sleep(.fromMilliseconds(150), .awake);
            return false;
        }
    };
    const testkit = @import("testkit.zig");
    const served = try testkit.Served.startWith(arena, "", .{ .context = null, .function = Slow.answer });
    defer served.stop();
    const data = try arena.alloc(u8, 1 << 20);
    @memset(data, 7);
    try served.tmp.dir.createDirPath(io, "slow");
    try served.tmp.dir.writeFile(io, .{ .sub_path = "slow/hal.bin", .data = data });
    var h: Http = .{ .client = &served.client, .scope = .any, .uri = try std.Uri.parse(try std.fmt.allocPrint(arena, "{s}slow/hal.bin", .{served.url})), .budget_ms = 400 };
    var w: Window = .{ .arena = arena, .fetcher = h.fetcher(), .size = data.len };
    const began = Io.Timestamp.now(io, .awake);
    _ = try w.bytes(0, 8);
    var at: u64 = 0;
    const failed = while (at < data.len) : (at += 2 * chunk) {
        _ = w.bytes(at, 8) catch |err| break err;
    } else return error.NeverTimedOut;
    try std.testing.expectEqual(error.Timeout, failed);
    try std.testing.expect(w.requests >= 2 and w.requests <= 4);
    try std.testing.expect(began.durationTo(Io.Timestamp.now(io, .awake)).toMilliseconds() < 1000);
}

test "no more than max_fetched is fetched of a file" {
    const gpa = std.testing.allocator;
    const data = try gpa.alloc(u8, max_fetched + 2 * max_read);
    defer gpa.free(data);
    var m: Memory = .{ .data = data };
    var w = m.window(gpa);
    var at: u64 = 0;
    while (at + max_read <= max_fetched) : (at += max_read) _ = try w.bytes(at, max_read);
    try std.testing.expectEqual(@as(u64, max_fetched), w.fetched);
    try std.testing.expectError(error.Malformed, w.bytes(at, 1));
}
