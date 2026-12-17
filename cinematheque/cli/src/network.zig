//! Serving: the web client and media on their port, and the library to
//! devices on Ferry's.

const std = @import("std");
const Io = std.Io;
const core = @import("core");
const fcli = core.ferry_cli;
const App = fcli.Context;
const web = @import("web/web.zig");
const setup = @import("web/setup.zig");
const Command = fcli.Command;

pub const serve: fcli.Noun = .{ .name = "serve", .kind = .action, .run = serveRun, .flags = &.{ "--no-web", "--permissive" }, .usage =
    \\  serve [--port PORT] [--media DIR] [--no-web] [--permissive]
    \\                               serve media (at /media/) on the port given,
    \\                               else on 8008 (refused if that's taken), and
    \\                               answer other devices' syncs on
    \\                               another, any free one, as it prints, found
    \\                               nearby; and a web client at the root (unless
    \\                               --no-web), which sets up a library if
    \\                               there's none, browses and plays as this
    \\                               person, changes settings, and saves files
    \\                               to the browser's computer, for a browser on
    \\                               this computer alone (--permissive: every
    \\                               browser that reaches it)
    \\
};

/// The port devices serve on by default.
pub const default_port = 8008;
/// Where `serve --media` serves its directory.
pub const media_prefix = "media";

/// `serve [--port PORT] [--media DIR] [--no-web] [--permissive]`: serves
/// the web client (unless `--no-web`) and the media on `PORT`, or on
/// `default_port` if none, refused if that's taken (`DefaultPortTaken`),
/// never falling back to another: a browser's bookmarked `localhost:8008`
/// would reach whatever holds it, another user's program too, while this
/// one served elsewhere; and the library to devices on Ferry's port, any free one, advertised
/// there. With the web client, a library can be made or joined from it.
fn serveRun(p: *App, c: Command) anyerror!void {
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
    const name = try fcli.commands.hostName(p);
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
        .options = .{ .host = "::", .port = port orelse default_port, .answers = .{ .http = .{ .handler = chain.handler(), .version = browsers.version } } },
    };
    // Set before it serves, as requests read them: settings may add the
    // media as a source (it, and no other folder; by its port-free
    // address).
    browsers.host = &host;
    if (media) |m| {
        const path = "/" ++ media_prefix ++ "/";
        browsers.media = .{ .dir = m, .url = try core.source_url.deviceSource(p.arena, core.app.freight_app.device_scheme, try web.keyOf(own.device), path) };
    }
    host.start() catch |err| return if (err == error.AddressInUse and port == null) error.DefaultPortTaken else err;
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
        try p.out.print("serving {s} on port {d}{s}{f}\n", .{ what, host.port, with_media, fcli.value(media orelse "") });
        try p.out.print("syncing library {s} on port {d}, as {s}\n", .{ library, browsers.sync_port, own.instance });
    } else try p.out.print("serving {s} on port {d}{s}{f}, with no library yet\n", .{ what, host.port, with_media, fcli.value(media orelse "") });
    if (browsing) {
        // As other computers on the network reach it: `firefly.local`.
        try p.out.print("web client at http://{f}.local:{d}/\n", .{ fcli.value(name), host.port });
        if (!in_library) try p.out.print("to create a library, or join one, open http://localhost:{d}/ on this computer\n", .{host.port});
        if (!browsers.permissive) try p.out.print("only a browser on this computer acts as this device (--permissive lets every browser)\n", .{});
    }
    try p.out.flush();
    try host.wait();
}
