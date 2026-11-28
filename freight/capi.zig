//! Freight's C interface ([ferry_freight.h](../include/ferry_freight.h)):
//! its API ([api.zig](api.zig)) in the header's own types, translated, beside
//! libferry, whose `ferry_free` frees its results and whose `ferry_error`
//! says why one failed.

const std = @import("std");
const ferry = @import("ferry");
const freight = @import("ferry_freight");
const Collection = ferry.api.Collection;
const gpa = std.heap.c_allocator;
const cresult = ferry.cresult;
const Result = cresult.Result;
const c = @import("ferry_freight.h");

comptime {
    sameAsHeader(freight.api.Skipped, "FERRY_FREIGHT_SKIPPED_");
    sameAsHeader(freight.api.CrawlOutcome, "FERRY_FREIGHT_CRAWL_");
    sameAsHeader(freight.api.SourceOrigin, "FERRY_SOURCE_");
    sameAsHeader(freight.access.Access, "FERRY_FREIGHT_");
}

/// Each enum names and numbers its values as the header's does; a mismatch
/// fails to compile.
fn sameAsHeader(comptime E: type, comptime prefix: []const u8) void {
    const names = switch (@typeInfo(E)) {
        .@"enum" => |e| e.field_names,
        .@"union" => |u| u.field_names,
        else => @compileError("not an enum"),
    };
    for (names, 0..) |name, i| {
        var upper: [name.len]u8 = undefined;
        _ = std.ascii.upperString(&upper, name);
        if (@field(c, prefix ++ upper) != i) @compileError(prefix ++ upper ++ " differs from the header's");
    }
}

/// Records why a call failed, through libferry's `ferry_error`, which
/// numbers it by its name (`cresult.fail`), and returns `failure`.
fn fail(comptime T: type, e: anyerror, failure: T) T {
    cresult.fail(e);
    return failure;
}

// Sources and copies.
export fn ferry_freight_sources(collection: ?*Collection) ?*const c.FerrySources {
    return made(c.FerrySources, sourcesOf, .{collection});
}
fn sourcesOf(arena: std.mem.Allocator, out: *c.FerrySources, collection: ?*Collection) !void {
    const all = try freight.api.sources(collection orelse return error.InvalidArgument, arena);
    const items = try arena.alloc(c.FerrySource, all.len);
    for (all, items) |src, *o| o.* = try sourceFrom(arena, src);
    out.* = .{ .items = items.ptr, .count = items.len };
}

