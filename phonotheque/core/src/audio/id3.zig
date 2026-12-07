//! ID3v2.3 and v2.4 tags (MP3's, and AIFF's `ID3 ` chunk): their text
//! frames, chapters (`CHAP`), OverDrive's markers (`TXXX`), and where the
//! cover is (`APIC`), walked frame by frame so the cover's bytes are skipped.

const std = @import("std");
const Window = @import("freight").window.Window;
const track_ = @import("track.zig");
const Track = track_.Track;
const Marker = track_.Marker;
const fuzz = @import("../fuzz.zig");

/// The most frames walked in a tag.
const max_frames = 512;

/// The most of a frame read: a marker list is no longer.
const max_frame = 256 << 10;

/// The longest text kept (a title, a description, a marker's title), as
/// Freight's MP4 values (`mp4.max_value`); a longer one is dropped, as
/// what's kept is synced to every device.
pub const max_text = @import("freight").mp4.max_value;

/// Reads the tag at `at`, if one is there, into `t`; returns its whole
/// size (header, frames, and footer), or 0 if there's none.
pub fn read(w: *Window, t: *Track, at: u64) !u64 {
    if (at > w.size or w.size - at < 10) return 0;
    const h = try w.bytes(at, 10);
    if (!std.mem.eql(u8, h[0..3], "ID3")) return 0;
    const major = h[3];
    if (major < 2 or major > 4) return tagSize(h);
    const flags = h[5];
    // v2.2's 0x40 is compression, which no one uses: skipped.
    if (major == 2 and flags & 0x40 != 0) return tagSize(h);
    const size = tagSize(h) - 10;
    const end = @min(w.size, at + 10 + size);
    var pos = at + 10;
    // v2.2's frames: a three-letter ID and a three-byte size, as iTunes
    // still writes some AIFFs' tags.
    if (major == 2) {
        var markers: std.ArrayList(Marker) = .empty;
        var walked: usize = 0;
        while (pos + 6 <= end and walked < max_frames) : (walked += 1) {
            const fh = try w.bytes(pos, 6);
            if (fh[0] == 0) break;
            const len: u64 = (@as(u64, fh[3]) << 16) | (@as(u64, fh[4]) << 8) | fh[5];
            const body_at = pos + 6;
            if (len > end - body_at) break;
            const id = v22(fh[0..3].*);
            if (id) |i| {
                if (std.mem.eql(u8, &i, "APIC")) {
                    if (t.cover == null) t.cover = try picAt(w, body_at, len);
                } else if (len <= max_frame and wanted(i)) {
                    try frame(w.arena, t, &markers, i, try w.bytes(body_at, len));
                }
            }
            pos = body_at + len;
        }
        if (markers.items.len > 0 and t.markers.len == 0) t.markers = markers.items;
        return tagSize(h);
    }
    // An extended header, skipped.
    if (flags & 0x40 != 0) {
        const eh = try w.bytes(pos, 4);
        const n: u64 = if (major == 4) synchsafe(eh[0..4].*) else @as(u64, std.mem.readInt(u32, eh[0..4], .big)) + 4;
        pos += n;
    }
    var markers: std.ArrayList(Marker) = .empty;
    var walked: usize = 0;
    while (pos + 10 <= end and walked < max_frames) : (walked += 1) {
        const fh = try w.bytes(pos, 10);
        if (fh[0] == 0) break; // padding
        const id = fh[0..4].*;
        const len: u64 = if (major == 4) synchsafe(fh[4..8].*) else std.mem.readInt(u32, fh[4..8], .big);
        const body_at = pos + 10;
        if (len > end - body_at) break;
        if (std.mem.eql(u8, &id, "APIC")) {
            if (t.cover == null) t.cover = try pictureAt(w, body_at, len);
        } else if (len <= max_frame and wanted(id)) {
            try frame(w.arena, t, &markers, id, try w.bytes(body_at, len));
        }
        pos = body_at + len;
    }
    if (markers.items.len > 0 and t.markers.len == 0) t.markers = markers.items;
    return tagSize(h);
}

