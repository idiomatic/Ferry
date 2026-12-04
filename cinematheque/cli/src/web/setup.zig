//! The web client's setup and settings (see web.zig): creating a library or
//! joining one, and what the Mac's Settings change: names, people, devices
//! (adding one by its code), sources, how often they're crawled, addresses
//! added, refreshing, and leaving. Only a browser on this computer reaches
//! these, or every browser with `serve --permissive`.

const std = @import("std");
const video = @import("core").video;
const Io = std.Io;
const http = std.http;
const core = @import("core");
const lib = core.sources;
const web = @import("web.zig");
/// Freight over a collection, as Cinematheque gives it.
const freightOf = core.app.freight;
const Web = web.Web;

/// Setup's and settings' calls, by their names under `/api/`.
pub const Call = enum {
    settings,
    nearby,
    @"setup-create",
    @"setup-join",
    @"setup-join-stop",
    pair,
    refresh,
    @"refresh-fully",
    leave,
    @"name-person",
    @"name-device",
    @"member-remove",
    @"device-remove",
    @"source-add",
    @"source-add-media",
    @"source-remove",
    @"unavailable-remove",
    @"crawl-every",
};

/// Refresh Library, as it runs on a task of its own (`keepRefreshed`), and
/// why the last failed whole, if it did, for settings to say once as it
/// ends; a source's failure is its own (its last crawl).
pub const Refreshing = struct {
    asked: std.atomic.Value(Asked) = .init(.none),
    steps: core.art.Steps = .{},
    /// Why the last failed, in words, else empty; held by `said_lock`.
    said: [256]u8 = undefined,
    said_len: usize = 0,
    said_lock: Io.Mutex = .init,

    const Asked = enum(u8) { none, refresh, fully };

    fn say(r: *Refreshing, io: Io, comptime format: []const u8, args: anytype) void {
        r.said_lock.lockUncancelable(io);
        defer r.said_lock.unlock(io);
        r.said_len = if (std.fmt.bufPrint(&r.said, format, args)) |text| text.len else |_| 0;
    }

    fn told(r: *Refreshing, io: Io, arena: std.mem.Allocator) ![]const u8 {
        r.said_lock.lockUncancelable(io);
        defer r.said_lock.unlock(io);
        return arena.dupe(u8, r.said[0..r.said_len]);
    }
};

/// While serving: runs Refresh Library whenever settings ask: syncing with
/// every device first (as the apps do), then crawling every source (but
/// devices' downloads), afresh if asked, and describing what's new.
pub fn keepRefreshed(w: *Web, io: Io, gpa: std.mem.Allocator) Io.Cancelable!void {
    while (true) {
        try io.sleep(.fromMilliseconds(300), .awake);
        const asked = w.refreshing.asked.swap(.none, .acq_rel);
        if (asked == .none) continue;
        defer w.refreshing.steps.finish();
        w.refreshing.say(io, "", .{});
        refresh(w, io, gpa, if (asked == .fully) .afresh else .reuse) catch |err| switch (err) {
            error.Canceled => return error.Canceled,
            error.Removed => leaveRemoved(w, io, gpa),
            else => w.refreshing.say(io, "Couldn't refresh the library: {s}.", .{@import("../main.zig").explain(err)}),
        };
    }
}

fn refresh(w: *Web, io: Io, gpa: std.mem.Allocator, listing: core.art.Listing) !void {
    const state = &w.refreshing;
    state.steps.start(.syncing, 0);
    try w.syncAll(io, gpa);
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var r = try web.open(w, io, gpa);
    defer r.close();
    const sources = try lib.sources(freightOf(r.c), arena);
    // The writer held for each source's crawl, as the apps hold it, so a
    // page's writes wait out one source, not all of them.
    const refreshed = try core.art.crawlAndDescribe(io, gpa, r.c, arena, sources, .{ .listing = listing, .writer = &w.writer, .steps = &state.steps });
    // Each source's failure is noted as its last crawl, for Sources to show.
    for (refreshed.sources) |result| switch (result.outcome) {
        .failed => |err| std.log.warn("crawling {s}: {t}", .{ result.source.url, err }),
        .declined => |why| std.log.info("not crawling {s}: {t}", .{ result.source.url, why }),
        .crawled, .skipped => {},
    };
    {
        try w.writer.lock(io);
        defer w.writer.unlock(io);
        try video.noteRefreshed(r.c);
    }
    // What's new, for this person's other devices.
    w.changed.store(@intCast(web.now(io)), .release);
}

