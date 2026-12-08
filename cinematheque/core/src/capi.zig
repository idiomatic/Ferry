//! A C interface to the library, for apps in other languages (Swift, for the
//! Apple players), beside Ferry's, on one copy of the core. Results are the
//! header's structs, or strings, each freed whole by Ferry's `ferry_free`;
//! on failure, functions return null (or -1), and Ferry's `ferry_error` and
//! `ferry_error_name` say why. See include/cinematheque.h, and
//! include/README.md, which documents it.
//!
//! Threads: functions on a library, except those marked as long, belong to
//! one thread (the app's main one), on the library's own connection. Long
//! ones (crawling, syncing, describing) may run on any thread, each on a
//! connection of its own. Only one connection writes as this device at a
//! time: long ones wait for each other, and other writes fail with `Busy`
//! while one runs, but for progress and lists, which don't need to.

pub const std = @import("std");

/// Warnings too, not errors alone (a release build's default), on the
/// apps' stderr: what's slow says so (copy racing, say).
pub const std_options: std.Options = .{ .log_level = .warn };
const Io = std.Io;
pub const sources_ = @import("freight").sources;
pub const app = @import("app/app.zig");
pub const art = @import("art/art.zig");
pub const Host = @import("ferry").net.host.Host;
pub const race = @import("freight").race;
pub const download = @import("freight").download;
pub const views = @import("views/views.zig");
const freight_api = @import("freight").api;
const ferry_api = @import("ferry").api;

// Ferry's own C interfaces, exported beside this one, on the same core, so
// the suite and collection pass between them.
comptime {
    _ = @import("ferry_c");
    _ = @import("freight_c");
}
// What the library holds of serving, pairing, and syncing, from their parts.

pub const gpa = std.heap.c_allocator;

/// The header's types, as C has them.
pub const c = @import("cinematheque.h");
/// Ferry's, for an app's own C interface beside it: results freed by
/// `ferry_free`, errors told by `ferry_set_error`.
pub const cresult = @import("ferry").cresult;
pub const fail = cresult.fail;
pub const z = cresult.z;

/// A result of type `T` for C, freed whole by `ferry_free`: `f(lib, arena,
/// out, args...)` fills `out`, allocating what it points to in `arena`.
pub fn made(comptime T: type, lib: *Library, comptime f: anytype, args: anytype) ?*const T {
    const Call = struct {
        fn call(arena: std.mem.Allocator, out: *T, l: *Library, rest: @TypeOf(args)) !void {
            return @call(.auto, f, .{ l, arena, out } ++ rest);
        }
    };
    return cresult.made(T, Call.call, .{ lib, args });
}

/// A long operation's steps, as C has them.
pub fn stepsOf(s: *const art.Steps) c.cq_steps_state {
    return .{ .phase = @backingInt(s.phase.load(.acquire)), .done = s.count.done.load(.monotonic), .total = s.count.total.load(.monotonic) };
}

comptime {
    // The header's phases are art's, in order.
    for (@typeInfo(art.Steps.Phase).@"enum".field_names, 0..) |name, i| {
        var upper: [name.len]u8 = undefined;
        _ = std.ascii.upperString(&upper, name);
        if (@field(c, "CQ_PHASE_" ++ upper) != i) @compileError("cq_phase differs from art.Steps.Phase at " ++ name);
    }
}

