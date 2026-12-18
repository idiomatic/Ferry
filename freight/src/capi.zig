//! Freight's C interface ([freight.h](../include/freight.h)):
//! its API ([api.zig](api.zig)) in the header's own types, translated, beside
//! libferry, whose `ferry_free` frees its results and whose `ferry_error`
//! says why one failed; Freight over a collection a handle
//! (`freight_attach`).

const std = @import("std");
const ferry = @import("ferry");
const freight = @import("freight");
const Collection = ferry.api.Collection;
const gpa = std.heap.c_allocator;
const cresult = ferry.cresult;
const Result = cresult.Result;
const c = @import("freight.h");
/// The header's types, for an app's own C interface beside it (its
/// `FreightApp`).
pub const header = c;

comptime {
    sameAsHeader(freight.api.Skipped, "FREIGHT_SKIPPED_");
    sameAsHeader(freight.api.CrawlOutcome, "FREIGHT_CRAWL_");
    sameAsHeader(freight.api.SourceOrigin, "FREIGHT_SOURCE_");
    sameAsHeader(freight.access.Access, "FREIGHT_");
    // A last crawl's outcomes, after none.
    if (c.FREIGHT_LAST_NONE != 0) @compileError("FREIGHT_LAST_NONE differs from the header's");
    for (@typeInfo(freight.sources.Outcome).@"union".field_names, 1..) |name, i| {
        var upper: [name.len]u8 = undefined;
        _ = std.ascii.upperString(&upper, name);
        if (@field(c, "FREIGHT_LAST_" ++ upper) != i) @compileError("FREIGHT_LAST_" ++ upper ++ " differs from the header's");
    }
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

// Freight over a collection, with its app.

/// Freight as C holds it, its app's scheme copied, as a C caller's is
/// borrowed.
const Handle = struct {
    freight: freight.Freight,
    scheme: []u8,
};

export fn freight_attach(collection: ?*Collection, app: ?*const c.FreightApp) ?*Handle {
    return attach(collection orelse return fail(?*Handle, error.InvalidArgument, null), app orelse return fail(?*Handle, error.InvalidArgument, null)) catch |e| fail(?*Handle, e, null);
}
fn attach(collection: *Collection, app: *const c.FreightApp) !*Handle {
    const scheme = try gpa.dupe(u8, try cresult.span(app.device_scheme));
    errdefer gpa.free(scheme);
    const f = freight.Freight.init(collection, .{ .device_scheme = scheme }) catch return error.InvalidArgument;
    const h = try gpa.create(Handle);
    h.* = .{ .freight = f, .scheme = scheme };
    return h;
}
export fn freight_detach(handle: ?*Handle) void {
    const h = handle orelse return;
    gpa.free(h.scheme);
    gpa.destroy(h);
}

/// The Freight a handle holds, `InvalidArgument` for none.
fn of(handle: ?*Handle) error{InvalidArgument}!freight.Freight {
    return (handle orelse return error.InvalidArgument).freight;
}

// Sources and copies.
export fn freight_sources(handle: ?*Handle) ?*const c.FreightSources {
    return made(c.FreightSources, sourcesOf, .{handle});
}
fn sourcesOf(arena: std.mem.Allocator, out: *c.FreightSources, handle: ?*Handle) !void {
    const all = try freight.api.sources(try of(handle), arena);
    const items = try arena.alloc(c.FreightSource, all.len);
    for (all, items) |src, *o| o.* = try sourceFrom(arena, src);
    out.* = .{ .items = items.ptr, .count = items.len };
}

fn sourceFrom(arena: std.mem.Allocator, src: freight.api.Source) !c.FreightSource {
    const path = try arena.alloc([*c]const u8, src.path.len);
    for (src.path, path) |seg, *x| x.* = try cresult.z(arena, seg);
    const settings = try arena.alloc(c.FreightSetting, src.settings.len);
    for (src.settings, settings) |f, *x| x.* = .{ .name = try cresult.z(arena, f.name), .value = try cresult.z(arena, f.value) };
    const gone = try arena.alloc(c.FreightUnavailable, src.unavailable.len);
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
        .last = if (src.last) |l| @intCast(@as(u32, @backingInt(std.meta.activeTag(l.outcome))) + 1) else c.FREIGHT_LAST_NONE,
        .last_ms = if (src.last) |l| l.ms else 0,
        .last_failure = if (src.last) |l| switch (l.outcome) {
            .failed => |f| codeOf(f.err),
            .crawled, .away, .declined => c.FERRY_ERROR_NONE,
        } else c.FERRY_ERROR_NONE,
        .last_cause = try cresult.z(arena, if (src.last) |l| switch (l.outcome) {
            .failed => |f| f.cause,
            .declined => |d| d.cause,
            .crawled, .away => "",
        } else ""),
    };
}
export fn freight_add_source(handle: ?*Handle, url: ?[*:0]const u8, settings: ?[*]const c.FreightSetting, setting_count: usize) c_int {
    return succeeded(addSource(handle, url, settings, setting_count));
}
fn addSource(handle: ?*Handle, url: ?[*:0]const u8, settings: ?[*]const c.FreightSetting, setting_count: usize) !void {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    try freight.api.addSource(try of(handle), try cresult.span(url), try settingsOf(arena.allocator(), settings, setting_count));
}
export fn freight_add_moved_source(handle: ?*Handle, source: ?[*:0]const u8, url: ?[*:0]const u8) c_int {
    const col = of(handle) catch |e| return fail(c_int, e, -1);
    return succeeded(freight.api.addMovedSource(col, cresult.span(source) catch |e| return fail(c_int, e, -1), cresult.span(url) catch |e| return fail(c_int, e, -1)));
}
export fn freight_set_source_settings(handle: ?*Handle, source: ?[*:0]const u8, settings: ?[*]const c.FreightSetting, setting_count: usize) c_int {
    return succeeded(setSourceSettings(handle, source, settings, setting_count));
}
fn setSourceSettings(handle: ?*Handle, source: ?[*:0]const u8, settings: ?[*]const c.FreightSetting, setting_count: usize) !void {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    try freight.api.setSourceSettings(try of(handle), try cresult.span(source), try settingsOf(arena.allocator(), settings, setting_count));
}
export fn freight_name_source(handle: ?*Handle, source: ?[*:0]const u8, name: ?[*:0]const u8) c_int {
    const col = of(handle) catch |e| return fail(c_int, e, -1);
    return succeeded(freight.api.nameSource(col, cresult.span(source) catch |e| return fail(c_int, e, -1), cresult.span(name) catch |e| return fail(c_int, e, -1)));
}
export fn freight_remove_source(handle: ?*Handle, source: ?[*:0]const u8) c_int {
    const col = of(handle) catch |e| return fail(c_int, e, -1);
    return succeeded(freight.api.removeSource(col, cresult.span(source) catch |e| return fail(c_int, e, -1)));
}
export fn freight_set_downloads_folder(handle: ?*Handle, path: ?[*:0]const u8) ?*const c.FreightSource {
    return made(c.FreightSource, downloadsFolder, .{ handle, path });
}
fn downloadsFolder(arena: std.mem.Allocator, out: *c.FreightSource, handle: ?*Handle, path: ?[*:0]const u8) !void {
    out.* = try sourceFrom(arena, try freight.api.setDownloadsFolder(try of(handle), arena, try cresult.span(path)));
}
export fn freight_file_download(handle: ?*Handle, record: ?*const c.FreightCopyRecord) c_int {
    const col = of(handle) catch |e| return fail(c_int, e, -1);
    const r = record orelse return fail(c_int, error.InvalidArgument, -1);
    return succeeded(freight.api.fileDownload(col, .{ .path = cresult.span(r.path) catch |e| return fail(c_int, e, -1), .key = cresult.span(r.key) catch |e| return fail(c_int, e, -1) }));
}
export fn freight_unfile_download(handle: ?*Handle, path: ?[*:0]const u8) c_int {
    const col = of(handle) catch |e| return fail(c_int, e, -1);
    return succeeded(freight.api.unfileDownload(col, cresult.span(path) catch |e| return fail(c_int, e, -1)));
}
export fn freight_remove_unavailable(handle: ?*Handle, source: ?[*:0]const u8, dir: ?[*:0]const u8) c_int {
    const col = of(handle) catch |e| return fail(c_int, e, -1);
    return succeeded(freight.api.removeUnavailable(col, cresult.span(source) catch |e| return fail(c_int, e, -1), cresult.span(dir) catch |e| return fail(c_int, e, -1)));
}
export fn freight_copies(handle: ?*Handle, key: ?[*:0]const u8) ?*const c.FreightCopies {
    return made(c.FreightCopies, copiesOf, .{ handle, key });
}
fn copiesOf(arena: std.mem.Allocator, out: *c.FreightCopies, handle: ?*Handle, key: ?[*:0]const u8) !void {
    out.* = try copiesFrom(arena, try freight.api.copies(try of(handle), arena, try cresult.span(key)));
}

