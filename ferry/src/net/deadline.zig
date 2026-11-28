//! Deadlines for what waits on another host, which Zig 0.17's `Io` reads
//! have none of: the work runs as a task beside a sleep, and whichever
//! finishes first decides; the other is canceled. So a host that sends a
//! byte at a time, or nothing, holds a task no longer than its deadline.

const std = @import("std");
const Io = std.Io;

fn Result(comptime f: anytype) type {
    return @typeInfo(@TypeOf(f)).@"fn".return_type.?;
}

/// What `within` and `paced` fail with beside `f`'s own errors: a
/// deadline passed, a cancelation, or no task to run it in, as work
/// without its deadline could hold its task for good.
pub const Error = error{ Timeout, Canceled, SystemResources };

/// `f(args...)`'s result, or `error.Timeout` if it didn't finish within
/// `ms` milliseconds (it's canceled then). For a result holding nothing
/// to let go; else `withinReleasing`.
pub fn within(io: Io, ms: i64, comptime f: anytype, args: anytype) (Error || ErrorOf(Result(f)))!Payload(Result(f)) {
    return withinReleasing(io, ms, f, args, Keep{});
}

/// Lets go of nothing.
const Keep = struct {
    pub fn release(_: Keep, _: Io, _: anytype) void {}
};

/// As `within`, a result `f` made as its deadline passed (or as it was
/// canceled) given to `releaser.release(io, value)`, so it isn't lost (a
/// stream left open, a body never freed).
pub fn withinReleasing(io: Io, ms: i64, comptime f: anytype, args: anytype, releaser: anytype) (Error || ErrorOf(Result(f)))!Payload(Result(f)) {
    const Event = union(enum) { done: Result(f), timeout: void };
    var buffer: [2]Event = undefined;
    var select: Io.Select(Event) = .init(io, &buffer);
    select.concurrent(.timeout, sleep, .{ io, ms }) catch return error.SystemResources;
    select.concurrent(.done, f, args) catch {
        select.cancelDiscard();
        return error.SystemResources;
    };
    const event = select.await() catch |err| {
        drain(Event, io, &select, releaser);
        return err;
    };
    switch (event) {
        .done => |r| {
            select.cancelDiscard();
            return r;
        },
        .timeout => {
            drain(Event, io, &select, releaser);
            return error.Timeout;
        },
    }
}

/// Cancels what's left of `select`, giving any result it made to
/// `releaser`.
fn drain(comptime Event: type, io: Io, select: *Io.Select(Event), releaser: anytype) void {
    while (select.cancel()) |late| switch (late) {
        .done => |r| switch (@typeInfo(@TypeOf(r))) {
            .error_union => if (r) |v| releaser.release(io, v) else |_| {},
            else => releaser.release(io, r),
        },
        .timeout => {},
    };
}

/// Runs `f` as a task while a watchdog checks `beat`, a count `f` advances
/// as it makes headway (each mebibyte come) and sets to `finished` as it
/// ends: canceled, as `error.Timeout`, once `ms` pass without one. For a
/// long transfer: one task for all of it, and no cancel unless it stalls,
/// as `within` around each read cost a cancel per read, and canceling a
/// sleeping task takes signaling it (and so other threads' calls, such as
/// a server's in the same process) until it wakes, which held a download
/// from a local drive to 8 MB/s.
pub fn paced(io: Io, ms: i64, beat: *const std.atomic.Value(u64), comptime f: anytype, args: anytype) (Error || ErrorOf(Result(f)))!Payload(Result(f)) {
    const Event = union(enum) { done: Result(f), stalled: void };
    var buffer: [2]Event = undefined;
    var select: Io.Select(Event) = .init(io, &buffer);
    defer select.cancelDiscard();
    select.concurrent(.stalled, watch, .{ io, ms, beat }) catch return error.SystemResources;
    select.concurrent(.done, f, args) catch {
        select.cancelDiscard();
        return error.SystemResources;
    };
    switch (try select.await()) {
        // The watchdog sees it's finished, and returns, uncanceled.
        .done => |r| {
            _ = try select.await();
            return r;
        },
        .stalled => return error.Timeout,
    }
}

