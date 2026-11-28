//! How far a long run has come, read from any thread: steps done of a
//! total, as a phase (the app's own words for what it's doing) runs.

const std = @import("std");

pub const Count = struct {
    done: std.atomic.Value(u32) = .init(0),
    total: std.atomic.Value(u32) = .init(0),

    pub fn start(c: *Count, total: usize) void {
        c.done.store(0, .monotonic);
        c.total.store(@intCast(total), .monotonic);
    }

    pub fn step(c: *Count) void {
        _ = c.done.fetchAdd(1, .monotonic);
    }
};