fn copiesFrom(arena: std.mem.Allocator, all: []const freight.api.Copy) !c.FreightCopies {
    const items = try arena.alloc(c.FreightCopy, all.len);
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
export fn freight_file_copies(handle: ?*Handle, source: ?[*:0]const u8, listing: ?*const c.FreightListing, records: ?[*]const c.FreightCopyRecord, count: usize) ?*const c.FreightFiled {
    return made(c.FreightFiled, fileCopies, .{ handle, source, listing, records, count });
}
fn fileCopies(arena: std.mem.Allocator, out: *c.FreightFiled, handle: ?*Handle, source: ?[*:0]const u8, listing: ?*const c.FreightListing, records: ?[*]const c.FreightCopyRecord, count: usize) !void {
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
    const filed = try freight.api.fileCopies(try of(handle), try cresult.span(source), .{ .files = listed, .dirs = dirs }, recs);
    out.* = .{ .added = filed.added, .changed = filed.changed, .removed = filed.removed, .kept_unavailable = filed.kept_unavailable };
}

// Crawling's schedule.
export fn freight_mark_crawled(handle: ?*Handle, source: ?[*:0]const u8) c_int {
    const col = of(handle) catch |e| return fail(c_int, e, -1);
    return succeeded(freight.api.markCrawled(col, cresult.span(source) catch |e| return fail(c_int, e, -1)));
}
export fn freight_set_crawl_interval(collection: ?*Collection, hours: u32) c_int {
    return succeeded(freight.api.setCrawlInterval(collection orelse return fail(c_int, error.InvalidArgument, -1), hours));
}
export fn freight_crawl_interval(collection: ?*Collection) c_int {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const hours = freight.api.crawlInterval(collection orelse return fail(c_int, error.InvalidArgument, -1), arena.allocator()) catch |e| return fail(c_int, e, -1);
    return @intCast(@min(hours, std.math.maxInt(c_int)));
}
export fn freight_forget_device(handle: ?*Handle, device: ?[*:0]const u8) c_int {
    const col = of(handle) catch |e| return fail(c_int, e, -1);
    return succeeded(freight.api.forgetDevice(col, cresult.span(device) catch |e| return fail(c_int, e, -1)));
}
fn settingsOf(arena: std.mem.Allocator, settings: ?[*]const c.FreightSetting, count: usize) ![]const freight.api.Setting {
    if (count == 0) return &.{};
    const all = settings orelse return error.InvalidArgument;
    const out = try arena.alloc(freight.api.Setting, count);
    for (out, all[0..count]) |*o, x| o.* = .{ .name = try cresult.span(x.name), .value = try cresult.span(x.value) };
    return out;
}

export fn freight_crawl(handle: ?*Handle) ?*const c.FreightCrawls {
    return made(c.FreightCrawls, crawls, .{ handle, freight.api.crawl });
}
export fn freight_crawl_due(handle: ?*Handle) ?*const c.FreightCrawls {
    return made(c.FreightCrawls, crawls, .{ handle, freight.api.crawlDue });
}
export fn freight_crawl_source(handle: ?*Handle, source: ?[*:0]const u8) ?*const c.FreightCrawled {
    return made(c.FreightCrawled, crawlSource, .{ handle, source });
}

fn crawls(arena: std.mem.Allocator, out: *c.FreightCrawls, handle: ?*Handle, comptime f: anytype) !void {
    const all = try f(try of(handle), arena);
    const items = try arena.alloc(c.FreightCrawled, all.len);
    for (all, items) |x, *o| o.* = try crawledOf(arena, x);
    out.* = .{ .items = items.ptr, .count = items.len };
}

fn crawlSource(arena: std.mem.Allocator, out: *c.FreightCrawled, handle: ?*Handle, source: ?[*:0]const u8) !void {
    out.* = try crawledOf(arena, try freight.api.crawlSource(try of(handle), arena, try cresult.span(source)));
}

fn crawledOf(arena: std.mem.Allocator, x: freight.api.Crawled) !c.FreightCrawled {
    const listed = try arena.alloc(c.FreightFile, x.listing.files.len);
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

export fn freight_open(handle: ?*Handle) ?*Fetcher {
    return Fetcher.open(of(handle) catch |e| return fail(?*Fetcher, e, null)) catch |e| fail(?*Fetcher, e, null);
}
export fn freight_close(fetcher: ?*Fetcher) void {
    (fetcher orelse return).close();
}
export fn freight_race(fetcher: ?*Fetcher, urls: ?[*]const ?[*:0]const u8, count: usize) ?*const c.FreightUrls {
    return made(c.FreightUrls, raced, .{ fetcher, urls, count });
}
fn raced(arena: std.mem.Allocator, out: *c.FreightUrls, fetcher: ?*Fetcher, urls: ?[*]const ?[*:0]const u8, count: usize) !void {
    const ordered = try (fetcher orelse return error.InvalidArgument).race(arena, try cresult.spans(arena, urls, count));
    const items = try arena.alloc([*c]const u8, ordered.len);
    for (ordered, items) |u, *o| o.* = try cresult.z(arena, u);
    out.* = .{ .items = items.ptr, .count = items.len };
}
export fn freight_lost(fetcher: ?*Fetcher, url: ?[*:0]const u8) c_int {
    const f = fetcher orelse return fail(c_int, error.InvalidArgument, -1);
    f.lost(cresult.span(url) catch |e| return fail(c_int, e, -1)) catch |e| return fail(c_int, e, -1);
    return 0;
}
export fn freight_download(fetcher: ?*Fetcher, wanted: ?[*]const c.FreightWanted, count: usize, done_keys: ?[*]const ?[*:0]const u8, done_count: usize) ?*const c.FreightDownloaded {
    return made(c.FreightDownloaded, downloaded, .{ fetcher, wanted, count, done_keys, done_count });
}
fn downloaded(arena: std.mem.Allocator, out: *c.FreightDownloaded, fetcher: ?*Fetcher, wanted: ?[*]const c.FreightWanted, count: usize, done_keys: ?[*]const ?[*:0]const u8, done_count: usize) !void {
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
        .away_source = if (done.away_source) |s| try cresult.z(arena, s) else null,
        .no_room = done.no_room,
        .held = done.held,
        .replan = done.replan,
        .failure = if (done.failure) |e| codeOf(e) else c.FERRY_ERROR_NONE,
        .failed_key = if (done.failed_key) |k| try cresult.z(arena, k) else null,
        .failed_path = if (done.failed_path) |p| try cresult.z(arena, p) else null,
    };
}
export fn freight_progress(fetcher: ?*Fetcher) ?*const c.FreightProgress {
    return made(c.FreightProgress, progressOf, .{fetcher});
}
fn progressOf(arena: std.mem.Allocator, out: *c.FreightProgress, fetcher: ?*Fetcher) !void {
    const p = try (fetcher orelse return error.InvalidArgument).progress(arena);
    out.* = if (p) |x| .{ .key = try cresult.z(arena, x.key), .done = x.done, .size = x.size } else .{ .key = null, .done = 0, .size = 0 };
}
export fn freight_hold(fetcher: ?*Fetcher, held: bool) void {
    (fetcher orelse return).hold(held);
}
export fn freight_stop(fetcher: ?*Fetcher) void {
    (fetcher orelse return).stop();
}
export fn freight_start(fetcher: ?*Fetcher) void {
    (fetcher orelse return).start();
}
export fn freight_recheck(fetcher: ?*Fetcher) void {
    (fetcher orelse return).recheck();
}
export fn freight_unwant(fetcher: ?*Fetcher, key: ?[*:0]const u8) c_int {
    const f = fetcher orelse return fail(c_int, error.InvalidArgument, -1);
    return succeeded(f.unwant(cresult.span(key) catch |e| return fail(c_int, e, -1)));
}
/// Any thread: free space read by the app's `reader` from now on (null:
/// the system's again), as `volumes.readFreeBy`.
export fn freight_read_free_space(reader: c.FreightFreeSpace) void {
    freight.volumes.readFreeBy(reader);
}

/// A result of type `T`, made by `f(arena, out, args...)`; NULL failing,
/// saying why.
const made = cresult.made;

/// An error's number, for a result's field, as ferry.h numbers it.
fn codeOf(e: anyerror) c.FerryError {
    return @intCast(@backingInt(ferry.cresult.codeOf(e)));
}

test "the header declares the interface's functions, in its order" {
    var declared = std.mem.tokenizeScalar(u8, @embedFile("freight.h text"), '\n');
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
        if (line[0] != ' ' and !std.mem.startsWith(u8, line, "//") and std.mem.indexOf(u8, line, "freight_") != null and std.mem.indexOf(u8, line, "(") != null) return error.Unexported;
    }
}

