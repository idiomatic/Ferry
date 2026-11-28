//! Errors let go without losing cancelation: a task is told it's canceled
//! once, by the first cancelable `Io` call to return `error.Canceled`, so a
//! call whose error is ignored (best effort, or taken for an answer) must
//! tell it again, or the rest of the task never hears it.

const std = @import("std");
const Io = std.Io;

/// `result`'s value, else null, a cancelation told again (`Io.recancel`) so
/// the task's next cancelable call returns it.
pub fn lenient(io: Io, result: anytype) ?@typeInfo(@TypeOf(result)).error_union.payload {
    return result catch |err| {
        if (@as(anyerror, err) == error.Canceled) io.recancel();
        return null;
    };
}

fn sleepTwice(io: Io, first: *bool) Io.Cancelable!void {
    // As best effort: its error let go.
    _ = lenient(io, io.sleep(.fromSeconds(60), .awake));
    first.* = true;
    try io.sleep(.fromSeconds(60), .awake);
}

test "a cancelation let go is told again" {
    const io = std.testing.io;
    var first = false;
    var task = try io.concurrent(sleepTwice, .{ io, &first });
    try std.testing.expectError(error.Canceled, task.cancel(io));
    try std.testing.expect(first);
}

test "a value passes through" {
    const io = std.testing.io;
    const ok: anyerror!u8 = 7;
    try std.testing.expectEqual(@as(?u8, 7), lenient(io, ok));
    const bad: anyerror!u8 = error.NotFound;
    try std.testing.expectEqual(@as(?u8, null), lenient(io, bad));
}