fn tagSize(h: []const u8) u64 {
    const footer: u64 = if (h[3] == 4 and h[5] & 0x10 != 0) 10 else 0;
    return 10 + synchsafe(h[6..10].*) + footer;
}

fn synchsafe(b: [4]u8) u64 {
    return (@as(u64, b[0] & 0x7f) << 21) | (@as(u64, b[1] & 0x7f) << 14) | (@as(u64, b[2] & 0x7f) << 7) | (b[3] & 0x7f);
}

fn wanted(id: [4]u8) bool {
    const ids = [_]*const [4]u8{ "TIT2", "TALB", "TPE1", "TPE2", "TCOM", "TRCK", "TPOS", "TDRC", "TYER", "TCON", "TPUB", "MVNM", "MVIN", "TXXX", "COMM", "CHAP" };
    for (ids) |i| if (std.mem.eql(u8, &id, i)) return true;
    return false;
}

/// A v2.2 frame's ID as v2.3 names it; null for one not read.
fn v22(id: [3]u8) ?[4]u8 {
    const map = [_]struct { *const [3]u8, *const [4]u8 }{
        .{ "TT2", "TIT2" }, .{ "TAL", "TALB" }, .{ "TP1", "TPE1" }, .{ "TP2", "TPE2" },
        .{ "TCM", "TCOM" }, .{ "TRK", "TRCK" }, .{ "TPA", "TPOS" }, .{ "TYE", "TYER" },
        .{ "TCO", "TCON" }, .{ "TPB", "TPUB" }, .{ "TXX", "TXXX" }, .{ "COM", "COMM" },
        .{ "PIC", "APIC" }, .{ "MVN", "MVNM" }, .{ "MVI", "MVIN" },
    };
    for (map) |m| if (std.mem.eql(u8, &id, m[0])) return m[1].*;
    return null;
}

/// Where a v2.2 `PIC` frame's image is: past its encoding, three-letter
/// format, picture type, and description.
fn picAt(w: *Window, at: u64, len: u64) !?track_.Cover {
    const head = try w.bytes(at, @min(len, 1024));
    if (head.len < 6) return null;
    const i = skipString(head, 5, head[0]) orelse return null;
    if (i >= len) return null;
    return .{ .offset = at + i, .length = len - i };
}

/// Where an `APIC` frame's image is: past its encoding, MIME type, picture
/// type, and description.
fn pictureAt(w: *Window, at: u64, len: u64) !?track_.Cover {
    const head = try w.bytes(at, @min(len, 1024));
    if (head.len < 2) return null;
    const enc = head[0];
    var i: usize = 1;
    i = (std.mem.indexOfScalarPos(u8, head, i, 0) orelse return null) + 1; // MIME
    i += 1; // picture type
    if (i > head.len) return null;
    i = skipString(head, i, enc) orelse return null;
    if (i >= len) return null;
    return .{ .offset = at + i, .length = len - i };
}

/// Past a NUL-terminated string in `enc` from `i`.
fn skipString(b: []const u8, i: usize, enc: u8) ?usize {
    if (enc == 1 or enc == 2) {
        var j = i;
        while (j + 1 < b.len) : (j += 2) if (b[j] == 0 and b[j + 1] == 0) return j + 2;
        return null;
    }
    return (std.mem.indexOfScalarPos(u8, b, i, 0) orelse return null) + 1;
}

