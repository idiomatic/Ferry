//! Reads an MP4's cover and rudimentary metadata over HTTP range requests,
//! without downloading its media: it walks atom headers, skipping atoms by
//! their sizes, to `moov`, reads `mvhd` for the duration, and reads `udta`
//! (or a `meta` directly in `moov`) whole for its iTunes-style items. A
//! file written with its index first (as HandBrake writes them) takes about
//! eight requests.

const std = @import("std");
const deadline = @import("ferry").net.deadline;
const reach = @import("freight").reach;
const http = std.http;
const fuzz = @import("../fuzz.zig");
const jpeg = @import("jpeg.zig");

pub const Image = enum { jpeg, png };

/// Where a cover's bytes are in the file, so any device can fetch them with
/// one range request.
pub const Cover = struct {
    offset: u64,
    length: u64,
    image: Image,
    /// Its width and height, read from the image as `udta` is parsed (a
    /// JPEG's; none for a PNG or one that can't be read), so the image
    /// itself isn't kept.
    shape: ?jpeg.Size = null,
};

pub const Info = struct {
    cover: ?Cover = null,
    /// `©nam`: a movie's or an episode's title.
    title: ?[]const u8 = null,
    /// `©gen`.
    genre: ?[]const u8 = null,
    /// `©day`: a release date or year, as written.
    released: ?[]const u8 = null,
    /// `sonm` and `sosn`: what a movie's or a show's name sorts as ("Thing,
    /// The"), where it isn't as written.
    sort_name: ?[]const u8 = null,
    sort_show: ?[]const u8 = null,
    /// `ldes`, or else `desc`.
    description: ?[]const u8 = null,
    /// `tvsh`, `tvnn`, `tvsn`, and `tves`.
    show: ?[]const u8 = null,
    network: ?[]const u8 = null,
    season: ?u32 = null,
    episode: ?u32 = null,
    /// From `mvhd`.
    duration_ms: ?u64 = null,
};

/// The most of `udta` (and `meta`) read of a file, in all: covers are a few
/// hundred kilobytes, and a file of many such atoms is no real one.
const max_udta = 16 << 20;

/// The most of one text kept (a title, description, or the like); a
/// longer one is left unread. Descriptions run to a couple of kilobytes; a
/// text longer than several pages is no one's, and would be written into
/// the library, for every device.
pub const max_text = 16 << 10;

/// The most atoms walked at a level: a movie has a few at the top, and in
/// `moov` a track each besides a few others.
const max_atoms = 256;

/// Reads `url`'s cover and metadata. Fails with `error.NoRanges` if the
/// server ignores range requests, rather than downloading the file. What
/// it reads (`udta`, up to `max_udta`) is held, in the client's allocator,
/// only until it's parsed: `arena` gets what was found, the texts
/// (`max_text` each) and the cover's place and shape.
pub fn read(arena: std.mem.Allocator, client: *http.Client, scope: reach.Scope, target: []const u8) !Info {
    var scratch: std.heap.ArenaAllocator = .init(client.allocator);
    defer scratch.deinit();
    var f: File = .{ .arena = scratch.allocator(), .client = client, .scope = scope, .uri = try std.Uri.parse(target) };
    return keep(arena, try walk(&f));
}

/// `info`, its texts copied into `arena`, so what they were read from can
/// go.
fn keep(arena: std.mem.Allocator, info: Info) !Info {
    var out = info;
    inline for (.{ "title", "genre", "released", "sort_name", "sort_show", "description", "show", "network" }) |name| {
        if (@field(info, name)) |text| @field(out, name) = try arena.dupe(u8, text);
    }
    return out;
}