/// Where this device stands, for the page to show setup, settings, or why
/// this browser can do neither: `admin` (whether this browser acts as this
/// device's person), `library`, the
/// person's and the device's names, and the code shown while joining.
pub fn status(w: *Web, io: Io, gpa: std.mem.Allocator, arena: std.mem.Allocator, request: *http.Server.Request, admin: bool) !void {
    if (!admin) return web.sendJson(arena, request, .{ .admin = false });
    try w.state.lock(io);
    defer w.state.unlock(io);
    // A joining device learns it's been added as its page asks.
    const joining = try finishJoining(w, io, gpa, arena);
    var person_name: ?[]const u8 = null;
    var device_name: ?[]const u8 = null;
    if (w.in_library) {
        const f = try web.ferry(w, io, gpa);
        defer f.close();
        for (try f.suite.members(arena, f.c.library)) |m| if (m.you) {
            person_name = m.name;
        };
        for (try f.suite.devices(arena, f.c.library)) |d| if (d.you) {
            device_name = d.name;
        };
    }
    return web.sendJson(arena, request, .{
        .admin = true,
        .library = w.in_library,
        .person = person_name,
        .device = device_name,
        .host = w.host_name,
        .joining = joining,
    });
}

/// Where setup's offer to be added stands: once a member's device has
/// added this one, its library taken (as that person's device, or a new
/// member's); the code to show while it offers, a new one after too many
/// wrong codes. With `state` held.
fn finishJoining(w: *Web, io: Io, gpa: std.mem.Allocator, arena: std.mem.Allocator) !?[]const u8 {
    if (!w.offering) return null;
    const suite = w.serving orelse return null;
    switch (try suite.pairState(arena)) {
        .offering => |code| return code,
        .paired => {
            w.offering = false;
            try noteLibrary(w, io, gpa);
            try becameMember(w, io, gpa, arena);
            return null;
        },
        .closed => return (try suite.pairOffer(arena, w.host_name, core.model.this(io, arena) orelse "")).offering,
        .idle => {
            w.offering = false;
            return null;
        },
    }
}

/// Notes whether this device is in a library now, as Ferry's suite says
/// (one created or paired into). With `state` held.
fn noteLibrary(w: *Web, io: Io, gpa: std.mem.Allocator) !void {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const suite = w.serving orelse return;
    const in = (try suite.libraries(arena_state.allocator())).len > 0;
    w.seen.lockUncancelable(io);
    defer w.seen.unlock(io);
    w.in_library = in;
}

/// Notes that this device is in no library, its identity forgotten.
fn noteNoLibrary(w: *Web, io: Io) void {
    w.seen.lockUncancelable(io);
    defer w.seen.unlock(io);
    w.in_library = false;
}

/// Once this device has a library: named by its computer's name, if it has
/// no name yet, as the apps name themselves; advertised as the library's; and synced at once, so a library
/// joined arrives. With `state` held.
/// A device's class, by its model, as the command-line app runs on a
/// computer.
pub fn formOf(model: []const u8) core.ferry_api.Form {
    return switch (core.model.kind(model) orelse return .desktop) {
        .macbook => .laptop,
        .iphone => .phone,
        .ipad => .tablet,
        .appletv => .tv,
        else => .desktop,
    };
}

fn becameMember(w: *Web, io: Io, gpa: std.mem.Allocator, arena: std.mem.Allocator) !void {
    {
        const f = try web.ferry(w, io, gpa);
        defer f.close();
        // Named by its host if it has no name, and its model, for its
        // person's other devices to show it by, as the apps describe theirs.
        const model = core.model.this(io, arena) orelse "";
        try f.suite.describe(.{ .name = w.host_name, .model = model, .form = formOf(model) });
        f.suite.recordDescription();
    }
    // Where it serves its own sources (port-free), as `serve` records.
    if (w.host) |host| {
        try w.writer.lock(io);
        defer w.writer.unlock(io);
        const f = try web.ferry(w, io, gpa);
        defer f.close();
        try lib.recordServed(f.c, arena, try std.fmt.allocPrint(arena, "http://{s}.local:{d}/", .{ w.host_name, host.port }));
    }
    try w.reserve(io, gpa);
    w.changed.store(@intCast(web.now(io)), .release);
}