fn sourceFrom(arena: std.mem.Allocator, src: freight.api.Source) !c.FerrySource {
    const path = try arena.alloc([*c]const u8, src.path.len);
    for (src.path, path) |seg, *x| x.* = try cresult.z(arena, seg);
    const settings = try arena.alloc(c.FerrySetting, src.settings.len);
    for (src.settings, settings) |f, *x| x.* = .{ .name = try cresult.z(arena, f.name), .value = try cresult.z(arena, f.value) };
    const gone = try arena.alloc(c.FerryUnavailable, src.unavailable.len);
    for (src.unavailable, gone) |u, *x| x.* = .{ .dir = try cresult.z(arena, u.dir), .since_ms = u.since_ms };
    return .{
        .id = try cresult.z(arena, src.id),
        .url = try cresult.z(arena, src.url),
        .name = try cresult.z(arena, src.name),
        .origin = @backingInt(src.origin),
        .address = if (src.address) |a| try cresult.z(arena, a) else null,
        .path = path.ptr,
        .path_count = path.len,
        .owner = try cresult.z(arena, src.owner),
        .settings = settings.ptr,
        .setting_count = settings.len,
        .copies = src.copies,
        .unavailable = gone.ptr,
        .unavailable_count = gone.len,
    };
}
export fn ferry_freight_add_source(collection: ?*Collection, url: ?[*:0]const u8, settings: ?[*]const c.FerrySetting, setting_count: usize) c_int {
    return succeeded(addSource(collection, url, settings, setting_count));
}
fn addSource(collection: ?*Collection, url: ?[*:0]const u8, settings: ?[*]const c.FerrySetting, setting_count: usize) !void {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    try freight.api.addSource(collection orelse return error.InvalidArgument, try cresult.span(url), try settingsOf(arena.allocator(), settings, setting_count));
}
export fn ferry_freight_set_source_settings(collection: ?*Collection, source: ?[*:0]const u8, settings: ?[*]const c.FerrySetting, setting_count: usize) c_int {
    return succeeded(setSourceSettings(collection, source, settings, setting_count));
}
fn setSourceSettings(collection: ?*Collection, source: ?[*:0]const u8, settings: ?[*]const c.FerrySetting, setting_count: usize) !void {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    try freight.api.setSourceSettings(collection orelse return error.InvalidArgument, try cresult.span(source), try settingsOf(arena.allocator(), settings, setting_count));
}
export fn ferry_freight_name_source(collection: ?*Collection, source: ?[*:0]const u8, name: ?[*:0]const u8) c_int {
    const col = collection orelse return fail(c_int, error.InvalidArgument, -1);
    return succeeded(freight.api.nameSource(col, cresult.span(source) catch |e| return fail(c_int, e, -1), cresult.span(name) catch |e| return fail(c_int, e, -1)));
}
export fn ferry_freight_remove_source(collection: ?*Collection, source: ?[*:0]const u8) c_int {
    const col = collection orelse return fail(c_int, error.InvalidArgument, -1);
    return succeeded(freight.api.removeSource(col, cresult.span(source) catch |e| return fail(c_int, e, -1)));
}
export fn ferry_freight_set_downloads_folder(collection: ?*Collection, path: ?[*:0]const u8) ?*const c.FerrySource {
    return made(c.FerrySource, downloadsFolder, .{ collection, path });
}
fn downloadsFolder(arena: std.mem.Allocator, out: *c.FerrySource, collection: ?*Collection, path: ?[*:0]const u8) !void {
    out.* = try sourceFrom(arena, try freight.api.setDownloadsFolder(collection orelse return error.InvalidArgument, arena, try cresult.span(path)));
}
export fn ferry_freight_file_download(collection: ?*Collection, record: ?*const c.FerryCopyRecord) c_int {
    const col = collection orelse return fail(c_int, error.InvalidArgument, -1);
    const r = record orelse return fail(c_int, error.InvalidArgument, -1);
    return succeeded(freight.api.fileDownload(col, .{ .path = cresult.span(r.path) catch |e| return fail(c_int, e, -1), .key = cresult.span(r.key) catch |e| return fail(c_int, e, -1) }));
}
export fn ferry_freight_unfile_download(collection: ?*Collection, path: ?[*:0]const u8) c_int {
    const col = collection orelse return fail(c_int, error.InvalidArgument, -1);
    return succeeded(freight.api.unfileDownload(col, cresult.span(path) catch |e| return fail(c_int, e, -1)));
}
export fn ferry_freight_remove_unavailable(collection: ?*Collection, source: ?[*:0]const u8, dir: ?[*:0]const u8) c_int {
    const col = collection orelse return fail(c_int, error.InvalidArgument, -1);
    return succeeded(freight.api.removeUnavailable(col, cresult.span(source) catch |e| return fail(c_int, e, -1), cresult.span(dir) catch |e| return fail(c_int, e, -1)));
}
export fn ferry_freight_copies(collection: ?*Collection, key: ?[*:0]const u8) ?*const c.FerryCopies {
    return made(c.FerryCopies, copiesOf, .{ collection, key });
}
fn copiesOf(arena: std.mem.Allocator, out: *c.FerryCopies, collection: ?*Collection, key: ?[*:0]const u8) !void {
    out.* = try copiesFrom(arena, try freight.api.copies(collection orelse return error.InvalidArgument, arena, try cresult.span(key)));
}

