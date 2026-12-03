//! Folders served as sources, as a well-behaved static server serves
//! them: files with byte ranges and ETags, directory listings as JSON (in
//! Caddy's form, on `Accept: application/json`) or HTML, and, asked for any
//! directory's `INDEX`, its tree with each file's size and modification
//! time, made as it's asked for. A handler of
//! Ferry's server (`ferry.net.serve`): a request under no mount is left to the
//! next.

const std = @import("std");
const Io = std.Io;
const cancel = @import("ferry").net.cancel;
const http = std.http;
const ferry = @import("ferry");
const url = ferry.net.url;

/// Whether a request for a mount's may be answered (`Options.authorize`):
/// refused, it's answered 403.
pub const Authorize = struct {
    context: ?*anyopaque,
    /// `from`, the address the request came from.
    function: *const fn (context: ?*anyopaque, io: Io, gpa: std.mem.Allocator, request: *http.Server.Request, from: Io.net.IpAddress, prefix: []const u8) bool,
};

/// A directory served as a source, at `/` (an empty prefix, as the only
/// one) or at `/<prefix>/`, opened for each request, so a folder that goes
/// (a share unmounted, a drive unplugged) and comes back is served as it is.
pub const Mount = struct {
    prefix: []const u8 = "",
    path: []const u8,
};

pub const Options = struct {
    /// Whether a request for a mount's (`prefix`, without its slashes) may
    /// be answered; none, every one is.
    authorize: ?Authorize = null,
};

/// Folders served, their mounts copied, and changed while served (`set`),
/// a request taking its mount's as it begins.
pub const Folders = struct {
    io: Io,
    gpa: std.mem.Allocator,
    mutex: Io.Mutex = .init,
    held: std.heap.ArenaAllocator,
    mounts: []Mount,
    authorize: ?Authorize,

    pub fn init(io: Io, gpa: std.mem.Allocator, mounts: []const Mount, options: Options) !Folders {
        var f: Folders = .{ .io = io, .gpa = gpa, .held = .init(gpa), .mounts = &.{}, .authorize = options.authorize };
        errdefer f.held.deinit();
        f.mounts = try copied(f.held.allocator(), mounts);
        return f;
    }

    /// Serves `mounts` from now on, in place of those it served: requests
    /// under way finish with theirs.
    pub fn set(f: *Folders, mounts: []const Mount) !void {
        var held: std.heap.ArenaAllocator = .init(f.gpa);
        errdefer held.deinit();
        const served = try copied(held.allocator(), mounts);
        f.mutex.lockUncancelable(f.io);
        defer f.mutex.unlock(f.io);
        f.held.deinit();
        f.held = held;
        f.mounts = served;
    }

    fn copied(arena: std.mem.Allocator, mounts: []const Mount) ![]Mount {
        const served = try arena.alloc(Mount, mounts.len);
        for (mounts, served) |m, *out| out.* = .{ .prefix = try arena.dupe(u8, std.mem.trim(u8, m.prefix, "/")), .path = try arena.dupe(u8, m.path) };
        return served;
    }

    /// Once no server answers with them.
    pub fn deinit(f: *Folders) void {
        f.held.deinit();
    }

    pub fn handler(f: *Folders) ferry.net.serve.Handler {
        return .{ .context = f, .function = answer };
    }
};

/// What a request for any directory's `INDEX` is answered with: its tree,
/// made as it's asked for, so it's never stale.
const index_name = "INDEX";

fn header(request: *const http.Server.Request, name: []const u8) ?[]const u8 {
    var it = request.iterateHeaders();
    while (it.next()) |h| if (std.ascii.eqlIgnoreCase(h.name, name)) return h.value;
    return null;
}

