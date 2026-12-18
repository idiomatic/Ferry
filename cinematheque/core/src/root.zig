//! Cinematheque's core: video, its content type, on Ferry and Freight, for
//! the command-line app; the apps reach it through its C
//! interface (capi.zig).

// Video's own, by layer.
pub const app = @import("app/app.zig");
pub const version = @import("app/version.zig");
pub const video = @import("video/video.zig");
pub const titles = @import("video/titles.zig");
pub const naming = @import("video/naming.zig");
pub const art = @import("art/art.zig");
pub const mp4 = @import("art/mp4.zig");
pub const jpeg = @import("art/jpeg.zig");
pub const itunes = @import("art/itunes.zig");
pub const tracks = @import("art/tracks.zig");
pub const tiles = @import("views/tiles.zig");
pub const views = @import("views/views.zig");
pub const json = @import("views/json.zig");
pub const keep = @import("keep/keep.zig");
pub const carry = @import("carry/carry.zig");
/// Fuzz targets' helpers, for the command-line app's too.
pub const fuzz = @import("fuzz.zig");

// Ferry's, as the command-line app uses them.
pub const ferry_api = @import("ferry").api;
pub const strings = @import("ferry").strings;
pub const model = @import("ferry").model;
pub const serve = @import("ferry").net.serve;
pub const host = @import("ferry").net.host;
pub const url = @import("ferry").net.url;
pub const web_checks = @import("ferry").net.web;
pub const client = @import("ferry").net.client;
pub const deadline = @import("ferry").net.deadline;
pub const connecting = @import("ferry").net.connecting;
pub const freight_api = @import("freight").api;
pub const files_access = @import("freight").access;
pub const sources = @import("freight").sources;
pub const crawl = @import("freight").crawl;
pub const folders = @import("freight").folders;
pub const source_url = @import("freight").url;
pub const race = @import("freight").race;
pub const reach = @import("freight").reach;
pub const download = @import("freight").download;
pub const volumes = @import("freight").volumes;
/// Ferry's command-line frame and commands, and Freight's commands, which
/// the command-line app registers beside its own.
pub const ferry_cli = @import("ferry").cli;
pub const freight_cli = @import("freight").cli;

test {
    _ = app;
    _ = carry;
    _ = version;
    _ = video;
    _ = titles;
    _ = naming;
    _ = @import("video/naming_tests.zig");
    _ = @import("art/describe_tests.zig");
    _ = @import("video/crawl_tests.zig");
    _ = art;
    _ = mp4;
    _ = jpeg;
    _ = itunes;
    _ = tracks;
    _ = tiles;
    _ = views;
    _ = json;
    _ = @import("views/order.zig");
    _ = @import("views/series.zig");
    _ = keep;
    _ = @import("keep/keep_tests.zig");
}
