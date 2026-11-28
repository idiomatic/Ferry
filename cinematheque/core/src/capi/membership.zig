//! The C interface (see ../capi.zig): founding and leaving the library,
//! through Ferry's suite, the collection and its fetcher closed and opened
//! around them.

const std = @import("std");
const capi = @import("../capi.zig");
const Library = capi.Library;
const status = capi.status;

/// Closes the collection, and its fetcher, on the thread that uses it (an
/// app's main thread), before leaving off it (`cq_leave`): a connection is
/// one thread's at a time. `Busy` while another thread has one open.
export fn cq_close_collection(lib: *Library) c_int {
    return status(lib, closeCollection, .{});
}

fn closeCollection(lib: *Library, _: std.mem.Allocator) !void {
    // Set before reading the count, as a connection counts itself before
    // reading this (long.zig's `count`).
    lib.leaving.store(true, .seq_cst);
    defer lib.leaving.store(false, .seq_cst);
    if (lib.connections.load(.seq_cst) > 0) return error.Busy;
    capi.closeFerryCollection(lib);
}

/// Opens the collection again, on the thread that uses it, as leaving that
/// failed leaves it closed.
export fn cq_open_collection(lib: *Library) c_int {
    return status(lib, openCollection, .{});
}

fn openCollection(lib: *Library, _: std.mem.Allocator) !void {
    try capi.openFerryCollection(lib);
}

/// Leaves the library, and forgets this device's identity, so it can pair
/// again as a new device: removes this device, syncing that with a device
/// it reaches, unless no one else is in it or a sync found this device
/// removed already; `NoOneReached`, keeping it all, if none took it. Long:
/// off the thread that uses the collection, once `cq_close_collection`;
/// else (one thread alone) it closes the collection itself, and opens it
/// again if it fails.
export fn cq_leave(lib: *Library) c_int {
    return status(lib, leave, .{});
}

fn leave(lib: *Library, _: std.mem.Allocator) !void {
    const suite = try lib.suiteOf();
    if (!lib.writer.tryLock()) return error.Busy;
    defer lib.writer.unlock(lib.io());
    // Not while another thread has a connection open (looking for devices,
    // reconciling downloads), whose files this would pull away.
    lib.leaving.store(true, .seq_cst);
    defer lib.leaving.store(false, .seq_cst);
    if (lib.connections.load(.seq_cst) > 0) return error.Busy;
    const was_open = lib.collection != null;
    capi.closeFerryCollection(lib);
    suite.forgetIdentity() catch |err| {
        // Kept, as no device heard: open again, as it was, if it was; if
        // that fails too, the caller opens it with `cq_open_collection`.
        if (was_open) capi.openFerryCollection(lib) catch {};
        return err;
    };
}