fn frame(arena: std.mem.Allocator, t: *Track, markers: *std.ArrayList(Marker), id: [4]u8, body: []const u8) !void {
    const eql = std.mem.eql;
    if (body.len < 1) return;
    if (eql(u8, &id, "CHAP")) return chapter(arena, markers, body);
    if (eql(u8, &id, "TXXX")) {
        const enc = body[0];
        const desc_end = skipString(body, 1, enc) orelse return;
        const desc = try text(arena, enc, body[1..desc_end]);
        const value = try text(arena, enc, body[desc_end..]);
        if (std.ascii.eqlIgnoreCase(desc, "OverDrive MediaMarkers")) {
            if (markers.items.len == 0) try overdrive(arena, markers, value);
        } else if (value.len > max_text) {
            return;
        } else if (std.ascii.eqlIgnoreCase(desc, "SERIES")) {
            t.series = t.series orelse value;
        } else if (std.ascii.eqlIgnoreCase(desc, "SERIES-PART")) {
            t.place = t.place orelse value;
        }
        return;
    }
    if (eql(u8, &id, "COMM")) {
        if (body.len < 4) return;
        const enc = body[0];
        const desc_end = skipString(body, 4, enc) orelse return;
        if (desc_end - 4 > 2) return; // a described comment is some program's
        const value = try text(arena, enc, body[desc_end..]);
        if (value.len > 0 and value.len <= max_text) t.description = t.description orelse value;
        return;
    }
    const value = try text(arena, body[0], body[1..]);
    if (value.len == 0 or value.len > max_text) return;
    if (eql(u8, &id, "TIT2")) t.title = value;
    if (eql(u8, &id, "TALB")) t.album = value;
    if (eql(u8, &id, "TPE1")) t.artist = value;
    if (eql(u8, &id, "TPE2")) t.album_artist = value;
    if (eql(u8, &id, "TCOM")) t.composer = value;
    if (eql(u8, &id, "TRCK")) t.track = leadingNumber(value);
    if (eql(u8, &id, "TPOS")) t.disc = leadingNumber(value);
    if (eql(u8, &id, "TDRC") or eql(u8, &id, "TYER")) t.date = value;
    if (eql(u8, &id, "TCON")) t.genre = value;
    if (eql(u8, &id, "TPUB")) t.publisher = value;
    if (eql(u8, &id, "MVNM")) t.series = value;
    // "3/7", the place and the series' count, as TRCK's: the place alone.
    if (eql(u8, &id, "MVIN")) t.place = std.mem.trim(u8, value[0 .. std.mem.indexOfScalar(u8, value, '/') orelse value.len], " ");
}

pub fn leadingNumber(s: []const u8) ?u32 {
    var end: usize = 0;
    while (end < s.len and std.ascii.isDigit(s[end])) end += 1;
    return std.fmt.parseInt(u32, s[0..end], 10) catch null;
}

/// A `CHAP` frame: its element ID, start and end in ms, byte offsets, and
/// subframes (a `TIT2` its title).
fn chapter(arena: std.mem.Allocator, markers: *std.ArrayList(Marker), body: []const u8) !void {
    const id_end = (std.mem.indexOfScalar(u8, body, 0) orelse return) + 1;
    if (body.len < id_end + 16) return;
    const start = std.mem.readInt(u32, body[id_end..][0..4], .big);
    var pos = id_end + 16;
    var title: []const u8 = "";
    while (pos + 10 <= body.len) {
        const len = std.mem.readInt(u32, body[pos + 4 ..][0..4], .big);
        if (len > body.len - pos - 10) break;
        if (std.mem.eql(u8, body[pos..][0..4], "TIT2") and len > 0) title = try text(arena, body[pos + 10], body[pos + 11 ..][0 .. len - 1]);
        pos += 10 + len;
    }
    try markers.append(arena, .{ .ms = start, .title = if (title.len > max_text) "" else title });
}

