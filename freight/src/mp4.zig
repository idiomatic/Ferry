//! An MP4's (or QuickTime's, M4V's, M4A's, M4B's) atoms, walked by their
//! headers through a `Window`, never its media's or a cover's bytes: the
//! media's size (`mdat`); in `moov`, the length (`mvhd`), each track's
//! handler, timescale, language, and first sample entry (`mdhd`, `elng`,
//! `hdlr`, `stsd`, and a sound entry's `esds` rate), its name (`hdlr`'s,
//! and `udta` > `name`), and in `udta` (or a `meta` in `moov` itself)
//! the iTunes-style items (`meta` > `ilst`, freeform ones too) and Nero's
//! chapters (`chpl`). Each app reads the items it wants. A file written
//! with its index first (as HandBrake writes them) takes a request for its
//! head, one a track, and one or two for its items.

const std = @import("std");
const window = @import("window.zig");
const Window = window.Window;

/// The most atoms walked at a level: a movie has a few at the top, and in
/// `moov` a track each besides a few others; an `ilst`, an item each.
pub const max_atoms = 256;

/// The most atoms walked in a file, in all, each perhaps a request.
pub const max_walked = 1024;

/// The most of an item's value read (a title, a description): one longer
/// is no one's, and would be written into a library, for every device.
pub const max_value = 16 << 10;

/// The most of a freeform item (`----`: its mean, name, and value) read:
/// a value's most and room for its names, as an app's freeform text (a
/// movie's credits, iTunes' `iTunMOVI`) may be long as any.
pub const max_freeform = max_value + 1024;

/// The most of an `esds` read.
const max_esds = 1024;

/// The most of a track's name (`udta` > `name`, `hdlr`'s) or extended
/// language (`elng`) read: one longer is none.
pub const max_track_text = 256;

/// An item's data type, as its `data` atom says (iTunes' well-known types).
pub const Type = enum(u24) {
    implicit = 0,
    utf8 = 1,
    utf16 = 2,
    jpeg = 13,
    png = 14,
    signed = 21,
    unsigned = 22,
    bmp = 27,
    _,

    fn image(t: Type) bool {
        return t == .jpeg or t == .png or t == .bmp;
    }
};

/// A freeform item's (`----`) names: its mean (`com.apple.iTunes`) and
/// name (`iTunSMPB`).
pub const Freeform = struct { mean: []const u8, name: []const u8 };

pub const Item = struct {
    /// Its atom's type (`©nam`, `covr`; `----` a freeform one's).
    name: [4]u8,
    freeform: ?Freeform = null,
    type: Type,
    /// Where its value is in the file.
    offset: u64,
    length: u64,
    /// Its value, unless it's an image or longer than `max_value`.
    value: ?[]const u8,

    /// Its value as text: UTF-8, and valid.
    pub fn text(i: Item) ?[]const u8 {
        const v = i.value orelse return null;
        return if (i.type == .utf8 and std.unicode.utf8ValidateSlice(v)) v else null;
    }
};

pub const Image = enum { jpeg, png };

/// Where a cover's bytes are in the file, so any device can fetch them with
/// one range request.
pub const Cover = struct { offset: u64, length: u64, image: Image };

/// A Nero chapter (`chpl`): its start, and its title (empty if it wasn't
/// UTF-8).
pub const Chapter = struct { start_ms: u64, title: []const u8 };

pub const Track = struct {
    /// Its handler's type (`hdlr`): `vide`, `soun`, `text`.
    handler: [4]u8 = @splat(0),
    /// Its units a second (`mdhd`): a sound track's, its sample rate.
    timescale: ?u32 = null,
    /// Its first sample entry's type (`stsd`): `avc1`, `mp4a`, `alac`.
    entry: ?[4]u8 = null,
    /// A sound entry's average rate, in bits a second, as its decoder
    /// configuration (`esds`) declares it.
    average_bps: ?u32 = null,
    /// Its language (`mdhd`): ISO 639-2 letters, none for `und` or a
    /// QuickTime Macintosh code.
    language: ?[3]u8 = null,
    /// Its extended language (`elng`): a BCP 47 tag, as written.
    extended_language: ?[]const u8 = null,
    /// Its handler's name (`hdlr`, a C or QuickTime's Pascal string), often
    /// its tool's generic one ("SoundHandler", "Core Media Audio").
    handler_name: ?[]const u8 = null,
    /// Its name (`udta` > `name`), as tools write a track's title.
    name: ?[]const u8 = null,
};

/// What's read, in the window's arena, its values slices of what the window
/// fetched: an app copies out what it keeps, then frees the arena.
pub const Info = struct {
    /// From `mvhd`.
    duration_ms: ?u64 = null,
    /// Its media's bytes (`mdat`s', less their headers).
    media_bytes: ?u64 = null,
    tracks: []const Track = &.{},
    /// In the file's order.
    items: []const Item = &.{},
    /// The first `covr` item that's a JPEG or PNG.
    cover: ?Cover = null,
    chapters: []const Chapter = &.{},

    /// The last item named `name`.
    pub fn item(info: Info, name: *const [4]u8) ?Item {
        var i = info.items.len;
        while (i > 0) {
            i -= 1;
            if (std.mem.eql(u8, &info.items[i].name, name)) return info.items[i];
        }
        return null;
    }

    /// The last item named `name`'s text.
    pub fn text(info: Info, name: *const [4]u8) ?[]const u8 {
        return (info.item(name) orelse return null).text();
    }

    /// The last freeform item named `name` (`iTunSMPB`).
    pub fn freeform(info: Info, name: []const u8) ?Item {
        var i = info.items.len;
        while (i > 0) {
            i -= 1;
            if (info.items[i].freeform) |f| if (std.mem.eql(u8, f.name, name)) return info.items[i];
        }
        return null;
    }
};

