//! Freight's commands, every app's, on Ferry's command-line frame
//! (`ferry.cli`): sources (listed, shown, added, set, moved, removed), the
//! crawl interval, crawling and refreshing, downloads (the folder, items
//! wanted, listed, and removed), and serving folders, with their usage and
//! their errors' words. They name only Ferry: an app gives its words, its
//! sources' settings, its crawl, and its downloads (`Hooks`), and
//! registers what `Commands` makes beside its own.

const std = @import("std");
const Io = std.Io;
const ferry = @import("ferry");
const fcli = ferry.cli;
const Context = fcli.Context;
const Command = fcli.Command;
const Noun = fcli.Noun;
const sources = @import("../sources.zig");
const keep = @import("../keep.zig");
const api = @import("../api.zig");
const server = @import("../server.zig");
const source_url = @import("../url.zig");
const app_ = @import("../app.zig");
const Source = sources.Source;
const Setting = sources.Setting;

/// What an app gives Freight's commands.
pub const Hooks = struct {
    /// Freight's app (its device scheme).
    app: app_.App,
    words: Words,
    settings: Settings,
    /// Crawls `sources` (one given, or all), saying how each went, each
    /// failure by `Context.warn`, the rest crawled still; then
    /// `error.SourceFailed` if any failed.
    crawl: *const fn (context: *Context, sources: []const Source, options: Crawl) anyerror!void,
    /// The app's own crawl flags (`--reread`), which its crawl reads from
    /// the command, and their usage, beside `--workers`.
    crawl_flags: []const []const u8 = &.{},
    crawl_synopsis: []const u8 = "",
    crawl_help: []const u8 = "",
    /// Run once a refresh has crawled, though a source failed.
    refreshed: ?*const fn (context: *Context) anyerror!void = null,
    downloads: Downloads,
};

pub const Words = struct {
    /// What an item's key is called in usage (`NOTE`).
    item: []const u8,
    /// A variant, as its option names it (`grade`: `--grade GRADE`).
    variant: []const u8,
};

/// A source's own settings, the app's.
pub const Settings = struct {
    /// The options `source add` and `source set` take, each with a value.
    options: []const []const u8,
    /// Their synopsis (`[--skip PREFIX]`), and `source add`'s description,
    /// its lines but the first indented to the descriptions' column.
    synopsis: []const u8,
    help: []const u8,
    /// The settings `source add` gives, each it doesn't as its default.
    adding: *const fn (context: *Context, command: Command) anyerror![]const Setting,
    /// The settings `source set` gives, only those it does.
    setting: *const fn (context: *Context, command: Command) anyerror![]const Setting,
    /// A source's settings, as listed and shown.
    shown: *const fn (arena: std.mem.Allocator, source: Source) anyerror![]const Shown,
};

pub const Shown = struct { label: []const u8, value: []const u8 };

/// How a crawl lists its sources' directories: reusing one whose files'
/// times are unchanged (`refresh`, not asked for), or every one afresh
/// (`crawl`, asked for, as a file retagged in place leaves its directory's
/// time as it was).
pub const Listing = enum { reuse, afresh };

pub const Crawl = struct {
    /// Concurrent workers (`--workers`, 16).
    workers: usize = 16,
    listing: Listing,
    /// For a refresh: sources not due are skipped (`Due.skip`).
    due: ?sources.Due = null,
    /// The command line, for the app's own flags.
    command: ?Command = null,
};

/// Items kept downloaded, the app's way.
pub const Downloads = struct {
    /// Wants an item kept, in a variant (empty: the app's choice).
    want: *const fn (context: *Context, item: []const u8, variant: []const u8) anyerror!void,
    /// Stops keeping an item: its downloads deleted, its want forgotten;
    /// how many files it deleted.
    remove: *const fn (context: *Context, item: []const u8) anyerror!usize,
    /// Where it records items wanted by hand.
    wants: keep.Wants,
};

/// Where `serve --media` serves its directory.
pub const media_prefix = "media";

