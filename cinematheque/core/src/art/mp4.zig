//! An MP4's cover and rudimentary metadata, as video reads them, by
//! Freight's reader (`freight.mp4`) over HTTP range requests, without
//! downloading its media: the items video names, `mvhd`'s duration, and
//! the cover's place, and a JPEG's shape read from its first bytes.

const std = @import("std");
const freight = @import("freight");
const reach = freight.reach;
const window = freight.window;
const jpeg = @import("jpeg.zig");
const itunes = @import("itunes.zig");
const tracks = @import("tracks.zig");
pub const Role = itunes.Role;
pub const TrackKind = tracks.Kind;

/// Where a cover's bytes are in the file, so any device can fetch them with
/// one range request.
pub const Cover = struct {
    offset: u64,
    length: u64,
    image: freight.mp4.Image,
    /// Its width and height, read from the image's first bytes (a JPEG's;
    /// none for a PNG or one that can't be read), so the image itself
    /// isn't kept.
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
    /// `©ART`: a music video's or concert's.
    artist: ?[]const u8 = null,
    /// `iTunEXTC`'s content rating ("PG-13").
    rating: ?[]const u8 = null,
    /// `iTunMOVI`'s.
    credits: itunes.Credits = .{},
    /// Its audio and subtitle tracks, a line each (tracks.zig).
    tracks: std.EnumArray(tracks.Kind, []const u8) = .initFill(""),
    /// The texts it holds but couldn't be read (over `max_text`, not
    /// UTF-8), so describing keeps what they were, not clearing them.
    unreadable: std.EnumSet(Text) = .empty,

    /// Its texts, by field: credits all `iTunMOVI`'s.
    pub const Text = enum { title, genre, released, sort_name, sort_show, show, network, artist, description, rating, credits };
};

/// The most of one text kept (a title, description, or the like): Freight
/// reads no longer value.
pub const max_text = freight.mp4.max_value;

pub const statusError = window.statusError;

/// Reads `url`'s cover and metadata. Fails with `error.NoRanges` if the
/// server ignores range requests, rather than downloading the file. What
/// it fetches (16 MiB at most, `window.max_fetched`) is held, in the
/// client's allocator, only until it's read: `arena` gets what was found,
/// the texts (`max_text` each) and the cover's place and shape.
pub fn read(arena: std.mem.Allocator, client: *std.http.Client, scope: reach.Scope, target: []const u8) !Info {
    var scratch: std.heap.ArenaAllocator = .init(client.allocator);
    defer scratch.deinit();
    var h: window.Http = .{ .client = client, .scope = scope, .uri = try std.Uri.parse(target) };
    var w = try window.Window.open(scratch.allocator(), h.fetcher(), null);
    return keep(arena, &w, try freight.mp4.read(&w));
}

/// What video reads of `found`, its texts copied into `arena`, so what
/// they were read from can go; and its cover's shape, from its first bytes.
fn keep(arena: std.mem.Allocator, w: *window.Window, found: freight.mp4.Info) !Info {
    var info: Info = .{ .duration_ms = found.duration_ms };
    const texts = .{
        .{ "title", "\xa9nam" },
        .{ "genre", "\xa9gen" },
        .{ "released", "\xa9day" },
        .{ "sort_name", "sonm" },
        .{ "sort_show", "sosn" },
        .{ "show", "tvsh" },
        .{ "network", "tvnn" },
        .{ "artist", "\xa9ART" },
    };
    inline for (texts) |t| if (found.item(t[1])) |i| {
        if (i.text()) |v| @field(info, t[0]) = try arena.dupe(u8, v) else info.unreadable.insert(@field(Info.Text, t[0]));
    };
    if (found.text("ldes") orelse found.text("desc")) |v| {
        info.description = try arena.dupe(u8, v);
    } else if (found.item("ldes") != null or found.item("desc") != null) info.unreadable.insert(.description);
    if (found.freeform("iTunEXTC")) |i| if (i.text()) |v| {
        if (itunes.rating(v)) |r| info.rating = try arena.dupe(u8, r);
    } else info.unreadable.insert(.rating);
    if (found.freeform("iTunMOVI")) |i| if (i.text()) |v| {
        info.credits = try itunes.credits(arena, v);
    } else info.unreadable.insert(.credits);
    info.tracks = try tracks.lines(arena, found.tracks);
    info.season = number(found, "tvsn");
    info.episode = number(found, "tves");
    if (found.cover) |c| {
        info.cover = .{ .offset = c.offset, .length = c.length, .image = c.image };
        // Its shape, if its first bytes come and say it: a failure to
        // fetch them loses the shape alone, not what's read.
        if (c.image == .jpeg) info.cover.?.shape = if (w.bytes(c.offset, @min(c.length, window.max_read))) |b| jpeg.size(b) catch null else |_| null;
    }
    return info;
}

/// An integer item's value: its last four bytes.
fn number(found: freight.mp4.Info, name: *const [4]u8) ?u32 {
    const v = (found.item(name) orelse return null).value orelse return null;
    return if (v.len >= 4) std.mem.readInt(u32, v[v.len - 4 ..][0..4], .big) else null;
}

