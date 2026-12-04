//! Freight: what the apps on Ferry share beside it, not in
//! it, reading Ferry's copies and writing back only through it. Crawling a
//! source's listings, copy racing, and downloads, every request to a source
//! checked here once for all the apps.

pub const crawl = @import("crawl.zig");
pub const volumes = @import("volumes.zig");
pub const race = @import("race.zig");
/// Where fetches may connect: another device's source not at this
/// device's own network.
pub const reach = @import("reach.zig");
pub const download = @import("download.zig");
/// A file read by ranges through a window (a copy's, a local file's).
pub const window = @import("window.zig");
/// An MP4's atoms: its length, tracks, items, cover's place, and chapters.
pub const mp4 = @import("mp4.zig");
/// What an app keeps downloaded, planned from how its items map to files.
pub const keep = @import("keep.zig");
pub const sources = @import("sources.zig");
pub const server = @import("server.zig");
pub const access = @import("access.zig");
/// A source's address, and a device's own source's.
pub const url = @import("url.zig");
pub const folders = @import("folders.zig");
pub const testkit = @import("testkit.zig");
pub const api = @import("api.zig");
/// Freight's commands, on Ferry's command-line frame (`ferry.cli`), for an
/// app's command line to register beside its own.
pub const cli = @import("cli/commands.zig");
/// What an app gives Freight (its device scheme), and Freight over a
/// collection with it.
pub const App = @import("app.zig").App;
pub const Freight = @import("app.zig").Freight;

const ferry = @import("ferry");

/// Freight's own content type, which an app gathers beside its
/// own (`App.types`): its sources (`sources/<id>`), each one's address
/// (`url`, the key its ID hashes) and whether it's a device's downloads
/// (`managed`) from the device that added it alone. Its copies are under
/// the app's items, as the app files them.
pub const content_type: ferry.api.ContentType = .{
    .name = "freight",
    .prefixes = &.{ sources.key_prefix, sources.servers },
    .owned = &.{
        .{ .prefix = sources.key_prefix, .owner = .{ .claimed = .{ .claim = "url", .fields = &.{ "url", "managed" } } } },
        .{ .prefix = sources.servers, .owner = .device },
    },
};

/// Ferry's sample app (`ferry.sample`), with Freight's content
/// type beside its own, for tests.
pub const sample_app: ferry.api.App = blk: {
    var a = ferry.sample.app;
    a.types = &.{ ferry.sample.sample, content_type };
    break :blk a;
};

test {
    _ = crawl;
    _ = volumes;
    _ = race;
    _ = reach;
    _ = download;
    _ = window;
    _ = mp4;
    _ = keep;
    _ = sources;
    _ = server;
    _ = access;
    _ = url;
    _ = folders;
    _ = api;
    _ = cli;
    _ = @import("app.zig");
}