/// Walks `f`'s atoms (a `File`, or a test's bytes in memory: `get`, and
/// `size` and `head` once it's read from 0) for its cover and metadata.
fn walk(f: anytype) !Info {
    var info: Info = .{};
    // The top level: ftyp, then moov first or after mdat.
    _ = try f.get(0, 64);
    const size = f.size orelse return error.NoRanges;
    // Sizes are the file's word: add them saturating, and stop at its end.
    // And walk no more atoms than a real file has, so one of many tiny
    // atoms, each a request, can't hold a worker indefinitely.
    var walked: usize = 0;
    var at: u64 = 0;
    const moov = while (at < size and size - at >= 8) : (walked += 1) {
        if (walked == max_atoms) return error.Malformed;
        const a = try atomAt(f, at);
        if (std.mem.eql(u8, &a.kind, "moov")) break a;
        at = @min(size, at +| a.size);
    } else return error.NoMovie;
    // moov's children: mvhd, traks (skipped), udta, and perhaps meta.
    at = moov.offset +| moov.header;
    const moov_end = @min(size, moov.offset +| moov.size);
    walked = 0;
    var udta_read: u64 = 0;
    while (at < moov_end and moov_end - at >= 8) : (walked += 1) {
        if (walked == max_atoms) return error.Malformed;
        const a = try atomAt(f, at);
        if (std.mem.eql(u8, &a.kind, "mvhd")) {
            info.duration_ms = duration(try f.get(a.offset +| a.header, 32));
        } else if (std.mem.eql(u8, &a.kind, "udta") or std.mem.eql(u8, &a.kind, "meta")) {
            if (a.size <= max_udta) {
                if (a.size > max_udta - udta_read) return error.Malformed;
                udta_read += a.size;
                const bytes = try f.get(a.offset, a.size);
                parseContainer(&info, bytes, a.offset, std.mem.eql(u8, &a.kind, "meta"));
            }
        }
        at = @min(moov_end, at +| a.size);
    }
    return info;
}

const Atom = struct {
    offset: u64,
    size: u64,
    header: u64,
    kind: [4]u8,
};

/// The atom at `offset`, from bytes already read if they hold its header,
/// else from a request for it.
fn atomAt(f: anytype, offset: u64) !Atom {
    if (f.head.len >= 16 and offset <= f.head.len - 16) return header(f.head[offset..], offset, f.size.?);
    return header(try f.get(offset, 16), offset, f.size.?);
}

/// Parses an atom header from `bytes` (at `offset` within the file).
fn header(bytes: []const u8, offset: u64, end: u64) !Atom {
    if (bytes.len < 8) return error.Truncated;
    var size: u64 = std.mem.readInt(u32, bytes[0..4], .big);
    var h: u64 = 8;
    if (size == 1) {
        if (bytes.len < 16) return error.Truncated;
        size = std.mem.readInt(u64, bytes[8..16], .big);
        h = 16;
    } else if (size == 0) size = end - offset;
    if (size < h) return error.Malformed;
    return .{ .offset = offset, .size = size, .header = h, .kind = bytes[4..8].* };
}

/// Why a response other than partial content is no use: a server that is
/// busy or waking (5xx, 408, 429) may answer next time, so it isn't a
/// verdict on the file; anything else (a whole body, 404, 416) is.
pub fn statusError(status: http.Status) error{ NoRanges, ServerUnavailable } {
    return switch (status.class()) {
        .server_error => error.ServerUnavailable,
        else => if (status == .request_timeout or status == .too_many_requests) error.ServerUnavailable else error.NoRanges,
    };
}

const File = struct {
    arena: std.mem.Allocator,
    client: *http.Client,
    /// Which addresses it may connect to, as its source's writer says.
    scope: reach.Scope,
    uri: std.Uri,
    size: ?u64 = null,
    /// The first bytes, which hold the first atoms' headers.
    head: []const u8 = &.{},

    /// Within a minute, as a server can be slow to answer but not that slow.
    fn get(f: *File, offset: u64, length: u64) ![]const u8 {
        return deadline.within(f.client.io, 60 * 1000, getNow, .{ f, offset, length });
    }

    fn getNow(f: *File, offset: u64, length: u64) ![]const u8 {
        const got = try reach.getRange(f.arena, f.client, f.scope, f.uri, offset, length, .{ .partial = max_udta + 1024, .whole = 0 });
        if (got.status != .partial_content) return statusError(got.status);
        if (f.size == null) f.size = got.size;
        if (offset == 0 and f.head.len == 0) f.head = got.body;
        return got.body;
    }
};

/// mvhd's duration in milliseconds.
fn duration(b: []const u8) ?u64 {
    if (b.len < 32) return null;
    const timescale: u64, const units: u64 = if (b[0] == 1)
        .{ std.mem.readInt(u32, b[20..24], .big), std.mem.readInt(u64, b[24..32], .big) }
    else
        .{ std.mem.readInt(u32, b[12..16], .big), std.mem.readInt(u32, b[16..20], .big) };
    if (timescale == 0) return null;
    return (std.math.mul(u64, units, 1000) catch return null) / timescale;
}