/// OverDrive's markers: `<Marker><Name>…</Name><Time>m:ss.fff</Time></Marker>`.
fn overdrive(arena: std.mem.Allocator, markers: *std.ArrayList(Marker), xml: []const u8) !void {
    var rest = xml;
    while (std.mem.indexOf(u8, rest, "<Marker>")) |m| {
        rest = rest[m + 8 ..];
        const end = std.mem.indexOf(u8, rest, "</Marker>") orelse break;
        const one = rest[0..end];
        rest = rest[end..];
        const name = between(one, "<Name>", "</Name>") orelse continue;
        const time = between(one, "<Time>", "</Time>") orelse continue;
        const ms = clockMs(time) orelse continue;
        const title = try unescape(arena, std.mem.trim(u8, name, " \t\r\n"));
        try markers.append(arena, .{ .ms = ms, .title = if (title.len > max_text) "" else title });
    }
}

fn between(s: []const u8, open: []const u8, close: []const u8) ?[]const u8 {
    const a = (std.mem.indexOf(u8, s, open) orelse return null) + open.len;
    const b = std.mem.indexOfPos(u8, s, a, close) orelse return null;
    return s[a..b];
}

fn unescape(arena: std.mem.Allocator, s: []const u8) ![]const u8 {
    if (std.mem.indexOfScalar(u8, s, '&') == null) return s;
    var out: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    const entities = [_][2][]const u8{ .{ "&amp;", "&" }, .{ "&lt;", "<" }, .{ "&gt;", ">" }, .{ "&quot;", "\"" }, .{ "&apos;", "'" } };
    outer: while (i < s.len) {
        for (entities) |e| if (std.mem.startsWith(u8, s[i..], e[0])) {
            try out.appendSlice(arena, e[1]);
            i += e[0].len;
            continue :outer;
        };
        try out.append(arena, s[i]);
        i += 1;
    }
    return out.items;
}

/// `h:mm:ss.fff`, `m:ss.fff`, or `ss.fff`, in ms; null for a time that
/// isn't finite, is negative, or is past `max_clock_ms`.
pub fn clockMs(s: []const u8) ?u64 {
    var total: f64 = 0;
    var it = std.mem.splitScalar(u8, std.mem.trim(u8, s, " "), ':');
    while (it.next()) |part| {
        const v = std.fmt.parseFloat(f64, part) catch return null;
        total = total * 60 + v;
    }
    const ms = total * 1000 + 0.5;
    if (!std.math.isFinite(ms) or total < 0 or ms >= max_clock_ms) return null;
    return @intFromFloat(ms);
}

/// The latest marker's time: 2^53 ms (285,000 years), past which an f64
/// no longer holds each millisecond, and within an i64's, as the C
/// interface gives times.
const max_clock_ms: f64 = 1 << 53;

/// A text value in its encoding, as UTF-8, its values (NUL-separated, in
/// v2.4) joined by "; ", trailing NULs dropped.
pub fn text(arena: std.mem.Allocator, enc: u8, raw: []const u8) ![]const u8 {
    var utf8: std.ArrayList(u8) = .empty;
    switch (enc) {
        0 => for (raw) |c| {
            var buf: [4]u8 = undefined;
            const n = std.unicode.utf8Encode(c, &buf) catch unreachable;
            try utf8.appendSlice(arena, buf[0..n]);
        },
        1, 2 => {
            var big = enc == 2;
            var b = raw;
            var units: std.ArrayList(u16) = .empty;
            while (b.len >= 2) {
                if (b[0] == 0xff and b[1] == 0xfe) {
                    big = false;
                    b = b[2..];
                    continue;
                }
                if (b[0] == 0xfe and b[1] == 0xff) {
                    big = true;
                    b = b[2..];
                    continue;
                }
                const u: u16 = if (big) (@as(u16, b[0]) << 8) | b[1] else (@as(u16, b[1]) << 8) | b[0];
                try units.append(arena, u);
                b = b[2..];
            }
            const s = std.unicode.utf16LeToUtf8Alloc(arena, units.items) catch return "";
            try utf8.appendSlice(arena, s);
        },
        3 => try utf8.appendSlice(arena, raw),
        else => return "",
    }
    var s = std.mem.trimEnd(u8, utf8.items, "\x00");
    if (!std.unicode.utf8ValidateSlice(s)) return "";
    if (std.mem.indexOfScalar(u8, s, 0) != null) {
        var joined: std.ArrayList(u8) = .empty;
        var parts = std.mem.splitScalar(u8, s, 0);
        while (parts.next()) |p| {
            if (p.len == 0) continue;
            if (joined.items.len > 0) try joined.appendSlice(arena, "; ");
            try joined.appendSlice(arena, p);
        }
        s = joined.items;
    }
    return std.mem.trim(u8, s, " ");
}