pub const Library = struct {
    threaded: Io.Threaded,
    arena_state: std.heap.ArenaAllocator,
    /// Its data directory, if given; else Ferry's suite finds it.
    dir: ?[]const u8 = null,
    /// The suite as Ferry's API opens it, for the apps to call it directly
    /// (`cq_ferry_suite`), and its collection of the library, once there's
    /// one (`cq_ferry_collection`).
    suite: ?*ferry_api.Suite = null,
    collection: ?*ferry_api.Collection = null,
    /// Whether there's a library, as other threads read it (`collection`
    /// being the main thread's alone).
    has_library: std.atomic.Value(bool) = .init(false),
    /// The library's ID, as other threads open connections on it, set
    /// before `has_library`.
    library: [32]u8 = undefined,
    /// Held while a connection writes as this device.
    writer: Io.Mutex = .init,
    /// Connections other threads have open (`connection`, and the fetcher
    /// as they use it), and whether the collection is being closed or left:
    /// closing waits for none, but refuses while any is open, and none
    /// opens while it closes.
    connections: std.atomic.Value(u32) = .init(0),
    leaving: std.atomic.Value(bool) = .init(false),
    /// Titles to describe first while a crawl runs, such as those on screen.
    priority: art.Priority = .{},
    /// How far the long operation running has come.
    steps: art.Steps = .{},
    /// Servers whose copies didn't answer lately (`cq_race`).
    racing: race.Memory = .{},
    /// Reconciling downloads (`cq_reconcile`), apart from `progress`, since
    /// it runs alongside crawls: whether it runs, whether it's asked to run
    /// again, and how far it's come, in megabytes.
    reconciling: std.atomic.Value(bool) = .init(false),
    reconcile_again: std.atomic.Value(bool) = .init(false),
    /// Freight's fetcher, on connections of its own, opened with
    /// Ferry's collection: downloads, and how far they've come.
    fetcher: ?*freight_api.Fetcher = null,
    /// Set while a stream plays (`cq_downloads_hold`): no download begins.
    hold: std.atomic.Value(bool) = .init(false),
    /// The sweep of items no describing read (`cq_describe_all`): how far
    /// it's come, apart from other long operations, as it runs beside them;
    /// and set to stop it (`cq_describe_stop`).
    sweep: art.Steps = .{},
    sweep_stop: std.atomic.Value(bool) = .init(false),

    /// Files the last pass of reconciling left for want of room, said while
    /// reconciling goes on (as syncing asks it to run again, it may not end
    /// for a while).
    no_room: std.atomic.Value(u32) = .init(0),

    /// Its `Io`, connecting as Ferry does (Ferry's
    /// ferry/net/connecting.zig), around Zig 0.17.1's panic on an
    /// interrupted connect in Debug builds, as describing fetches over HTTP.
    pub fn io(lib: *Library) Io {
        return @import("ferry").net.connecting.of(lib.threaded.io());
    }

    pub fn now(lib: *Library) u64 {
        return @intCast(Io.Timestamp.now(lib.io(), .real).toMilliseconds());
    }

    /// Ferry's collection of the library, on the main thread.
    pub fn db(lib: *Library) !*@import("ferry").api.Collection {
        return lib.collection orelse error.NoLibrary;
    }

    pub fn suiteOf(lib: *Library) !*ferry_api.Suite {
        return lib.suite orelse error.NoLibrary;
    }
};

/// What this build is (version.zig); static. Any thread: the first call
/// fills it, its version and revision the stamp object's C strings, others
/// meanwhile spinning the moment it takes.
export fn cq_version() *const c.cq_build {
    while (build_state.load(.acquire) != .filled) {
        if (build_state.cmpxchgStrong(.empty, .filling, .acquire, .monotonic) == null) {
            const info = @import("app/version.zig").info();
            build = .{ .app = @import("app/version.zig").name ++ "", .version = info.version.ptr, .revision = info.revision.ptr, .mode = @tagName(@import("builtin").mode), .zig = @import("builtin").zig_version_string };
            build_state.store(.filled, .release);
        } else std.atomic.spinLoopHint();
    }
    return &build;
}

var build: c.cq_build = undefined;
var build_state: std.atomic.Value(enum(u8) { empty, filling, filled }) = .init(.empty);

test cq_version {
    const v = cq_version();
    try std.testing.expectEqualStrings(@import("app/version.zig").name, std.mem.span(v.app));
    try std.testing.expect(std.mem.span(v.version).len > 0);
    try std.testing.expect(std.mem.span(v.revision).len > 0);
    try std.testing.expectEqualStrings(@tagName(@import("builtin").mode), std.mem.span(v.mode));
    try std.testing.expectEqualStrings(@import("builtin").zig_version_string, std.mem.span(v.zig));
    try std.testing.expectEqual(v, cq_version());
}

