//! The web client, served at the root by `serve` (unless `--no-web`): a
//! page (and its script and style, embedded) that sets up a library,
//! browses it, plays from its sources, and changes its settings, and the
//! JSON it asks for under `/api/`. A browser has no keys of its own, so it
//! acts as this device's person: its progress, watched marks, and lists
//! are theirs. Only a browser on this computer may (one at `localhost`, or
//! through an SSH tunnel), unless `serve --permissive` lets every browser
//! that reaches the port; others are told so.

const std = @import("std");
const Io = std.Io;
const http = std.http;
const core = @import("core");
const setup = @import("setup.zig");
/// Freight over a collection, as Cinematheque gives it.
const freightOf = core.app.freight;

const files = [_]struct { path: []const u8, type: []const u8, body: []const u8 }{
    .{ .path = "/", .type = "text/html; charset=utf-8", .body = @embedFile("page/index.html") },
    .{ .path = "/app.js", .type = "text/javascript; charset=utf-8", .body = @embedFile("page/app.js") },
    .{ .path = "/settings.js", .type = "text/javascript; charset=utf-8", .body = @embedFile("page/settings.js") },
    .{ .path = "/route.js", .type = "text/javascript; charset=utf-8", .body = @embedFile("page/route.js") },
    .{ .path = "/app.css", .type = "text/css; charset=utf-8", .body = @embedFile("page/app.css") },
    // The app's icon, at the sizes browsers' tabs show it (drawn by
    // apple/draw-icons.swift).
    .{ .path = "/favicon.ico", .type = "image/x-icon", .body = @embedFile("page/favicon.ico") },
};