/// Finds `meta` > `ilst` within `udta` (or `meta` itself) and reads its
/// items. `bytes` is the whole atom, at `base` within the file.
fn parseContainer(info: *Info, bytes: []const u8, base: u64, is_meta: bool) void {
    if (is_meta) return parseMeta(info, bytes, base);
    const udta = header(bytes, 0, bytes.len) catch return;
    var at: usize = @intCast(udta.header);
    while (at + 8 <= bytes.len) {
        const a = header(bytes[at..], at, bytes.len) catch return;
        if (a.size > bytes.len - at) return;
        if (std.mem.eql(u8, &a.kind, "meta")) parseMeta(info, bytes[at..][0..@intCast(a.size)], base + at);
        at += @intCast(a.size);
    }
}

fn parseMeta(info: *Info, bytes: []const u8, base: u64) void {
    const meta = header(bytes, 0, bytes.len) catch return;
    // meta is a full box: version and flags before its children.
    var at: usize = @intCast(meta.header + 4);
    while (at + 8 <= bytes.len) {
        const a = header(bytes[at..], at, bytes.len) catch return;
        if (a.size > bytes.len - at) return;
        if (std.mem.eql(u8, &a.kind, "ilst")) parseItems(info, bytes[at..][0..@intCast(a.size)], base + at);
        at += @intCast(a.size);
    }
}

fn parseItems(info: *Info, bytes: []const u8, base: u64) void {
    const ilst = header(bytes, 0, bytes.len) catch return;
    var at: usize = @intCast(ilst.header);
    while (at + 8 <= bytes.len) {
        const item = header(bytes[at..], at, bytes.len) catch return;
        if (item.size > bytes.len - at) return;
        const body = bytes[at..][0..@intCast(item.size)];
        // An item holds a `data` atom: type (4), locale (4), then the value.
        const data = header(body[@intCast(item.header)..], 0, body.len) catch {
            at += @intCast(item.size);
            continue;
        };
        if (data.size > body.len - item.header) {
            at += @intCast(item.size);
            continue;
        }
        const start: usize = @intCast(item.header + data.header + 8);
        const end: usize = @intCast(item.header + data.size);
        if (std.mem.eql(u8, &data.kind, "data") and start <= end and end <= body.len) {
            const value = body[start..end];
            const kind = std.mem.readInt(u32, body[@intCast(item.header + data.header)..][0..4], .big) & 0xffffff;
            setItem(info, item.kind, kind, value, base + at + start);
        }
        at += @intCast(item.size);
    }
}

fn setItem(info: *Info, name: [4]u8, kind: u32, value: []const u8, offset: u64) void {
    const eql = std.mem.eql;
    // Text in reason: a description longer would be no one's, and would
    // be written into the library, for every device.
    const text: ?[]const u8 = if (kind == 1 and value.len <= max_text and std.unicode.utf8ValidateSlice(value)) value else null;
    if (eql(u8, &name, "covr") and info.cover == null and (kind == 13 or kind == 14)) {
        info.cover = .{ .offset = offset, .length = value.len, .image = if (kind == 14) .png else .jpeg, .shape = jpeg.size(value) catch null };
    } else if (eql(u8, &name, "\xa9nam")) {
        info.title = text;
    } else if (eql(u8, &name, "\xa9gen")) {
        info.genre = text;
    } else if (eql(u8, &name, "\xa9day")) {
        info.released = text;
    } else if (eql(u8, &name, "ldes")) {
        info.description = text orelse info.description;
    } else if (eql(u8, &name, "desc")) {
        if (info.description == null) info.description = text;
    } else if (eql(u8, &name, "sonm")) {
        info.sort_name = text;
    } else if (eql(u8, &name, "sosn")) {
        info.sort_show = text;
    } else if (eql(u8, &name, "tvsh")) {
        info.show = text;
    } else if (eql(u8, &name, "tvnn")) {
        info.network = text;
    } else if (eql(u8, &name, "tvsn") and value.len >= 4) {
        info.season = std.mem.readInt(u32, value[value.len - 4 ..][0..4], .big);
    } else if (eql(u8, &name, "tves") and value.len >= 4) {
        info.episode = std.mem.readInt(u32, value[value.len - 4 ..][0..4], .big);
    }
}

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