/// Reads `w`'s file: no `moov` is `NoMovie`; an atom past a level's or a
/// file's count, or reads past the window's, `Malformed`.
pub fn read(w: *Window) !Info {
    // A file shorter than its atoms say, or a 64-bit header cut short, is
    // as malformed as any.
    return walk(w) catch |err| if (err == error.Truncated) error.Malformed else err;
}

fn walk(w: *Window) !Info {
    var r: Reader = .{ .w = w, .arena = w.arena };
    var top = r.children(0, w.size);
    var found = false;
    while (try top.next()) |a| {
        if (a.is("mdat")) r.info.media_bytes = (r.info.media_bytes orelse 0) +| (a.size - a.header);
        if (a.is("moov")) {
            found = true;
            try r.moov(a);
        }
    }
    if (!found) return error.NoMovie;
    r.info.tracks = r.tracks.items;
    r.info.items = r.items.items;
    return r.info;
}

const Atom = struct {
    at: u64,
    size: u64,
    header: u64,
    kind: [4]u8,

    fn body(a: Atom) u64 {
        return a.at + a.header;
    }
    fn end(a: Atom) u64 {
        return a.at + a.size;
    }
    fn len(a: Atom) u64 {
        return a.size - a.header;
    }
    fn is(a: Atom, kind: *const [4]u8) bool {
        return std.mem.eql(u8, &a.kind, kind);
    }
};

/// The atom at `at`, within its container's `limit`: a size of 0 is to the
/// limit, and one past it is cut there.
fn atomAt(w: *Window, at: u64, limit: u64) !Atom {
    if (limit < at or limit - at < 8) return error.Truncated;
    const h = try w.bytes(at, @min(16, limit - at));
    var size: u64 = std.mem.readInt(u32, h[0..4], .big);
    var header: u64 = 8;
    if (size == 1) {
        if (h.len < 16) return error.Truncated;
        size = std.mem.readInt(u64, h[8..16], .big);
        header = 16;
    } else if (size == 0) size = limit - at;
    if (size < header) return error.Malformed;
    return .{ .at = at, .size = @min(size, limit - at), .header = header, .kind = h[4..8].* };
}