pub fn api(w: *Web, io: Io, gpa: std.mem.Allocator, arena: std.mem.Allocator, request: *http.Server.Request, call: Call) !void {
    const get = request.head.method == .GET or request.head.method == .HEAD;
    if (get and call == .settings) return settings(w, io, gpa, arena, request);
    if (get and call == .nearby) return nearby(w, io, gpa, arena, request);
    if (request.head.method != .POST) return error.NotFound;
    var body_buf: [4096]u8 = undefined;
    const body = try (try request.readerExpectContinue(&body_buf)).allocRemaining(arena, .limited(64 * 1024));

    if (call == .@"setup-create") {
        try w.state.lock(io);
        defer w.state.unlock(io);
        if (w.in_library) return error.LibraryExists;
        const suite = w.serving orelse return error.NotFound;
        suite.pairStop();
        _ = try suite.createLibrary(arena, "");
        try noteLibrary(w, io, gpa);
        w.offering = false;
        try becameMember(w, io, gpa, arena);
        return web.sendJson(arena, request, true);
    }
    if (call == .@"setup-join") {
        // Offering to be added, as `person pair` does, on this port.
        try w.state.lock(io);
        defer w.state.unlock(io);
        if (w.in_library) return error.LibraryExists;
        const suite = w.serving orelse return error.NotFound;
        if (!w.offering) {
            _ = try suite.pairOffer(arena, w.host_name, core.model.this(io, arena) orelse "");
            w.offering = true;
        }
        return web.sendJson(arena, request, try finishJoining(w, io, gpa, arena));
    }
    if (call == .@"setup-join-stop") {
        try w.state.lock(io);
        defer w.state.unlock(io);
        if (w.offering) {
            w.offering = false;
            if (w.serving) |suite| suite.pairStop();
        }
        return web.sendJson(arena, request, true);
    }
    if (call == .pair) return pairDevice(w, io, gpa, arena, request, body);
    if (call == .refresh or call == .@"refresh-fully") {
        try w.hasLibrary(io);
        w.refreshing.asked.store(if (call == .refresh) .refresh else .fully, .release);
        return web.sendJson(arena, request, true);
    }
    if (call == .leave) return leave(w, io, gpa, arena, request);

    // The rest change the library, as this device; names are advertised,
    // so a change of one is advertised afresh, once the writer's let go
    // (`state` is taken before the writer, never after).
    if (try change(w, io, gpa, arena, call, body)) {
        try w.state.lock(io);
        defer w.state.unlock(io);
        try w.reserve(io, gpa);
    }
    return web.sendJson(arena, request, true);
}

/// Changes the library as `call` says, with `body`'s arguments; whether it
/// renamed someone.
fn change(w: *Web, io: Io, gpa: std.mem.Allocator, arena: std.mem.Allocator, call: Call, body: []const u8) !bool {
    try w.writer.lock(io);
    defer w.writer.unlock(io);
    var r = try web.open(w, io, gpa);
    defer r.close();
    const at = web.now(io);
    var renamed = false;
    const library = r.c.library;
    if (call == .@"name-person") {
        const p = try std.json.parseFromSliceLeaky(struct { id: []const u8, name: []const u8 }, arena, body, .{});
        _ = try web.checkKey(p.id);
        for (try r.suite.members(arena, library)) |m| {
            if (std.mem.eql(u8, m.id, p.id)) break;
        } else return error.NotFound;
        try r.suite.namePerson(p.id, p.name);
        renamed = true;
    } else if (call == .@"name-device") {
        // This person's own devices'.
        const p = try std.json.parseFromSliceLeaky(struct { id: []const u8, name: []const u8 }, arena, body, .{});
        _ = try web.checkKey(p.id);
        for (try r.suite.devices(arena, library)) |d| {
            if (std.mem.eql(u8, d.id, p.id)) break;
        } else return error.NotFound;
        try r.suite.nameDevice(p.id, p.name);
        renamed = true;
    } else if (call == .@"member-remove") {
        const p = try std.json.parseFromSliceLeaky(struct { id: []const u8 }, arena, body, .{});
        _ = try web.checkKey(p.id);
        try r.suite.removeMember(library, p.id);
    } else if (call == .@"device-remove") {
        const p = try std.json.parseFromSliceLeaky(struct { id: []const u8 }, arena, body, .{});
        _ = try web.checkKey(p.id);
        try r.suite.removeDevice(library, p.id);
        // Its downloads too, as no one would serve them again.
        try core.freight_api.forgetDevice(freightOf(r.c), p.id);
    } else if (call == .@"source-add") {
        // A server's address alone: a folder of this computer's is shared
        // only as `serve --media` names it.
        const p = try std.json.parseFromSliceLeaky(struct { url: []const u8 }, arena, body, .{});
        if (!std.mem.startsWith(u8, p.url, "http://") and !std.mem.startsWith(u8, p.url, "https://")) return error.BadAddress;
        var typed: std.ArrayList(u8) = .empty;
        try core.url.escape(arena, &typed, p.url);
        if (!std.mem.endsWith(u8, typed.items, "/")) try typed.append(arena, '/');
        _ = try video.addSource(r.c, typed.items, .{});
    } else if (call == .@"source-add-media") {
        const media = w.media orelse return error.NotFound;
        _ = try video.addSource(r.c, media.url, .{});
    } else if (call == .@"source-remove") {
        const p = try std.json.parseFromSliceLeaky(struct { id: []const u8 }, arena, body, .{});
        _ = try lib.removeSource(freightOf(r.c), arena, p.id);
    } else if (call == .@"unavailable-remove") {
        // An unavailable folder's videos, as if deleted.
        const p = try std.json.parseFromSliceLeaky(struct { id: []const u8, dir: []const u8 }, arena, body, .{});
        _ = try lib.removeUnavailable(r.c, arena, try lib.findSource(freightOf(r.c), arena, p.id), p.dir);
    } else if (call == .@"crawl-every") {
        // Hours, or 0 for only when asked.
        const p = try std.json.parseFromSliceLeaky(struct { hours: u64 }, arena, body, .{});
        if (std.mem.indexOfScalar(u64, &.{ 0, 1, 3, 24, 168 }, p.hours) == null) return error.BadRequest;
        try lib.setCrawlEvery(r.c, p.hours);
    } else return error.NotFound;
    // For the other devices.
    w.changed.store(@intCast(at), .release);
    return renamed;
}