/// udta > meta (full box) > hdlr, ilst > ©nam, sosn, tvsn, covr.
fn testUdta(arena: std.mem.Allocator) ![]u8 {
    const items = try std.mem.concat(arena, u8, &.{
        try testAtom(arena, "\xa9nam", try testData(arena, 1, "Serenity")),
        try testAtom(arena, "sosn", try testData(arena, 1, "Firefly")),
        try testAtom(arena, "tvsn", try testData(arena, 21, &.{ 0, 0, 0, 1 })),
        try testAtom(arena, "covr", try testData(arena, 13, "\xff\xd8\xff\xe0JPEG")),
    });
    const meta_body = try std.mem.concat(arena, u8, &.{ &.{ 0, 0, 0, 0 }, try testAtom(arena, "hdlr", &@as([25]u8, @splat(0))), try testAtom(arena, "ilst", items) });
    return testAtom(arena, "udta", try testAtom(arena, "meta", meta_body));
}

test "items are read from udta, with the cover's place in the file" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const udta = try testUdta(arena_state.allocator());
    var info: Info = .{};
    parseContainer(&info, udta, 1000, false);
    try std.testing.expectEqualStrings("Serenity", info.title.?);
    try std.testing.expectEqualStrings("Firefly", info.sort_show.?);
    try std.testing.expectEqual(@as(?u32, 1), info.season);
    const cover = info.cover.?;
    try std.testing.expectEqual(@as(u64, 8), cover.length);
    try std.testing.expectEqualStrings("\xff\xd8\xff\xe0JPEG", udta[@intCast(cover.offset - 1000)..][0..8]);
}

test "mvhd's duration, in either version" {
    var v0: [32]u8 = @splat(0);
    std.mem.writeInt(u32, v0[12..16], 600, .big);
    std.mem.writeInt(u32, v0[16..20], 600 * 90, .big);
    try std.testing.expectEqual(@as(?u64, 90_000), duration(&v0));
    var v1: [32]u8 = @splat(0);
    v1[0] = 1;
    std.mem.writeInt(u32, v1[20..24], 1000, .big);
    std.mem.writeInt(u64, v1[24..32], 5_400_000, .big);
    try std.testing.expectEqual(@as(?u64, 5_400_000), duration(&v1));
}

test "atom sizes near 2^64 don't overflow" {
    // An ilst item claiming a huge size, and a huge data atom inside one.
    var big: [32]u8 = @splat(0);
    std.mem.writeInt(u32, big[0..4], 1, .big);
    @memcpy(big[4..8], "ilst");
    std.mem.writeInt(u64, big[8..16], std.math.maxInt(u64) - 4, .big);
    var info: Info = .{};
    parseItems(&info, &big, 0);
    parseMeta(&info, &big, 0);
    parseContainer(&info, &big, 0, false);
    try std.testing.expect(info.cover == null);
    var v1: [32]u8 = @splat(0);
    v1[0] = 1;
    std.mem.writeInt(u32, v1[20..24], 1, .big);
    std.mem.writeInt(u64, v1[24..32], std.math.maxInt(u64), .big);
    try std.testing.expectEqual(@as(?u64, null), duration(&v1));
}

/// A file in memory, as `walk` reads one, counting the bytes it's asked for.
const Bytes = struct {
    bytes: []const u8,
    size: ?u64 = null,
    head: []const u8 = &.{},
    served: u64 = 0,

    fn get(f: *Bytes, offset: u64, length: u64) ![]const u8 {
        if (offset >= f.bytes.len) return error.NoRanges;
        const got = f.bytes[@intCast(offset)..@intCast(@min(f.bytes.len, offset +| length))];
        f.size = f.bytes.len;
        if (offset == 0 and f.head.len == 0) f.head = got;
        f.served += got.len;
        return got;
    }
};

const one_second = @embedFile("testdata/one-second.mp4");

test "a real MP4's duration, from its mvhd" {
    var f: Bytes = .{ .bytes = one_second };
    try std.testing.expectEqual(@as(?u64, 1000), (try walk(&f)).duration_ms);
}