/// Answers a request for a mount's, or returns false for one under none.
fn answer(context: ?*anyopaque, io: Io, gpa: std.mem.Allocator, request: *http.Server.Request, from: Io.net.IpAddress) anyerror!bool {
    const ctx: *Folders = @ptrCast(@alignCast(context.?));
    _ = io;
    _ = gpa;
    var target_buf: [4096]u8 = undefined;
    const raw = request.head.target;
    const path_end = std.mem.indexOfScalar(u8, raw, '?') orelse raw.len;
    if (path_end > target_buf.len or raw.len == 0 or raw[0] != '/') return false;
    @memcpy(target_buf[0..path_end], raw[0..path_end]);
    const path = url.decode(target_buf[0..path_end]) catch return false;

    // The mount, copied as it is now (`set` may change them meanwhile), and
    // the path within it.
    var mount_buf: [2 * 4096]u8 = undefined;
    const found: struct { mount: Mount, within: []const u8 } = found: {
        ctx.mutex.lockUncancelable(ctx.io);
        defer ctx.mutex.unlock(ctx.io);
        for (ctx.mounts) |m| {
            const within = mountPath(path, m.prefix) orelse continue;
            if (m.prefix.len + m.path.len > mount_buf.len) return false;
            @memcpy(mount_buf[0..m.prefix.len], m.prefix);
            @memcpy(mount_buf[m.prefix.len..][0..m.path.len], m.path);
            break :found .{ .mount = .{ .prefix = mount_buf[0..m.prefix.len], .path = mount_buf[m.prefix.len..][0..m.path.len] }, .within = within };
        }
        return false;
    };
    var mount = found.mount;
    try respond(ctx, request, from, raw[0..path_end], path, &mount, found.within);
    return true;
}

/// A request's path (`/downloads/a.smp`, decoded, beginning `/`) within the
/// mount at `prefix` (`downloads`; empty for one at `/`), else null.
fn mountPath(path: []const u8, prefix: []const u8) ?[]const u8 {
    if (prefix.len == 0) return path;
    if (path.len > prefix.len and std.mem.eql(u8, path[1 .. 1 + prefix.len], prefix) and (path.len == 1 + prefix.len or path[1 + prefix.len] == '/'))
        return path[1 + prefix.len ..];
    return null;
}

fn respond(ctx: *Folders, request: *http.Server.Request, from: Io.net.IpAddress, raw_path: []const u8, path: []const u8, mount: *Mount, found_within: []const u8) !void {
    var segments = std.mem.splitScalar(u8, path, '/');
    while (segments.next()) |s| {
        if (std.mem.eql(u8, s, "..")) return refuse(request, .forbidden);
        // Nor anything hidden, which listings leave out too (a folder's
        // `.ssh`, say, if someone shares their home).
        if (s.len > 0 and s[0] == '.') return refuse(request, .not_found);
    }
    const within = if (found_within.len == 0) "/" else found_within;
    if (ctx.authorize) |a| if (!a.function(a.context, ctx.io, ctx.gpa, request, from, mount.prefix)) return refuse(request, .forbidden);

    const json = if (header(request, "accept")) |a| std.mem.indexOf(u8, a, "application/json") != null else false;
    // An INDEX of a directory, `/<dir>/INDEX`: its tree, made now (a file
    // of that name, if one's there, isn't served).
    const asks_index = std.mem.endsWith(u8, within, "/" ++ index_name);
    const root = Io.Dir.cwd().openDir(ctx.io, mount.path, .{ .iterate = true }) catch {
        // Not there: listed empty, as an unplugged drive's mount point is,
        // so a crawl finds it unavailable (its copies kept) rather than failing.
        if (asks_index and within.len == 1 + index_name.len) return sendIndex(request, "");
        if (std.mem.eql(u8, within, "/") and path[path.len - 1] == '/') return request.respond(if (json) "[]" else "<!DOCTYPE html>\n<html><body><pre>\n</pre></body></html>\n", .{ .extra_headers = &.{
            .{ .name = "content-type", .value = if (json) "application/json" else "text/html; charset=utf-8" },
        } });
        return refuse(request, .not_found);
    };
    defer root.close(ctx.io);
    if (asks_index) {
        const dir_rel = std.mem.trim(u8, within[0 .. within.len - index_name.len], "/");
        var dir = root.openDir(ctx.io, if (dir_rel.len == 0) "." else dir_rel, .{ .iterate = true }) catch
            return refuse(request, .not_found);
        defer dir.close(ctx.io);
        const body = try buildIndex(ctx.io, ctx.gpa, dir);
        defer ctx.gpa.free(body);
        return sendIndex(request, body);
    }

    const rel = std.mem.trim(u8, within, "/");
    const stat = root.statFile(ctx.io, if (rel.len == 0) "." else rel, .{}) catch
        return refuse(request, .not_found);
    if (stat.kind == .directory) {
        if (path[path.len - 1] != '/') {
            var location: [4100]u8 = undefined;
            return request.respond("", .{ .status = .moved_permanently, .extra_headers = &.{
                .{ .name = "location", .value = try std.fmt.bufPrint(&location, "{s}/", .{raw_path}) },
            } });
        }
        return listing(ctx, request, root, rel, json);
    }
    // Only a file: a FIFO's or a device's reading would hold the connection.
    if (stat.kind != .file) return refuse(request, .not_found);
    return sendFile(ctx, request, root, rel, stat);
}