pub const Web = struct {
    /// This device's data directory, as given (else Ferry's suite finds
    /// it), whose identity and library change as one's created, joined, or
    /// left (with `state` held, and `seen` around each change).
    data_dir: ?[]const u8,
    /// Whether this device is in a library yet.
    in_library: bool,
    /// Held through setup's changes (a library created, joined, or left,
    /// and advertising); taken before `writer`, never after.
    state: Io.Mutex = .init,
    /// Held only to read or change `in_library`, with
    /// nothing else taken meanwhile, so any task may read them.
    seen: Io.Mutex = .init,
    /// What lasts as long as serving: what it advertises.
    long: std.mem.Allocator,
    /// Whether every browser that reaches the port acts as this device's
    /// person, not only one on this computer (`serve --permissive`).
    permissive: bool = false,
    /// What serves the web client and media (no device's syncs), for its
    /// port.
    host: ?*core.host.Host = null,
    /// Ferry's suite as this device is now, serving its libraries to
    /// devices on Ferry's port (`sync_port`, any free one) once it has one,
    /// and offering to pair while setup shows a code; opened afresh as the
    /// library or identity changes (`reserve`), with `state` held.
    serving: ?*core.ferry_api.Suite = null,
    sync_port: u16 = 0,
    /// What `/version` answers on the web client's port, the app's build
    /// (Ferry's port answers it as Ferry's suite was given it).
    version: []const u8 = "",
    /// The folder `serve --media` shares, and its address, which settings
    /// may add as a source (no other folder, so a browser can't share one).
    media: ?struct { dir: []const u8, url: []const u8 } = null,
    /// Whether setup offers this device to be added, as a new one, through
    /// `serving` (Ferry's pairing, on a port of its own); with `state` held.
    offering: bool = false,
    /// Refresh Library, run on a task of its own (`setup.keepRefreshed`).
    refreshing: setup.Refreshing = .{},
    /// Held around this device's own writes (progress, lists), one
    /// connection writing as the device at a time.
    writer: Io.Mutex = .init,
    /// Servers whose copies didn't answer lately, for copy racing.
    racing: core.race.Memory = .{},
    /// Devices that couldn't be reached when last synced with (a phone
    /// whose app is napping, as iOS suspends it, still advertised), said
    /// once, not at every sync, until they answer again.
    asleep: Asleep = .{},
    /// When a browser last changed something of this person's (in
    /// milliseconds), if it hasn't been synced since; else 0.
    changed: std.atomic.Value(i64) = .init(0),
    /// Whether a source's server has been unreachable for a cover yet, said
    /// once, so a page of placeholders without covers says why.
    unreachable_said: std.atomic.Value(bool) = .init(false),
    /// The name this device goes by on the network.
    host_name: []const u8 = "",
    /// Collections open (`ferry`), and whether the library's being left:
    /// leaving waits for none to be open, and none opens while it leaves,
    /// as the C interface's `cq_leave` keeps them apart.
    opened: std.atomic.Value(u32) = .init(0),
    leaving: std.atomic.Value(bool) = .init(false),

    /// Waits, with `state` held and the writer not, for every collection
    /// open to close, none opening meanwhile (`Busy`), until `allowOpening`; at
    /// most `tries` tenths of a second, else `Busy`.
    pub fn drain(w: *Web, io: Io, tries: usize) !void {
        w.leaving.store(true, .seq_cst);
        errdefer w.allowOpening();
        var waited: usize = 0;
        while (w.opened.load(.seq_cst) > 0) : (waited += 1) {
            if (waited == tries) return error.Busy;
            try io.sleep(.fromMilliseconds(100), .awake);
        }
    }

    /// Lets collections open again, once leaving's done (`drain`).
    pub fn allowOpening(w: *Web) void {
        w.leaving.store(false, .seq_cst);
    }

    /// Frees what serving gathered.
    pub fn deinit(w: *Web, gpa: std.mem.Allocator) void {
        w.closeServing();
        w.asleep.deinit(gpa);
    }

    /// Opens Ferry's suite afresh, as this device is now (its library
    /// founded, joined, renamed, or left), serving its libraries on Ferry's
    /// port, the last one again, once it has one. With `state` held.
    pub fn reserve(w: *Web, io: Io, gpa: std.mem.Allocator) !void {
        w.closeServing();
        var arena_state = std.heap.ArenaAllocator.init(gpa);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        const suite = try openSuite(io, gpa, w.data_dir);
        errdefer suite.close();
        if ((try suite.libraries(arena)).len > 0)
            w.sync_port = try suite.serve();
        w.serving = suite;
    }

    pub fn closeServing(w: *Web) void {
        const suite = w.serving orelse return;
        suite.close();
        w.serving = null;
    }

    pub fn handler(w: *Web) core.serve.Handler {
        return .{ .context = w, .function = respond };
    }

    /// `error.NoLibrary` if this device has no library yet.
    pub fn hasLibrary(w: *Web, io: Io) error{ Canceled, NoLibrary }!void {
        try w.seen.lock(io);
        defer w.seen.unlock(io);
        if (!w.in_library) return error.NoLibrary;
    }

    /// Whether a request for its media may be answered, as `mediaAccess`
    /// says, a token checked on a collection of its own.
    pub fn mediaAllowed(context: ?*anyopaque, io: Io, gpa: std.mem.Allocator, request: *http.Server.Request, peer: Io.net.IpAddress, prefix: []const u8) bool {
        const w: *Web = @ptrCast(@alignCast(context.?));
        return switch (mediaAccess(w.permissive, peer, header(request, "host") orelse "")) {
            .open => true,
            .refused => false,
            .token => {
                const f = ferry(w, io, gpa) catch return false;
                defer f.close();
                return core.files_access.allowed(f.c, gpa, request, prefix);
            },
        };
    }

    /// While serving: a second after a browser's change, once changes stop,
    /// syncs with every device found nearby or added, so the person's other
    /// devices have it at once, as the apps' changes reach them, rather than
    /// when they next sync.
    pub fn keepInSync(w: *Web, io: Io, gpa: std.mem.Allocator) Io.Cancelable!void {
        while (true) {
            try io.sleep(.fromMilliseconds(500), .awake);
            const at = w.changed.load(.acquire);
            if (at == 0 or @as(i64, @intCast(now(io))) - at < 1000) continue;
            if (w.changed.cmpxchgStrong(at, 0, .acq_rel, .acquire) != null) continue;
            w.syncAll(io, gpa) catch |err| switch (err) {
                error.Canceled => return error.Canceled,
                error.Removed => setup.leaveRemoved(w, io, gpa),
                else => std.log.warn("syncing after a change: {t}", .{err}),
            };
        }
    }

    /// Syncs with every device found or added; `error.Removed` if one says
    /// this device was removed from the library (see `setup.leaveRemoved`).
    pub fn syncAll(w: *Web, io: Io, gpa: std.mem.Allocator) !void {
        var arena_state = std.heap.ArenaAllocator.init(gpa);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        var r = try open(w, io, gpa);
        defer r.close();
        // Each on connections of its own, so a page's writes (progress
        // saved as it plays) wait out none of it.
        for (try r.c.sync(arena)) |s| {
            const err = s.failure orelse {
                if (w.asleep.woke(io, gpa, s.url)) std.log.info("{s} answers again", .{s.url});
                continue;
            };
            switch (err) {
                // Told, under a member's signature, that this device was
                // removed.
                error.Removed => return error.Removed,
                error.Unreachable => if (w.asleep.fell(io, gpa, s.url)) {
                    std.log.info("{s} can't be reached, as a phone or tablet whose app is napping can't; it's synced with when it answers again", .{s.url});
                },
                else => std.log.warn("syncing with {s}: {t}", .{ s.url, err }),
            }
        }
    }

    /// While serving media: as the computer's volumes change (a drive
    /// plugged in or out under it), it's crawled at once (its `INDEX` made
    /// as it's asked for), so its copies are marked unavailable (one field),
    /// or available again, for every device. The mount table is read every 2 seconds, one small read
    /// however many drives, as `Io` has no way to wait on the kernel's
    /// notice of it.
    pub fn watchVolumes(w: *Web, io: Io, gpa: std.mem.Allocator) Io.Cancelable!void {
        var last = core.volumes.signature(io, gpa);
        while (true) {
            try io.sleep(.fromSeconds(2), .awake);
            const now_ = core.volumes.signature(io, gpa);
            if (now_ == last) continue;
            last = now_;
            w.hasLibrary(io) catch |err| switch (err) {
                error.Canceled => return error.Canceled,
                error.NoLibrary => continue,
            };
            w.crawlMedia(io, gpa) catch |err| switch (err) {
                error.Canceled => return error.Canceled,
                else => std.log.warn("looking through the media: {t}", .{err}),
            };
            // Other devices told.
            w.changed.store(@intCast(now(io)), .release);
        }
    }

    /// Crawls this device's media, if it's a source, then describes what's
    /// new.
    fn crawlMedia(w: *Web, io: Io, gpa: std.mem.Allocator) !void {
        const media = w.media orelse return;
        var arena_state = std.heap.ArenaAllocator.init(gpa);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        var r = try open(w, io, gpa);
        defer r.close();
        const source = for (try core.sources.sources(freightOf(r.c), arena)) |s| {
            if (std.mem.eql(u8, s.url, media.url)) break s;
        } else return;
        const done = try core.art.crawlAndDescribe(io, gpa, r.c, arena, &.{source}, .{ .writer = &w.writer });
        if (done.sources[0].outcome == .failed) return done.sources[0].outcome.failed;
    }
};

