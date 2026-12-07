//! An AIFF's (or AIFF-C's) chunks: `COMM` for its length, `SSND` for its
//! audio's size, and `ID3 ` for its tags, walked by their headers.

const std = @import("std");
const Window = @import("freight").window.Window;
const Track = @import("track.zig").Track;
const id3 = @import("id3.zig");
const fuzz = @import("../fuzz.zig");
const Memory = @import("freight").window.Memory;

const max_chunks = 256;

pub fn read(w: *Window, t: *Track) !void {
    const form = try w.bytes(0, 12);
    if (!std.mem.eql(u8, form[0..4], "FORM")) return error.Malformed;
    const aifc = std.mem.eql(u8, form[8..12], "AIFC");
    if (!aifc and !std.mem.eql(u8, form[8..12], "AIFF")) return error.Malformed;
    t.codec = .pcm;
    var pos: u64 = 12;
    var walked: usize = 0;
    while (pos + 8 <= w.size and walked < max_chunks) : (walked += 1) {
        const h = try w.bytes(pos, 8);
        const id = h[0..4].*;
        const len: u64 = std.mem.readInt(u32, h[4..8], .big);
        const body = pos + 8;
        if (std.mem.eql(u8, &id, "COMM")) {
            const c = try w.bytes(body, @min(len, 22));
            if (c.len >= 18) {
                const frames = std.mem.readInt(u32, c[2..6], .big);
                const rate = extended(c[8..18].*);
                // Below 1 Hz (or not a number) is no rate: a length from
                // it could pass any integer's range.
                if (rate >= 1 and std.math.isFinite(rate)) t.duration_ms = @intFromFloat(@as(f64, @floatFromInt(frames)) * 1000.0 / rate);
                if (aifc and c.len >= 22) {
                    const kind = c[18..22];
                    if (!std.mem.eql(u8, kind, "NONE") and !std.mem.eql(u8, kind, "sowt") and !std.mem.eql(u8, kind, "twos")) t.codec = .other;
                }
            }
        } else if (std.mem.eql(u8, &id, "SSND")) {
            t.audio_bytes = len -| 8;
        } else if (std.ascii.eqlIgnoreCase(&id, "ID3 ")) {
            _ = try id3.read(w, t, body);
        }
        pos = body + len + (len & 1);
    }
}

/// An 80-bit IEEE extended float, as AIFF writes its sample rate.
fn extended(b: [10]u8) f64 {
    const exp: i32 = @as(i32, std.mem.readInt(u16, b[0..2], .big) & 0x7fff);
    const mant = std.mem.readInt(u64, b[2..10], .big);
    if (exp == 0 and mant == 0) return 0;
    return @as(f64, @floatFromInt(mant)) * std.math.pow(f64, 2, @floatFromInt(exp - 16383 - 63));
}

test "44.1 kHz as AIFF writes it" {
    try std.testing.expectEqual(@as(f64, 44100), extended(.{ 0x40, 0x0e, 0xac, 0x44, 0, 0, 0, 0, 0, 0 }));
}

/// An AIFF of `rate` (its 80-bit bytes) and `frames`, for tests.
fn testAiff(comptime rate: [10]u8, comptime frames: [4]u8) []const u8 {
    return "FORM\x00\x00\x00\x2eAIFF" ++ "COMM\x00\x00\x00\x12\x00\x02" ++ frames ++ "\x00\x10" ++ rate ++ "SSND\x00\x00\x00\x08\x00\x00\x00\x00\x00\x00\x00\x00";
}

const rate_44100 = [10]u8{ 0x40, 0x0e, 0xac, 0x44, 0, 0, 0, 0, 0, 0 };

test "an AIFF's length from its frames and rate" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var m: Memory = .{ .data = testAiff(rate_44100, .{ 0, 0x01, 0x58, 0x88 }) };
    var w = m.window(arena.allocator());
    var t: Track = .{};
    try read(&w, &t);
    try std.testing.expectEqual(@as(?u64, 2000), t.duration_ms);
}

test "a rate below 1 Hz, or not a number, gives no length" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    inline for ([_][10]u8{
        .{ 0x3f, 0xb6, 0, 0, 0, 0, 0, 0, 0, 0x01 },
        .{ 0x3f, 0xfe, 0x80, 0, 0, 0, 0, 0, 0, 0 },
        .{ 0x7f, 0xff, 0xc0, 0, 0, 0, 0, 0, 0, 0 },
    }) |rate| {
        var m: Memory = .{ .data = comptime testAiff(rate, .{ 0xff, 0xff, 0xff, 0xff }) };
        var w = m.window(arena.allocator());
        var t: Track = .{};
        try read(&w, &t);
        try std.testing.expectEqual(@as(?u64, null), t.duration_ms);
    }
}

test "fuzz: any AIFF gives a track or an error" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    try std.testing.fuzz({}, fuzzRead, .{ .corpus = try fuzz.seeds(arena.allocator(), &.{
        testAiff(rate_44100, .{ 0, 0x01, 0x58, 0x88 }),
        "FORM\x00\x00\x00\x30AIFC" ++ "COMM\x00\x00\x00\x16\x00\x02\x00\x00\x10\x00\x00\x10" ++ rate_44100 ++ "sowt" ++ "ID3 \x00\x00\x00\x0e" ++ "ID3\x02\x00\x00\x00\x00\x00\x04\x00\x00\x00\x00",
    }) });
}

fn fuzzRead(_: void, smith: *std.testing.Smith) !void {
    var buf: [16 << 10]u8 = undefined;
    const data = fuzz.bytes(smith, &buf);
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var m: Memory = .{ .data = data };
    var w = fuzz.claimed(smith, &m, arena.allocator());
    var t: Track = .{};
    read(&w, &t) catch return;
    try fuzz.expectBounded(t, w.size);
}