/// A refusal (403, 404), closing the connection after, as Ferry's server
/// does its own: one probing for paths gets one answer a connection.
fn refuse(request: *http.Server.Request, status: http.Status) !void {
    return request.respond(switch (status) {
        .forbidden => "forbidden\n",
        else => "not found\n",
    }, .{ .status = status, .keep_alive = false });
}

/// An `INDEX`, with an ETag of its bytes, `If-None-Match` answered 304.
fn sendIndex(request: *http.Server.Request, body: []const u8) !void {
    var etag: [18]u8 = undefined;
    _ = std.fmt.bufPrint(&etag, "\"{x:0>16}\"", .{std.hash.Wyhash.hash(0, body)}) catch unreachable;
    if (header(request, "if-none-match")) |tag| if (std.mem.eql(u8, tag, &etag))
        return request.respond("", .{ .status = .not_modified, .extra_headers = &.{.{ .name = "etag", .value = &etag }} });
    return request.respond(body, .{ .extra_headers = &.{
        .{ .name = "content-type", .value = "text/plain; charset=utf-8" },
        .{ .name = "etag", .value = &etag },
    } });
}

fn listing(ctx: *const Folders, request: *http.Server.Request, root: Io.Dir, rel: []const u8, json: bool) !void {
    const io = ctx.io;
    const gpa = ctx.gpa;
    var dir = try root.openDir(io, if (rel.len == 0) "." else rel, .{ .iterate = true });
    defer dir.close(io);
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(gpa);
    var href: std.ArrayList(u8) = .empty;
    defer href.deinit(gpa);

    try out.appendSlice(gpa, if (json) "[" else "<!DOCTYPE html>\n<html><body><pre>\n<a href=\"../\">../</a>\n");
    var it = dir.iterate();
    var first = true;
    while (try it.next(io)) |entry| {
        if (entry.name[0] == '.' or !listable(entry.name)) continue;
        // An entry that can't be statted (a dangling symlink, a file gone
        // since) isn't listed, rather than failing the listing; nor one
        // neither a file nor a directory, which isn't served.
        const stat = cancel.lenient(io, dir.statFile(io, entry.name, .{})) orelse continue;
        if (stat.kind != .file and stat.kind != .directory) continue;
        const is_dir = stat.kind == .directory;
        href.clearRetainingCapacity();
        try url.encode(gpa, &href, entry.name);
        if (is_dir) try href.append(gpa, '/');
        if (json) {
            if (!first) try out.append(gpa, ',');
            first = false;
            try out.appendSlice(gpa, "{\"name\":");
            try appendJsonString(gpa, &out, entry.name);
            try out.print(gpa, ",\"size\":{d},\"url\":\"./{s}\",\"mod_time\":\"", .{ stat.size, href.items });
            try appendRfc3339(gpa, &out, stat.mtime);
            try out.print(gpa, "\",\"is_dir\":{}}}", .{is_dir});
        } else {
            try out.print(gpa, "<a href=\"{s}\">", .{href.items});
            try appendHtml(gpa, &out, entry.name);
            try out.print(gpa, "{s}</a> {d}\n", .{ if (is_dir) "/" else "", stat.size });
        }
    }
    try out.appendSlice(gpa, if (json) "]" else "</pre></body></html>\n");
    return request.respond(out.items, .{ .extra_headers = &.{
        .{ .name = "content-type", .value = if (json) "application/json" else "text/html; charset=utf-8" },
    } });
}

