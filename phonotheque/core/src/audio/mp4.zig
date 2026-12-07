//! An MP4's (M4B's, M4A's) track, as audiobooks read it, by Freight's
//! reader (`freight.mp4`): `mdat`'s size for its audio's bytes; `mvhd` for
//! its length, iTunes' valid samples (`iTunSMPB`) for its length as
//! played; its sound track's codec, sample rate, and declared rate; its
//! `ilst` items; the cover's place; and Nero's chapters (`chpl`).

const std = @import("std");
const freight = @import("freight");
const Window = freight.window.Window;
const track_ = @import("track.zig");
const Track = track_.Track;
const id3 = @import("id3.zig");

pub fn read(w: *Window, t: *Track) !void {
    const f = try freight.mp4.read(w);
    t.duration_ms = f.duration_ms;
    t.audio_bytes = f.media_bytes;
    for (f.tracks) |s| if (std.mem.eql(u8, &s.handler, "soun")) {
        if (s.timescale) |r| t.sample_rate = r;
        t.codec = codecOf(s.entry orelse break);
        if (t.codec == .aac) if (s.average_bps) |b| {
            t.declared_bps = b;
        };
        break;
    };
    t.album = text(f, "\xa9alb");
    t.album_artist = text(f, "aART");
    t.artist = text(f, "\xa9ART");
    t.composer = text(f, "\xa9wrt") orelse text(f, "\xa9nrt");
    t.title = text(f, "\xa9nam");
    t.date = text(f, "\xa9day");
    t.genre = text(f, "\xa9gen");
    t.description = text(f, "ldes") orelse text(f, "desc");
    t.publisher = text(f, "\xa9pub");
    t.series = text(f, "\xa9mvn") orelse text(f, "\xa9grp");
    if (value(f, "\xa9mvi")) |v| if (v.len >= 2) {
        t.place = try std.fmt.allocPrint(w.arena, "{d}", .{std.mem.readInt(u16, v[v.len - 2 ..][0..2], .big)});
    };
    t.track = number(f, "trkn");
    t.disc = number(f, "disk");
    if (f.cover) |c| t.cover = .{ .offset = c.offset, .length = c.length };
    if (f.chapters.len > 0) {
        const markers = try w.arena.alloc(track_.Marker, f.chapters.len);
        for (markers, f.chapters) |*m, c| m.* = .{ .ms = c.start_ms, .title = c.title };
        t.markers = markers;
    }
    // Its length as played: its valid samples, past priming and padding,
    // where iTunes says how many; `mvhd`'s counts them all.
    if (f.freeform("iTunSMPB")) |i| t.valid_samples = smpb(i.value orelse "");
    if (t.valid_samples) |n| if (t.sample_rate) |r| if (r > 0) {
        if (std.math.mul(u64, n, 1000)) |ms| {
            t.duration_ms = ms / r;
        } else |_| {}
    };
}

fn codecOf(entry: [4]u8) track_.Codec {
    const codecs = .{ .{ "mp4a", .aac }, .{ "alac", .alac }, .{ ".mp3", .mp3 }, .{ "fLaC", .flac } };
    inline for (codecs) |c| if (std.mem.eql(u8, &entry, c[0])) return c[1];
    return .other;
}

/// An item's text, less spaces and NULs about it.
fn text(f: freight.mp4.Info, name: *const [4]u8) ?[]const u8 {
    return std.mem.trim(u8, f.text(name) orelse return null, " \x00");
}

fn value(f: freight.mp4.Info, name: *const [4]u8) ?[]const u8 {
    return (f.item(name) orelse return null).value;
}

/// `trkn`'s or `disk`'s number (its total after it), if not 0.
fn number(f: freight.mp4.Info, name: *const [4]u8) ?u32 {
    const v = value(f, name) orelse return null;
    if (v.len < 4) return null;
    const n = std.mem.readInt(u16, v[2..4], .big);
    return if (n > 0) n else null;
}

/// `iTunSMPB`'s valid samples: its fourth hex field, after a zero, the
/// priming, and the padding (` 00000000 00000840 000001DC 0000000002CF85E4 …`).
fn smpb(v: []const u8) ?u64 {
    var fields = std.mem.tokenizeScalar(u8, v, ' ');
    var i: usize = 0;
    while (fields.next()) |field| : (i += 1) {
        if (i == 3) return std.fmt.parseInt(u64, field, 16) catch null;
    }
    return null;
}