test "a failure says why through libferry's ferry_error, numbered by its name" {
    const ferry_error = @extern(*const fn () callconv(.c) c.FerryError, .{ .name = "ferry_error" });
    try std.testing.expect(fail(?*const c.FreightCrawls, error.InvalidArgument, null) == null);
    try std.testing.expectEqual(@as(c.FerryError, c.FERRY_ERROR_INVALID_ARGUMENT), ferry_error());
    try std.testing.expect(fail(?*const c.FreightCrawls, error.ConnectionRefused, null) == null);
    try std.testing.expectEqual(@as(c.FerryError, c.FERRY_ERROR_OTHER), ferry_error());
}

test "Freight attached to no collection, or a crawl given no Freight, fails, saying why" {
    try std.testing.expect(freight_attach(null, &.{ .device_scheme = "sampledevice" }) == null);
    try std.testing.expect(freight_crawl(null) == null);
    const ferry_error = @extern(*const fn () callconv(.c) c.FerryError, .{ .name = "ferry_error" });
    try std.testing.expectEqual(@as(c.FerryError, c.FERRY_ERROR_INVALID_ARGUMENT), ferry_error());
    try std.testing.expectEqual(@as(c.FerryError, c.FERRY_ERROR_NO_LIBRARY), codeOf(error.NoLibrary));
    try std.testing.expectEqual(@as(c.FerryError, c.FERRY_ERROR_UNREACHABLE), codeOf(error.Unreachable));
}