fn sendFile(ctx: *const Folders, request: *http.Server.Request, root: Io.Dir, rel: []const u8, stat: Io.File.Stat) !void {
    const io = ctx.io;
    var etag_buf: [48]u8 = undefined;
    const mtime = unixSeconds(stat.mtime);
    const etag = try std.fmt.bufPrint(&etag_buf, "\"{x}-{x}\"", .{ mtime, stat.size });

    var start: u64 = 0;
    var len: u64 = stat.size;
    var partial = false;
    if (header(request, "range")) |range| ranged: {
        if (header(request, "if-range")) |if_range| if (!std.mem.eql(u8, if_range, etag)) break :ranged;
        const r = parseRange(range, stat.size) orelse {
            var cr: [64]u8 = undefined;
            return request.respond("", .{ .status = .range_not_satisfiable, .extra_headers = &.{
                .{ .name = "content-range", .value = try std.fmt.bufPrint(&cr, "bytes */{d}", .{stat.size}) },
            } });
        };
        start = r.start;
        len = r.len;
        partial = true;
    }

    var content_range_buf: [96]u8 = undefined;
    const content_range = try std.fmt.bufPrint(&content_range_buf, "bytes {d}-{d}/{d}", .{ start, start + len -| 1, stat.size });
    const headers = [_]http.Header{
        .{ .name = "content-type", .value = mimeType(rel) },
        .{ .name = "accept-ranges", .value = "bytes" },
        .{ .name = "etag", .value = etag },
        .{ .name = "content-range", .value = content_range },
    };
    var body_buf: [64 * 1024]u8 = undefined;
    var body = try request.respondStreaming(&body_buf, .{
        .content_length = len,
        .respond_options = .{
            .status = if (partial) .partial_content else .ok,
            .extra_headers = if (partial) &headers else headers[0..3],
        },
    });
    if (request.head.method != .HEAD and len > 0) {
        const file = try root.openFile(io, rel, .{});
        defer file.close(io);
        var file_buf: [64 * 1024]u8 = undefined;
        var file_reader = file.reader(io, &file_buf);
        try file_reader.seekTo(start);
        _ = try body.writer.sendFileAll(&file_reader, .limited64(len));
    } else {
        // No body for HEAD (copy racing's question), yet its length stands.
        body.state = .{ .content_length = 0 };
    }
    try body.end();
}

const Range = struct { start: u64, len: u64 };

/// Parses a single range: `bytes=a-b`, `bytes=a-`, or `bytes=-n`.
fn parseRange(value: []const u8, size: u64) ?Range {
    if (!std.mem.startsWith(u8, value, "bytes=")) return null;
    const spec = value["bytes=".len..];
    if (std.mem.indexOfScalar(u8, spec, ',') != null) return null;
    const dash = std.mem.indexOfScalar(u8, spec, '-') orelse return null;
    const a = spec[0..dash];
    const b = spec[dash + 1 ..];
    if (a.len == 0) {
        const n = std.fmt.parseInt(u64, b, 10) catch return null;
        if (n == 0 or size == 0) return null;
        const len = @min(n, size);
        return .{ .start = size - len, .len = len };
    }
    const start = std.fmt.parseInt(u64, a, 10) catch return null;
    if (start >= size) return null;
    const end = if (b.len == 0) size - 1 else @min(std.fmt.parseInt(u64, b, 10) catch return null, size - 1);
    if (end < start) return null;
    return .{ .start = start, .len = end - start + 1 };
}

fn mimeType(path: []const u8) []const u8 {
    if (std.mem.endsWith(u8, path, ".mp4") or std.mem.endsWith(u8, path, ".m4v")) return "video/mp4";
    if (std.mem.endsWith(u8, path, ".mkv")) return "video/x-matroska";
    return "application/octet-stream";
}

/// Whether a name is one to list: UTF-8 without a control character, as a
/// crawl takes (a tab or newline would cut an `INDEX`'s line short, and
/// JSON is UTF-8).
fn listable(name: []const u8) bool {
    for (name) |ch| if (ch < 0x20 or ch == 0x7f) return false;
    return std.unicode.utf8ValidateSlice(name);
}

fn appendJsonString(gpa: std.mem.Allocator, out: *std.ArrayList(u8), s: []const u8) !void {
    try out.append(gpa, '"');
    for (s) |c| switch (c) {
        '"' => try out.appendSlice(gpa, "\\\""),
        '\\' => try out.appendSlice(gpa, "\\\\"),
        0...0x1f => try out.print(gpa, "\\u{x:0>4}", .{c}),
        else => try out.append(gpa, c),
    };
    try out.append(gpa, '"');
}

fn appendHtml(gpa: std.mem.Allocator, out: *std.ArrayList(u8), s: []const u8) !void {
    for (s) |c| switch (c) {
        '<' => try out.appendSlice(gpa, "&lt;"),
        '>' => try out.appendSlice(gpa, "&gt;"),
        '&' => try out.appendSlice(gpa, "&amp;"),
        '"' => try out.appendSlice(gpa, "&quot;"),
        else => try out.append(gpa, c),
    };
}