/// What settings show: people, this person's devices, sources (each with
/// its last crawl here), how often they're crawled, addresses added, the
/// folder `--media` shares, when this device last refreshed, and how
/// Refresh Library is going.
fn settings(w: *Web, io: Io, gpa: std.mem.Allocator, arena: std.mem.Allocator, request: *http.Server.Request) !void {
    var r = try web.open(w, io, gpa);
    defer r.close();

    const Device = struct { id: []const u8, name: ?[]const u8, this: bool, seen: ?u64 = null };
    var devices: std.ArrayList(Device) = .empty;
    // This device first, then this person's others, by when each was seen.
    const all = try r.suite.devices(arena, r.c.library);
    for (all) |d| if (d.you) try devices.append(arena, .{ .id = d.id, .name = d.name, .this = true });
    for (all) |d| if (!d.you) try devices.append(arena, .{ .id = d.id, .name = d.name, .this = false, .seen = if (d.seen_ms) |ms| @intCast(ms) else null });
    const members = try r.suite.members(arena, r.c.library);

    var sources: std.ArrayList(core.views.SourceJson) = .empty;
    var media_added = false;
    for (try core.views.sources(r.c, arena)) |s| {
        // Devices' downloads are theirs to manage, as the apps leave them
        // out of Sources.
        if (s.managed) continue;
        if (w.media) |m| if (std.mem.eql(u8, m.url, s.url)) {
            media_added = true;
        };
        try sources.append(arena, s);
    }

    return web.sendJson(arena, request, .{
        .members = members,
        .devices = devices.items,
        .sources = sources.items,
        .crawl_every = (try lib.crawlEvery(r.c, arena)) orelse 0,
        .refreshed = try video.refreshedAt(r.c, arena),
        .media = if (w.media) |m| .{ .dir = m.dir, .added = media_added } else null,
        .refreshing = .{
            .phase = w.refreshing.steps.phase.load(.acquire),
            .done = w.refreshing.steps.count.done.load(.acquire),
            .total = w.refreshing.steps.count.total.load(.acquire),
            .said = try w.refreshing.told(io, arena),
        },
    });
}

/// New devices nearby offering to be added (listening for 2 seconds).
fn nearby(w: *Web, io: Io, gpa: std.mem.Allocator, arena: std.mem.Allocator, request: *http.Server.Request) !void {
    const f = try web.ferry(w, io, gpa);
    defer f.close();
    const Offering = struct { name: []const u8, model: ?[]const u8, url: []const u8 };
    var out: std.ArrayList(Offering) = .empty;
    for (try f.suite.nearby(arena)) |n| if (n.relation == .offering) try out.append(arena, .{ .name = n.device orelse "A new device", .model = n.model, .url = try std.mem.concat(arena, u8, &.{ std.mem.trimEnd(u8, n.url, "/"), core.ferry_api.pair_path }) });
    return web.sendJson(arena, request, out.items);
}