fn respond(context: ?*anyopaque, io: Io, gpa: std.mem.Allocator, request: *http.Server.Request, peer: Io.net.IpAddress) anyerror!bool {
    const w: *Web = @ptrCast(@alignCast(context.?));
    const target = request.head.target;
    const path = target[0 .. std.mem.indexOfScalar(u8, target, '?') orelse target.len];
    // Devices' syncs and pairing are Ferry's port's, not this one's.
    const page = for (files) |f| {
        if (std.mem.eql(u8, path, f.path) or (std.mem.eql(u8, f.path, "/") and std.mem.eql(u8, path, "/index.html"))) break f;
    } else null;
    if (page == null and !std.mem.startsWith(u8, path, "/api/")) return false;
    // By an address no other site can take, so a site that rebinds its
    // name here is refused. The page itself, which holds nothing of the
    // library, opens from a link anywhere (an email's, say); what reads
    // the library or acts as this person is this page's own.
    if (!core.web_checks.privateHost(header(request, "host") orelse "") or page == null and !fromThisPage(request)) {
        try request.respond("Forbidden", .{ .status = .forbidden, .extra_headers = &guarded });
        return true;
    }
    if (page) |f| {
        try request.respond(f.body, .{ .extra_headers = &([_]http.Header{
            .{ .name = "content-type", .value = f.type },
            .{ .name = "cache-control", .value = "no-cache" },
        } ++ guarded) });
        return true;
    }
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const name = path["/api/".len..];
    // Where it stands, which any browser may ask, to be told what it may do.
    const attempt = if (std.mem.eql(u8, name, "status"))
        setup.status(w, io, gpa, arena, request, w.permissive or local(peer))
    else if (!w.permissive and !local(peer))
        error.NotLocal
    else if (std.meta.stringToEnum(setup.Call, name)) |call|
        setup.api(w, io, gpa, arena, request, call)
    else
        api(w, io, gpa, arena, request, name, query(target));
    attempt catch |err| {
        // An answer begun can't tell of a failure in its body: the
        // connection's dropped, its length unmet, so the browser knows.
        if (err == error.CutShort) return err;
        const status: http.Status = switch (err) {
            error.NoSuchTitle, error.NotFound => .not_found,
            error.Forbidden, error.NotLocal, error.OwnNetwork => .forbidden,
            error.NoLibrary, error.LibraryExists, error.Busy => .conflict,
            error.BadRequest, error.InvalidArgument, error.SyntaxError, error.UnexpectedEndOfInput, error.InvalidCharacter, error.Overflow => .bad_request,
            else => .internal_server_error,
        };
        try request.respond(@errorName(err), .{ .status = status, .extra_headers = &guarded });
    };
    return true;
}

/// What every answer of the web client's says: not to be framed by another
/// site's page, nor read as another type than it says.
const guarded = [_]http.Header{
    .{ .name = "x-frame-options", .value = "DENY" },
    .{ .name = "x-content-type-options", .value = "nosniff" },
};