/// A time in seconds since 1970, or 0 for one before it.
pub fn unixSeconds(t: Io.Timestamp) u64 {
    return @intCast(@max(0, @divTrunc(t.nanoseconds, std.time.ns_per_s)));
}

fn appendRfc3339(gpa: std.mem.Allocator, out: *std.ArrayList(u8), t: Io.Timestamp) !void {
    const secs = unixSeconds(t);
    const es: std.time.epoch.EpochSeconds = .{ .secs = secs };
    const yd = es.getEpochDay().calculateYearDay();
    const md = yd.calculateMonthDay();
    const ds = es.getDaySeconds();
    try out.print(gpa, "{d:0>4}-{d:0>2}-{d:0>2}T{d:0>2}:{d:0>2}:{d:0>2}Z", .{
        yd.year, md.month.numeric(), md.day_index + 1, ds.getHoursIntoDay(), ds.getMinutesIntoHour(), ds.getSecondsIntoMinute(),
    });
}

/// Lists every file as `path<TAB>size<TAB>mtime` (Unix seconds), one per
/// line, and every directory as `path/`, so an empty one (an unplugged
/// drive's mount point) shows it's still there. Hidden ones are never
/// opened (a volume's `.Trashes`, which an app may not read), and one that
/// can't be read (or is gone since) is listed empty, rather than failing
/// the whole index.
fn buildIndex(io: Io, gpa: std.mem.Allocator, root: Io.Dir) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    var walker = try root.walkSelectively(gpa);
    defer walker.deinit();
    while (true) {
        const next = walker.next(io) catch |e| switch (e) {
            error.Canceled, error.OutOfMemory => |x| return x,
            // Its directory left, and the walk goes on.
            else => continue,
        };
        const entry = next orelse break;
        // Nor one a crawl couldn't take, nor what's beneath it.
        if (entry.basename[0] == '.' or !listable(entry.basename)) continue;
        if (entry.kind == .directory) {
            try out.print(gpa, "{s}/\n", .{entry.path});
            walker.enter(io, entry) catch |e| switch (e) {
                error.Canceled, error.OutOfMemory => |x| return x,
                else => {},
            };
            continue;
        }
        if (entry.kind != .file) continue;
        // A file that can't be statted (gone since, a dangling link) isn't listed.
        const stat = cancel.lenient(io, entry.dir.statFile(io, entry.basename, .{})) orelse continue;
        try out.print(gpa, "{s}\t{d}\t{d}\n", .{ entry.path, stat.size, unixSeconds(stat.mtime) });
    }
    return out.toOwnedSlice(gpa);
}