fn copiesFrom(arena: std.mem.Allocator, all: []const freight.api.Copy) !c.FerryCopies {
    const items = try arena.alloc(c.FerryCopy, all.len);
    for (all, items) |cp, *o| o.* = .{
        .key = try cresult.z(arena, cp.key),
        .source = try cresult.z(arena, cp.source),
        .url = try cresult.z(arena, cp.url),
        .path = try cresult.z(arena, cp.path),
        .size = cp.size,
        .mtime = try cresult.z(arena, cp.mtime),
        .unavailable = cp.unavailable,
    };
    return .{ .items = items.ptr, .count = items.len };
}
export fn ferry_freight_file_copies(collection: ?*Collection, source: ?[*:0]const u8, listing: ?*const c.FerryListing, records: ?[*]const c.FerryCopyRecord, count: usize) ?*const c.FerryFiled {
    return made(c.FerryFiled, fileCopies, .{ collection, source, listing, records, count });
}
fn fileCopies(arena: std.mem.Allocator, out: *c.FerryFiled, collection: ?*Collection, source: ?[*:0]const u8, listing: ?*const c.FerryListing, records: ?[*]const c.FerryCopyRecord, count: usize) !void {
    const list = listing orelse return error.InvalidArgument;
    const listed = try arena.alloc(freight.api.File, list.file_count);
    for (listed, 0..) |*f, i| {
        const x = list.files[i];
        f.* = .{ .path = try cresult.span(x.path), .size = x.size, .mtime = cresult.optional(x.mtime) orelse "" };
    }
    const dirs = try cresult.spans(arena, @ptrCast(list.dirs), list.dir_count);
    const recs = try arena.alloc(freight.api.CopyRecord, count);
    for (recs, 0..) |*o, i| {
        const x = (records orelse return error.InvalidArgument)[i];
        o.* = .{ .path = try cresult.span(x.path), .key = try cresult.span(x.key) };
    }
    const filed = try freight.api.fileCopies(collection orelse return error.InvalidArgument, try cresult.span(source), .{ .files = listed, .dirs = dirs }, recs);
    out.* = .{ .added = filed.added, .changed = filed.changed, .removed = filed.removed, .kept_unavailable = filed.kept_unavailable };
}

// Crawling's schedule.
export fn ferry_freight_mark_crawled(collection: ?*Collection, source: ?[*:0]const u8) c_int {
    const col = collection orelse return fail(c_int, error.InvalidArgument, -1);
    return succeeded(freight.api.markCrawled(col, cresult.span(source) catch |e| return fail(c_int, e, -1)));
}
export fn ferry_freight_set_crawl_interval(collection: ?*Collection, hours: u32) c_int {
    return succeeded(freight.api.setCrawlInterval(collection orelse return fail(c_int, error.InvalidArgument, -1), hours));
}
export fn ferry_freight_crawl_interval(collection: ?*Collection) c_int {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const hours = freight.api.crawlInterval(collection orelse return fail(c_int, error.InvalidArgument, -1), arena.allocator()) catch |e| return fail(c_int, e, -1);
    return @intCast(@min(hours, std.math.maxInt(c_int)));
}
export fn ferry_freight_forget_device(collection: ?*Collection, device: ?[*:0]const u8) c_int {
    const col = collection orelse return fail(c_int, error.InvalidArgument, -1);
    return succeeded(freight.api.forgetDevice(col, cresult.span(device) catch |e| return fail(c_int, e, -1)));
}
fn settingsOf(arena: std.mem.Allocator, settings: ?[*]const c.FerrySetting, count: usize) ![]const freight.api.Setting {
    if (count == 0) return &.{};
    const all = settings orelse return error.InvalidArgument;
    const out = try arena.alloc(freight.api.Setting, count);
    for (out, all[0..count]) |*o, x| o.* = .{ .name = try cresult.span(x.name), .value = try cresult.span(x.value) };
    return out;
}

export fn ferry_freight_crawl(collection: ?*Collection) ?*const c.FerryFreightCrawls {
    return made(c.FerryFreightCrawls, crawls, .{ collection, freight.api.crawl });
}
export fn ferry_freight_crawl_fully(collection: ?*Collection) ?*const c.FerryFreightCrawls {
    return made(c.FerryFreightCrawls, crawls, .{ collection, freight.api.crawlFully });
}
export fn ferry_freight_crawl_due(collection: ?*Collection) ?*const c.FerryFreightCrawls {
    return made(c.FerryFreightCrawls, crawls, .{ collection, freight.api.crawlDue });
}
export fn ferry_freight_crawl_source(collection: ?*Collection, source: ?[*:0]const u8) ?*const c.FerryFreightCrawled {
    return made(c.FerryFreightCrawled, crawlSource, .{ collection, source });
}