/// Adds the new device showing `code`, at `url`: as this person's (`pair`),
/// or a new member's (`join`), named as it advertised itself.
fn pairDevice(w: *Web, io: Io, gpa: std.mem.Allocator, arena: std.mem.Allocator, request: *http.Server.Request, body: []const u8) !void {
    const p = try std.json.parseFromSliceLeaky(struct { url: []const u8, code: []const u8, kind: []const u8, name: []const u8 = "" }, arena, body, .{});
    const kind = std.meta.stringToEnum(enum { pair, join }, p.kind) orelse return error.BadRequest;
    // Pairing reaches only a pairing path, not wherever a URL points.
    const uri = std.Uri.parse(p.url) catch return error.BadAddress;
    if (!std.mem.eql(u8, uri.scheme, "http") or !std.mem.eql(u8, try uri.path.toRawMaybeAlloc(arena), core.ferry_api.pair_path)) return error.BadAddress;
    var r = try web.open(w, io, gpa);
    defer r.close();
    const joined = switch (kind) {
        .pair => try r.suite.pairOwnDevice(arena, p.url, p.code),
        .join => try r.suite.pairNewPerson(arena, r.c.library, p.url, p.code),
    };
    if (p.name.len > 0) try r.suite.nameDevice(joined.device, p.name);
    w.changed.store(@intCast(web.now(io)), .release);
    return web.sendJson(arena, request, true);
}

/// Leaves the library, as the apps do: this device removed, the removal synced to another device, and the library
/// and this device's identity forgotten, so it can be set up afresh. With
/// no one else in the library, it only forgets.
fn leave(w: *Web, io: Io, gpa: std.mem.Allocator, arena: std.mem.Allocator, request: *http.Server.Request) !void {
    if (w.refreshing.steps.phase.load(.acquire) != .idle) return error.Busy;
    {
        // `state` before the writer, as setup's changes take them.
        try w.state.lock(io);
        defer w.state.unlock(io);
        // No collection open meanwhile (a sync, a crawl of the media, a
        // request's), waiting a few seconds for those open to close; before
        // the writer, which they may be waiting on.
        try w.drain(io, 50);
        defer w.allowOpening();
        try w.writer.lock(io);
        defer w.writer.unlock(io);
        // No longer served, before it's left.
        w.closeServing();
        // Another device takes the removal, so it stands, then the
        // library and this device's identity are forgotten (Ferry's).
        const suite = try web.openSuite(io, gpa, w.data_dir);
        defer suite.close();
        suite.forgetIdentity() catch |err| {
            w.reserve(io, gpa) catch {};
            return err;
        };
        noteNoLibrary(w, io);
        w.offering = false;
        try w.reserve(io, gpa);
    }
    return web.sendJson(arena, request, true);
}

/// Forgets the library and this device's identity, as leaving does, so
/// the web client sets it up afresh.
fn forgetLibrary(w: *Web, io: Io, gpa: std.mem.Allocator) !void {
    try w.state.lock(io);
    defer w.state.unlock(io);
    // As leaving does: no collection open meanwhile, waiting as long as
    // those open take (a crawl of the media's), as it must leave; then the
    // writer.
    try w.drain(io, std.math.maxInt(usize));
    defer w.allowOpening();
    try w.writer.lock(io);
    defer w.writer.unlock(io);
    // No longer served, before it's forgotten, with this device's identity
    // (Ferry's), as leaving does.
    w.closeServing();
    {
        const suite = try web.openSuite(io, gpa, w.data_dir);
        defer suite.close();
        try suite.forgetIdentity();
    }
    noteNoLibrary(w, io);
    w.offering = false;
    try w.reserve(io, gpa);
}

/// Leaves a library that removed this device, as the apps do once a device
/// tells them (under a member's signature, so no one else can make it
/// leave): it forgets it, and the web client sets it up afresh, to join
/// again as a new device.
pub fn leaveRemoved(w: *Web, io: Io, gpa: std.mem.Allocator) void {
    std.log.warn("this device was removed from the library, so it leaves it; set it up again in a browser", .{});
    forgetLibrary(w, io, gpa) catch |err| std.log.warn("leaving the library it was removed from: {t}", .{err});
}