test "many udta atoms in moov fail as malformed, reading no more of them than the cap" {
    // The real file, its moov (the last atom) followed by 20 udta atoms
    // of a mebibyte each, its size grown to hold them.
    const gpa = std.testing.allocator;
    const moov = std.mem.indexOf(u8, one_second, "moov").? - 4;
    const extra = 1 << 20;
    const count = 20;
    const crafted = try gpa.alloc(u8, one_second.len + extra * count);
    defer gpa.free(crafted);
    @memcpy(crafted[0..one_second.len], one_second);
    @memset(crafted[one_second.len..], 0);
    for (0..count) |i| {
        const at = one_second.len + i * extra;
        std.mem.writeInt(u32, crafted[at..][0..4], extra, .big);
        @memcpy(crafted[at + 4 ..][0..4], "udta");
    }
    const moov_size = std.mem.readInt(u32, crafted[moov..][0..4], .big);
    try std.testing.expectEqual(one_second.len, moov + moov_size);
    std.mem.writeInt(u32, crafted[moov..][0..4], moov_size + extra * count, .big);
    var f: Bytes = .{ .bytes = crafted };
    try std.testing.expectError(error.Malformed, walk(&f));
    try std.testing.expect(f.served <= max_udta + (64 << 10));
}

test "fuzz: any file (a source's) walks to its cover and metadata within it, in bounds" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    try std.testing.fuzz({}, fuzzFile, .{ .corpus = try fuzz.seeds(arena_state.allocator(), &.{ one_second, try withUdta(arena_state.allocator()) }) });
}

/// The real file, its moov (the last atom) holding `testUdta`'s too.
fn withUdta(arena: std.mem.Allocator) ![]u8 {
    const moov = std.mem.indexOf(u8, one_second, "moov").? - 4;
    const udta = try testUdta(arena);
    const out = try std.mem.concat(arena, u8, &.{ one_second, udta });
    std.mem.writeInt(u32, out[moov..][0..4], @intCast(one_second.len - moov + udta.len), .big);
    return out;
}

fn fuzzFile(_: void, smith: *std.testing.Smith) !void {
    var buf: [32 << 10]u8 = undefined;
    const bytes = fuzz.bytes(smith, &buf);
    var f: Bytes = .{ .bytes = bytes };
    const info = walk(&f) catch return;
    try expectWithin(info, bytes, 0);
}

test "fuzz: any udta or meta atom's items are read within it" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const udta = try testUdta(arena_state.allocator());
    try std.testing.fuzz({}, fuzzUdta, .{ .corpus = try fuzz.seeds(arena_state.allocator(), &.{ udta, udta[8..] }) });
}

fn fuzzUdta(_: void, smith: *std.testing.Smith) !void {
    var buf: [4096]u8 = undefined;
    const bytes = fuzz.bytes(smith, &buf);
    for ([_]bool{ false, true }) |is_meta| {
        var info: Info = .{};
        parseContainer(&info, bytes, 1000, is_meta);
        try expectWithin(info, bytes, 1000);
    }
}

/// That `info`'s cover lies within `bytes` (at `base` in its file), and its
/// texts are UTF-8 of `max_text` at most.
fn expectWithin(info: Info, bytes: []const u8, base: u64) !void {
    if (info.cover) |c| {
        try std.testing.expect(c.offset >= base and c.offset - base <= bytes.len and c.length <= bytes.len - (c.offset - base));
    }
    for ([_]?[]const u8{ info.title, info.genre, info.released, info.sort_name, info.sort_show, info.description, info.show, info.network }) |text| if (text) |t| {
        try std.testing.expect(t.len <= max_text and std.unicode.utf8ValidateSlice(t));
    };
}

test "a text of max_text is kept, one byte longer left unread" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const longer = try arena_state.allocator().alloc(u8, max_text + 1);
    @memset(longer, 'a');
    var info: Info = .{};
    setItem(&info, "ldes".*, 1, longer[0..max_text], 0);
    try std.testing.expectEqual(@as(usize, max_text), info.description.?.len);
    setItem(&info, "\xa9nam".*, 1, longer, 0);
    try std.testing.expectEqual(@as(?[]const u8, null), info.title);
}

test "a busy server isn't a verdict on the file" {
    try std.testing.expectEqual(error.ServerUnavailable, statusError(.service_unavailable));
    try std.testing.expectEqual(error.ServerUnavailable, statusError(.too_many_requests));
    try std.testing.expectEqual(error.NoRanges, statusError(.ok));
    try std.testing.expectEqual(error.NoRanges, statusError(.not_found));
}