fn crawls(arena: std.mem.Allocator, out: *c.FerryFreightCrawls, collection: ?*Collection, comptime f: anytype) !void {
    const all = try f(collection orelse return error.InvalidArgument, arena);
    const items = try arena.alloc(c.FerryFreightCrawled, all.len);
    for (all, items) |x, *o| o.* = try crawledOf(arena, x);
    out.* = .{ .items = items.ptr, .count = items.len };
}

fn crawlSource(arena: std.mem.Allocator, out: *c.FerryFreightCrawled, collection: ?*Collection, source: ?[*:0]const u8) !void {
    out.* = try crawledOf(arena, try freight.api.crawlSource(collection orelse return error.InvalidArgument, arena, try cresult.span(source)));
}

fn crawledOf(arena: std.mem.Allocator, x: freight.api.Crawled) !c.FerryFreightCrawled {
    const listed = try arena.alloc(c.FerryFile, x.listing.files.len);
    for (x.listing.files, listed) |f, *o| o.* = .{ .path = try cresult.z(arena, f.path), .size = f.size, .mtime = try cresult.z(arena, f.mtime) };
    const dirs = try arena.alloc([*c]const u8, x.listing.dirs.len);
    for (x.listing.dirs, dirs) |d, *o| o.* = try cresult.z(arena, d);
    return .{
        .source = try cresult.z(arena, x.source),
        .url = try cresult.z(arena, x.url),
        .outcome = @backingInt(x.outcome),
        .skipped = if (x.outcome == .skipped) @backingInt(x.outcome.skipped) else 0,
        .failure = if (x.outcome == .failed) codeOf(freight.api.crawlFailure(x.outcome.failed)) else c.FERRY_ERROR_NONE,
        .listing = .{ .files = listed.ptr, .file_count = listed.len, .dirs = dirs.ptr, .dir_count = dirs.len },
        .crawl_ms = x.crawl_ms,
        .requests = x.requests,
        .reused = x.reused,
    };
}

// Racing and downloads.
const Fetcher = freight.api.Fetcher;

export fn ferry_freight_open(collection: ?*Collection) ?*Fetcher {
    return Fetcher.open(collection orelse return fail(?*Fetcher, error.InvalidArgument, null)) catch |e| fail(?*Fetcher, e, null);
}
export fn ferry_freight_close(fetcher: ?*Fetcher) void {
    (fetcher orelse return).close();
}
export fn ferry_freight_race(fetcher: ?*Fetcher, urls: ?[*]const ?[*:0]const u8, count: usize) ?*const c.FerryFreightUrls {
    return made(c.FerryFreightUrls, raced, .{ fetcher, urls, count });
}
fn raced(arena: std.mem.Allocator, out: *c.FerryFreightUrls, fetcher: ?*Fetcher, urls: ?[*]const ?[*:0]const u8, count: usize) !void {
    const ordered = try (fetcher orelse return error.InvalidArgument).race(arena, try cresult.spans(arena, urls, count));
    const items = try arena.alloc([*c]const u8, ordered.len);
    for (ordered, items) |u, *o| o.* = try cresult.z(arena, u);
    out.* = .{ .items = items.ptr, .count = items.len };
}
export fn ferry_freight_lost(fetcher: ?*Fetcher, url: ?[*:0]const u8) c_int {
    const f = fetcher orelse return fail(c_int, error.InvalidArgument, -1);
    f.lost(cresult.span(url) catch |e| return fail(c_int, e, -1)) catch |e| return fail(c_int, e, -1);
    return 0;
}
export fn ferry_freight_download(fetcher: ?*Fetcher, wanted: ?[*]const c.FerryFreightWanted, count: usize, done_keys: ?[*]const ?[*:0]const u8, done_count: usize) ?*const c.FerryFreightDownloaded {
    return made(c.FerryFreightDownloaded, downloaded, .{ fetcher, wanted, count, done_keys, done_count });
}
fn downloaded(arena: std.mem.Allocator, out: *c.FerryFreightDownloaded, fetcher: ?*Fetcher, wanted: ?[*]const c.FerryFreightWanted, count: usize, done_keys: ?[*]const ?[*:0]const u8, done_count: usize) !void {
    const given = try arena.alloc(freight.api.Wanted, count);
    if (count > 0) for ((wanted orelse return error.InvalidArgument)[0..count], given) |w, *o| {
        o.* = .{ .key = try cresult.span(w.key) };
    };
    const finished = try cresult.spans(arena, done_keys, done_count);
    const done = try (fetcher orelse return error.InvalidArgument).download(arena, given, finished);
    out.* = .{
        .fetched = done.fetched,
        .kept = done.kept,
        .deleted = done.deleted,
        .failed = done.failed,
        .away = done.away,
        .no_room = done.no_room,
        .held = done.held,
        .replan = done.replan,
        .failure = if (done.failure) |e| codeOf(e) else c.FERRY_ERROR_NONE,
    };
}
export fn ferry_freight_progress(fetcher: ?*Fetcher) ?*const c.FerryFreightProgress {
    return made(c.FerryFreightProgress, progressOf, .{fetcher});
}
fn progressOf(arena: std.mem.Allocator, out: *c.FerryFreightProgress, fetcher: ?*Fetcher) !void {
    const p = try (fetcher orelse return error.InvalidArgument).progress(arena);
    out.* = if (p) |x| .{ .key = try cresult.z(arena, x.key), .done = x.done, .size = x.size } else .{ .key = null, .done = 0, .size = 0 };
}
export fn ferry_freight_hold(fetcher: ?*Fetcher, held: bool) void {
    (fetcher orelse return).hold(held);
}
export fn ferry_freight_stop(fetcher: ?*Fetcher) void {
    (fetcher orelse return).stop();
}
export fn ferry_freight_start(fetcher: ?*Fetcher) void {
    (fetcher orelse return).start();
}
export fn ferry_freight_recheck(fetcher: ?*Fetcher) void {
    (fetcher orelse return).recheck();
}
export fn ferry_freight_unwant(fetcher: ?*Fetcher, key: ?[*:0]const u8) c_int {
    const f = fetcher orelse return fail(c_int, error.InvalidArgument, -1);
    return succeeded(f.unwant(cresult.span(key) catch |e| return fail(c_int, e, -1)));
}