const Reader = struct {
    w: *Window,
    arena: std.mem.Allocator,
    info: Info = .{},
    tracks: std.ArrayList(Track) = .empty,
    items: std.ArrayList(Item) = .empty,
    walked: usize = 0,
    /// Whether a `chpl` was read, so only the first is.
    chpl_seen: bool = false,

    /// A container's children, between `from` and `to`.
    const Children = struct {
        r: *Reader,
        at: u64,
        end: u64,
        count: usize = 0,

        fn next(c: *Children) !?Atom {
            if (c.end <= c.at or c.end - c.at < 8) return null;
            if (c.count == max_atoms or c.r.walked == max_walked) return error.Malformed;
            c.count += 1;
            c.r.walked += 1;
            const a = try atomAt(c.r.w, c.at, c.end);
            c.at = a.end();
            return a;
        }
    };

    fn children(r: *Reader, from: u64, to: u64) Children {
        return .{ .r = r, .at = from, .end = to };
    }

    fn moov(r: *Reader, m: Atom) !void {
        var each = r.children(m.body(), m.end());
        while (try each.next()) |a| {
            if (a.is("mvhd")) {
                r.info.duration_ms = duration(try r.w.bytes(a.body(), @min(32, a.len())));
            } else if (a.is("trak")) {
                try r.tracks.append(r.arena, .{});
                try r.trak(a, &r.tracks.items[r.tracks.items.len - 1]);
            } else if (a.is("udta")) {
                try r.udta(a);
            } else if (a.is("meta")) {
                try r.meta(a);
            }
        }
    }

    /// Into a track's `mdia` (`mdhd`, `elng`, `hdlr`), `minf`, and `stbl`,
    /// to its `stsd`, and no further, as the sample tables after it are
    /// large; and its `udta`'s `name`, after them.
    fn trak(r: *Reader, container: Atom, t: *Track) !void {
        var each = r.children(container.body(), container.end());
        while (try each.next()) |a| {
            if (a.is("mdia") or a.is("minf") or a.is("stbl")) {
                try r.trak(a, t);
            } else if (a.is("mdhd")) {
                const b = try r.w.bytes(a.body(), @min(34, a.len()));
                // Its timescale, then (after the duration) its language.
                // Its times and duration 64 bits in version 1, else 32.
                const long = b.len > 0 and b[0] == 1;
                const at: usize = if (long) 20 else 12;
                const lang = at + @as(usize, if (long) 12 else 8);
                if (b.len >= at + 4 and b[0] <= 1) t.timescale = std.mem.readInt(u32, b[at..][0..4], .big);
                if (b.len >= lang + 2 and b[0] <= 1) t.language = language(std.mem.readInt(u16, b[lang..][0..2], .big));
            } else if (a.is("elng")) {
                // A full box, then a C string.
                if (a.len() > 4 and a.len() <= 4 + max_track_text) t.extended_language = cString(try r.w.bytes(a.body() + 4, a.len() - 4));
            } else if (a.is("hdlr")) {
                // A full box: version and flags, a predefined field, the
                // handler's type, 12 reserved bytes, then its name. Only
                // `mdia`'s, the first: QuickTime's `minf` holds a data
                // handler's (`alis`) besides.
                if (a.len() >= 12 and std.mem.allEqual(u8, &t.handler, 0)) {
                    t.handler = (try r.w.bytes(a.body() + 8, 4))[0..4].*;
                    t.handler_name = if (a.len() > 24 and a.len() <= 24 + max_track_text) handlerName(try r.w.bytes(a.body() + 24, a.len() - 24)) else null;
                }
            } else if (a.is("udta")) {
                var names = r.children(a.body(), a.end());
                while (try names.next()) |n| {
                    if (n.is("name") and n.len() > 0 and n.len() <= max_track_text) t.name = cString(try r.w.bytes(n.body(), n.len()));
                }
            } else if (a.is("stsd")) {
                return r.stsd(a, t);
            }
        }
    }

    /// A full box: version and flags, an entry count, then the entries.
    fn stsd(r: *Reader, a: Atom, t: *Track) !void {
        if (a.len() < 16) return;
        const entry = try atomAt(r.w, a.body() + 8, a.end());
        t.entry = entry.kind;
        if (std.mem.eql(u8, &t.handler, "soun")) t.average_bps = try r.declared(entry);
    }

    /// A sound sample entry's `esds`: its decoder configuration's average
    /// rate.
    fn declared(r: *Reader, entry: Atom) !?u32 {
        // Its fields: 28 bytes, 16 more in QuickTime's version 1, 36 in
        // version 2; then its children.
        if (entry.len() < 28) return null;
        const skip: u64 = switch (try r.w.int(u16, entry.body() + 8)) {
            0 => 28,
            1 => 44,
            2 => 64,
            else => return null,
        };
        if (entry.len() < skip) return null;
        var each = r.children(entry.body() + skip, entry.end());
        while (try each.next()) |c| {
            if (c.is("esds") and c.len() <= max_esds) return averageRate(try r.w.bytes(c.body(), c.len()));
        }
        return null;
    }

    fn udta(r: *Reader, u: Atom) !void {
        var each = r.children(u.body(), u.end());
        while (try each.next()) |a| {
            if (a.is("meta")) try r.meta(a);
            if (a.is("chpl") and !r.chpl_seen) {
                r.chpl_seen = true;
                try r.chpl(a);
            }
        }
    }

    fn meta(r: *Reader, m: Atom) !void {
        // A full box in iTunes' files (version and flags, then its
        // children), not in QuickTime's.
        if (m.len() < 8) return;
        const first = try r.w.bytes(m.body(), 8);
        const from = if (std.mem.eql(u8, first[4..8], "hdlr") or std.mem.eql(u8, first[4..8], "ilst")) m.body() else m.body() + 4;
        var each = r.children(from, m.end());
        while (try each.next()) |a| {
            if (!a.is("ilst")) continue;
            var items = r.children(a.body(), a.end());
            while (try items.next()) |i| try r.item(i);
        }
    }

    /// An `ilst` item: its `data` atom's type and value; or a freeform one
    /// (`----`: `mean`, `name`, `data`).
    fn item(r: *Reader, a: Atom) !void {
        if (a.len() < 16) return;
        if (a.is("----")) return r.freeform(a);
        const data = try atomAt(r.w, a.body(), a.end());
        if (!data.is("data") or data.len() < 8) return;
        const kind: Type = @fromBackingInt(@intCast(try r.w.int(u32, data.body()) & 0xffffff));
        const value_at = data.body() + 8;
        const length = data.end() - value_at;
        const value = if (kind.image() or length > max_value) null else try r.w.bytes(value_at, length);
        try r.items.append(r.arena, .{ .name = a.kind, .type = kind, .offset = value_at, .length = length, .value = value });
        if (a.is("covr") and r.info.cover == null) {
            const image: ?Image = switch (kind) {
                .jpeg => .jpeg,
                .png => .png,
                else => null,
            };
            if (image) |im| r.info.cover = .{ .offset = value_at, .length = length, .image = im };
        }
    }

    fn freeform(r: *Reader, a: Atom) !void {
        if (a.len() > max_freeform) return;
        const b = try r.w.bytes(a.body(), a.len());
        var mean: []const u8 = "";
        var name: []const u8 = "";
        var data: ?struct { kind: Type, at: usize, value: []const u8 } = null;
        var at: usize = 0;
        while (b.len - at >= 8) {
            const size = std.mem.readInt(u32, b[at..][0..4], .big);
            if (size < 8 or size > b.len - at) return;
            const kind = b[at + 4 ..][0..4];
            // Each a full box (`data` a type and locale besides).
            if (std.mem.eql(u8, kind, "mean") and size >= 12) mean = b[at + 12 .. at + size];
            if (std.mem.eql(u8, kind, "name") and size >= 12) name = b[at + 12 .. at + size];
            if (std.mem.eql(u8, kind, "data") and size >= 16) data = .{
                .kind = @fromBackingInt(@intCast(std.mem.readInt(u32, b[at + 8 ..][0..4], .big) & 0xffffff)),
                .at = at + 16,
                .value = b[at + 16 .. at + size],
            };
            at += size;
        }
        const d = data orelse return;
        try r.items.append(r.arena, .{
            .name = a.kind,
            .freeform = .{ .mean = mean, .name = name },
            .type = d.kind,
            .offset = a.body() + d.at,
            .length = d.value.len,
            .value = if (d.kind.image()) null else d.value,
        });
    }

    /// Nero's chapters: a full box, (in version 1) four bytes more, a
    /// count, then each start (in 100 ns) and title.
    fn chpl(r: *Reader, a: Atom) !void {
        if (a.len() > window.max_read) return;
        const b = try r.w.bytes(a.body(), a.len());
        if (b.len < 5) return;
        var pos: usize = if (b[0] == 1) 8 else 4;
        if (pos >= b.len) return;
        const count = b[pos];
        pos += 1;
        var chapters: std.ArrayList(Chapter) = .empty;
        for (0..count) |_| {
            if (b.len - pos < 9) break;
            const start = std.mem.readInt(u64, b[pos..][0..8], .big);
            const n = b[pos + 8];
            pos += 9;
            if (b.len - pos < n) break;
            const title = b[pos..][0..n];
            try chapters.append(r.arena, .{ .start_ms = start / 10_000, .title = if (std.unicode.utf8ValidateSlice(title)) title else "" });
            pos += n;
        }
        r.info.chapters = chapters.items;
    }
};