test "OverDrive's markers" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var markers: std.ArrayList(Marker) = .empty;
    try overdrive(arena.allocator(), &markers, "<Markers><Marker><Name>How To</Name><Time>0:00.000</Time></Marker><Marker><Name>Chapter 1</Name><Time>4:03.000</Time></Marker><Marker><Name>Q&amp;A</Name><Time>1:02:03.500</Time></Marker></Markers>");
    try std.testing.expectEqual(@as(usize, 3), markers.items.len);
    try std.testing.expectEqual(@as(u64, 243_000), markers.items[1].ms);
    try std.testing.expectEqualStrings("Q&A", markers.items[2].title);
    try std.testing.expectEqual(@as(u64, 3_723_500), markers.items[2].ms);
}

test "text in each encoding" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try std.testing.expectEqualStrings("Caf\u{e9}", try text(a, 0, "Caf\xe9"));
    try std.testing.expectEqualStrings("Hi", try text(a, 1, "\xff\xfeH\x00i\x00\x00\x00"));
    try std.testing.expectEqualStrings("Hi", try text(a, 2, "\x00H\x00i"));
    try std.testing.expectEqualStrings("A; B", try text(a, 3, "A\x00B\x00"));
}

test "a v2.2 tag's three-letter frames" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    // Header (v2.2, 34 bytes of frames), TP1 "Andy Weir", TCM "Rosario".
    const tag = "ID3\x02\x00\x00\x00\x00\x00\x22" ++ "TP1\x00\x00\x0a\x00Andy Weir" ++ "TCM\x00\x00\x08\x00Rosario" ++ "\x00\x00\x00\x00";
    var m: @import("freight").window.Memory = .{ .data = tag };
    var w = m.window(arena.allocator());
    var t: Track = .{};
    _ = try read(&w, &t, 0);
    try std.testing.expectEqualStrings("Andy Weir", t.artist.?);
    try std.testing.expectEqualStrings("Rosario", t.composer.?);
}

test "a cover's place, as tools write its APIC" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const png = "\x89PNG\r\n\x1a\n\x00\x00\x00\x0dIHDR";
    const jpeg = "\xff\xd8\xff\xe0\x00\x10JFIF";
    const cases = [_]struct { tag: []const u8, at: u64, image: []const u8 }{
        // v2.3, a PNG of type 0 (Other), no description, after a UTF-16
        // TPE1: as a book's MP3s on a NAS were tagged.
        .{ .tag = "ID3\x03\x00\x00\x00\x00\x00\x3a" ++ "TPE1\x00\x00\x00\x09\x00\x00\x01\xff\xfeM\x00W\x00\x00\x00" ++ "APIC\x00\x00\x00\x1d\x00\x00\x00image/png\x00\x00\x00" ++ png, .at = 52, .image = png },
        // v2.3, a JPEG of type 3 (Cover (front)), its empty description
        // UTF-16, as Mp3tag writes.
        .{ .tag = "ID3\x03\x00\x00\x00\x00\x00\x25" ++ "APIC\x00\x00\x00\x1b\x00\x00\x01image/jpeg\x00\x03\xff\xfe\x00\x00" ++ jpeg, .at = 37, .image = jpeg },
        // v2.4, synchsafe sizes, a JPEG of type 3 described in UTF-8, as
        // ffmpeg writes.
        .{ .tag = "ID3\x04\x00\x00\x00\x00\x00\x2f" ++ "APIC\x00\x00\x00\x25\x00\x00\x03image/jpeg\x00\x03Cover (front)\x00" ++ jpeg, .at = 47, .image = jpeg },
    };
    for (cases) |case| {
        var m: @import("freight").window.Memory = .{ .data = case.tag };
        var w = m.window(arena.allocator());
        var t: Track = .{};
        try std.testing.expectEqual(@as(u64, case.tag.len), try read(&w, &t, 0));
        const c = t.cover.?;
        try std.testing.expectEqual(case.at, c.offset);
        try std.testing.expectEqualStrings(case.image, case.tag[c.offset..][0..c.length]);
    }
}