/// What Freight's errors mean, as a person would put it; null for one not
/// Freight's.
pub fn explain(err: anyerror) ?[]const u8 {
    return switch (err) {
        error.NoSuchSource => "there's no such source (source list shows them)",
        error.BadAddress => "that isn't a web address (http:// or https://, with a host)",
        error.TooMany => "the server lists far more than any library holds",
        error.TooDeep => "the server's folders nest too deeply",
        error.OwnNetwork => "it points at this device's own network, and another device added it",
        error.SourceFailed => "a source couldn't be crawled, as said above",
        error.NotMoved => "the new address couldn't be crawled, so the source stays where it was",
        error.SameAddress => "that's where the source is already",
        error.SourceExists => "another source is already at that address: remove it first, or keep it",
        error.PathTaken => "another file is already where it would go, so it's left alone",
        error.NoDownloads => "this device keeps no downloads yet: choose a folder (download folder DIR)",
        else => null,
    };
}

/// Freight's commands for an app with `hooks`.
pub fn Commands(comptime hooks: Hooks) type {
    const item = hooks.words.item;
    const variant_option = "--" ++ hooks.words.variant;
    const variant_word = upper(hooks.words.variant);
    const crawl_flags = hooks.crawl_flags[0..hooks.crawl_flags.len].*;
    return struct {
        /// `library set --crawl`, beside Ferry's `library`.
        pub const library: Noun = .{ .name = "library", .kind = .noun, .run = libraryRun, .usage =
            \\  library set --crawl EVERY    how often refreshes crawl the sources: 1,
            \\                               3, 24 (the default), or 168 hours, or
            \\                               manually (only crawl does), for every device
            \\
        };

        pub const source: Noun = .{ .name = "source", .kind = .noun, .run = sourceRun, .usage =
            \\  source list                  list sources: each one's ID, URL, settings,
            \\                               copies, and how this device's last crawl
            \\                               of it went
            \\  source show SOURCE           show a source, and its unavailable folders
            \\
        ++ "  source add URL " ++ hooks.settings.synopsis ++ "\n" ++
            "                               " ++ hooks.settings.help ++ "\n" ++
            "  source set SOURCE " ++ hooks.settings.synopsis ++ "\n" ++
            \\                               change a source's settings; crawl to apply
            \\  source move SOURCE URL       move a source to another address, keeping
            \\                               its settings: the new is crawled, and the
            \\                               old removed once that reached it, else the
            \\                               new is removed and the old kept
            \\  source remove SOURCE --unavailable DIR
            \\                               remove the copies in a directory the source
            \\                               shows as unavailable (one that held files
            \\                               and lists none, as an unplugged drive's
            \\                               mount point does), as if it were deleted,
            \\                               for every device (they go on their own after
            \\                               a year)
            \\  source remove SOURCE         remove a source and the copies it held, for
            \\                               every device
            \\
        };

        pub const download: Noun = .{ .name = "download", .kind = .noun, .run = downloadRun, .usage =
            \\  download list                this device's downloads: its folder, free
            \\                               space, what's wanted, and what's held
            \\  download folder DIR          keep this device's downloads in DIR
            \\
        ++ "  download want " ++ item ++ " [" ++ variant_option ++ " " ++ variant_word ++ "]\n" ++
            "                               keep " ++ item ++ " downloaded on this device,\n" ++
            "                               in " ++ variant_word ++ " (else as it plays)\n" ++
            "  download remove " ++ item ++ "\n" ++
            "                               stop keeping " ++ item ++ ": its downloads\n" ++
            "                               deleted, and it's no longer wanted\n" };

        pub const crawl: Noun = .{
            .name = "crawl",
            .kind = .action,
            .run = crawlRun,
            .flags = &crawl_flags,
            .usage = "  crawl [SOURCE] [--workers WORKERS]" ++ hooks.crawl_synopsis ++ "\n" ++
                \\                               crawl every source, or one, and update
                \\                               copies, with concurrent workers (16),
                \\                               listing every folder afresh, to see
                \\                               files rewritten in place (retagged)
            ++ "\n" ++ hooks.crawl_help,
        };

        pub const refresh: Noun = .{ .name = "refresh", .kind = .action, .run = refreshRun, .usage =
            \\  refresh [--jitter SECONDS]   sync, then crawl the sources no device
            \\                               crawled within the library's interval
            \\                               (library set --crawl), first waiting a
            \\                               random time up to SECONDS
            \\
        };

        pub const serve: Noun = .{ .name = "serve", .kind = .action, .run = serveRun, .usage =
            \\  serve [--media DIR]          answer other devices' syncs on Ferry's
            \\                               port, any free one, as it prints, found
            \\                               nearby; and serve DIR (at /media/) to the
            \\                               library's devices on a port of its own,
            \\                               as a source of this device's; until stopped
            \\
        };

        /// `library show`'s line: how often refreshes crawl.
        pub fn libraryLine(c: *Context) anyerror!void {
            if (try sources.crawlEvery(try c.db(), c.arena)) |hours|
                try c.out.print("crawl    every {d} hours\n", .{hours})
            else
                try c.out.print("crawl    manually\n", .{});
        }

        /// As `device remove` removes a device: its downloads, as no one
        /// would serve them again.
        pub fn deviceRemoved(c: *Context, device: []const u8) anyerror!void {
            try api.forgetDevice(try freightOf(c), device);
        }

        fn freightOf(c: *Context) !app_.Freight {
            return .{ .collection = try c.db(), .app = hooks.app };
        }

        fn libraryRun(c: *Context, cmd: Command) anyerror!void {
            if (!cmd.is("set", 0, &.{"--crawl"})) return error.Usage;
            // How often refreshes not asked for look in the sources: hours,
            // or only when asked.
            const every = cmd.args.get("--crawl") orelse return error.Usage;
            const hours: u64 = if (std.mem.eql(u8, every, "manually")) 0 else std.fmt.parseInt(u64, every, 10) catch return error.Usage;
            if (hours != 0 and hours != 1 and hours != 3 and hours != 24 and hours != 168) return error.Usage;
            try sources.setCrawlEvery(try c.db(), hours);
            if (hours == 0) try c.out.print("sources are crawled only when asked\n", .{}) else try c.out.print("sources are crawled every {d} hours\n", .{hours});
        }

        fn sourceRun(c: *Context, cmd: Command) anyerror!void {
            const settings = hooks.settings.options;
            if (cmd.is("list", 0, &.{})) {
                const f = try freightOf(c);
                const counts = try sources.copyCounts(f.collection, c.arena);
                for (try sources.sources(f, c.arena)) |s| {
                    try c.out.print("{s}  {f}  ", .{ &s.id, fcli.value(s.url) });
                    for (try hooks.settings.shown(c.arena, s)) |x| try c.out.print("{s}: {f}, ", .{ x.label, fcli.value(x.value) });
                    try c.out.print("copies: {d}", .{counts.get(&s.id) orelse 0});
                    if (try lastOf(c, s)) |last| try c.out.print(", last: {f}", .{fcli.value(last)});
                    try c.out.print("\n", .{});
                }
            } else if (cmd.is("show", 1, &.{})) {
                const f = try freightOf(c);
                const s = try sources.findSource(f, c.arena, cmd.rest[0]);
                try row(c, "source", &s.id);
                try row(c, "url", s.url);
                if (s.name.len > 0) try row(c, "name", s.name);
                for (try hooks.settings.shown(c.arena, s)) |x| try row(c, x.label, x.value);
                try row(c, "copies", try std.fmt.allocPrint(c.arena, "{d}", .{try sources.countCopies(f.collection, c.arena, s)}));
                if (try lastOf(c, s)) |last| try row(c, "last", last);
                for (try sources.unavailableDirs(f.collection, c.arena, &s.id)) |a|
                    try c.out.print("unavailable     /{f}, since {d} days ago\n", .{ fcli.value(a.dir), (c.now() -| a.since_ms) / (24 * 60 * 60 * 1000) });
            } else if (cmd.is("add", 1, settings)) {
                const f = try freightOf(c);
                const id = try sources.addSource(f, c.arena, try source_url.typed(c.arena, cmd.rest[0]), try hooks.settings.adding(c, cmd));
                try c.out.print("added source {s}\n", .{&id});
            } else if (cmd.is("set", 1, settings) and cmd.args.count() > 0) {
                const f = try freightOf(c);
                const s = try sources.setSourceSettings(f, c.arena, cmd.rest[0], try hooks.settings.setting(c, cmd));
                try c.out.print("{s}  ", .{&s.id});
                for (try hooks.settings.shown(c.arena, s), 0..) |x, i| try c.out.print("{s}{s}: {f}", .{ if (i > 0) ", " else "", x.label, fcli.value(x.value) });
                try c.out.print("; crawl to apply\n", .{});
            } else if (cmd.is("move", 2, &.{})) {
                try move(c, cmd);
            } else if (cmd.is("remove", 1, &.{"--unavailable"}) and cmd.args.get("--unavailable") != null) {
                const f = try freightOf(c);
                const s = try sources.findSource(f, c.arena, cmd.rest[0]);
                const dir = cmd.args.get("--unavailable").?;
                const n = try sources.removeUnavailable(f.collection, c.arena, s, dir);
                try c.out.print("removed /{f}'s {d} copies\n", .{ fcli.value(std.mem.trim(u8, dir, "/")), n });
            } else if (cmd.is("remove", 1, &.{})) {
                const n = try sources.removeSource(try freightOf(c), c.arena, cmd.rest[0]);
                try c.out.print("removed {s} and its {d} copies\n", .{ cmd.rest[0], n });
            } else return error.Usage;
        }

        /// `source move SOURCE URL`: the new address, unless already a
        /// source's (`SourceExists`), added with the old's settings and
        /// name, and crawled; the old removed once that reached it, else
        /// the new removed, the old kept (`NotMoved`, or the crawl's own
        /// error if it failed other than at the source).
        fn move(c: *Context, cmd: Command) !void {
            const f = try freightOf(c);
            const old = try sources.findSource(f, c.arena, cmd.rest[0]);
            const target = try source_url.typed(c.arena, cmd.rest[1]);
            if (std.mem.eql(u8, old.url, target)) return error.SameAddress;
            const id = try sources.addMoved(f, c.arena, old, target);
            const new = try sources.findSource(f, c.arena, &id);
            hooks.crawl(c, &.{new}, .{ .listing = .afresh }) catch |err| switch (err) {
                // Not reached, as its last crawl says.
                error.SourceFailed => {},
                else => {
                    _ = sources.removeSource(f, c.arena, &id) catch {};
                    return err;
                },
            };
            const reached = if (try sources.lastCrawl(f.collection, c.arena, id)) |last| last.outcome == .crawled else false;
            if (!reached) {
                _ = try sources.removeSource(f, c.arena, &id);
                return error.NotMoved;
            }
            _ = try sources.removeSource(f, c.arena, &old.id);
            try c.out.print("moved {f} to {f}, as source {s}\n", .{ fcli.value(old.url), fcli.value(target), &id });
        }

        fn downloadRun(c: *Context, cmd: Command) anyerror!void {
            if (cmd.is("list", 0, &.{})) {
                const f = try freightOf(c);
                const r = try keep.report(c.io, f, c.arena, null);
                if (r.dir) |dir| try row(c, "folder", dir) else try row(c, "folder", "none (download folder DIR sets one)");
                if (r.free) |free|
                    try c.out.print("free       {d:.2} GB, {d:.2} GB kept free\n", .{ gigabytes(free), gigabytes(r.floor) });
                for (try hooks.downloads.wants.all(f.collection, c.arena)) |w|
                    try c.out.print("wanted     {f}  {f}\n", .{ fcli.value(w.item), fcli.value(if (w.variant.len > 0) w.variant else "-") });
                for (r.held) |h|
                    try c.out.print("held       {f}  {d:.2} GB{s}\n", .{ fcli.value(h.key), gigabytes(h.size), if (h.only) "  only copy" else "" });
            } else if (cmd.is("folder", 1, &.{})) {
                const f = try freightOf(c);
                const s = try api.setDownloadsFolder(f, c.arena, cmd.rest[0]);
                try c.out.print("downloads kept in {f}, served as {f}\n", .{ fcli.value(cmd.rest[0]), fcli.value(s.url) });
            } else if (cmd.is("want", 1, &.{variant_option})) {
                try hooks.downloads.want(c, cmd.rest[0], cmd.args.get(variant_option) orelse "");
                try c.out.print("wanted {s}\n", .{cmd.rest[0]});
            } else if (cmd.is("remove", 1, &.{})) {
                const n = try hooks.downloads.remove(c, cmd.rest[0]);
                try c.out.print("removed {s}: {d} files deleted\n", .{ cmd.rest[0], n });
            } else return error.Usage;
        }

        /// `crawl [SOURCE] [--workers WORKERS]`: crawls every source, or
        /// one, listing every directory afresh, as it's asked for.
        fn crawlRun(c: *Context, cmd: Command) anyerror!void {
            if (cmd.rest.len > 1) return error.Usage;
            try cmd.args.only(&([_][]const u8{"--workers"} ++ crawl_flags));
            const workers = try cmd.args.number("--workers", 16);
            const f = try freightOf(c);
            const list = if (cmd.rest.len == 1) &[_]Source{try sources.findSource(f, c.arena, cmd.rest[0])} else try sources.sources(f, c.arena);
            try hooks.crawl(c, list, .{ .workers = workers, .listing = .afresh, .command = cmd });
        }

        /// `refresh [--jitter SECONDS]`: waits a random time up to the
        /// jitter (so devices on timers don't refresh together), syncs,
        /// then crawls the sources no device crawled within the library's
        /// interval (`library set --crawl`), or none if it's manually.
        fn refreshRun(c: *Context, cmd: Command) anyerror!void {
            if (cmd.rest.len > 0) return error.Usage;
            try cmd.args.only(&.{"--jitter"});
            const jitter = if (cmd.args.get("--jitter") != null) try cmd.args.number("--jitter", 1) else 0;
            if (jitter > 0) {
                // Within what a wait can be, else not a command line.
                const span_ms = std.math.mul(u64, jitter, 1000) catch return error.Usage;
                if (span_ms > std.math.maxInt(i64)) return error.Usage;
                var n: u64 = undefined;
                c.io.random(std.mem.asBytes(&n));
                try c.io.sleep(.fromMilliseconds(@intCast(n % span_ms)), .awake);
            }
            // Devices' copies first, so crawling then finds little to do,
            // and sources others crawled lately are skipped.
            try fcli.commands.syncEvery(c);
            const f = try freightOf(c);
            const crawled = hooks.crawl(c, try sources.sources(f, c.arena), .{ .listing = .reuse, .due = try sources.due(f.collection, c.io, c.arena, c.now()) });
            // Finished, though a source failed (its own last crawl says so).
            if (hooks.refreshed) |r| try r(c);
            return crawled;
        }

        /// `serve [--media DIR]`: the library to devices on Ferry's port,
        /// and DIR to anyone reaching it (by a host no other site can take)
        /// on a port of its own, at `/media/`, its address recorded for
        /// them; until stopped.
        fn serveRun(c: *Context, cmd: Command) anyerror!void {
            if (cmd.rest.len > 0) return error.Usage;
            try cmd.args.only(&.{"--media"});
            const media = cmd.args.get("--media");
            const db = try c.db();
            const suite = try c.suite();
            const port = try suite.serve();
            defer suite.stopServing();
            const status = try suite.status(c.arena);
            try c.out.print("syncing library {s} on port {d}, as {s}\n", .{ db.library, port, status.instance });
            var served: ?*server.Server = null;
            defer if (served) |s| s.close();
            if (media) |dir| {
                const host = try std.fmt.allocPrint(c.arena, "{s}.local", .{try fcli.commands.hostName(c)});
                served = try server.Server.open(db, host, &.{.{ .prefix = media_prefix, .path = dir }}, .{});
                const url = try source_url.deviceSource(c.arena, hooks.app.device_scheme, try fcli.commands.keyOf(status.device), "/" ++ media_prefix ++ "/");
                try c.out.print("serving {f} on port {d}, at /{s}/: add it as a source by source add {f}\n", .{ fcli.value(dir), served.?.port(), media_prefix, fcli.value(url) });
            }
            try c.out.flush();
            while (true) try c.io.sleep(.fromSeconds(3600), .awake);
        }
    };
}