/// Opens this device's data directory `data_dir`; if null, `$CINEMATHEQUE_DATA`, or else
/// the default. It may not hold a library yet (see `cq_ferry_collection`).
export fn cq_open(data_dir: ?[*:0]const u8) ?*Library {
    return open(data_dir) catch |err| {
        fail(err);
        return null;
    };
}

pub fn open(data_dir: ?[*:0]const u8) !*Library {
    const lib = try gpa.create(Library);
    errdefer gpa.destroy(lib);
    lib.* = .{ .threaded = .init(gpa, .{}), .arena_state = .init(gpa) };
    errdefer lib.threaded.deinit();
    errdefer lib.arena_state.deinit();
    // Its data directory, else as its environment names one
    // (`CINEMATHEQUE_DATA`), else the platform's, as Ferry's suite finds it;
    // a replica of a build before the split migrated as it opens.
    if (data_dir) |d| lib.dir = try lib.arena_state.allocator().dupe(u8, std.mem.span(d));
    try openFerry(lib);
    errdefer closeFerry(lib);
    try openFerryCollection(lib);
    return lib;
}

/// Opens the suite through Ferry's API, on the data directory, its store
/// this library's: one identity, read once.
pub fn openFerry(lib: *Library) !void {
    // On the service type devices look for, which a mock library's
    // environment changes, as Ferry's suite finds it.
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const suite = try ferry_api.Suite.open(gpa, lib.io(), try app.ferryApp(arena.allocator()), lib.dir, null, null);
    lib.suite = suite;
}

/// Opens Ferry's collection of the library, once there's one, after its
/// replica's migrated.
pub fn openFerryCollection(lib: *Library) !void {
    if (lib.collection != null) return;
    const suite = lib.suite orelse return error.NoLibrary;
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const libraries = try suite.libraries(arena_state.allocator());
    if (libraries.len == 0) return;
    const col = try ferry_api.Collection.open(suite, libraries[0].id);
    lib.collection = col;
    errdefer closeFerryCollection(lib);
    if (col.library.len != lib.library.len) return error.Unexpected;
    @memcpy(&lib.library, col.library);
    // This device's download records of a build before, as they are now.
    try @import("keep/keep.zig").convertRecords(col, arena_state.allocator());
    const f = try freight_api.Fetcher.open(app.freight(col));
    lib.fetcher = f;
    lib.has_library.store(true, .seq_cst);
    // Held as asked while it was closed; after `has_library`, so a hold
    // asked meanwhile is applied here or by its own call.
    f.hold(lib.hold.load(.seq_cst));
}

/// Closes Ferry's collection, and its fetcher.
pub fn closeFerryCollection(lib: *Library) void {
    lib.has_library.store(false, .seq_cst);
    if (lib.fetcher) |f| f.close();
    lib.fetcher = null;
    if (lib.collection) |col| col.close();
    lib.collection = null;
}

pub fn closeFerry(lib: *Library) void {
    closeFerryCollection(lib);
    if (lib.suite) |s| s.close();
    lib.suite = null;
}

/// The suite, for an app to call Ferry's interface (ferry.h) with; it's
/// this library's, closed with it. Any thread.
export fn cq_ferry_suite(lib: *Library) ?*ferry_api.Suite {
    return lib.suite;
}

/// Ferry's collection of the library, once there's one; closed with it.
export fn cq_ferry_collection(lib: *Library) ?*ferry_api.Collection {
    return lib.collection;
}

/// Cinematheque as Freight's C interface takes an app.
const freight_app: @import("freight_c").header.FreightApp = .{ .device_scheme = app.device_scheme };

/// Cinematheque as Freight takes an app, to attach Freight to a collection
/// or reader (`freight_attach`). Any thread.
export fn cq_freight_app() *const @import("freight_c").header.FreightApp {
    return &freight_app;
}

export fn cq_close(lib: ?*Library) void {
    const l = lib orelse return;
    closeFerry(l);
    l.priority.deinit();
    l.racing.deinit(gpa);
    l.arena_state.deinit();
    l.threaded.deinit();
    gpa.destroy(l);
}