test "a v2.2 tag's series, as iTunes writes an AIFF's" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    // Header (v2.2, 35 bytes of frames), MVN "The Dark Tower", MVI "3/7",
    // the place and the series' count.
    const tag = "ID3\x02\x00\x00\x00\x00\x00\x23" ++ "MVN\x00\x00\x0f\x00The Dark Tower" ++ "MVI\x00\x00\x04\x003/7" ++ "\x00\x00\x00\x00";
    var m: @import("freight").window.Memory = .{ .data = tag };
    var w = m.window(arena.allocator());
    var t: Track = .{};
    _ = try read(&w, &t, 0);
    try std.testing.expectEqualStrings("The Dark Tower", t.series.?);
    try std.testing.expectEqualStrings("3", t.place.?);
}

/// A v2.3 frame, for tests.
fn testFrame(comptime id: *const [4]u8, comptime body: []const u8) []const u8 {
    var size: [4]u8 = undefined;
    std.mem.writeInt(u32, &size, body.len, .big);
    return id ++ size ++ "\x00\x00" ++ body;
}

/// A v2.3 tag of `frames`, for tests.
fn testTag(comptime frames: []const u8) []const u8 {
    const n = frames.len;
    return "ID3\x03\x00\x00" ++ [4]u8{ (n >> 21) & 0x7f, (n >> 14) & 0x7f, (n >> 7) & 0x7f, n & 0x7f } ++ frames;
}

const test_overdrive = testTag(testFrame("TXXX", "\x03OverDrive MediaMarkers\x00<Markers><Marker><Name>Q&amp;A</Name><Time>1:02:03.500</Time></Marker></Markers>"));
const test_chapters = testTag(testFrame("CHAP", "ch0\x00\x00\x00\x00\x00\x00\x00\x03\xe8\xff\xff\xff\xff\xff\xff\xff\xff" ++ testFrame("TIT2", "\x03Opening")) ++
    testFrame("COMM", "\x03eng\x00A book.") ++ testFrame("TXXX", "\x03SERIES\x00Hal") ++ testFrame("TRCK", "\x032/9"));

test "a marker's time that isn't finite, or is out of range, is no time" {
    for ([_][]const u8{ "1e30", "inf", "-inf", "nan", "1e30:00", "-1", "9007199254741" }) |s|
        try std.testing.expectEqual(@as(?u64, null), clockMs(s));
    try std.testing.expectEqual(@as(?u64, 62_500), clockMs("1:02.5"));
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var markers: std.ArrayList(Marker) = .empty;
    try overdrive(arena.allocator(), &markers, "<Marker><Name>A</Name><Time>1e30</Time></Marker><Marker><Name>B</Name><Time>0:01</Time></Marker>");
    try std.testing.expectEqual(@as(usize, 1), markers.items.len);
    try std.testing.expectEqualStrings("B", markers.items[0].title);
}

test "an extended header's size near 4 GiB ends the tag's frames" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const tag = comptime "ID3\x03\x00\x40\x00\x00\x00\x0e" ++ "\xff\xff\xff\xfc" ++ testFrame("TIT2", "\x03A");
    var m: @import("freight").window.Memory = .{ .data = tag };
    var w = m.window(arena.allocator());
    var t: Track = .{};
    _ = try read(&w, &t, 0);
    try std.testing.expectEqual(@as(?[]const u8, null), t.title);
}