/// The devices that couldn't be reached, by their sync URLs: at most
/// `max_asleep`, as anyone on the network can advertise ever more, each
/// found anew at the next sync; past that, one more isn't said.
const Asleep = struct {
    urls: std.StringHashMapUnmanaged(void) = .empty,
    lock: Io.Mutex = .init,

    const max_asleep = 256;

    /// Notes `url` unreachable; whether to say so (it wasn't already, and
    /// there's room to remember it).
    fn fell(a: *Asleep, io: Io, gpa: std.mem.Allocator, url: []const u8) bool {
        a.lock.lockUncancelable(io);
        defer a.lock.unlock(io);
        if (a.urls.contains(url) or a.urls.count() == max_asleep) return false;
        const key = gpa.dupe(u8, url) catch return true;
        a.urls.put(gpa, key, {}) catch gpa.free(key);
        return true;
    }

    fn deinit(a: *Asleep, gpa: std.mem.Allocator) void {
        var keys = a.urls.keyIterator();
        while (keys.next()) |k| gpa.free(k.*);
        a.urls.deinit(gpa);
    }

    /// Notes `url` reached; whether it had been unreachable.
    fn woke(a: *Asleep, io: Io, gpa: std.mem.Allocator, url: []const u8) bool {
        a.lock.lockUncancelable(io);
        defer a.lock.unlock(io);
        const kv = a.urls.fetchRemove(url) orelse return false;
        gpa.free(kv.key);
        return true;
    }
};

test "unreachable devices are remembered, and said, up to the most" {
    const gpa = std.testing.allocator;
    var a: Asleep = .{};
    defer a.deinit(gpa);
    var buf: [64]u8 = undefined;
    for (0..Asleep.max_asleep) |i| try std.testing.expect(a.fell(std.testing.io, gpa, try std.fmt.bufPrint(&buf, "http://skynet.local:{d}/", .{i})));
    try std.testing.expect(!a.fell(std.testing.io, gpa, "http://skynet.local:0/"));
    try std.testing.expect(!a.fell(std.testing.io, gpa, "http://skynet.local:9999/"));
    try std.testing.expectEqual(@as(usize, Asleep.max_asleep), a.urls.count());
    try std.testing.expect(a.woke(std.testing.io, gpa, "http://skynet.local:0/"));
    try std.testing.expect(a.fell(std.testing.io, gpa, "http://skynet.local:9999/"));
}

/// Whether a request comes from this computer: its loopback address, as a
/// browser on it reaches it by `localhost`, or an SSH tunnel's end does.
/// (A proxy on this computer passing others' requests on would be taken for
/// it, so serve none.)
fn local(peer: Io.net.IpAddress) bool {
    return switch (peer) {
        .ip4 => |a| a.bytes[0] == 127,
        .ip6 => |a| std.mem.eql(u8, &a.bytes, &loopback6) or
            (std.mem.eql(u8, a.bytes[0..12], &mapped4) and a.bytes[12] == 127),
    };
}

/// Who may read the media, as Ferry's Freight asks: a browser, as the web
/// client's are (on this computer, or any with `--permissive`), by a host
/// no other site can take, so a site rebinding its name here can't read it
/// through a visitor's browser; else the library's devices, by a folder's
/// token.
fn mediaAccess(permissive: bool, peer: Io.net.IpAddress, host: []const u8) core.files_access.Access {
    return if ((permissive or local(peer)) and core.web_checks.privateHost(host)) .open else .token;
}

test "media is open to this computer's browsers by a private host alone" {
    const here: Io.net.IpAddress = .{ .ip4 = .loopback(8008) };
    const there = try Io.net.IpAddress.parse("192.168.1.20", 8008);
    try std.testing.expectEqual(.open, mediaAccess(false, here, "localhost:8008"));
    try std.testing.expectEqual(.token, mediaAccess(false, here, "skynet.example.com:8008"));
    try std.testing.expectEqual(.token, mediaAccess(false, here, ""));
    try std.testing.expectEqual(.token, mediaAccess(false, there, "192.168.1.10:8008"));
    try std.testing.expectEqual(.open, mediaAccess(true, there, "192.168.1.10:8008"));
    // Another host's `.local` name, which it could answer as this one's.
    try std.testing.expectEqual(.token, mediaAccess(true, there, "skynet.local:8008"));
    try std.testing.expectEqual(.token, mediaAccess(true, there, "skynet.example.com"));
}

/// `::1`, and the prefix of an IPv4 address mapped into IPv6.
const loopback6 = [16]u8{ 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1 };
const mapped4 = [12]u8{ 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0xff, 0xff };

test "only this computer's own addresses are local" {
    try std.testing.expect(local(.{ .ip4 = .loopback(8008) }));
    try std.testing.expect(local(try Io.net.IpAddress.parse("::1", 8008)));
    try std.testing.expect(local(try Io.net.IpAddress.parse("::ffff:127.0.0.1", 8008)));
    try std.testing.expect(!local(try Io.net.IpAddress.parse("192.168.1.20", 8008)));
    try std.testing.expect(!local(try Io.net.IpAddress.parse("fe80::1", 8008)));
}