/// `mdhd`'s packed language: three letters of five bits each, less 0x60;
/// none for `und`, or a QuickTime Macintosh code (below 0x400).
fn language(code: u16) ?[3]u8 {
    if (code < 0x400) return null;
    var letters: [3]u8 = undefined;
    for (&letters, 0..) |*l, i| {
        const c: u8 = @intCast((code >> @intCast(10 - 5 * i)) & 0x1f);
        if (c == 0 or c > 26) return null;
        l.* = 0x60 + c;
    }
    return if (std.mem.eql(u8, &letters, "und")) null else letters;
}

/// Text up to its first NUL; none if empty.
fn cString(b: []const u8) ?[]const u8 {
    const s = b[0 .. std.mem.indexOfScalar(u8, b, 0) orelse b.len];
    return if (s.len == 0) null else s;
}

/// A handler's name: a C string, or QuickTime's Pascal string (its
/// length first, the rest exactly that long).
fn handlerName(b: []const u8) ?[]const u8 {
    if (b.len > 1 and b[0] == b.len - 1) return cString(b[1..]);
    return cString(b);
}

/// `mvhd`'s duration in milliseconds.
fn duration(b: []const u8) ?u64 {
    if (b.len < 20) return null;
    const timescale: u64, const units: u64 = if (b[0] == 1) blk: {
        if (b.len < 32) return null;
        break :blk .{ std.mem.readInt(u32, b[20..24], .big), std.mem.readInt(u64, b[24..32], .big) };
    } else .{ std.mem.readInt(u32, b[12..16], .big), std.mem.readInt(u32, b[16..20], .big) };
    if (timescale == 0) return null;
    return (std.math.mul(u64, units, 1000) catch return null) / timescale;
}

/// An `esds` body's (after its version and flags) DecoderConfigDescriptor's
/// average rate, past its ES_Descriptor's head.
fn averageRate(b: []const u8) ?u32 {
    var i: usize = 4;
    if (i >= b.len or b[i] != 0x03) return null;
    i = descriptorBody(b, i + 1) orelse return null;
    if (b.len - i < 3) return null;
    const flags = b[i + 2];
    i += 3;
    if (flags & 0x80 != 0) i += 2;
    if (flags & 0x40 != 0) {
        if (i >= b.len) return null;
        i += 1 + @as(usize, b[i]);
    }
    if (flags & 0x20 != 0) i += 2;
    if (i >= b.len or b[i] != 0x04) return null;
    i = descriptorBody(b, i + 1) orelse return null;
    if (b.len - i < 13) return null;
    return std.mem.readInt(u32, b[i + 9 ..][0..4], .big);
}

/// Past a descriptor's length (one to four bytes, seven bits each).
fn descriptorBody(b: []const u8, from: usize) ?usize {
    var i = from;
    for (0..4) |_| {
        if (i >= b.len) return null;
        const more = b[i] & 0x80 != 0;
        i += 1;
        if (!more) return i;
    }
    return null;
}

// Tests: files built atom by atom, and two real ones (ffmpeg's: a second
// of video; a second of AAC, tagged, with a cover and Nero chapters).

const one_second = @embedFile("testdata/one-second.mp4");
const tagged = @embedFile("testdata/tagged.m4a");
/// ffmpeg's: half a second of video, two sound tracks (named "Surround
/// 5.1", English; "Commentary", French), and two `mov_text` subtitles
/// (English; French, named "Forced").
const tracks = @embedFile("testdata/tracks.mp4");

/// An atom of `kind` holding `body`.
fn testAtom(arena: std.mem.Allocator, kind: *const [4]u8, body: []const u8) ![]u8 {
    var size: [4]u8 = undefined;
    std.mem.writeInt(u32, &size, @intCast(8 + body.len), .big);
    return std.mem.concat(arena, u8, &.{ &size, kind, body });
}

/// An item's `data` atom: its type, its locale, then its value.
fn testData(arena: std.mem.Allocator, kind: u8, value: []const u8) ![]u8 {
    return testAtom(arena, "data", try std.mem.concat(arena, u8, &.{ &.{ 0, 0, 0, kind, 0, 0, 0, 0 }, value }));
}