/// How this device's last crawl of `s` went, in words; null if none.
fn lastOf(c: *Context, s: Source) !?[]const u8 {
    const last = try sources.lastCrawl(try c.db(), c.arena, s.id) orelse return null;
    return switch (last.outcome) {
        .crawled, .away => try std.fmt.allocPrint(c.arena, "{t}", .{last.outcome}),
        .failed => |f| try std.fmt.allocPrint(c.arena, "failed ({t}: {s})", .{ f.err, f.cause }),
        .declined => |d| try std.fmt.allocPrint(c.arena, "declined ({s})", .{d.cause}),
    };
}

/// A row of a record shown: its label, padded to a column, and its value.
fn row(c: *Context, label: []const u8, value: []const u8) !void {
    try c.out.print("{s}", .{label});
    for (label.len..11) |_| try c.out.writeByte(' ');
    try c.out.print("{f}\n", .{fcli.value(value)});
}

fn gigabytes(bytes: u64) f64 {
    return @as(f64, @floatFromInt(bytes)) / 1e9;
}

fn upper(comptime word: []const u8) []const u8 {
    comptime {
        var out: [word.len]u8 = undefined;
        for (word, &out) |w, *o| o.* = std.ascii.toUpper(w);
        const final = out;
        return &final;
    }
}

test {
    _ = @import("tests.zig");
}