test "an audiobook's items, its sound track, and its length as played" {
    const gpa = std.testing.allocator;
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const ar = arena_state.allocator();
    const W = struct {
        fn atom(a: std.mem.Allocator, kind: *const [4]u8, body: []const u8) ![]u8 {
            var size: [4]u8 = undefined;
            std.mem.writeInt(u32, &size, @intCast(8 + body.len), .big);
            return std.mem.concat(a, u8, &.{ &size, kind, body });
        }
        fn item(a: std.mem.Allocator, name: *const [4]u8, kind: u8, v: []const u8) ![]u8 {
            return atom(a, name, try atom(a, "data", try std.mem.concat(a, u8, &.{ &.{ 0, 0, 0, kind, 0, 0, 0, 0 }, v })));
        }
    };
    const items = try std.mem.concat(ar, u8, &.{
        try W.item(ar, "\xa9alb", 1, "Wool"),
        try W.item(ar, "\xa9nrt", 1, "Edoardo Ballerini"),
        try W.item(ar, "\xa9wrt", 1, "Amanda Sayle "),
        try W.item(ar, "trkn", 0, &.{ 0, 0, 0, 4, 0, 84, 0, 0 }),
        try W.item(ar, "\xa9mvi", 21, &.{ 0, 3 }),
        try W.atom(ar, "----", try std.mem.concat(ar, u8, &.{
            try W.atom(ar, "mean", "\x00\x00\x00\x00com.apple.iTunes"),
            try W.atom(ar, "name", "\x00\x00\x00\x00iTunSMPB"),
            try W.atom(ar, "data", "\x00\x00\x00\x01\x00\x00\x00\x00 00000000 00000840 000001DC 0000000000AC4400"),
        })),
    });
    const udta = try W.atom(ar, "udta", try W.atom(ar, "meta", try std.mem.concat(ar, u8, &.{ &.{ 0, 0, 0, 0 }, try W.atom(ar, "ilst", items) })));
    var mdhd: [24]u8 = @splat(0);
    std.mem.writeInt(u32, mdhd[12..16], 44_100, .big);
    var hdlr: [25]u8 = @splat(0);
    @memcpy(hdlr[8..12], "soun");
    const stsd = try W.atom(ar, "stsd", try std.mem.concat(ar, u8, &.{ &.{ 0, 0, 0, 0, 0, 0, 0, 1 }, try W.atom(ar, "alac", &@as([28]u8, @splat(0))) }));
    const trak = try W.atom(ar, "trak", try W.atom(ar, "mdia", try std.mem.concat(ar, u8, &.{ try W.atom(ar, "mdhd", &mdhd), try W.atom(ar, "hdlr", &hdlr), try W.atom(ar, "minf", try W.atom(ar, "stbl", stsd)) })));
    var mvhd: [100]u8 = @splat(0);
    std.mem.writeInt(u32, mvhd[12..16], 1000, .big);
    std.mem.writeInt(u32, mvhd[16..20], 257_000, .big);
    const file = try std.mem.concat(ar, u8, &.{
        try W.atom(ar, "ftyp", "M4B \x00\x00\x00\x00"),
        try W.atom(ar, "moov", try std.mem.concat(ar, u8, &.{ try W.atom(ar, "mvhd", &mvhd), trak, udta })),
        try W.atom(ar, "mdat", &@as([1000]u8, @splat(0))),
    });
    var m: freight.window.Memory = .{ .data = file };
    var w = m.window(ar);
    var t: Track = .{};
    try read(&w, &t);
    try std.testing.expectEqualStrings("Wool", t.album.?);
    try std.testing.expectEqualStrings("Amanda Sayle", t.composer.?);
    try std.testing.expectEqual(@as(?u32, 4), t.track);
    try std.testing.expectEqualStrings("3", t.place.?);
    try std.testing.expectEqual(track_.Codec.alac, t.codec);
    try std.testing.expectEqual(@as(?u64, 44_100), t.sample_rate);
    try std.testing.expectEqual(@as(?u64, 1000), t.audio_bytes);
    // 0xAC4400 samples at 44.1 kHz: 256 s, less than mvhd's 257.
    try std.testing.expectEqual(@as(?u64, 256_000), t.duration_ms);
}

test "iTunes' valid samples" {
    try std.testing.expectEqual(@as(?u64, 47_154_660), smpb(" 00000000 00000840 000001DC 0000000002CF85E4 00000000 00000000"));
    try std.testing.expectEqual(@as(?u64, null), smpb(" 00000000"));
}

comptime {
    _ = id3;
}

test "fuzz: any iTunSMPB gives samples or none" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    try std.testing.fuzz({}, fuzzSmpb, .{ .corpus = try @import("../fuzz.zig").seeds(arena.allocator(), &.{
        " 00000000 00000840 000001DC 0000000002CF85E4 00000000 00000000",
        " 0 0 0 FFFFFFFFFFFFFFFFF",
    }) });
}

fn fuzzSmpb(_: void, smith: *std.testing.Smith) !void {
    var buf: [256]u8 = undefined;
    _ = smpb(buf[0..smith.slice(&buf)]);
}