test "Freight attached with https its device scheme fails, saying why" {
    var threaded: std.Io.Threaded = .init(std.testing.allocator, .{});
    defer threaded.deinit();
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const suite = try ferry.api.Suite.open(std.testing.allocator, threaded.io(), freight.sample_app, try std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}", .{tmp.sub_path}), null, null);
    defer suite.close();
    const collection = try Collection.open(suite, try suite.createLibrary(arena, "Home"));
    defer collection.close();
    try std.testing.expect(freight_attach(collection, &.{ .device_scheme = "https" }) == null);
    const ferry_error = @extern(*const fn () callconv(.c) c.FerryError, .{ .name = "ferry_error" });
    try std.testing.expectEqual(@as(c.FerryError, c.FERRY_ERROR_INVALID_ARGUMENT), ferry_error());
    const attached = freight_attach(collection, &.{ .device_scheme = "sampledevice" }) orelse return error.Unattached;
    freight_detach(attached);
}

test "a fetcher's calls without their handles fail, saying why" {
    try std.testing.expect(freight_open(null) == null);
    try std.testing.expect(freight_download(null, null, 0, null, 0) == null);
    try std.testing.expectEqual(@as(c_int, -1), freight_lost(null, "http://hal"));
    freight_hold(null, true);
}

fn succeeded(result: anyerror!void) c_int {
    result catch |e| return fail(c_int, e, -1);
    return 0;
}

