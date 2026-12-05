//! What tests share: Ferry's (a replica in memory, the sample strings),
//! and a temporary folder served over HTTP. Only tests import it.

const std = @import("std");
const ferry = @import("ferry");
const folders = @import("folders.zig");

pub const replica = ferry.testkit.replica;
pub const strings = ferry.testkit.strings;
pub const seeds = ferry.testkit.seeds;

/// A temporary folder, its `sub` folder served (or all of it, if empty)
/// and a client to fetch with: as a device's own are, any directory's
/// `INDEX` made as it's asked for (`start`), or as a server without one
/// (Caddy's, nginx's), its crawls reading listings (`startWithoutIndex`).
pub const Served = struct {
    tmp: std.testing.TmpDir,
    /// The folder's path.
    root: []const u8,
    mount: [1]folders.Mount,
    folders: folders.Folders,
    handlers: [2]ferry.net.serve.Handler,
    chain: ferry.net.serve.Chain,
    server: ferry.net.host.Host,
    client: std.http.Client,
    /// Where it's served, ending in `/`.
    url: []const u8,

    /// Starts serving; the arena holds it, so it's stopped before the
    /// arena goes.
    pub fn start(arena: std.mem.Allocator, sub: []const u8) !*Served {
        return open(arena, sub, null);
    }

    pub fn startWithoutIndex(arena: std.mem.Allocator, sub: []const u8) !*Served {
        return open(arena, sub, .{ .context = null, .function = refuseIndex });
    }

    /// As `start`, `before` answering each request first (a server that
    /// stalls, say), the folder what it leaves.
    pub fn startWith(arena: std.mem.Allocator, sub: []const u8, before: ferry.net.serve.Handler) !*Served {
        return open(arena, sub, before);
    }

    /// Serves its folder, `before`, if given, answering first.
    fn open(arena: std.mem.Allocator, sub: []const u8, before: ?ferry.net.serve.Handler) !*Served {
        const io = std.testing.io;
        const gpa = std.testing.allocator;
        const s = try arena.create(Served);
        s.tmp = std.testing.tmpDir(.{});
        errdefer s.tmp.cleanup();
        s.root = try std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}", .{s.tmp.sub_path});
        if (sub.len > 0) try s.tmp.dir.createDirPath(io, sub);
        s.mount = .{.{ .path = if (sub.len > 0) try std.fmt.allocPrint(arena, "{s}/{s}", .{ s.root, sub }) else s.root }};
        s.folders = try .init(io, gpa, &s.mount, .{});
        errdefer s.folders.deinit();
        s.handlers = .{ before orelse s.folders.handler(), s.folders.handler() };
        s.chain = .{ .handlers = if (before != null) &s.handlers else s.handlers[1..] };
        s.server = .{ .io = io, .gpa = gpa, .options = .{ .port = 0, .answers = .{ .http = .{ .handler = s.chain.handler() } } } };
        try s.server.start();
        s.client = .{ .allocator = gpa, .io = io };
        s.url = try std.fmt.allocPrint(arena, "http://127.0.0.1:{d}/", .{s.server.port});
        return s;
    }

    pub fn stop(s: *Served) void {
        s.client.deinit();
        s.server.stop();
        s.folders.deinit();
        s.tmp.cleanup();
    }
};

/// Answers a request for an `INDEX` as a server without one does (404).
fn refuseIndex(_: ?*anyopaque, _: std.Io, _: std.mem.Allocator, request: *std.http.Server.Request, _: std.Io.net.IpAddress) anyerror!bool {
    const target = request.head.target;
    const path = target[0 .. std.mem.indexOfScalar(u8, target, '?') orelse target.len];
    if (!std.mem.endsWith(u8, path, "/INDEX")) return false;
    try request.respond("not found\n", .{ .status = .not_found });
    return true;
}