test "an index leaves out hidden directories unopened and lists one it can't read as empty" {
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    try tmp.dir.createDirPath(io, "Hal/Daisy");
    try tmp.dir.writeFile(io, .{ .sub_path = "Hal/Daisy/bell.smp", .data = "bicycle" });
    try tmp.dir.createDirPath(io, ".Trashes/501");
    try tmp.dir.createDirPath(io, "Locked/In");
    try tmp.dir.setFilePermissions(io, ".Trashes", .fromMode(0), .{});
    try tmp.dir.setFilePermissions(io, "Locked", .fromMode(0), .{});
    defer tmp.dir.setFilePermissions(io, ".Trashes", .fromMode(0o755), .{}) catch {};
    defer tmp.dir.setFilePermissions(io, "Locked", .fromMode(0o755), .{}) catch {};
    // Names a crawl couldn't take: left out, and what's beneath them.
    try tmp.dir.createDirPath(io, "Skynet\nAway");
    try tmp.dir.writeFile(io, .{ .sub_path = "Skynet\nAway/x.smp", .data = "x" });
    try tmp.dir.writeFile(io, .{ .sub_path = "Hal/tab\tbed.smp", .data = "x" });
    const index = try buildIndex(io, std.testing.allocator, tmp.dir);
    defer std.testing.allocator.free(index);
    try std.testing.expect(std.mem.indexOf(u8, index, "Hal/Daisy/bell.smp\t7\t") != null);
    try std.testing.expect(std.mem.indexOf(u8, index, "Skynet") == null);
    try std.testing.expect(std.mem.indexOf(u8, index, "bed.smp") == null);
    try std.testing.expect(!listable("\xff.smp"));
    try std.testing.expect(std.mem.indexOf(u8, index, "Locked/\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, index, "Trashes") == null);
}

test "a refusal closes its connection, as Ferry's server's does" {
    const io = std.testing.io;
    const gpa = std.testing.allocator;
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const served = try @import("testkit.zig").Served.start(arena_state.allocator(), "");
    defer served.stop();
    try served.tmp.dir.writeFile(io, .{ .sub_path = "a.smp", .data = "hal" });
    // Each refused (not found, hidden, up and out), a second request after
    // it on the same connection: answered only if the connection's kept.
    for ([_][]const u8{ "/gone.smp", "/.ssh/id", "/%2e%2e/a.smp" }) |refused| {
        const address = try Io.net.IpAddress.parse("127.0.0.1", served.server.port);
        const stream = try address.connect(io, .{ .mode = .stream });
        defer stream.close(io);
        var out_buf: [512]u8 = undefined;
        var out = stream.writer(io, &out_buf);
        try out.interface.print("GET {s} HTTP/1.1\r\nhost: hal\r\n\r\nGET /a.smp HTTP/1.1\r\nhost: hal\r\n\r\n", .{refused});
        try out.interface.flush();
        var in_buf: [512]u8 = undefined;
        var in = stream.reader(io, &in_buf);
        const heard = try in.interface.allocRemaining(gpa, .limited(64 * 1024));
        defer gpa.free(heard);
        try std.testing.expectEqual(1, std.mem.count(u8, heard, "HTTP/1.1 "));
        try std.testing.expect(std.mem.indexOf(u8, heard, "connection: close") != null);
    }
    // Served, it's kept: both answered.
    const address = try Io.net.IpAddress.parse("127.0.0.1", served.server.port);
    const stream = try address.connect(io, .{ .mode = .stream });
    defer stream.close(io);
    var out_buf: [512]u8 = undefined;
    var out = stream.writer(io, &out_buf);
    try out.interface.writeAll("GET /a.smp HTTP/1.1\r\nhost: hal\r\n\r\nGET /a.smp HTTP/1.1\r\nhost: hal\r\nconnection: close\r\n\r\n");
    try out.interface.flush();
    var in_buf: [512]u8 = undefined;
    var in = stream.reader(io, &in_buf);
    const heard = try in.interface.allocRemaining(gpa, .limited(64 * 1024));
    defer gpa.free(heard);
    try std.testing.expectEqual(2, std.mem.count(u8, heard, "HTTP/1.1 200"));
}

test "parseRange" {
    try std.testing.expectEqual(Range{ .start = 0, .len = 1 }, parseRange("bytes=0-0", 100).?);
    try std.testing.expectEqual(Range{ .start = 10, .len = 90 }, parseRange("bytes=10-", 100).?);
    try std.testing.expectEqual(Range{ .start = 80, .len = 20 }, parseRange("bytes=-20", 100).?);
    try std.testing.expectEqual(Range{ .start = 90, .len = 10 }, parseRange("bytes=90-500", 100).?);
    try std.testing.expect(parseRange("bytes=100-", 100) == null);
    try std.testing.expect(parseRange("bytes=0-1,5-6", 100) == null);
}

// Fuzz target: a request's target and `Range`, as `std.testing.fuzz`
// varies them.

fn fuzzRequest(_: void, smith: *std.testing.Smith) !void {
    var target_buf: [4096]u8 = undefined;
    const target = target_buf[0..smith.slice(&target_buf)];
    var range_buf: [256]u8 = undefined;
    const range = range_buf[0..smith.slice(&range_buf)];
    const size = smith.value(u64);
    if (parseRange(range, size)) |r| {
        try std.testing.expect(r.len > 0 and r.start < size and r.len <= size - r.start);
    }
    if (target.len == 0 or target[0] != '/') return;
    const path = url.decode(target) catch return;
    for ([_][]const u8{ "", "downloads", "Shared" }) |prefix| {
        const within = mountPath(path, prefix) orelse continue;
        try std.testing.expect(within.len <= path.len);
    }
    _ = listable(path);
}

test "fuzz: folders' requests" {
    try std.testing.fuzz({}, fuzzRequest, .{ .corpus = @import("testkit.zig").seeds(&.{
        &.{ "/downloads/Hal%2001.smp", "bytes=0-99" },
        &.{ "/downloads", "bytes=-5" },
        &.{ "/%2e%2e/x", "bytes=5-,1-2" },
    }) });
}
