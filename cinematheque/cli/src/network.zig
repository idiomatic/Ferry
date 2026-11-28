//! The app on the network: serving, syncing, and the devices it finds or
//! is given.

const std = @import("std");
const Io = std.Io;
const core = @import("core");
const main = @import("main.zig");
const App = main.App;
const web = @import("web/web.zig");
const setup = @import("web/setup.zig");
const Command = main.Command;

/// The port devices serve on by default.
const default_port = 8008;
/// Where `serve --media` serves its directory.
pub const media_prefix = "media";

/// Devices found nearby (listening for 2 seconds), and addresses added.
pub fn listNearby(p: *App) !void {
    for (try (try p.suite()).nearby(p.arena)) |n| {
        if (n.added) {
            try p.out.print("{s}  added\n", .{n.url});
        } else if (n.relation == .offering) {
            try p.out.print("{s}  offering to pair  {s}\n", .{ n.url, n.device orelse "?" });
        } else try p.out.print("{s}  nearby  {s}\n", .{ n.url, n.device orelse "?" });
    }
}

/// Adds the address of a device that can't be found nearby.
pub fn addAddress(p: *App, target: []const u8) !void {
    try p.out.print("added {s}\n", .{try (try p.db()).addDeviceAddress(p.arena, target)});
}

/// Forgets an address added.
pub fn forgetAddress(p: *App, target: []const u8) !void {
    try p.out.print("forgot {s}\n", .{try (try p.db()).forgetDeviceAddress(p.arena, target)});
}

/// `sync [URL]`: syncs with a device, or with every device found or added.
pub fn sync(p: *App, c: Command) !void {
    if (c.rest.len > 1) return error.Usage;
    try c.args.only(&.{});
    const db = try p.db();
    if (c.rest.len == 1) return printSynced(p, &.{try db.syncWith(p.arena, c.rest[0])});
    try printSynced(p, try db.sync(p.arena));
}

/// Syncs with every device of this library found or added.
pub fn syncEvery(p: *App) !void {
    try printSynced(p, try (try p.db()).sync(p.arena));
}

/// `serve [--port PORT] [--media DIR] [--no-web] [--permissive]`: serves
/// the web client (unless `--no-web`) and the media on `PORT`, or on
/// `default_port` if none, falling back to any free port if that's taken;
/// and the library to devices on Ferry's port, any free one, advertised
/// there. With the web client, a library can be made or joined from it.
pub fn serve(p: *App, c: Command) !void {
    if (c.rest.len > 0) return error.Usage;
    try c.args.only(&.{ "--port", "--media", "--no-web", "--permissive" });
    const browsing = !c.args.has("--no-web");
    if (!browsing and c.args.has("--permissive")) return error.Usage;
    const port = try c.args.port();
    const media = c.args.get("--media");
    const in_library = try p.inLibrary();
    if (!in_library and !browsing) return error.NoLibrary;
    // Its model, for its person's other devices to show it by, recorded
    // now, as serving syncs only as devices link; its name is set in setup.
    if (in_library) {
        if (core.model.this(p.io, p.arena)) |model| {
            const suite = try p.suite();
            try suite.describe(.{ .name = "", .model = model, .form = setup.formOf(model) });
            suite.recordDescription();
        }
    }
    const own = try (try p.suite()).status(p.arena);
    const library = if (in_library) (try (try p.suite()).libraries(p.arena))[0].id else "";
    const name = try advertisedName(p);
    // Closed, as the web client opens its own as it changes.
    p.close();
    var long = std.heap.ArenaAllocator.init(p.gpa);
    defer long.deinit();
    var browsers: web.Web = .{
        .data_dir = p.data_dir,
        .in_library = in_library,
        .long = long.allocator(),
        .permissive = c.args.has("--permissive"),
        .host_name = name,
        .version = try core.version.answer(long.allocator()),
    };
    defer browsers.deinit(p.gpa);
    // The media directory, if any, at `/media/`, leaving the root to the
    // web client.
    var mounts: std.ArrayList(core.folders.Mount) = .empty;
    if (media) |m| try mounts.append(p.arena, .{ .prefix = media_prefix, .path = m });
    var folders: core.folders.Folders = try .init(p.io, p.gpa, mounts.items, .{ .authorize = .{ .context = &browsers, .function = web.Web.mediaAllowed } });
    defer folders.deinit();
    const chain: core.serve.Chain = .{ .handlers = if (browsing) &.{ browsers.handler(), folders.handler() } else &.{folders.handler()} };
    // Not advertised: devices find this one by Ferry's port's.
    var host: core.host.Host = .{
        .io = p.io,
        .gpa = p.gpa,
        .options = .{ .host = "::", .port = port orelse default_port, .fallback = port == null, .answers = .{ .http = .{ .handler = chain.handler(), .version = browsers.version } } },
    };
    // Set before it serves, as requests read them: settings may add the
    // media as a source (it, and no other folder; by its port-free
    // address).
    browsers.host = &host;
    if (media) |m| {
        const path = "/" ++ media_prefix ++ "/";
        browsers.media = .{ .dir = m, .url = try core.source_url.deviceSource(p.arena, core.app.freight_app.device_scheme, try web.keyOf(own.device), path) };
    }
    try host.start();
    defer host.stop();
    // Where it serves its own sources now: one field, should its port have
    // changed, rather than every copy (their addresses are port-free).
    if (in_library) {
        const f = try web.ferry(&browsers, p.io, p.gpa);
        defer f.close();
        try core.sources.recordServed(f.c, p.arena, try std.fmt.allocPrint(p.arena, "http://{s}.local:{d}/", .{ name, host.port }));
    }
    // The library to devices, on Ferry's port.
    {
        try browsers.state.lock(p.io);
        defer browsers.state.unlock(p.io);
        try browsers.reserve(p.io, p.gpa);
    }
    // Synced with at once, as the apps sync at launch: what changed while
    // it was off arrives, and a device removed meanwhile hears so and leaves;
    // then after each change (a browser's, or the media's volumes'), with
    // the web client or without.
    if (in_library) browsers.changed.store(1, .release);
    var syncing = try p.io.concurrent(web.Web.keepInSync, .{ &browsers, p.io, p.gpa });
    defer syncing.cancel(p.io) catch {};
    var refreshing: ?Io.Future(Io.Cancelable!void) = if (browsing) try p.io.concurrent(setup.keepRefreshed, .{ &browsers, p.io, p.gpa }) else null;
    defer if (refreshing) |*f| f.cancel(p.io) catch {};
    var watching: ?Io.Future(Io.Cancelable!void) = if (media != null) try p.io.concurrent(web.Web.watchVolumes, .{ &browsers, p.io, p.gpa }) else null;
    defer if (watching) |*f| f.cancel(p.io) catch {};
    const with_media = if (media != null) " with media from " else "";
    const what = if (browsing) "the web client" else "media";
    if (in_library) {
        try p.out.print("serving {s} on port {d}{s}{s}\n", .{ what, host.port, with_media, media orelse "" });
        try p.out.print("syncing library {s} on port {d}, as {s}\n", .{ library, browsers.sync_port, own.instance });
    } else try p.out.print("serving {s} on port {d}{s}{s}, with no library yet\n", .{ what, host.port, with_media, media orelse "" });
    if (browsing) {
        // As other computers on the network reach it: `firefly.local`.
        try p.out.print("web client at http://{s}.local:{d}/\n", .{ name, host.port });
        if (!in_library) try p.out.print("to create a library, or join one, open http://localhost:{d}/ on this computer\n", .{host.port});
        if (!browsers.permissive) try p.out.print("only a browser on this computer acts as this device (--permissive lets every browser)\n", .{});
    }
    try p.out.flush();
    try host.wait();
}

