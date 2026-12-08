//! The command-line app: Ferry's command-line frame (`ferry.cli`) with
//! Ferry's and Freight's commands, and Cinematheque's own (titles,
//! progress, placeholders, serving its web client, carrying to another
//! library); `cinematheque -h` lists them all.

const std = @import("std");
const core = @import("core");
const fcli = core.ferry_cli;
const commands = @import("commands.zig");
const network = @import("network.zig");
const web = @import("web/web.zig");

/// Which app this is, as `/version` says (see the core's version.zig).
pub const app_name = "command-line app";

/// Logs through Ferry's filter (`ferry.cli.logFn`), as what's logged comes from
/// other devices and files.
pub const std_options: std.Options = .{ .logFn = fcli.logFn };

pub const Context = fcli.Context;
pub const Command = fcli.Command;

/// Freight's commands, with video's words, sources' settings, crawl, and
/// downloads.
const freight = core.freight_cli.Commands(.{
    .app = core.app.freight_app,
    .words = .{ .item = "TITLE", .variant = "quality" },
    .settings = .{
        .options = &.{ "--quality", "--skip" },
        .synopsis = "[--quality NAME] [--skip PREFIX]",
        .help =
        \\add a source: the quality of its files,
        \\                               if known; else (or if empty) by path, the
        \\                               nearest of each file's name and its
        \\                               folders that says one (TV/1080p/SHOW/
        \\                               EPISODE.mkv); and the prefix of names to
        \\                               skip (default none)
        ,
        .adding = commands.sourceAdding,
        .setting = commands.sourceSetting,
        .shown = commands.sourceShown,
    },
    .crawl = commands.crawl,
    .refreshed = commands.refreshed,
    .downloads = .{ .want = commands.downloadWant, .remove = commands.downloadRemove, .wants = core.keep.wants },
});

const app: fcli.App = .{
    .name = "cinematheque",
    .head = @embedFile("usage.txt"),
    .commands = &.{
        fcli.commands.person,
        fcli.commands.library,
        freight.library,
        fcli.commands.member,
        fcli.commands.device,
        freight.source,
        commands.title,
        commands.progress,
        commands.want,
        freight.download,
        freight.crawl,
        fcli.commands.sync,
        network.serve,
        freight.refresh,
        commands.exportTo,
        commands.importFrom,
    },
    .aliases = &.{
        .{ .word = "ls", .noun = "title", .verb = "list" },
        .{ .word = "show", .noun = "title", .verb = "show" },
    },
    .version = version,
    .open = web.openSuite,
    // This device's download records of a build before, as they are now.
    .opened = core.keep.convertRecords,
    .explain = &.{ explainOwn, core.freight_cli.explain },
    .device_removed = &.{freight.deviceRemoved},
    .library_lines = &.{freight.libraryLine},
};

pub fn main(init: std.process.Init) void {
    fcli.main(&app, init);
}

fn version(arena: std.mem.Allocator) anyerror![]const u8 {
    const v = core.version.info();
    return std.fmt.allocPrint(arena, "cinematheque {s} ({s}, {s}, Zig {s})", .{ v.version, v.revision, v.mode, v.zig });
}

/// What went wrong, in words: Cinematheque's, Freight's, then Ferry's,
/// else the error's name, as the frame says it.
pub fn explain(err: anyerror) []const u8 {
    return fcli.explainBy(&app, err);
}

/// What Cinematheque's errors mean; null for one not its own.
fn explainOwn(err: anyerror) ?[]const u8 {
    return switch (err) {
        error.NoSuchTitle => "there's no such title (title list shows them)",
        error.NoSuchList => "there's no such list of yours (want list shows those with placeholders; give one by name or ID)",
        error.NoSuchPlaceholder => "that list has no such placeholder (want list shows their keys)",
        error.BadPlaceholder => "a placeholder needs a name with a letter or digit in it, and a note of one line",
        error.UnknownQualitySetting => "a newer device set its quality: update this one",
        error.DefaultPortTaken => std.fmt.comptimePrint("port {d} is in use, maybe by another user's program, which a browser's localhost:{d} would reach instead of this one: stop it, or choose another port with --port", .{ network.default_port, network.default_port }),
        else => null,
    };
}

test {
    // The app's other files' tests, run from here.
    _ = commands;
    _ = network;
    _ = web;
}

test "Cinematheque's usage: every command, Ferry's and Freight's among its own" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const text = try fcli.usageText(&app, arena_state.allocator());
    for ([_][]const u8{ "  person pair CODE [URL]", "  library set --crawl EVERY", "  source add URL [--quality NAME] [--skip PREFIX]", "  title show TITLE", "  want add LIST NAME", "  download want TITLE [--quality QUALITY]", "  crawl [SOURCE]", "  serve [--port PORT]", "  import FILE" }) |line|
        try std.testing.expect(std.mem.indexOf(u8, text, line) != null);
}