/// Runs `f(lib, arena, args...)`, returning 0, or -1 on failure.
pub fn status(lib: *Library, comptime f: anytype, args: anytype) c_int {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    _ = @call(.auto, f, .{ lib, arena_state.allocator() } ++ args) catch |err| {
        fail(err);
        return -1;
    };
    return 0;
}

/// Runs `f(collection, args...)` on Ferry's collection, a private write
/// (this person's progress): 0, or -1 on failure.
pub fn writePrivate(lib: *Library, comptime f: anytype, args: anytype) c_int {
    return status(lib, writingPrivate, .{ f, args });
}

fn writingPrivate(lib: *Library, _: std.mem.Allocator, comptime f: anytype, args: anytype) !Payload(f) {
    return @call(.auto, f, .{try lib.db()} ++ args);
}

/// What `f` returns, but its errors.
fn Payload(comptime f: anytype) type {
    return @typeInfo(@typeInfo(@TypeOf(f)).@"fn".return_type.?).error_union.payload;
}

pub const span = cresult.optional;

/// How far the long operation running has come. Any thread.
export fn cq_steps(lib: *Library) c.cq_steps_state {
    return stepsOf(&lib.steps);
}

/// Creates a library, as an app does: through Ferry's suite, then the
/// collection opened.
fn found(lib: *Library) !void {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    _ = try cq_ferry_suite(lib).?.createLibrary(arena_state.allocator(), "");
    try openFerryCollection(lib);
}

// Each part of the interface, its exports kept by importing it.
comptime {
    _ = @import("capi/membership.zig");
    _ = @import("capi/sources.zig");
    _ = @import("capi/downloads.zig");
    _ = @import("capi/long.zig");
    _ = @import("capi/browsing.zig");
    _ = @import("capi/private.zig");
}

test "the library's Ferry suite and collection: one device with it, the collection once there's a library" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var buf: [256]u8 = undefined;
    const dir = try std.fmt.bufPrintSentinel(&buf, ".zig-cache/tmp/{s}", .{tmp.sub_path}, 0);
    const lib = try open(dir);
    defer cq_close(lib);
    const suite = cq_ferry_suite(lib).?;
    try std.testing.expect(cq_ferry_collection(lib) == null);
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    // One device: the suite's is the library's.
    try found(lib);
    const collection = cq_ferry_collection(lib).?;
    // What Cinematheque writes, Ferry reads, and back.
    try collection.setField("t/m/alien/1979", "name", "Alien");
    const other = try ferry_api.Collection.open(suite, collection.library);
    defer other.close();
    try std.testing.expectEqualStrings("Alien", (try other.getFields(arena, "t/m/alien/1979"))[0].value);
    // Freight, as C attaches it, with Cinematheque's app.
    const attach = @extern(*const fn (?*ferry_api.Collection, ?*const @import("freight_c").header.FreightApp) callconv(.c) ?*anyopaque, .{ .name = "freight_attach" });
    const detach = @extern(*const fn (?*anyopaque) callconv(.c) void, .{ .name = "freight_detach" });
    detach(attach(collection, cq_freight_app()) orelse return error.TestUnexpectedResult);
}

