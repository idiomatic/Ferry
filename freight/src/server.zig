//! This device's own folders, served as its sources on a port of their own
//! (Ferry's answers syncs), each request answered as the app's policy, else
//! a folder's token, says (access.zig); refused, 403.

const std = @import("std");
const Io = std.Io;
const http = std.http;
const ferry = @import("ferry");
const api = ferry.api;
const folders_ = @import("folders.zig");
const access = @import("access.zig");
pub const Access = access.Access;
pub const Policy = access.Policy;

/// A folder served: the mount it's served at (`downloads`, for
/// `/downloads/`), and the folder.
pub const Folder = folders_.Mount;

pub const Options = struct {
    policy: ?Policy = null,
};

pub const Server = struct {
    gpa: std.mem.Allocator,
    /// The collection it was opened on, recording its folders on network
    /// volumes as they change (`sources.recordNetwork`), on its thread.
    collection: *api.Collection,
    /// Its checks' reads, one request at a time.
    reader: *api.Collection,
    mutex: Io.Mutex = .init,
    policy: ?Policy,
    folders: folders_.Folders,
    host: ferry.net.host.Host,
    /// What a C caller's server keeps beside it, freed by its C interface.
    owned: ?*anyopaque = null,

    /// Long, but returns once listening: serves `folders` on the port it
    /// last served on (this device's own, `port_key`), else any free port,
    /// its requests answered as the app's policy says, else by a folder's
    /// token, and records where, at `host` (this device's, as only the app
    /// knows it: `hal.local`), for the library's devices. On the
    /// collection's thread.
    pub fn open(c: *api.Collection, host: []const u8, folders: []const Folder, options: Options) api.Error!*Server {
        var arena_state: std.heap.ArenaAllocator = .init(c.suite.gpa);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        const last: ?u16 = if (c.getLocal(arena, port_key)) |text| std.fmt.parseInt(u16, text, 10) catch null else |e| switch (e) {
            error.NoSuchKey => null,
            else => return e,
        };
        const s = try openOn(c, last, folders, options);
        errdefer s.close();
        var buf: [8]u8 = undefined;
        const port_text = std.fmt.bufPrint(&buf, "{d}", .{s.port()}) catch unreachable;
        if (last != s.port()) try c.setLocal(port_key, port_text);
        try @import("api.zig").setServedAddress(c, std.fmt.allocPrint(arena, "http://{s}:{s}/", .{ host, port_text }) catch return error.OutOfMemory);
        try recordNetwork(c, folders);
        return s;
    }

    /// Records which of `folders` are on network volumes, for downloads to
    /// skip only those on this device's own disks.
    fn recordNetwork(c: *api.Collection, folders: []const Folder) api.Error!void {
        var arena_state: std.heap.ArenaAllocator = .init(c.suite.gpa);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        const mounts = try arena.alloc([]const u8, folders.len);
        const paths = try arena.alloc([]const u8, folders.len);
        for (folders, mounts, paths) |f, *m, *p| {
            m.* = f.prefix;
            p.* = f.path;
        }
        @import("sources.zig").recordNetwork(c, arena, mounts, paths) catch |e| return @import("api.zig").wrap(e);
    }

    /// This device's own value of the port its folders were last served on.
    pub const port_key = "folders/port";

    fn openOn(c: *api.Collection, at_port: ?u16, folders: []const Folder, options: Options) api.Error!*Server {
        const gpa = c.suite.gpa;
        const s = try gpa.create(Server);
        errdefer gpa.destroy(s);
        s.* = .{ .gpa = gpa, .collection = c, .reader = undefined, .policy = options.policy, .folders = undefined, .host = undefined };
        s.reader = try c.openReader();
        errdefer s.reader.close();
        // Its folders, copied.
        s.folders = folders_.Folders.init(c.suite.io, gpa, folders, .{ .authorize = .{ .context = s, .function = authorize } }) catch return error.OutOfMemory;
        errdefer s.folders.deinit();
        s.host = .{
            .io = c.suite.io,
            .gpa = gpa,
            .options = .{ .host = "::", .port = at_port orelse 0, .fallback = true, .answers = .{ .http = .{ .handler = s.folders.handler() } } },
        };
        s.host.start() catch |e| return @import("api.zig").wrap(e);
        return s;
    }

    pub fn port(s: *const Server) u16 {
        return s.host.port;
    }

    /// Serves `folders` from now on, as they change (one added, moved, or
    /// gone), on the same port: requests under way, a crawl's say, finish.
    pub fn setFolders(s: *Server, folders: []const Folder) api.Error!void {
        s.folders.set(folders) catch return error.OutOfMemory;
        try recordNetwork(s.collection, folders);
    }

    pub fn close(s: *Server) void {
        s.host.stop();
        s.folders.deinit();
        s.reader.close();
        s.gpa.destroy(s);
    }
};

