//! Phonotheque's core: audiobooks, its content type, on Ferry and Freight.

pub const app = @import("app/app.zig");
pub const window = @import("freight").window;
pub const track = @import("audio/track.zig");
pub const read = @import("audio/read.zig");
pub const keys = @import("book/keys.zig");
pub const crawl = @import("book/crawl.zig");
pub const views = @import("book/views.zig");
pub const keep = @import("book/keep.zig");
pub const progress = @import("book/progress.zig");

// Ferry's and Freight's, as the command-line app uses them.
pub const ferry_api = @import("ferry").api;
pub const connecting = @import("ferry").net.connecting;
pub const sources = @import("freight").sources;
pub const download = @import("freight").download;
pub const build = @import("ferry").build;
/// Ferry's command-line frame and commands, and Freight's commands, which
/// the command-line app registers beside its own.
pub const ferry_cli = @import("ferry").cli;
pub const freight_cli = @import("freight").cli;

test {
    _ = app;
    _ = window;
    _ = track;
    _ = read;
    _ = @import("audio/id3.zig");
    _ = @import("audio/mp3.zig");
    _ = @import("audio/aiff.zig");
    _ = @import("audio/mp4.zig");
    _ = keys;
    _ = crawl;
    _ = views;
    _ = keep;
    _ = progress;
}
