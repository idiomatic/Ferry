//! What a track's file says of itself: its tags, and its stream's codec,
//! length, and size, as the readers find them.

const std = @import("std");

pub const Codec = enum {
    aac,
    alac,
    mp3,
    pcm,
    flac,
    other,

    pub fn lossless(c: Codec) bool {
        return switch (c) {
            .alac, .pcm, .flac => true,
            .aac, .mp3, .other => false,
        };
    }
};

/// A named place within a track (an MP4's `chpl`, ID3's `CHAP`, OverDrive's
/// `MediaMarkers`).
pub const Marker = struct { ms: u64, title: []const u8 };

/// Where an embedded cover's bytes are.
pub const Cover = struct { offset: u64, length: u64 };

pub const Track = struct {
    codec: Codec = .other,
    duration_ms: ?u64 = null,
    /// The audio's own bytes (an MP4's `mdat`, an MP3's frames, an AIFF's
    /// `SSND`), by which its bit rate is told.
    audio_bytes: ?u64 = null,
    /// The rate its encoder declares (an MP4's `esds`), in bits a second,
    /// truer than its measure, which a short track's silence lowers.
    declared_bps: ?u64 = null,
    /// Its audio's samples a second and the samples it plays, past its
    /// encoder's priming and padding (iTunes' `iTunSMPB`), which give its
    /// length as a gapless player plays it.
    sample_rate: ?u64 = null,
    valid_samples: ?u64 = null,

    album: ?[]const u8 = null,
    album_artist: ?[]const u8 = null,
    artist: ?[]const u8 = null,
    composer: ?[]const u8 = null,
    title: ?[]const u8 = null,
    date: ?[]const u8 = null,
    genre: ?[]const u8 = null,
    description: ?[]const u8 = null,
    publisher: ?[]const u8 = null,
    series: ?[]const u8 = null,
    place: ?[]const u8 = null,
    track: ?u32 = null,
    disc: ?u32 = null,
    cover: ?Cover = null,
    markers: []const Marker = &.{},
};

/// The nominal rates a lossy encoding is named by, in kbps.
const rates = [_]u64{ 32, 48, 64, 96, 128, 160, 192, 256, 320 };

/// What a track's encoding is named, in a variant's key: a lossless codec
/// alone (`pcm`); a lossy one with its rate, rounded to the nearest nominal
/// one (`aac-256`); a codec unknown, `other`.
pub fn encoding(arena: std.mem.Allocator, t: Track) ![]const u8 {
    if (t.codec.lossless() or t.codec == .other) return @tagName(t.codec);
    const bps = rate(t) orelse return @tagName(t.codec);
    const kbps = @as(f64, @floatFromInt(bps)) / 1000.0;
    var best = rates[0];
    for (rates) |r| {
        if (@abs(@as(f64, @floatFromInt(r)) - kbps) < @abs(@as(f64, @floatFromInt(best)) - kbps)) best = r;
    }
    return std.fmt.allocPrint(arena, "{t}-{d}", .{ t.codec, best });
}

/// Bits a second: as its encoder declares, else of its audio alone.
pub fn rate(t: Track) ?u64 {
    if (t.declared_bps) |d| if (d > 0) return d;
    const bytes = t.audio_bytes orelse return null;
    const ms = t.duration_ms orelse return null;
    if (ms == 0) return null;
    return (std.math.mul(u64, bytes, 8000) catch return null) / ms;
}

test "encodings named by nominal rate" {
    const a = std.testing.allocator;
    const aac: Track = .{ .codec = .aac, .duration_ms = 1_069_266, .audio_bytes = 33_520_240 };
    const name = try encoding(a, aac);
    defer a.free(name);
    try std.testing.expectEqualStrings("aac-256", name);
    const mp3: Track = .{ .codec = .mp3, .duration_ms = 3_866_096, .audio_bytes = 30_928_770 };
    const name2 = try encoding(a, mp3);
    defer a.free(name2);
    try std.testing.expectEqualStrings("mp3-64", name2);
    try std.testing.expectEqualStrings("pcm", try encoding(a, .{ .codec = .pcm }));
    // A short track whose silence lowers its measure, as declared.
    const short: Track = .{ .codec = .aac, .duration_ms = 10_000, .audio_bytes = 200_000, .declared_bps = 256_000 };
    const name3 = try encoding(a, short);
    defer a.free(name3);
    try std.testing.expectEqualStrings("aac-256", name3);
}