/// Whether `request` may be answered, as the server's policy says, its
/// tokens checked one at a time on its reader.
fn authorize(context: ?*anyopaque, io: Io, gpa: std.mem.Allocator, request: *http.Server.Request, from: Io.net.IpAddress, prefix: []const u8) bool {
    const s: *Server = @ptrCast(@alignCast(context.?));
    s.mutex.lockUncancelable(io);
    defer s.mutex.unlock(io);
    return access.decide(s.policy, s.reader, gpa, request, from, prefix);
}

test "a device's folder answers a copy's URL with its token, and refuses one without" {
    const io = std.testing.io;
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const sources_ = @import("sources.zig");
    const freight_api = @import("api.zig");
    var t = try sources_.Testing.open(arena, io);
    defer t.close();
    const c = t.c;
    const f = t.freight();
    const folder = try std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}/kept", .{t.tmp.sub_path});
    try t.tmp.dir.createDirPath(io, "kept/Hal");
    try t.tmp.dir.writeFile(io, .{ .sub_path = "kept/Hal/03 Daisy.smp", .data = "daisy" });
    _ = try freight_api.setDownloadsFolder(f, arena, folder);
    const s = try Server.open(c, "127.0.0.1", &.{.{ .prefix = freight_api.downloads_prefix, .path = folder }}, .{});
    defer s.close();
    try freight_api.fileDownload(f, .{ .path = "Hal/03 Daisy.smp", .key = "s/hal/03-daisy/hq" });
    const copy = (try freight_api.copies(f, arena, "s/hal/03-daisy"))[0].url;
    try std.testing.expect(std.mem.indexOf(u8, copy, "?" ++ access.token_param ++ "=") != null);

    var client: std.http.Client = .{ .allocator = std.testing.allocator, .io = io };
    defer client.deinit();
    var body: std.Io.Writer.Allocating = .init(arena);
    const answered = try client.fetch(.{ .location = .{ .url = copy }, .response_writer = &body.writer });
    try std.testing.expectEqual(std.http.Status.ok, answered.status);
    try std.testing.expectEqualStrings("daisy", body.written());
    const bare = copy[0..std.mem.indexOfScalar(u8, copy, '?').?];
    try std.testing.expectEqual(std.http.Status.forbidden, (try client.fetch(.{ .location = .{ .url = bare } })).status);
    // A token for another folder, or forged, is no token.
    var forged = try arena.dupe(u8, copy);
    forged[forged.len - 1] = if (forged[forged.len - 1] == '0') '1' else '0';
    try std.testing.expectEqual(std.http.Status.forbidden, (try client.fetch(.{ .location = .{ .url = forged } })).status);
    // A crawl sends it as a header.
    const listing = try std.fmt.allocPrint(arena, "http://127.0.0.1:{d}/{s}/", .{ s.port(), freight_api.downloads_prefix });
    const tok = (try sources_.findSource(f, arena, (try freight_api.downloads(f, arena)).source)).token.?;
    try std.testing.expectEqual(std.http.Status.ok, (try client.fetch(.{ .location = .{ .url = listing }, .extra_headers = &.{.{ .name = access.token_header, .value = tok }} })).status);
}

test "a device's own folder named with a space is crawled by the token Freight mints for it" {
    const io = std.testing.io;
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const sources_ = @import("sources.zig");
    const freight_api = @import("api.zig");
    var t = try sources_.Testing.open(arena, io);
    defer t.close();
    const f = t.freight();
    const folder = try std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}/shows", .{t.tmp.sub_path});
    try t.tmp.dir.createDirPath(io, "shows");
    try t.tmp.dir.writeFile(io, .{ .sub_path = "shows/Daisy.smp", .data = "daisy" });
    // Served at its name, which its source's URL carries encoded.
    const s = try Server.open(t.c, "127.0.0.1", &.{.{ .prefix = "TV Shows", .path = folder }}, .{});
    defer s.close();
    try sources_.recordServed(t.c, arena, try std.fmt.allocPrint(arena, "http://127.0.0.1:{d}/", .{s.port()}));
    _ = try sources_.addSource(f, arena, try @import("url.zig").deviceSource(arena, f.app.device_scheme, try t.suite.store.device(), "/TV%20Shows/"), &.{});
    const source = (try freight_api.sources(f, arena))[0];
    const crawled = try freight_api.crawlSource(f, arena, source.id);
    try std.testing.expect(crawled.outcome == .crawled);
}