test "a library founded alone is left at once, with a new identity, to found or pair again" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var buf: [256]u8 = undefined;
    const dir = try std.fmt.bufPrintSentinel(&buf, ".zig-cache/tmp/{s}", .{tmp.sub_path}, 0);
    const lib = try open(dir);
    defer cq_close(lib);
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const suite = cq_ferry_suite(lib).?;
    const before = try arena.dupe(u8, (try suite.status(arena)).person);
    const leave = @extern(*const fn (*Library) callconv(.c) c_int, .{ .name = "cq_leave" });
    try found(lib);
    try std.testing.expect(cq_ferry_collection(lib) != null);
    try std.testing.expectEqual(@as(c_int, 0), leave(lib));
    try std.testing.expect(cq_ferry_collection(lib) == null);
    try std.testing.expect(!lib.has_library.load(.seq_cst));
    try std.testing.expect(!std.mem.eql(u8, before, (try suite.status(arena)).person));
    try found(lib);
    try std.testing.expect(cq_ferry_collection(lib) != null);
    // As an app leaves: the collection closed on its own thread, opened
    // again as if leaving had failed, then closed and left.
    const close = @extern(*const fn (*Library) callconv(.c) c_int, .{ .name = "cq_close_collection" });
    const reopen = @extern(*const fn (*Library) callconv(.c) c_int, .{ .name = "cq_open_collection" });
    try std.testing.expectEqual(@as(c_int, 0), close(lib));
    try std.testing.expect(cq_ferry_collection(lib) == null);
    try std.testing.expectEqual(@as(c_int, 0), reopen(lib));
    try std.testing.expect(cq_ferry_collection(lib) != null);
    try std.testing.expectEqual(@as(c_int, 0), close(lib));
    try std.testing.expectEqual(@as(c_int, 0), leave(lib));
    try std.testing.expect(cq_ferry_collection(lib) == null);
}

test "browsing through the C interface: a crawled movie's tile and detail, as structs freed by ferry_free" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var buf: [256]u8 = undefined;
    const dir = try std.fmt.bufPrintSentinel(&buf, ".zig-cache/tmp/{s}", .{tmp.sub_path}, 0);
    const lib = try open(dir);
    defer cq_close(lib);
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    try found(lib);
    const collection = cq_ferry_collection(lib).?;
    const video = @import("video/video.zig");
    const id = try video.addSource(collection, "http://nas/", .{});
    const source = try sources_.findSource(app.freight(collection), arena, &id);
    _ = try video.ingest(collection, arena, source, &.{.{ .url = "http://nas/Alien%20(1979).m4v", .parent = "http://nas/", .is_dir = false, .size = 7, .mtime = "2001-01-01T00:00:00Z" }});

    const free = @extern(*const fn (?*const anyopaque) callconv(.c) void, .{ .name = "ferry_free" });
    const tiles_of = @extern(*const fn (*Library) callconv(.c) ?*const c.cq_tile_list, .{ .name = "cq_tiles" });
    const list = tiles_of(lib).?;
    defer free(list);
    try std.testing.expectEqual(@as(usize, 1), list.count);
    const tile = list.items[0];
    try std.testing.expectEqualStrings("t/m/alien/1979", std.mem.span(tile.key));
    try std.testing.expectEqualStrings("Alien", std.mem.span(tile.name));
    try std.testing.expectEqual(@as(c_int, 1979), tile.year);
    try std.testing.expectEqual(@as(c_uint, c.CQ_MOVIE), tile.kind);
    try std.testing.expectEqual(@as(c_int, -1), tile.season);
    try std.testing.expect(tile.cover == null);

    const title_of = @extern(*const fn (*Library, [*:0]const u8) callconv(.c) ?*const c.cq_title_detail, .{ .name = "cq_title" });
    const detail = title_of(lib, "t/m/alien/1979").?;
    defer free(detail);
    try std.testing.expectEqualStrings("Alien", std.mem.span(detail.name));
    try std.testing.expectEqual(@as(usize, 1), detail.item_count);
    const item = detail.items[0];
    try std.testing.expectEqual(@as(usize, 1), item.quality_count);
    try std.testing.expectEqual(@as(usize, 1), item.qualities[0].copy_count);
    try std.testing.expectEqual(@as(u64, 7), item.qualities[0].copies[0].size);
    try std.testing.expect(std.mem.indexOf(u8, std.mem.span(item.qualities[0].copies[0].url), "Alien") != null);
    // A title there isn't: NULL, and why, as Ferry names it.
    try std.testing.expect(title_of(lib, "t/m/nothing/-") == null);
    const error_name = @extern(*const fn () callconv(.c) [*:0]const u8, .{ .name = "ferry_error_name" });
    try std.testing.expectEqualStrings("NoSuchTitle", std.mem.span(error_name()));
}