/// Offers this device to be added to a library, through Ferry's suite: as
/// another of a member's devices, or a new member's, as the member's device
/// decides; waits until it's paired, or closed by too many wrong codes.
pub fn offerPairing(p: *App) !void {
    const suite = try p.suite();
    const offered = suite.pairOffer(p.arena, try advertisedName(p), core.model.this(p.io, p.arena) orelse "") catch |err| return if (err == error.PersonExists) error.LibraryExists else err;
    defer suite.pairStop();
    try p.out.print("on a member's device, add this one with the code {s}: as theirs (person pair), or as a new person's (member pair)\n", .{offered.offering});
    // For a device that can't find this one nearby, as `pair CODE URL`.
    try p.out.print("listening for it on port {d}, at /pair\n", .{suite.pairPort().?});
    try p.out.flush();
    while (true) {
        try p.io.sleep(.fromSeconds(1), .awake);
        switch (try suite.pairState(p.arena)) {
            .offering, .idle => {},
            .paired => {
                const status = (try suite.libraries(p.arena))[0];
                try p.out.print("paired: this device acts as person {s}, in the library {s}\n", .{ try p.person(), status.id });
                return;
            },
            .closed => return error.TooManyWrongCodes,
        }
    }
}

/// The name a device offering to pair advertises: the computer's, as the
/// system gives it (not `$HOST`, which shells don't export and launchd
/// doesn't set), its first label alone, as mDNS answers to it with
/// `.local` (a DHCP server can make it `firefly.localdomain`, a name other
/// computers can't look up, and that changes as networks do); else its
/// service name.
fn advertisedName(p: *App) ![]const u8 {
    var buffer: [std.posix.HOST_NAME_MAX + 1]u8 = undefined;
    if (std.c.gethostname(&buffer, buffer.len) == 0) {
        const name = std.mem.sliceTo(&buffer, 0);
        const label = name[0 .. std.mem.indexOfScalar(u8, name, '.') orelse name.len];
        if (label.len > 0) return p.arena.dupe(u8, label);
    }
    return serviceName(p);
}

fn serviceName(p: *App) ![]const u8 {
    return (try (try p.suite()).status(p.arena)).instance;
}

/// How each sync went, a line per device.
fn printSynced(p: *App, results: []const core.ferry_api.Synced) !void {
    if (results.len == 0) try p.out.print("no devices of this library found or added\n", .{});
    for (results) |s| {
        if (s.failure) |err| {
            try p.out.print("{s}: {t}\n", .{ s.url, err });
            if (err == error.Removed) try p.out.print("this device was removed from the library; `library leave`, then pair again\n", .{});
            continue;
        }
        const n = s.counts;
        try p.out.print("{s}: {d} operations ({d} new, {d} lost, {d} known, {d} rejected, {d} refused) in {d} batches, {d:.1} KB; {d} pushed; {d} ms\n", .{
            s.url,                                  n.received, n.won, n.lost, n.known, n.rejected, n.refused, n.batches,
            @as(f64, @floatFromInt(n.bytes)) / 1e3, s.sent,     s.ms,
        });
    }
}