/// A full box's body: version and flags, then `body`.
fn full(arena: std.mem.Allocator, body: []const u8) ![]u8 {
    return std.mem.concat(arena, u8, &.{ &.{ 0, 0, 0, 0 }, body });
}

/// udta > meta (full box) > hdlr, ilst (`items`); and `chpl` after it.
fn testUdta(arena: std.mem.Allocator, items: []const u8, chpl: []const u8) ![]u8 {
    const meta_body = try full(arena, try std.mem.concat(arena, u8, &.{ try testAtom(arena, "hdlr", &@as([25]u8, @splat(0))), try testAtom(arena, "ilst", items) }));
    return testAtom(arena, "udta", try std.mem.concat(arena, u8, &.{ try testAtom(arena, "meta", meta_body), chpl }));
}

/// A file: ftyp, then moov (mvhd of 90 s, then `rest`), then mdat of 1000.
fn testFile(arena: std.mem.Allocator, rest: []const u8) ![]u8 {
    var mvhd: [100]u8 = @splat(0);
    std.mem.writeInt(u32, mvhd[12..16], 1000, .big);
    std.mem.writeInt(u32, mvhd[16..20], 90_000, .big);
    return std.mem.concat(arena, u8, &.{
        try testAtom(arena, "ftyp", "M4A \x00\x00\x00\x00"),
        try testAtom(arena, "moov", try std.mem.concat(arena, u8, &.{ try testAtom(arena, "mvhd", &mvhd), rest })),
        try testAtom(arena, "mdat", &@as([1000]u8, @splat(0))),
    });
}

fn testRead(arena: std.mem.Allocator, file: []const u8) !Info {
    const m = try arena.create(window.Memory);
    m.* = .{ .data = file };
    const w = try arena.create(Window);
    w.* = m.window(arena);
    return read(w);
}

test "items read, the cover's place kept, its bytes not fetched" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const ar = arena_state.allocator();
    const cover: [300_000]u8 = @splat(0xab);
    const items = try std.mem.concat(ar, u8, &.{
        try testAtom(ar, "\xa9nam", try testData(ar, 1, "Serenity")),
        try testAtom(ar, "tvsn", try testData(ar, 21, &.{ 0, 0, 0, 1 })),
        try testAtom(ar, "covr", try testData(ar, 13, &cover)),
        try testAtom(ar, "\xa9ART", try testData(ar, 1, "Hugh Howey")),
        try testAtom(ar, "\xa9nam", try testData(ar, 1, "Wool")),
        try testAtom(ar, "----", try std.mem.concat(ar, u8, &.{
            try testAtom(ar, "mean", try full(ar, "com.apple.iTunes")),
            try testAtom(ar, "name", try full(ar, "iTunSMPB")),
            try testData(ar, 1, " 00000000 00000840"),
        })),
        try testAtom(ar, "----", try std.mem.concat(ar, u8, &.{
            try testAtom(ar, "mean", try full(ar, "com.example")),
            try testAtom(ar, "name", try full(ar, "Poster")),
            try testData(ar, 14, "\x89PNG"),
        })),
    });
    const file = try testFile(ar, try testUdta(ar, items, ""));
    var m: window.Memory = .{ .data = file };
    var w = m.window(ar);
    const info = try read(&w);
    try std.testing.expectEqual(@as(?u64, 90_000), info.duration_ms);
    try std.testing.expectEqual(@as(?u64, 1000), info.media_bytes);
    try std.testing.expectEqualStrings("Wool", info.text("\xa9nam").?);
    try std.testing.expectEqualStrings("Hugh Howey", info.text("\xa9ART").?);
    try std.testing.expectEqualSlices(u8, &.{ 0, 0, 0, 1 }, info.item("tvsn").?.value.?);
    try std.testing.expectEqual(Type.signed, info.item("tvsn").?.type);
    const c = info.cover.?;
    try std.testing.expectEqual(@as(u64, cover.len), c.length);
    try std.testing.expectEqual(Image.jpeg, c.image);
    try std.testing.expectEqualSlices(u8, &cover, file[@intCast(c.offset)..][0..@intCast(c.length)]);
    try std.testing.expectEqual(@as(?[]const u8, null), info.item("covr").?.value);
    const smpb = info.freeform("iTunSMPB").?;
    try std.testing.expectEqualStrings("com.apple.iTunes", smpb.freeform.?.mean);
    try std.testing.expectEqualStrings(" 00000000 00000840", smpb.text().?);
    try std.testing.expectEqualStrings(" 00000000 00000840", file[@intCast(smpb.offset)..][0..@intCast(smpb.length)]);
    // A freeform image: its place, not its value.
    const poster = info.freeform("Poster").?;
    try std.testing.expectEqual(@as(?[]const u8, null), poster.value);
    try std.testing.expectEqualStrings("\x89PNG", file[@intCast(poster.offset)..][0..@intCast(poster.length)]);
    // The cover's bytes, skipped: far fewer than the file's.
    try std.testing.expect(w.fetched < file.len - cover.len + 2 * window.chunk);
}