/// What `paced`'s work sets its beat to as it ends.
pub const finished = std.math.maxInt(u64);

/// Returns once `ms` pass without `beat` changing, or once it's `finished`.
fn watch(io: Io, ms: i64, beat: *const std.atomic.Value(u64)) void {
    var seen = beat.load(.acquire);
    var since = Io.Timestamp.now(io, .awake);
    while (true) {
        io.sleep(.fromMilliseconds(@min(ms, 50)), .awake) catch return;
        const now = beat.load(.acquire);
        if (now == finished) return;
        if (now != seen) {
            seen = now;
            since = Io.Timestamp.now(io, .awake);
        } else if (since.durationTo(Io.Timestamp.now(io, .awake)).toMilliseconds() >= ms) return;
    }
}

fn ErrorOf(comptime T: type) type {
    return switch (@typeInfo(T)) {
        .error_union => |e| e.error_set,
        else => error{},
    };
}

fn Payload(comptime T: type) type {
    return switch (@typeInfo(T)) {
        .error_union => |e| e.payload,
        else => T,
    };
}

/// In steps, so canceling it (as the work finishing first does) takes
/// within one, where `Io` can't interrupt a sleep under way: in the apps,
/// whose threads don't take the signal it interrupts with (see the
/// development notes), canceling a single long sleep waited it out, and
/// held every request a connection made after its first.
fn sleep(io: Io, ms: i64) void {
    const step = 50;
    const start = Io.Timestamp.now(io, .awake);
    while (true) {
        const left = ms - start.durationTo(Io.Timestamp.now(io, .awake)).toMilliseconds();
        if (left <= 0) return;
        io.sleep(.fromMilliseconds(@min(left, step)), .awake) catch return;
    }
}

test "work that finishes in time gives its result; work that doesn't, a timeout" {
    const io = std.testing.io;
    const quick = struct {
        fn run(n: u32) !u32 {
            return n + 1;
        }
    };
    try std.testing.expectEqual(@as(u32, 2), try within(io, 1000, quick.run, .{@as(u32, 1)}));
    const slow = struct {
        fn run(i: Io) !u32 {
            try i.sleep(.fromSeconds(10), .awake);
            return 0;
        }
    };
    try std.testing.expectError(error.Timeout, within(io, 50, slow.run, .{io}));
}

test "a result made as the deadline passes is let go, not lost" {
    const io = std.testing.io;
    const late = struct {
        // Deaf to its cancelation, as work finishing as it's canceled is.
        fn run(i: Io) !u32 {
            const was = i.swapCancelProtection(.blocked);
            defer _ = i.swapCancelProtection(was);
            i.sleep(.fromMilliseconds(100), .awake) catch {};
            return 7;
        }
    };
    const Counter = struct {
        released: *u32,
        pub fn release(c: @This(), _: Io, v: u32) void {
            c.released.* += v;
        }
    };
    var released: u32 = 0;
    try std.testing.expectError(error.Timeout, withinReleasing(io, 20, late.run, .{io}, Counter{ .released = &released }));
    try std.testing.expectEqual(@as(u32, 7), released);
}

test "paced work goes on while it makes headway, and stops once it doesn't" {
    const io = std.testing.io;
    const steady = struct {
        fn run(i: Io, beat: *std.atomic.Value(u64)) !u32 {
            // Longer in all than the deadline, a beat well within it each time.
            defer beat.store(finished, .release);
            for (0..6) |_| {
                try i.sleep(.fromMilliseconds(100), .awake);
                _ = beat.fetchAdd(1, .acq_rel);
            }
            return 7;
        }
    };
    var beat: std.atomic.Value(u64) = .init(0);
    try std.testing.expectEqual(@as(u32, 7), try paced(io, 300, &beat, steady.run, .{ io, &beat }));
    const stalled = struct {
        fn run(i: Io) !u32 {
            try i.sleep(.fromSeconds(10), .awake);
            return 0;
        }
    };
    var silent: std.atomic.Value(u64) = .init(0);
    try std.testing.expectError(error.Timeout, paced(io, 200, &silent, stalled.run, .{io}));
}