pub fn header(request: *http.Server.Request, name: []const u8) ?[]const u8 {
    var it = request.iterateHeaders();
    while (it.next()) |h| if (std.ascii.eqlIgnoreCase(h.name, name)) return h.value;
    return null;
}

/// Whether a request is this page's own (by a private host, as checked
/// first): from this origin, as Ferry's checks tell it, and a change (any
/// method but GET and HEAD) carrying Ferry's request header, and JSON,
/// neither of which a page elsewhere can send without asking first.
fn fromThisPage(request: *http.Server.Request) bool {
    const checked: core.web_checks.Request = .{
        .method = .get,
        .host = header(request, "host"),
        .origin = header(request, "origin"),
        .fetch_site = header(request, "sec-fetch-site"),
        .ferry_request = header(request, core.web_checks.request_header),
        .from = undefined,
    };
    if (!core.web_checks.sameOrigin(checked)) return false;
    if (request.head.method == .GET or request.head.method == .HEAD) return true;
    if (!core.web_checks.marked(checked)) return false;
    const t = request.head.content_type orelse return false;
    return std.mem.startsWith(u8, t, "application/json");
}

test "the page sends Ferry's request header, as Ferry names it" {
    const sent = "\"" ++ core.web_checks.request_header ++ "\": \"" ++ core.web_checks.request_value ++ "\"";
    try std.testing.expect(std.mem.indexOf(u8, @embedFile("page/app.js"), sent) != null);
}

fn query(target: []const u8) []const u8 {
    const q = std.mem.indexOfScalar(u8, target, '?') orelse return "";
    return target[q + 1 ..];
}

/// A query's parameter, percent-decoded, if given.
fn param(arena: std.mem.Allocator, q: []const u8, name: []const u8) !?[]const u8 {
    var pairs = std.mem.splitScalar(u8, q, '&');
    while (pairs.next()) |pair| {
        const eq = std.mem.indexOfScalar(u8, pair, '=') orelse continue;
        if (!std.mem.eql(u8, pair[0..eq], name)) continue;
        const value = try arena.dupe(u8, pair[eq + 1 ..]);
        for (value) |*c| if (c.* == '+') {
            c.* = ' ';
        };
        return core.url.decode(value) catch error.BadRequest;
    }
    return null;
}

/// Ferry's collection of the library, for one request (`ferry`).
pub fn open(w: *Web, io: Io, gpa: std.mem.Allocator) !Ferry {
    return ferry(w, io, gpa);
}

/// Ferry's collection of the library, for one request, on a suite of its
/// own, so it's as this device is now (paired, joined, or left meanwhile);
/// `close` it.
pub const Ferry = struct {
    w: *Web,
    suite: *core.ferry_api.Suite,
    c: *core.ferry_api.Collection,

    pub fn close(f: Ferry) void {
        f.c.close();
        f.suite.close();
        _ = f.w.opened.fetchSub(1, .seq_cst);
    }
};

/// Ferry's suite of this device, on its data directory (else as Ferry finds
/// it), on the service type devices look for, which a mock library's
/// environment changes, as Ferry's suite finds it.
pub fn openSuite(io: Io, gpa: std.mem.Allocator, data_dir: ?[]const u8) !*core.ferry_api.Suite {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    return core.ferry_api.Suite.open(gpa, io, try core.app.ferryApp(arena.allocator()), data_dir, null, null);
}

/// A person's or device's ID, given in hex, else `error.BadKey`.
pub fn checkKey(text: []const u8) ![]const u8 {
    _ = try keyOf(text);
    return text;
}

pub fn keyOf(text: []const u8) ![32]u8 {
    var key: [32]u8 = undefined;
    if (text.len != 64) return error.BadKey;
    _ = std.fmt.hexToBytes(&key, text) catch return error.BadKey;
    return key;
}

pub fn ferry(w: *Web, io: Io, gpa: std.mem.Allocator) !Ferry {
    // Counted before leaving's checked, as leaving sets it before it reads
    // the count, so one of the two sees the other.
    _ = w.opened.fetchAdd(1, .seq_cst);
    errdefer _ = w.opened.fetchSub(1, .seq_cst);
    if (w.leaving.load(.seq_cst)) return error.Busy;
    try w.hasLibrary(io);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const suite = try openSuite(io, gpa, w.data_dir);
    errdefer suite.close();
    const libraries = try suite.libraries(arena.allocator());
    if (libraries.len == 0) return error.NoLibrary;
    const c = try core.ferry_api.Collection.open(suite, libraries[0].id);
    errdefer c.close();
    // This device's download records of a build before, as they are now.
    try core.keep.convertRecords(c, arena.allocator());
    return .{ .w = w, .suite = suite, .c = c };
}