test "a text of max_text is kept, one byte longer dropped" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const long = @as([max_text + 1]u8, @splat('a'));
    const tag = comptime testTag(testFrame("TIT2", "\x03" ++ long[0..max_text]) ++ testFrame("TALB", "\x03" ++ long));
    var m: @import("freight").window.Memory = .{ .data = tag };
    var w = m.window(arena.allocator());
    var t: Track = .{};
    _ = try read(&w, &t, 0);
    try std.testing.expectEqual(@as(usize, max_text), t.title.?.len);
    try std.testing.expectEqual(@as(?[]const u8, null), t.album);
}

test "chapters, a comment, a series, and a track's number" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var m: @import("freight").window.Memory = .{ .data = test_chapters };
    var w = m.window(arena.allocator());
    var t: Track = .{};
    _ = try read(&w, &t, 0);
    try std.testing.expectEqual(@as(usize, 1), t.markers.len);
    try std.testing.expectEqualStrings("Opening", t.markers[0].title);
    try std.testing.expectEqualStrings("A book.", t.description.?);
    try std.testing.expectEqualStrings("Hal", t.series.?);
    try std.testing.expectEqual(@as(?u32, 2), t.track);
}

test "fuzz: any ID3 tag gives a track or an error" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    try std.testing.fuzz({}, fuzzRead, .{ .corpus = try fuzz.seeds(arena.allocator(), &.{
        test_overdrive,
        test_chapters,
        "ID3\x02\x00\x00\x00\x00\x00\x22" ++ "TP1\x00\x00\x0a\x00Andy Weir" ++ "TCM\x00\x00\x08\x00Rosario" ++ "\x00\x00\x00\x00",
        "ID3\x04\x00\x00\x00\x00\x00\x2f" ++ "APIC\x00\x00\x00\x25\x00\x00\x03image/jpeg\x00\x03Cover (front)\x00" ++ "\xff\xd8\xff\xe0\x00\x10JFIF",
        "ID3\x03\x00\x00\x00\x00\x00\x3a" ++ "TPE1\x00\x00\x00\x09\x00\x00\x01\xff\xfeM\x00W\x00\x00\x00" ++ "APIC\x00\x00\x00\x1d\x00\x00\x00image/png\x00\x00\x00" ++ "\x89PNG\r\n\x1a\n\x00\x00\x00\x0dIHDR",
    }) });
}

fn fuzzRead(_: void, smith: *std.testing.Smith) !void {
    var buf: [16 << 10]u8 = undefined;
    const data = fuzz.bytes(smith, &buf);
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var m: @import("freight").window.Memory = .{ .data = data };
    var w = fuzz.claimed(smith, &m, arena.allocator());
    var t: Track = .{};
    _ = read(&w, &t, 0) catch return;
    try fuzz.expectBounded(t, w.size);
}

test "fuzz: any OverDrive markers give markers in range" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    try std.testing.fuzz({}, fuzzOverdrive, .{ .corpus = try fuzz.seeds(arena.allocator(), &.{
        "<Markers><Marker><Name>How To</Name><Time>0:00.000</Time></Marker><Marker><Name>Q&amp;A &lt;1&gt;</Name><Time>1:02:03.500</Time></Marker></Markers>",
        "<Marker><Name>A</Name><Time>1e30</Time></Marker><Marker><Name>&quot;B&apos;</Name><Time> 59.9 </Time></Marker>",
    }) });
}

fn fuzzOverdrive(_: void, smith: *std.testing.Smith) !void {
    var buf: [4096]u8 = undefined;
    const data = fuzz.bytes(smith, &buf);
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var markers: std.ArrayList(Marker) = .empty;
    try overdrive(arena.allocator(), &markers, data);
    for (markers.items) |mk| try std.testing.expect(mk.ms < 1 << 53 and mk.title.len <= data.len);
}
