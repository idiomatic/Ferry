//! The C interface (see ../capi.zig): this person's private data.

const std = @import("std");
const capi = @import("../capi.zig");
const sources_ = @import("ferry_freight").sources;
const titles = @import("../video/titles.zig");
const Library = capi.Library;
const status = capi.status;
const writePrivate = capi.writePrivate;

/// Records this person's progress in an item (a title's key and an item's,
/// e.g., `t/m/alien/1979/v/-`).
export fn cq_set_progress(lib: *Library, item_key: [*:0]const u8, position_ms: u64, duration_ms: u64) c_int {
    return writePrivate(lib, titles.setProgress, .{ std.mem.span(item_key), position_ms, duration_ms });
}

/// Marks an item watched.
export fn cq_mark_watched(lib: *Library, item_key: [*:0]const u8) c_int {
    return writePrivate(lib, titles.markWatched, .{std.mem.span(item_key)});
}

/// Marks an item unwatched, forgetting where this person stopped, so it
/// plays from the beginning.
export fn cq_mark_unwatched(lib: *Library, item_key: [*:0]const u8) c_int {
    return writePrivate(lib, titles.markUnwatched, .{std.mem.span(item_key)});
}

/// Removes this person's progress in an item: its position and watched mark.
export fn cq_remove_progress(lib: *Library, item_key: [*:0]const u8) c_int {
    return writePrivate(lib, titles.removeProgress, .{std.mem.span(item_key)});
}