pub fn now(io: Io) u64 {
    return @intCast(Io.Timestamp.now(io, .real).toMilliseconds());
}

fn api(w: *Web, io: Io, gpa: std.mem.Allocator, arena: std.mem.Allocator, request: *http.Server.Request, name: []const u8, q: []const u8) !void {
    const get = request.head.method == .GET or request.head.method == .HEAD;
    if (get and std.mem.eql(u8, name, "tiles")) {
        var r = try open(w, io, gpa);
        defer r.close();
        return sendJson(arena, request, .{
            .tiles = try core.views.tiles(r.c, arena),
            .lists = try core.titles.listsOf(r.c, arena),
        });
    }
    if (get and std.mem.eql(u8, name, "title")) {
        var r = try open(w, io, gpa);
        defer r.close();
        return sendJson(arena, request, try core.views.title(r.c, arena, try param(arena, q, "key") orelse return error.BadRequest));
    }
    if (get and std.mem.eql(u8, name, "cover")) return cover(w, io, gpa, arena, request, q);
    if (get and std.mem.eql(u8, name, "file")) return file(w, io, gpa, arena, request, q);
    if (request.head.method != .POST) return error.NotFound;

    var body_buf: [4096]u8 = undefined;
    const body = try (try request.readerExpectContinue(&body_buf)).allocRemaining(arena, .limited(64 * 1024));
    if (std.mem.eql(u8, name, "race")) {
        const urls = try std.json.parseFromSliceLeaky([]const []const u8, arena, body, .{});
        const reach = reach: {
            var r = try open(w, io, gpa);
            defer r.close();
            if (!try withinSources(r.c, arena, urls)) return error.Forbidden;
            break :reach try core.reach.Reach.load(freightOf(r.c), arena);
        };
        return sendJson(arena, request, try core.race.order(io, gpa, arena, &w.racing, reach, urls, now(io)));
    }
    if (std.mem.eql(u8, name, "lost")) {
        const lost = try std.json.parseFromSliceLeaky(struct { url: []const u8 }, arena, body, .{});
        {
            var r = try open(w, io, gpa);
            defer r.close();
            if (!try withinSources(r.c, arena, &.{lost.url})) return error.Forbidden;
        }
        try w.racing.lost(io, gpa, lost.url, now(io));
        return sendJson(arena, request, true);
    }

    // An episode's title, description, and duration, read from its file,
    // as the apps describe a season's as it's shown: the writer taken only
    // to write them, not as the file's read.
    if (std.mem.eql(u8, name, "describe")) {
        const p = try std.json.parseFromSliceLeaky(struct { item: []const u8 }, arena, body, .{});
        var r = try open(w, io, gpa);
        defer r.close();
        var client: http.Client = .{ .allocator = gpa, .io = io };
        defer client.deinit();
        // Shared metadata, which needs no hurry to reach other devices.
        try core.art.describeItem(r.c, arena, &client, &w.writer, p.item);
        return sendJson(arena, request, true);
    }

    // This person's own writes.
    try w.writer.lock(io);
    defer w.writer.unlock(io);
    var r = try open(w, io, gpa);
    defer r.close();
    // A new list's ID, to answer with.
    var created: ?[]const u8 = null;
    if (std.mem.eql(u8, name, "progress")) {
        const p = try std.json.parseFromSliceLeaky(struct { item: []const u8, position: u64, duration: u64 }, arena, body, .{});
        try core.titles.setProgress(r.c, p.item, p.position, p.duration);
    } else if (std.mem.eql(u8, name, "watched")) {
        const p = try std.json.parseFromSliceLeaky(struct { item: []const u8, watched: bool }, arena, body, .{});
        if (p.watched) try core.titles.markWatched(r.c, p.item) else try core.titles.markUnwatched(r.c, p.item);
    } else if (std.mem.eql(u8, name, "listed")) {
        const p = try std.json.parseFromSliceLeaky(struct { list: []const u8, key: []const u8, on: bool }, arena, body, .{});
        try core.titles.setListed(r.c, p.list, p.key, p.on);
    } else if (std.mem.eql(u8, name, "list-create")) {
        const p = try std.json.parseFromSliceLeaky(struct { name: []const u8 }, arena, body, .{});
        created = try r.c.createList(arena, p.name);
    } else if (std.mem.eql(u8, name, "list-rename")) {
        const p = try std.json.parseFromSliceLeaky(struct { id: []const u8, name: []const u8 }, arena, body, .{});
        try r.c.renameList(p.id, p.name);
    } else if (std.mem.eql(u8, name, "list-remove")) {
        const p = try std.json.parseFromSliceLeaky(struct { id: []const u8 }, arena, body, .{});
        try r.c.removeList(p.id);
    } else if (std.mem.eql(u8, name, "list-share")) {
        // Every member's to see, or this person's alone again.
        const p = try std.json.parseFromSliceLeaky(struct { id: []const u8, on: bool }, arena, body, .{});
        try r.c.setListMode(p.id, if (p.on) .shared else .private);
    } else return error.NotFound;
    // This person's, for their other devices.
    w.changed.store(@intCast(now(io)), .release);
    if (created) |id| return sendJson(arena, request, id);
    return sendJson(arena, request, true);
}