/// An atom of `kind` holding `body`.
fn testAtom(arena: std.mem.Allocator, kind: *const [4]u8, body: []const u8) ![]u8 {
    var size: [4]u8 = undefined;
    std.mem.writeInt(u32, &size, @intCast(8 + body.len), .big);
    return std.mem.concat(arena, u8, &.{ &size, kind, body });
}

/// A freeform item (`----`): its mean, `com.apple.iTunes`, its name, and
/// its text.
fn testFreeform(arena: std.mem.Allocator, name: []const u8, value: []const u8) ![]u8 {
    return testAtom(arena, "----", try std.mem.concat(arena, u8, &.{
        try testAtom(arena, "mean", "\x00\x00\x00\x00com.apple.iTunes"),
        try testAtom(arena, "name", try std.mem.concat(arena, u8, &.{ "\x00\x00\x00\x00", name })),
        try testAtom(arena, "data", try std.mem.concat(arena, u8, &.{ "\x00\x00\x00\x01\x00\x00\x00\x00", value })),
    }));
}

/// An item: its `data` atom's type, its locale, then its value.
fn testItem(arena: std.mem.Allocator, name: *const [4]u8, kind: u8, value: []const u8) ![]u8 {
    return testAtom(arena, name, try testAtom(arena, "data", try std.mem.concat(arena, u8, &.{ &.{ 0, 0, 0, kind, 0, 0, 0, 0 }, value })));
}

test "video's items, its description ldes over desc, its credits and rating, and a JPEG cover's shape" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const ar = arena_state.allocator();
    const items = try std.mem.concat(ar, u8, &.{
        try testItem(ar, "\xa9nam", 1, "Serenity"),
        try testItem(ar, "desc", 1, "Short"),
        try testItem(ar, "ldes", 1, "Long"),
        try testItem(ar, "sosn", 1, "Firefly"),
        try testItem(ar, "tvsn", 21, &.{ 0, 0, 0, 1 }),
        try testItem(ar, "tves", 21, &.{ 0, 0, 0, 14 }),
        try testItem(ar, "covr", 13, @embedFile("testdata/pattern.jpg")),
        try testItem(ar, "\xa9ART", 1, "The Band"),
        try testFreeform(ar, "iTunEXTC", "mpaa|PG-13|300|"),
        try testFreeform(ar, "iTunMOVI", "<dict><key>directors</key><array><dict><key>name</key><string>Joss Whedon</string></dict></array></dict>"),
    });
    const meta = try testAtom(ar, "meta", try std.mem.concat(ar, u8, &.{ &.{ 0, 0, 0, 0 }, try testAtom(ar, "hdlr", &@as([25]u8, @splat(0))), try testAtom(ar, "ilst", items) }));
    var mvhd: [100]u8 = @splat(0);
    std.mem.writeInt(u32, mvhd[12..16], 1000, .big);
    std.mem.writeInt(u32, mvhd[16..20], 2_700_000, .big);
    const file = try std.mem.concat(ar, u8, &.{
        try testAtom(ar, "ftyp", "M4V \x00\x00\x00\x00"),
        try testAtom(ar, "moov", try std.mem.concat(ar, u8, &.{ try testAtom(ar, "mvhd", &mvhd), try testAtom(ar, "udta", meta) })),
    });
    var m: window.Memory = .{ .data = file };
    var w = m.window(ar);
    const info = try keep(ar, &w, try freight.mp4.read(&w));
    try std.testing.expectEqualStrings("Serenity", info.title.?);
    try std.testing.expectEqualStrings("Long", info.description.?);
    try std.testing.expectEqualStrings("Firefly", info.sort_show.?);
    try std.testing.expectEqual(@as(?u32, 1), info.season);
    try std.testing.expectEqual(@as(?u32, 14), info.episode);
    try std.testing.expectEqual(@as(?u64, 2_700_000), info.duration_ms);
    try std.testing.expectEqual(jpeg.Size{ .width = 80, .height = 120 }, info.cover.?.shape.?);
    try std.testing.expectEqualStrings("The Band", info.artist.?);
    try std.testing.expectEqualStrings("PG-13", info.rating.?);
    try std.testing.expectEqualStrings("Joss Whedon", info.credits.names.get(.directors));

    // The cover's bytes failing to come: its shape unknown, the rest kept.
    const Failing = struct {
        fn fetch(_: *anyopaque, _: std.mem.Allocator, _: u64, _: u64) anyerror!window.Fetched {
            return error.ConnectionRefused;
        }
    };
    w = m.window(ar);
    const found = try freight.mp4.read(&w);
    w.buf = &.{};
    w.fetcher = .{ .ctx = &m, .fetch = Failing.fetch };
    const shapeless = try keep(ar, &w, found);
    try std.testing.expectEqualStrings("Serenity", shapeless.title.?);
    try std.testing.expectEqual(@as(u64, @embedFile("testdata/pattern.jpg").len), shapeless.cover.?.length);
    try std.testing.expectEqual(@as(?jpeg.Size, null), shapeless.cover.?.shape);
}