/// A result of type `T`, made by `f(arena, out, args...)`; NULL failing,
/// saying why.
const made = cresult.made;

/// An error's number, for a result's field, as ferry.h numbers it.
fn codeOf(e: anyerror) c.FerryError {
    return @intCast(@backingInt(ferry.cresult.codeOf(e)));
}

test "the header declares the interface's functions, in its order" {
    var declared = std.mem.tokenizeScalar(u8, @embedFile("ferry_freight.h text"), '\n');
    var exported = std.mem.splitSequence(u8, @embedFile("capi.zig"), "\nexport fn ");
    _ = exported.next();
    while (exported.next()) |rest| {
        const name = rest[0..std.mem.indexOfScalar(u8, rest, '(').?];
        while (declared.next()) |line| {
            if (std.mem.startsWith(u8, line, "//") or std.mem.startsWith(u8, line, "typedef") or line[0] == ' ') continue;
            const open = std.mem.indexOf(u8, line, "(") orelse continue;
            const start = std.mem.lastIndexOfAny(u8, line[0..open], " *") orelse continue;
            try std.testing.expectEqualStrings(name, line[start + 1 .. open]);
            break;
        } else return error.Undeclared;
    }
    // Nothing declared past the last export.
    while (declared.next()) |line| {
        if (line[0] != ' ' and !std.mem.startsWith(u8, line, "//") and std.mem.indexOf(u8, line, "ferry_freight_") != null and std.mem.indexOf(u8, line, "(") != null) return error.Unexported;
    }
}

test "a failure says why through libferry's ferry_error, numbered by its name" {
    const ferry_error = @extern(*const fn () callconv(.c) c.FerryError, .{ .name = "ferry_error" });
    try std.testing.expect(fail(?*const c.FerryFreightCrawls, error.InvalidArgument, null) == null);
    try std.testing.expectEqual(@as(c.FerryError, c.FERRY_ERROR_INVALID_ARGUMENT), ferry_error());
    try std.testing.expect(fail(?*const c.FerryFreightCrawls, error.ConnectionRefused, null) == null);
    try std.testing.expectEqual(@as(c.FerryError, c.FERRY_ERROR_OTHER), ferry_error());
}