pub fn sendJson(arena: std.mem.Allocator, request: *http.Server.Request, value: anytype) !void {
    const text = try core.json.valueAlloc(arena, value);
    try request.respond(text, .{ .extra_headers = &([_]http.Header{
        .{ .name = "content-type", .value = "application/json" },
        .{ .name = "cache-control", .value = "no-store" },
    } ++ guarded) });
}

/// Whether every URL is within one of the library's sources (of its
/// origin, below its path), so the server fetches (or asks) only what the
/// library already names.
fn withinSources(db: *core.ferry_api.Collection, arena: std.mem.Allocator, urls: []const []const u8) !bool {
    const sources = try core.sources.sources(freightOf(db), arena);
    for (urls) |u| {
        for (sources) |s| {
            if (core.url.within(s.at() orelse continue, u)) break;
        } else return false;
    }
    return true;
}

/// The largest cover a page asks for.
const max_cover_bytes = 8 << 20;

/// A cover, read from its byte range of a file on a source (which a page
/// couldn't read itself, sources answering other sites' scripts nothing),
/// cached by the browser for good: its URL names what changes it.
fn cover(w: *Web, io: Io, gpa: std.mem.Allocator, arena: std.mem.Allocator, request: *http.Server.Request, q: []const u8) !void {
    const u = try param(arena, q, "url") orelse return error.BadRequest;
    const offset = try std.fmt.parseInt(u64, try param(arena, q, "offset") orelse return error.BadRequest, 10);
    const length = try std.fmt.parseInt(u64, try param(arena, q, "length") orelse return error.BadRequest, 10);
    if (length == 0 or length > max_cover_bytes) return error.BadRequest;
    const scope = scope: {
        var r = try open(w, io, gpa);
        defer r.close();
        if (!try withinSources(r.c, arena, &.{u})) return error.Forbidden;
        break :scope (try core.reach.Reach.load(freightOf(r.c), arena)).of(u);
    };
    var client: http.Client = .{ .allocator = gpa, .io = io };
    defer client.deinit();
    // Within a minute, as the apps' covers are, so a source that answers a
    // byte at a time holds no connection for long.
    const image = try core.deadline.within(io, 60 * 1000, fetchCover, .{ w, arena, &client, scope, u, offset, length });
    try request.respond(image, .{ .extra_headers = &([_]http.Header{
        .{ .name = "content-type", .value = imageType(image) },
        .{ .name = "cache-control", .value = "max-age=31536000, immutable" },
    } ++ guarded) });
}

/// A cover's bytes: its range of the file at `u`.
fn fetchCover(w: *Web, arena: std.mem.Allocator, client: *http.Client, scope: core.reach.Scope, u: []const u8, offset: u64, length: u64) ![]const u8 {
    _ = std.math.add(u64, offset, length - 1) catch return error.BadRequest;
    const got = core.reach.getRange(arena, client, scope, try std.Uri.parse(u), offset, length, .{ .partial = max_cover_bytes + 1, .whole = max_cover_bytes + 1 }) catch |err| {
        if (core.client.unreachable_(err) and !w.unreachable_said.swap(true, .acq_rel)) {
            const host = if (std.Uri.parse(u)) |uri| (if (uri.host) |h| h.percent_encoded else "?") else |_| "?";
            std.log.warn("covers from {s} can't be had: {t}{s}", .{ host, err, if (err == error.HostUnreachable and @import("builtin").os.tag == .macos)
                " (on macOS, start it from an app allowed Local Network, in System Settings › Privacy & Security, such as Terminal; some apps' built-in terminals aren't, even when the app is)"
            else
                "" });
        }
        return err;
    };
    if (got.status != .partial_content and got.status != .ok) return error.NotFound;
    const bytes = got.body;
    // A whole file, from a server that ignored the range: its cover's part.
    if (got.status == .ok and bytes.len > length) {
        if (offset > bytes.len or length > bytes.len - offset) return error.NotFound;
        return bytes[offset..][0..length];
    }
    return bytes;
}