const Server = freight.server.Server;

/// A C caller's folders, borrowed for the call.
fn foldersOf(arena: std.mem.Allocator, folders: ?[*]const c.FreightFolder, count: usize) ![]freight.server.Folder {
    const given = try arena.alloc(freight.server.Folder, count);
    for (given, 0..) |*o, i| {
        const f = (folders orelse return error.InvalidArgument)[i];
        o.* = .{ .prefix = try cresult.span(f.prefix), .path = try cresult.span(f.path) };
    }
    return given;
}

comptime {
    std.debug.assert(c.FREIGHT_NETWORK == @backingInt(freight.server.Audience.network));
    std.debug.assert(c.FREIGHT_THIS_DEVICE == @backingInt(freight.server.Audience.this_device));
}

export fn freight_serve(collection: ?*Collection, host: ?[*:0]const u8, folders: ?[*]const c.FreightFolder, count: usize, audience: c.FreightAudience, policy: c.FreightPolicy, context: ?*anyopaque) ?*Server {
    const col = collection orelse return fail(?*Server, error.InvalidArgument, null);
    const reach = std.enums.fromInt(freight.server.Audience, audience) orelse return fail(?*Server, error.InvalidArgument, null);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const at = cresult.span(host) catch |e| return fail(?*Server, e, null);
    const given = foldersOf(arena.allocator(), folders, count) catch |e| return fail(?*Server, e, null);
    // The app's policy, as C calls it, behind one of the server's own.
    const p = gpa.create(CPolicy) catch |e| return fail(?*Server, e, null);
    p.* = .{ .function = policy, .context = context };
    const options: freight.server.Options = .{
        .policy = if (policy != null) .{ .context = p, .function = CPolicy.access } else null,
        .audience = reach,
    };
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
    function: c.FreightPolicy,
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

export fn freight_set_folders(server: ?*Server, folders: ?[*]const c.FreightFolder, count: usize) c_int {
    const s = server orelse return fail(c_int, error.InvalidArgument, -1);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const given = foldersOf(arena.allocator(), folders, count) catch |e| return fail(c_int, e, -1);
    return succeeded(s.setFolders(given));
}
export fn freight_server_port(server: ?*Server) c_int {
    return (server orelse return fail(c_int, error.InvalidArgument, -1)).port();
}
export fn freight_stop_serving(server: ?*Server) void {
    const s = server orelse return;
    const owned = s.owned;
    s.close();
    if (owned) |p| gpa.destroy(@as(*CPolicy, @ptrCast(@alignCast(p))));
}
