//! An MP3's tag (ID3, id3.zig) and stream: its first frame's header, and a
//! Xing, Info, or VBRI header for a variable rate's frames and bytes, else
//! its length from its constant rate.

const std = @import("std");
const Window = @import("freight").window.Window;
const Track = @import("track.zig").Track;
const id3 = @import("id3.zig");

pub fn read(w: *Window, t: *Track) !void {
    t.codec = .mp3;
    const tag = try id3.read(w, t, 0);
    // The first frame's sync, within a little of the tag's end.
    const search = @min(w.size - @min(w.size, tag), 8 << 10);
    const head = try w.bytes(tag, search);
    var i: usize = 0;
    const h = while (i + 4 <= head.len) : (i += 1) {
        if (head[i] == 0xff and head[i + 1] & 0xe0 == 0xe0) if (Header.parse(head[i..][0..4].*)) |hh| break hh;
    } else return error.NoFrames;
    const first = tag + i;
    const audio_bytes = w.size - first;
    // Xing or Info, after the side information; VBRI at 36.
    const xing_at = first + 4 + h.sideInfo();
    if (w.size - xing_at >= 16) {
        const x = try w.bytes(xing_at, 16);
        if (std.mem.eql(u8, x[0..4], "Xing") or std.mem.eql(u8, x[0..4], "Info")) {
            const flags = std.mem.readInt(u32, x[4..8], .big);
            var at: usize = 8;
            var frames: ?u64 = null;
            var bytes: ?u64 = null;
            if (flags & 1 != 0) {
                frames = std.mem.readInt(u32, x[at..][0..4], .big);
                at += 4;
            }
            if (flags & 2 != 0) bytes = std.mem.readInt(u32, x[at..][0..4], .big);
            if (frames) |f| {
                t.duration_ms = f * h.samples() * 1000 / h.rate;
                t.audio_bytes = bytes orelse audio_bytes;
                return;
            }
        }
    }
    if (w.size - first >= 36 + 18) {
        const v = try w.bytes(first + 36, 18);
        if (std.mem.eql(u8, v[0..4], "VBRI")) {
            const bytes = std.mem.readInt(u32, v[10..14], .big);
            const frames = std.mem.readInt(u32, v[14..18], .big);
            t.duration_ms = @as(u64, frames) * h.samples() * 1000 / h.rate;
            t.audio_bytes = bytes;
            return;
        }
    }
    // A constant rate.
    t.audio_bytes = audio_bytes;
    t.duration_ms = audio_bytes * 8 / h.kbps;
}

const Header = struct {
    /// 1, 2, or 25 (2.5).
    version: u8,
    mono: bool,
    kbps: u64,
    rate: u64,

    fn parse(b: [4]u8) ?Header {
        const version: u8 = switch ((b[1] >> 3) & 3) {
            0 => 25,
            2 => 2,
            3 => 1,
            else => return null,
        };
        if ((b[1] >> 1) & 3 != 1) return null; // layer III only
        const bi = b[2] >> 4;
        const si = (b[2] >> 2) & 3;
        if (bi == 0 or bi == 15 or si == 3) return null;
        const v1 = [_]u64{ 0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320 };
        const v2 = [_]u64{ 0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160 };
        const r1 = [_]u64{ 44100, 48000, 32000 };
        const r2 = [_]u64{ 22050, 24000, 16000 };
        const r25 = [_]u64{ 11025, 12000, 8000 };
        return .{
            .version = version,
            .mono = (b[3] >> 6) == 3,
            .kbps = if (version == 1) v1[bi] else v2[bi],
            .rate = switch (version) {
                1 => r1[si],
                2 => r2[si],
                else => r25[si],
            },
        };
    }

    fn sideInfo(h: Header) u64 {
        return if (h.version == 1) (if (h.mono) 17 else 32) else (if (h.mono) 9 else 17);
    }

    fn samples(h: Header) u64 {
        return if (h.version == 1) 1152 else 576;
    }
};

test "a constant-rate stream's length from its frames' rate" {
    // A frame header (MPEG-1 layer III, 64 kbps, 44.1 kHz, stereo) and
    // 64,000 bytes: 8 seconds.
    var data: [64_000]u8 = @splat(0);
    data[0] = 0xff;
    data[1] = 0xfb;
    data[2] = 0x50;
    data[3] = 0x00;
    var m: @import("freight").window.Memory = .{ .data = &data };
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var w = m.window(arena.allocator());
    var t: Track = .{};
    try read(&w, &t);
    try std.testing.expectEqual(@as(?u64, 8000), t.duration_ms);
}