/// A copy's file, saved by the browser on its own computer (through this
/// device, as the browser may be unable to reach the source): as it comes,
/// with its name, from a range if asked (resuming), within the library's
/// sources only.
fn file(w: *Web, io: Io, gpa: std.mem.Allocator, arena: std.mem.Allocator, request: *http.Server.Request, q: []const u8) !void {
    const u = try param(arena, q, "url") orelse return error.BadRequest;
    const scope = scope: {
        var r = try open(w, io, gpa);
        defer r.close();
        if (!try withinSources(r.c, arena, &.{u})) return error.Forbidden;
        break :scope (try core.reach.Reach.load(freightOf(r.c), arena)).of(u);
    };
    var client: http.Client = .{ .allocator = gpa, .io = io };
    defer client.deinit();
    var relay: core.download.Relay = .{};
    try relay.open(io, arena, &client, scope, u, header(request, "range"));
    defer relay.deinit();
    var headers: std.ArrayList(http.Header) = .empty;
    try headers.appendSlice(arena, &.{
        .{ .name = "content-type", .value = "application/octet-stream" },
        .{ .name = "content-disposition", .value = try disposition(arena, u) },
        .{ .name = "accept-ranges", .value = "bytes" },
        .{ .name = "cache-control", .value = "no-store" },
    });
    if (relay.content_range) |range| try headers.append(arena, .{ .name = "content-range", .value = range });
    try headers.appendSlice(arena, &guarded);
    var buffer: [64 * 1024]u8 = undefined;
    var body = try request.respondStreaming(&buffer, .{
        .content_length = relay.length,
        .respond_options = .{ .status = relay.status, .extra_headers = headers.items },
    });
    relay.pump(io, &body.writer) catch |err| return cutShort(err);
    body.end() catch |err| return cutShort(err);
}

/// A streamed answer's failure, once begun: `error.CutShort` (but for
/// cancellation), so it isn't answered again.
fn cutShort(err: anyerror) anyerror {
    return if (err == error.Canceled) err else error.CutShort;
}

/// Saving a file as its name in the source (`Alien (1979).m4v`): plainly,
/// for browsers that take only that, its unsafe characters `_`; and in
/// full, percent-encoded (RFC 6266).
fn disposition(arena: std.mem.Allocator, u: []const u8) ![]const u8 {
    const uri = try std.Uri.parse(u);
    const path = try uri.path.toRawMaybeAlloc(arena);
    const last = path[(std.mem.lastIndexOfScalar(u8, path, '/') orelse return error.BadRequest) + 1 ..];
    if (last.len == 0) return error.BadRequest;
    const decoded = core.url.decode(try arena.dupe(u8, last)) catch return error.BadRequest;
    const plain = try arena.dupe(u8, decoded);
    for (plain) |*c| if (c.* < 0x20 or c.* >= 0x7f or c.* == '"' or c.* == '\\' or c.* == '/') {
        c.* = '_';
    };
    var encoded: std.ArrayList(u8) = .empty;
    for (decoded) |c| {
        if (std.ascii.isAlphanumeric(c) or std.mem.indexOfScalar(u8, "!#$&+-.^_`|~", c) != null) try encoded.append(arena, c) else try encoded.print(arena, "%{X:0>2}", .{c});
    }
    return std.fmt.allocPrint(arena, "attachment; filename=\"{s}\"; filename*=UTF-8''{s}", .{ plain, encoded.items });
}

test "a saved file's name" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    try std.testing.expectEqualStrings(
        "attachment; filename=\"Am__lie \"; filename*=UTF-8''Am%C3%A9lie%20",
        try disposition(arena_state.allocator(), "http://nas/Movies/Am%C3%A9lie%20"),
    );
}

fn imageType(bytes: []const u8) []const u8 {
    if (std.mem.startsWith(u8, bytes, "\x89PNG")) return "image/png";
    if (std.mem.startsWith(u8, bytes, "\xff\xd8")) return "image/jpeg";
    return "application/octet-stream";
}

test "fuzz: any request's target (a browser's) gives its parameters, and any URL a file's name" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    try std.testing.fuzz({}, fuzzTarget, .{ .corpus = try core.fuzz.seeds(arena_state.allocator(), &.{
        "/api/cover?url=http%3A%2F%2Fnas%2FMovies%2FAlien%20(1979).m4v&offset=1234&length=5678",
        "/api/title?key=t%2Fm%2Falien%2F1979",
        "http://nas/Movies/Am%C3%A9lie%20",
        "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef",
    }) });
}

fn fuzzTarget(_: void, smith: *std.testing.Smith) !void {
    var buf: [1024]u8 = undefined;
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const target = core.fuzz.bytes(smith, &buf);
    for ([_][]const u8{ "url", "key", "offset", "length" }) |name| _ = param(arena, query(target), name) catch {};
    if (disposition(arena, target)) |d| {
        // One header's value: no line ends, no quote but its own.
        try std.testing.expect(std.mem.indexOfAny(u8, d, "\r\n") == null);
        try std.testing.expectEqual(@as(usize, 2), std.mem.count(u8, d, "\""));
    } else |_| {}
    _ = keyOf(target) catch {};
}