test "Nero chapters, a title not UTF-8 left empty" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const ar = arena_state.allocator();
    var body: std.ArrayList(u8) = .empty;
    try body.appendSlice(ar, &.{ 1, 0, 0, 0, 0, 0, 0, 0, 3 });
    for ([_]struct { u64, []const u8 }{ .{ 0, "Prologue" }, .{ 600_000_000, "Chapter 1" }, .{ 1_200_000_000, "\xff\xfe" } }) |ch| {
        var start: [8]u8 = undefined;
        std.mem.writeInt(u64, &start, ch[0], .big);
        try body.appendSlice(ar, &start);
        try body.append(ar, @intCast(ch[1].len));
        try body.appendSlice(ar, ch[1]);
    }
    const info = try testRead(ar, try testFile(ar, try testUdta(ar, "", try testAtom(ar, "chpl", body.items))));
    try std.testing.expectEqual(@as(usize, 3), info.chapters.len);
    try std.testing.expectEqual(@as(u64, 60_000), info.chapters[1].start_ms);
    try std.testing.expectEqualStrings("Chapter 1", info.chapters[1].title);
    try std.testing.expectEqualStrings("", info.chapters[2].title);

    // Only the first chpl: one with none leaves a file with none.
    const empty = try testAtom(ar, "chpl", &.{ 1, 0, 0, 0, 0, 0, 0, 0, 0 });
    const both = try std.mem.concat(ar, u8, &.{ empty, try testAtom(ar, "chpl", body.items) });
    try std.testing.expectEqual(@as(usize, 0), (try testRead(ar, try testFile(ar, try testUdta(ar, "", both)))).chapters.len);
}

test "a 64-bit atom header cut short, or a file shorter than its atoms, is malformed" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const ar = arena_state.allocator();
    // A size of 1 (64 bits to follow), 12 bytes before moov's end.
    const cut = try testFile(ar, &.{ 0, 0, 0, 1, 'f', 'r', 'e', 'e', 0, 0, 0, 0 });
    try std.testing.expectError(error.Malformed, testRead(ar, cut));
    // The window told of more than the file holds.
    const file = try testFile(ar, "");
    const m = try ar.create(window.Memory);
    m.* = .{ .data = file };
    var w = m.window(ar);
    w.size = file.len + 100_000;
    try std.testing.expectError(error.Malformed, read(&w));
}

test "a track's handler, timescale, sample entry, and declared rate" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const ar = arena_state.allocator();
    var mdhd: [24]u8 = @splat(0);
    std.mem.writeInt(u32, mdhd[12..16], 44_100, .big);
    var hdlr: [25]u8 = @splat(0);
    @memcpy(hdlr[8..12], "soun");
    // Version and flags; ES_Descriptor (ID, flags); DecoderConfigDescriptor
    // (object, stream, buffer, max 329,536, average 256,000).
    const esds = [_]u8{ 0, 0, 0, 0, 0x03, 0x19, 0, 0, 0, 0x04, 0x11, 0x40, 0x15, 0, 0, 0, 0, 0x05, 0x07, 0x40, 0, 0x03, 0xe8, 0 };
    const mp4a = try testAtom(ar, "mp4a", try std.mem.concat(ar, u8, &.{ &@as([28]u8, @splat(0)), try testAtom(ar, "esds", &esds) }));
    const stsd = try testAtom(ar, "stsd", try std.mem.concat(ar, u8, &.{ &.{ 0, 0, 0, 0, 0, 0, 0, 1 }, mp4a }));
    // A sample table after `stsd` claiming more than the file: not walked.
    const stbl = try testAtom(ar, "stbl", try std.mem.concat(ar, u8, &.{ stsd, &.{ 0xff, 0xff, 0xff, 0xff, 's', 't', 's', 'z' } }));
    const minf = try testAtom(ar, "minf", stbl);
    const mdia = try testAtom(ar, "mdia", try std.mem.concat(ar, u8, &.{ try testAtom(ar, "mdhd", &mdhd), try testAtom(ar, "hdlr", &hdlr), minf }));
    const info = try testRead(ar, try testFile(ar, try testAtom(ar, "trak", mdia)));
    try std.testing.expectEqual(@as(usize, 1), info.tracks.len);
    const t = info.tracks[0];
    try std.testing.expectEqualStrings("soun", &t.handler);
    try std.testing.expectEqual(@as(?u32, 44_100), t.timescale);
    try std.testing.expectEqualStrings("mp4a", &t.entry.?);
    try std.testing.expectEqual(@as(?u32, 256_000), t.average_bps);
}

