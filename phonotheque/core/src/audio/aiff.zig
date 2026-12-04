//! An AIFF's (or AIFF-C's) chunks: `COMM` for its length, `SSND` for its
//! audio's size, and `ID3 ` for its tags, walked by their headers.

const std = @import("std");
const Window = @import("freight").window.Window;
const Track = @import("track.zig").Track;
const id3 = @import("id3.zig");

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
                if (rate > 0) t.duration_ms = @intFromFloat(@as(f64, @floatFromInt(frames)) * 1000.0 / rate);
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