test "a crawl given no collection fails, saying why" {
    try std.testing.expect(ferry_freight_crawl(null) == null);
    const ferry_error = @extern(*const fn () callconv(.c) c.FerryError, .{ .name = "ferry_error" });
    try std.testing.expectEqual(@as(c.FerryError, c.FERRY_ERROR_INVALID_ARGUMENT), ferry_error());
    try std.testing.expectEqual(@as(c.FerryError, c.FERRY_ERROR_NO_LIBRARY), codeOf(error.NoLibrary));
    try std.testing.expectEqual(@as(c.FerryError, c.FERRY_ERROR_UNREACHABLE), codeOf(error.Unreachable));
}

test "a fetcher's calls without their handles fail, saying why" {
    try std.testing.expect(ferry_freight_open(null) == null);
    try std.testing.expect(ferry_freight_download(null, null, 0, null, 0) == null);
    try std.testing.expectEqual(@as(c_int, -1), ferry_freight_lost(null, "http://hal"));
    ferry_freight_hold(null, true);
}

fn succeeded(result: anyerror!void) c_int {
    result catch |e| return fail(c_int, e, -1);
    return 0;
}

const Server = freight.server.Server;

/// A C caller's folders, borrowed for the call.
fn foldersOf(arena: std.mem.Allocator, folders: ?[*]const c.FerryFreightFolder, count: usize) ![]freight.server.Folder {
    const given = try arena.alloc(freight.server.Folder, count);
    for (given, 0..) |*o, i| {
        const f = (folders orelse return error.InvalidArgument)[i];
        o.* = .{ .prefix = try cresult.span(f.prefix), .path = try cresult.span(f.path) };
    }
    return given;
}

export fn ferry_freight_serve(collection: ?*Collection, host: ?[*:0]const u8, folders: ?[*]const c.FerryFreightFolder, count: usize, policy: c.FerryFreightPolicy, context: ?*anyopaque) ?*Server {
    const col = collection orelse return fail(?*Server, error.InvalidArgument, null);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const at = cresult.span(host) catch |e| return fail(?*Server, e, null);
    const given = foldersOf(arena.allocator(), folders, count) catch |e| return fail(?*Server, e, null);
    // The app's policy, as C calls it, behind one of the server's own.
    const p = gpa.create(CPolicy) catch |e| return fail(?*Server, e, null);
    p.* = .{ .function = policy, .context = context };
    const options: freight.server.Options = if (policy != null) .{ .policy = .{ .context = p, .function = CPolicy.access } } else .{};
    const s = Server.open(col, at, given, options) catch |e| {
        gpa.destroy(p);
        return fail(?*Server, e, null);
    };
    s.owned = p;
    return s;
}

/// An app's C policy, asked with a request's mount and the address it came
/// from as C strings.
const CPolicy = struct {
    function: c.FerryFreightPolicy,
    context: ?*anyopaque,

    fn access(context: ?*anyopaque, from: std.Io.net.IpAddress, mount: []const u8) freight.access.Access {
        const p: *CPolicy = @ptrCast(@alignCast(context.?));
        var mount_buf: [256]u8 = undefined;
        var from_buf: [64]u8 = undefined;
        const m = std.fmt.bufPrintSentinel(&mount_buf, "{s}", .{mount}, 0) catch return .refused;
        const at = std.fmt.bufPrintSentinel(&from_buf, "{f}", .{from}, 0) catch return .refused;
        const answer = p.function.?(p.context, m.ptr, at.ptr, @import("ferry").net.web.local(from));
        return std.enums.fromInt(freight.access.Access, answer) orelse .refused;
    }
};

export fn ferry_freight_set_folders(server: ?*Server, folders: ?[*]const c.FerryFreightFolder, count: usize) c_int {
    const s = server orelse return fail(c_int, error.InvalidArgument, -1);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const given = foldersOf(arena.allocator(), folders, count) catch |e| return fail(c_int, e, -1);
    return succeeded(s.setFolders(given));
}
export fn ferry_freight_server_port(server: ?*Server) c_int {
    return (server orelse return fail(c_int, error.InvalidArgument, -1)).port();
}
export fn ferry_freight_stop_serving(server: ?*Server) void {
    const s = server orelse return;
    const owned = s.owned;
    s.close();
    if (owned) |p| gpa.destroy(@as(*CPolicy, @ptrCast(@alignCast(p))));
}