test "tracks' languages and names: a real file's, elng's over mdhd's, a Pascal handler name, QuickTime's data handler passed over" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const ar = arena_state.allocator();
    const real = try testRead(ar, tracks);
    try std.testing.expectEqual(@as(usize, 5), real.tracks.len);
    const want = [_]struct { []const u8, []const u8, ?[]const u8 }{
        .{ "vide", "und", null },
        .{ "soun", "eng", "Surround 5.1" },
        .{ "soun", "fra", "Commentary" },
        .{ "sbtl", "eng", null },
        .{ "sbtl", "fra", "Forced" },
    };
    for (real.tracks, want) |t, w| {
        try std.testing.expectEqualStrings(w[0], &t.handler);
        if (t.language) |l| try std.testing.expectEqualStrings(w[1], &l) else try std.testing.expectEqualStrings("und", w[1]);
        if (w[2]) |name| try std.testing.expectEqualStrings(name, t.name.?) else try std.testing.expectEqual(null, t.name);
    }
    try std.testing.expectEqualStrings("SoundHandler", real.tracks[1].handler_name.?);

    // Version 1's mdhd (64-bit times), elng, QuickTime's hdlr (a Pascal
    // name), and minf's data handler after it.
    var mdhd: [36]u8 = @splat(0);
    mdhd[0] = 1;
    std.mem.writeInt(u32, mdhd[20..24], 48_000, .big);
    std.mem.writeInt(u16, mdhd[32..34], ('d' - 0x60) << 10 | ('e' - 0x60) << 5 | ('u' - 0x60), .big);
    var hdlr: [24]u8 = @splat(0);
    @memcpy(hdlr[4..12], "mhlrsoun");
    var alis: [24]u8 = @splat(0);
    @memcpy(alis[4..12], "dhlralis");
    const name = "Stereo";
    const mdia = try testAtom(ar, "mdia", try std.mem.concat(ar, u8, &.{
        try testAtom(ar, "mdhd", &mdhd),
        try testAtom(ar, "elng", try full(ar, "de-CH\x00")),
        try testAtom(ar, "hdlr", try std.mem.concat(ar, u8, &.{ &hdlr, &.{name.len}, name })),
        try testAtom(ar, "minf", try testAtom(ar, "hdlr", try std.mem.concat(ar, u8, &.{ &alis, "\x18Apple Alias Data Handler" }))),
    }));
    const t = (try testRead(ar, try testFile(ar, try testAtom(ar, "trak", mdia)))).tracks[0];
    try std.testing.expectEqualStrings("soun", &t.handler);
    try std.testing.expectEqual(@as(?u32, 48_000), t.timescale);
    try std.testing.expectEqualStrings("deu", &t.language.?);
    try std.testing.expectEqualStrings("de-CH", t.extended_language.?);
    try std.testing.expectEqualStrings("Stereo", t.handler_name.?);

    // A Macintosh code (0, English), and `und`: no language.
    try std.testing.expectEqual(null, language(0));
    try std.testing.expectEqual(null, language(0x55c4));
}

test "mvhd's duration, in either version" {
    var v0: [20]u8 = @splat(0);
    std.mem.writeInt(u32, v0[12..16], 600, .big);
    std.mem.writeInt(u32, v0[16..20], 600 * 90, .big);
    try std.testing.expectEqual(@as(?u64, 90_000), duration(&v0));
    var v1: [32]u8 = @splat(0);
    v1[0] = 1;
    std.mem.writeInt(u32, v1[20..24], 1000, .big);
    std.mem.writeInt(u64, v1[24..32], 5_400_000, .big);
    try std.testing.expectEqual(@as(?u64, 5_400_000), duration(&v1));
    try std.testing.expectEqual(@as(?u64, null), duration(v1[0..31]));
    std.mem.writeInt(u64, v1[24..32], std.math.maxInt(u64), .big);
    try std.testing.expectEqual(@as(?u64, null), duration(&v1));
}

test "real files: a second of video; a second of AAC, tagged, with a cover and chapters" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const ar = arena_state.allocator();
    const video = try testRead(ar, one_second);
    try std.testing.expectEqual(@as(?u64, 1000), video.duration_ms);
    try std.testing.expectEqualStrings("vide", &video.tracks[0].handler);
    var m: window.Memory = .{ .data = tagged };
    var w = m.window(ar);
    const audio = try read(&w);
    try std.testing.expectEqual(@as(u32, 1), w.requests);
    try std.testing.expectEqualStrings("Tagged", audio.text("\xa9nam").?);
    try std.testing.expectEqualStrings("Ann Author", audio.text("\xa9ART").?);
    try std.testing.expectEqual(Image.jpeg, audio.cover.?.image);
    try std.testing.expectEqualSlices(u8, "\xff\xd8", tagged[@intCast(audio.cover.?.offset)..][0..2]);
    try std.testing.expectEqual(@as(usize, 2), audio.chapters.len);
    try std.testing.expectEqualStrings("Second", audio.chapters[1].title);
    try std.testing.expectEqual(@as(u64, 500), audio.chapters[1].start_ms);
    var sound: ?Track = null;
    for (audio.tracks) |t| if (std.mem.eql(u8, &t.handler, "soun")) {
        sound = t;
    };
    try std.testing.expectEqualStrings("mp4a", &sound.?.entry.?);
    try std.testing.expectEqual(@as(?u32, 44_100), sound.?.timescale);
    try std.testing.expect(sound.?.average_bps != null);
}

test "atom sizes near 2^64 don't overflow" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const ar = arena_state.allocator();
    // moov holding an ilst-like atom claiming a 64-bit size near 2^64,
    // which is cut at moov's end.
    var big: [32]u8 = @splat(0);
    std.mem.writeInt(u32, big[0..4], 1, .big);
    @memcpy(big[4..8], "udta");
    std.mem.writeInt(u64, big[8..16], std.math.maxInt(u64) - 4, .big);
    const info = try testRead(ar, try testFile(ar, &big));
    try std.testing.expect(info.cover == null);
}

test "an stsd too short for its entry, and a level of max_atoms" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const ar = arena_state.allocator();
    const short = try testAtom(ar, "trak", try testAtom(ar, "stsd", &.{ 0, 0, 0, 0 }));
    _ = try testRead(ar, try testFile(ar, short));
    // moov's mvhd and 255 free atoms: at the limit; one more, past it.
    const free = try testAtom(ar, "free", "");
    var frees: std.ArrayList(u8) = .empty;
    for (0..max_atoms - 1) |_| try frees.appendSlice(ar, free);
    _ = try testRead(ar, try testFile(ar, frees.items));
    try frees.appendSlice(ar, free);
    try std.testing.expectError(error.Malformed, testRead(ar, try testFile(ar, frees.items)));
}