test "an app's policy opens a folder to some, refuses others, and leaves the rest to a token; any directory's INDEX made as it's asked for" {
    const io = std.testing.io;
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var t = try @import("sources.zig").Testing.open(arena, io);
    defer t.close();
    try t.tmp.dir.createDirPath(io, "open/Hal");
    try t.tmp.dir.createDirPath(io, "shut");
    try t.tmp.dir.writeFile(io, .{ .sub_path = "open/Hal/03 Daisy.smp", .data = "daisy" });
    const root = try std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}", .{t.tmp.sub_path});
    const Rules = struct {
        fn access(_: ?*anyopaque, from: Io.net.IpAddress, mount: []const u8) Access {
            if (std.mem.eql(u8, mount, "shut")) return .refused;
            return if (ferry.net.web.local(from)) .open else .token;
        }
    };
    const s = try Server.open(t.c, "127.0.0.1", &.{
        .{ .prefix = "open", .path = try std.fmt.allocPrint(arena, "{s}/open", .{root}) },
        .{ .prefix = "shut", .path = try std.fmt.allocPrint(arena, "{s}/shut", .{root}) },
    }, .{ .policy = .{ .context = null, .function = Rules.access } });
    defer s.close();
    var client: std.http.Client = .{ .allocator = std.testing.allocator, .io = io };
    defer client.deinit();
    const Get = struct {
        fn body(cl: *std.http.Client, a: std.mem.Allocator, at: []const u8) ![]const u8 {
            var out: std.Io.Writer.Allocating = .init(a);
            const got = try cl.fetch(.{ .location = .{ .url = at }, .response_writer = &out.writer });
            if (got.status != .ok) return error.Refused;
            return out.written();
        }
    };
    // From this computer, open; the shut one, refused.
    const whole = try Get.body(&client, arena, try std.fmt.allocPrint(arena, "http://127.0.0.1:{d}/open/INDEX", .{s.port()}));
    try std.testing.expect(std.mem.startsWith(u8, whole, "Hal/\nHal/03 Daisy.smp\t5\t"));
    try std.testing.expectEqual(std.http.Status.forbidden, (try client.fetch(.{ .location = .{ .url = try std.fmt.allocPrint(arena, "http://127.0.0.1:{d}/shut/", .{s.port()}) } })).status);
    // A directory's own, relative to it; a file added shows at once.
    try t.tmp.dir.writeFile(io, .{ .sub_path = "open/Hal/04 Bicycle.smp", .data = "bicycle" });
    const hal = try Get.body(&client, arena, try std.fmt.allocPrint(arena, "http://127.0.0.1:{d}/open/Hal/INDEX", .{s.port()}));
    try std.testing.expect(std.mem.indexOf(u8, hal, "03 Daisy.smp\t5\t") != null and std.mem.indexOf(u8, hal, "04 Bicycle.smp\t7\t") != null);
    try std.testing.expect(std.mem.indexOf(u8, hal, "Hal/") == null);
    // Its folders changed in place, on the same port: "open" now "shut"'s.
    try s.setFolders(&.{.{ .prefix = "open", .path = try std.fmt.allocPrint(arena, "{s}/shut", .{root}) }});
    try std.testing.expectEqualStrings("", try Get.body(&client, arena, try std.fmt.allocPrint(arena, "http://127.0.0.1:{d}/open/INDEX", .{s.port()})));
    try std.testing.expectEqual(std.http.Status.not_found, (try client.fetch(.{ .location = .{ .url = try std.fmt.allocPrint(arena, "http://127.0.0.1:{d}/shut/", .{s.port()}) } })).status);
    // Where it serves, recorded; and its port, kept for the next time.
    try std.testing.expectEqualStrings(try std.fmt.allocPrint(arena, "{d}", .{s.port()}), try t.c.getLocal(arena, Server.port_key));
}