test "atoms past max_walked in a file fail as malformed" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const ar = arena_state.allocator();
    // Five udta atoms of 250 free atoms each: under a level's limit, past
    // the file's.
    var frees: std.ArrayList(u8) = .empty;
    for (0..250) |_| try frees.appendSlice(ar, try testAtom(ar, "free", ""));
    const udta = try testAtom(ar, "udta", frees.items);
    var rest: std.ArrayList(u8) = .empty;
    for (0..4) |_| try rest.appendSlice(ar, udta);
    _ = try testRead(ar, try testFile(ar, rest.items));
    try rest.appendSlice(ar, udta);
    try std.testing.expectError(error.Malformed, testRead(ar, try testFile(ar, rest.items)));
}

test "a value of max_value is read, one byte longer only placed" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const ar = arena_state.allocator();
    const longer = try ar.alloc(u8, max_value + 1);
    @memset(longer, 'a');
    const items = try std.mem.concat(ar, u8, &.{
        try testAtom(ar, "ldes", try testData(ar, 1, longer[0..max_value])),
        try testAtom(ar, "\xa9nam", try testData(ar, 1, longer)),
    });
    const info = try testRead(ar, try testFile(ar, try testUdta(ar, items, "")));
    try std.testing.expectEqual(@as(usize, max_value), info.text("ldes").?.len);
    try std.testing.expectEqual(@as(?[]const u8, null), info.text("\xa9nam"));
    try std.testing.expectEqual(@as(u64, max_value + 1), info.item("\xa9nam").?.length);
}

test "many atoms far apart fail as malformed, fetching no more than the cap" {
    // The real file, its moov (the last atom) followed by 200 udta atoms of
    // 160 KiB, each holding two free atoms, the second's header 80 KiB in,
    // so each udta takes two fetches; moov's size grown to hold them.
    const gpa = std.testing.allocator;
    const moov = std.mem.indexOf(u8, one_second, "moov").? - 4;
    const extra = 160 * 1024;
    const first = 80 * 1024;
    const count = 200;
    const crafted = try gpa.alloc(u8, one_second.len + extra * count);
    defer gpa.free(crafted);
    @memcpy(crafted[0..one_second.len], one_second);
    @memset(crafted[one_second.len..], 0);
    for (0..count) |i| {
        const at = one_second.len + i * extra;
        std.mem.writeInt(u32, crafted[at..][0..4], extra, .big);
        @memcpy(crafted[at + 4 ..][0..4], "udta");
        std.mem.writeInt(u32, crafted[at + 8 ..][0..4], first, .big);
        @memcpy(crafted[at + 12 ..][0..4], "free");
        std.mem.writeInt(u32, crafted[at + 8 + first ..][0..4], extra - 8 - first, .big);
        @memcpy(crafted[at + 12 + first ..][0..4], "free");
    }
    const moov_size = std.mem.readInt(u32, crafted[moov..][0..4], .big);
    try std.testing.expectEqual(one_second.len, moov + moov_size);
    std.mem.writeInt(u32, crafted[moov..][0..4], moov_size + extra * count, .big);
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    var m: window.Memory = .{ .data = crafted };
    var w = m.window(arena_state.allocator());
    try std.testing.expectError(error.Malformed, read(&w));
    try std.testing.expect(w.fetched <= window.max_fetched);
}

test "fuzz: any MP4 (a source's) is walked within it, in bounds" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const ar = arena_state.allocator();
    const items = try std.mem.concat(ar, u8, &.{
        try testAtom(ar, "\xa9nam", try testData(ar, 1, "Serenity")),
        try testAtom(ar, "covr", try testData(ar, 13, "\xff\xd8\xff\xe0JPEG")),
    });
    const built = try testFile(ar, try testUdta(ar, items, try testAtom(ar, "chpl", &.{ 1, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 1, 'A' })));
    var corpus: [4][]const u8 = undefined;
    for (&corpus, [_][]const u8{ one_second, tagged, built, tracks }) |*c, in| {
        const seed = try ar.alloc(u8, 4 + in.len);
        std.mem.writeInt(u32, seed[0..4], @intCast(in.len), .little);
        @memcpy(seed[4..], in);
        c.* = seed;
    }
    try std.testing.fuzz({}, fuzzFile, .{ .corpus = &corpus });
}

fn fuzzFile(_: void, smith: *std.testing.Smith) !void {
    var buf: [32 << 10]u8 = undefined;
    const bytes = buf[0..smith.slice(&buf)];
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    var m: window.Memory = .{ .data = bytes };
    var w = m.window(arena_state.allocator());
    const info = read(&w) catch return;
    try std.testing.expect(w.fetched <= window.max_fetched);
    if (info.cover) |c| try std.testing.expect(c.offset <= bytes.len and c.length <= bytes.len - c.offset);
    for (info.items) |i| {
        try std.testing.expect(i.offset <= bytes.len and i.length <= bytes.len - i.offset);
        if (i.value) |v| try std.testing.expect(v.len <= max_value and v.len == i.length);
    }
    for (info.chapters) |c| try std.testing.expect(std.unicode.utf8ValidateSlice(c.title));
    for (info.tracks) |t| for ([_]?[]const u8{ t.name, t.handler_name, t.extended_language }) |text| if (text) |v|
        try std.testing.expect(v.len > 0 and v.len <= max_track_text and std.mem.indexOfScalar(u8, v, 0) == null);
}
