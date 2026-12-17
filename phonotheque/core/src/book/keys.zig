//! A track's keys, from what its file says (its tags and encoding), its
//! path standing in only for what its tags lack: the book
//! `a/<author>/<title>`, its variant `/<encoding>`, and the track
//! `/<disc-track>`. Its narrator isn't in them: one recording's may differ
//! by track (a story each), so two recordings in one encoding meet.

const std = @import("std");
const track_ = @import("../audio/track.zig");
const Track = track_.Track;

/// What a path suggests, for what tags lack: a collection's layout is its
/// keeper's own, so none of it is taken over a tag.
pub const Hints = struct {
    author: ?[]const u8 = null,
    album: ?[]const u8 = null,
    series: ?[]const u8 = null,
    place: ?[]const u8 = null,
    disc: ?u32 = null,
    track: ?u32 = null,
    title: ?[]const u8 = null,
};

/// `Author/[Series/][N. ]Title/[D-]NN Name.ext`, read from the end: the
/// file's name, its folder (the book), and above it a series (if the book's
/// folder is numbered) and the author.
pub fn hints(path: []const u8) Hints {
    var h: Hints = .{};
    const name = std.fs.path.stem(path);
    var rest = name;
    // `1-01 `, `04 `, `04. `, `04 - `.
    if (leadingNumber(rest)) |n| {
        rest = rest[n.len..];
        if (rest.len > 0 and rest[0] == '-') {
            if (leadingNumber(rest[1..])) |m| {
                h.disc = n.value;
                h.track = m.value;
                rest = rest[1 + m.len ..];
            } else h.track = n.value;
        } else h.track = n.value;
        rest = std.mem.trimStart(u8, rest, " .-_");
    }
    h.title = if (rest.len > 0) rest else name;
    const book_dir = std.fs.path.dirname(path) orelse return h;
    var book = std.fs.path.basename(book_dir);
    const above = std.fs.path.dirname(book_dir);
    if (numbered(book)) |n| {
        h.place = book[0..n.number_len];
        book = book[n.rest..];
        if (above) |s| {
            h.series = std.fs.path.basename(s);
            if (std.fs.path.dirname(s)) |a| h.author = std.fs.path.basename(a);
        }
    } else if (above) |a| h.author = std.fs.path.basename(a);
    h.album = book;
    return h;
}

const Leading = struct { value: u32, len: usize };

fn leadingNumber(s: []const u8) ?Leading {
    var i: usize = 0;
    while (i < s.len and std.ascii.isDigit(s[i])) i += 1;
    if (i == 0 or i > 6) return null;
    return .{ .value = std.fmt.parseInt(u32, s[0..i], 10) catch return null, .len = i };
}

/// A series' book's folder, `3. Title` or `3.5. Title`: its number's length,
/// and where its title starts.
fn numbered(s: []const u8) ?struct { number_len: usize, rest: usize } {
    var i: usize = 0;
    while (i < s.len and (std.ascii.isDigit(s[i]) or (s[i] == '.' and i + 1 < s.len and std.ascii.isDigit(s[i + 1])))) i += 1;
    if (i == 0 or i + 2 > s.len or s[i] != '.' or s[i + 1] != ' ') return null;
    return .{ .number_len = i, .rest = i + 2 };
}

/// A track's keys.
pub const Keys = struct {
    book: []const u8,
    variant: []const u8,
    track: []const u8,
};

/// `t`'s keys, from its tags, else `h`; null if it names no author or title.
pub fn keysOf(arena: std.mem.Allocator, t: Track, h: Hints) !?Keys {
    const author = try normalize(arena, t.album_artist orelse t.artist orelse h.author orelse return null);
    const title = try normalize(arena, t.album orelse h.album orelse return null);
    if (author.len == 0 or title.len == 0) return null;
    const book = try std.mem.concat(arena, u8, &.{ "a/", author, "/", title });
    const variant = try std.mem.concat(arena, u8, &.{ book, "/", try track_.encoding(arena, t) });
    const disc = t.disc orelse h.disc orelse 1;
    const number = t.track orelse h.track;
    const which = if (number) |n|
        (if (disc > 1) try std.fmt.allocPrint(arena, "{d}-{d}", .{ disc, n }) else try std.fmt.allocPrint(arena, "{d}", .{n}))
    else
        try normalize(arena, t.title orelse h.title orelse return null);
    if (which.len == 0) return null;
    return .{ .book = book, .variant = variant, .track = try std.mem.concat(arena, u8, &.{ variant, "/", which }) };
}

/// A track's place in its variant's order, as it plays, by its key's last
/// part (`Keys.track`'s `<disc-track>`): `4` as disc 1, track 4; `2-4`;
/// else last (a track named, not numbered), its key then telling them apart.
pub fn order(which_: []const u8) [2]u32 {
    // Freight's `~2`, a second copy at one key in one source, beside it.
    const which = which_[0 .. std.mem.indexOfScalar(u8, which_, '~') orelse which_.len];
    if (std.mem.indexOfScalar(u8, which, '-')) |dash| {
        const d = std.fmt.parseInt(u32, which[0..dash], 10) catch return .{ std.math.maxInt(u32), 0 };
        const t = std.fmt.parseInt(u32, which[dash + 1 ..], 10) catch return .{ std.math.maxInt(u32), 0 };
        return .{ d, t };
    }
    const t = std.fmt.parseInt(u32, which, 10) catch return .{ std.math.maxInt(u32), 0 };
    return .{ 1, t };
}

/// Whether track key `a` plays before `b` in their variant: by `order`
/// (disc, then track), then, among those alike (tracks without numbers,
/// named), by key with numbers as numbers (`natural`), as core/README.md's
/// Order says; then by bytes, so no two keys tie.
pub fn playsBefore(a: []const u8, b: []const u8) bool {
    const oa = order(lastPart(a));
    const ob = order(lastPart(b));
    if (oa[0] != ob[0]) return oa[0] < ob[0];
    if (oa[1] != ob[1]) return oa[1] < ob[1];
    return switch (natural(a, b)) {
        .lt => true,
        .gt => false,
        .eq => std.mem.order(u8, a, b) == .lt,
    };
}

fn lastPart(key: []const u8) []const u8 {
    return key[if (std.mem.lastIndexOfScalar(u8, key, '/')) |i| i + 1 else 0..];
}

/// Two texts compared with each run of digits as the number it is ("part-2"
/// before "part-10"), any other byte as itself; numbers equal in value
/// ("02", "2") as equal, `playsBefore` telling them apart by bytes.
pub fn natural(a: []const u8, b: []const u8) std.math.Order {
    var i: usize = 0;
    var j: usize = 0;
    while (i < a.len and j < b.len) {
        if (std.ascii.isDigit(a[i]) and std.ascii.isDigit(b[j])) {
            const x = digitRun(a, &i);
            const y = digitRun(b, &j);
            // Fewer significant digits is smaller; as many, by their digits.
            if (x.len != y.len) return std.math.order(x.len, y.len);
            const o = std.mem.order(u8, x, y);
            if (o != .eq) return o;
            continue;
        }
        if (a[i] != b[j]) return std.math.order(a[i], b[j]);
        i += 1;
        j += 1;
    }
    return std.math.order(a.len - i, b.len - j);
}

/// The run of digits at `at.*`, less its leading zeros, `at.*` moved past it.
fn digitRun(s: []const u8, at: *usize) []const u8 {
    while (at.* < s.len and s[at.*] == '0') at.* += 1;
    const start = at.*;
    while (at.* < s.len and std.ascii.isDigit(s[at.*])) at.* += 1;
    return s[start..at.*];
}

test "tracks in order, disc before track" {
    try std.testing.expectEqual([2]u32{ 1, 4 }, order("4"));
    try std.testing.expectEqual([2]u32{ 2, 1 }, order("2-1"));
    try std.testing.expect(order("intro")[0] == std.math.maxInt(u32));
    try std.testing.expectEqual([2]u32{ 1, 4 }, order("4~2"));
}

test "numbers as numbers" {
    try std.testing.expectEqual(std.math.Order.lt, natural("part-2", "part-10"));
    try std.testing.expectEqual(std.math.Order.gt, natural("part-10", "part-9"));
    try std.testing.expectEqual(std.math.Order.eq, natural("part-02", "part-2"));
    try std.testing.expectEqual(std.math.Order.lt, natural("part", "part-1"));
    try std.testing.expectEqual(std.math.Order.lt, natural("a-9-b", "a-10-a"));
    try std.testing.expectEqual(std.math.Order.lt, natural("epilogue", "prologue"));
    try std.testing.expectEqual(std.math.Order.lt, natural("0", "00000000000000000000000000001"));
}

test "tracks without numbers play by name, numbers as numbers" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // Untagged, named alone: "Part 2" before "Part 10", numbered tracks first.
    var named: [4][]const u8 = undefined;
    for (&named, [_][]const u8{ "Part 10.mp3", "Part 2.mp3", "01 Prologue.mp3", "Part 1.mp3" }) |*k, name| {
        const path = try std.mem.concat(a, u8, &.{ "Hugh Howey/Wool/", name });
        k.* = (try keysOf(a, .{ .codec = .mp3 }, hints(path))).?.track;
    }
    std.mem.sort([]const u8, &named, {}, struct {
        fn lt(_: void, x: []const u8, y: []const u8) bool {
            return playsBefore(x, y);
        }
    }.lt);
    try std.testing.expectEqualStrings("1", lastPart(named[0]));
    try std.testing.expectEqualStrings("part-1", lastPart(named[1]));
    try std.testing.expectEqualStrings("part-2", lastPart(named[2]));
    try std.testing.expectEqualStrings("part-10", lastPart(named[3]));
}

test "untagged tracks numbered by their files' names play by number" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var numbered_: [4][]const u8 = undefined;
    for (&numbered_, [_][]const u8{ "10 Ten.mp3", "2 Two.mp3", "1-03 Three.mp3", "2-01 Disc Two.mp3" }) |*k, name| {
        const path = try std.mem.concat(a, u8, &.{ "Hugh Howey/Wool/", name });
        k.* = (try keysOf(a, .{ .codec = .mp3 }, hints(path))).?.track;
    }
    std.mem.sort([]const u8, &numbered_, {}, struct {
        fn lt(_: void, x: []const u8, y: []const u8) bool {
            return playsBefore(x, y);
        }
    }.lt);
    try std.testing.expectEqualStrings("2", lastPart(numbered_[0]));
    try std.testing.expectEqualStrings("3", lastPart(numbered_[1]));
    try std.testing.expectEqualStrings("10", lastPart(numbered_[2]));
    try std.testing.expectEqualStrings("2-1", lastPart(numbered_[3]));
}

/// Lowercase ASCII letters and digits, accents folded, apostrophes and
/// periods dropped, anything else between them one hyphen; other scripts'
/// letters kept as they are.
pub fn normalize(arena: std.mem.Allocator, text: []const u8) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    var hyphen = false;
    var view = std.unicode.Utf8View.init(text) catch return normalizeBytes(arena, text);
    var it = view.iterator();
    while (it.nextCodepointSlice()) |cs| {
        const cp = std.unicode.utf8Decode(cs) catch continue;
        if (cp == '\'' or cp == '.' or cp == 0x2019) continue;
        const folded: []const u8 = if (cp < 0x80)
            (if (std.ascii.isAlphanumeric(@intCast(cp))) cs else "")
        else
            fold(cp) orelse (if (isLetterish(cp)) cs else "");
        if (folded.len == 0) {
            hyphen = true;
            continue;
        }
        if (hyphen and out.items.len > 0) try out.append(arena, '-');
        hyphen = false;
        for (folded) |c| try out.append(arena, if (c < 0x80) std.ascii.toLower(c) else c);
    }
    return out.items;
}

fn normalizeBytes(arena: std.mem.Allocator, text: []const u8) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    for (text) |c| if (std.ascii.isAlphanumeric(c)) try out.append(arena, std.ascii.toLower(c));
    return out.items;
}

/// Not punctuation or a space, beyond ASCII (dashes, quotes, and spaces
/// are; letters of other scripts aren't).
fn isLetterish(cp: u21) bool {
    return !((cp >= 0x2000 and cp <= 0x206f) or (cp >= 0x00a0 and cp <= 0x00bf) or cp == 0x00d7 or cp == 0x00f7 or (cp >= 0x3000 and cp <= 0x303f));
}

/// Latin letters with diacritics, as their base letters.
fn fold(cp: u21) ?[]const u8 {
    return switch (cp) {
        0xc0...0xc5, 0xe0...0xe5, 0x100...0x105 => "a",
        0xc6, 0xe6 => "ae",
        0xc7, 0xe7, 0x106...0x10d => "c",
        0xd0, 0xf0, 0x10e...0x111 => "d",
        0xc8...0xcb, 0xe8...0xeb, 0x112...0x11b => "e",
        0x11c...0x123 => "g",
        0xcc...0xcf, 0xec...0xef, 0x128...0x131 => "i",
        0xd1, 0xf1, 0x143...0x148 => "n",
        0xd2...0xd6, 0xd8, 0xf2...0xf6, 0xf8, 0x14c...0x151 => "o",
        0x152, 0x153 => "oe",
        0x154...0x159 => "r",
        0x15a...0x161, 0xdf => "s",
        0x162...0x167 => "t",
        0xd9...0xdc, 0xf9...0xfc, 0x168...0x173 => "u",
        0xdd, 0xfd, 0xff, 0x178 => "y",
        0x179...0x17e => "z",
        0x141, 0x142 => "l",
        else => null,
    };
}

/// A key's book: `a/<author>/<title>`, of a track's, a bonus's, or a
/// transcript's key below it.
pub fn bookOf(key: []const u8) []const u8 {
    var slashes: usize = 0;
    for (key, 0..) |ch, i| if (ch == '/') {
        slashes += 1;
        if (slashes == 3) return key[0..i];
    };
    return key;
}

/// A book's transcript's key, below its own: `<book>/t`.
pub const transcript_part = "t";

test "normalized" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try std.testing.expectEqualStrings("george-rr-martin", try normalize(a, "George R.R. Martin"));
    try std.testing.expectEqualStrings("is-everyone-hanging-out-without-me", try normalize(a, "Is Everyone Hanging Out Without Me?"));
    try std.testing.expectEqualStrings("is-everyone-hanging-out-without-me", try normalize(a, "Is Everyone Hanging Out Without Me_"));
    try std.testing.expectEqualStrings("fall-or-dodge-in-hell", try normalize(a, "Fall; Or, Dodge In Hell"));
    try std.testing.expectEqualStrings("memorys-legion", try normalize(a, "Memory\u{2019}s Legion"));
    try std.testing.expectEqualStrings("cafe-creme", try normalize(a, "Caf\u{e9} \u{2014} Cr\u{e8}me"));
}

test "a path's hints" {
    const h = hints("AAC iTunes Plus/George R.R. Martin/A Song of Ice and Fire/3. A Storm of Swords/46 Jaime 6.m4b");
    try std.testing.expectEqualStrings("George R.R. Martin", h.author.?);
    try std.testing.expectEqualStrings("A Song of Ice and Fire", h.series.?);
    try std.testing.expectEqualStrings("3", h.place.?);
    try std.testing.expectEqualStrings("A Storm of Swords", h.album.?);
    try std.testing.expectEqual(@as(?u32, 46), h.track);
    try std.testing.expectEqualStrings("Jaime 6", h.title.?);
    const d = hints("AIFF (in progress)/Daniel H. Pink/When/1-08 Chapter 1c.aif");
    try std.testing.expectEqual(@as(?u32, 1), d.disc);
    try std.testing.expectEqual(@as(?u32, 8), d.track);
    try std.testing.expectEqualStrings("Daniel H. Pink", d.author.?);
    try std.testing.expect(d.series == null);
}

test "tags win over paths, the narrator in no key" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const h = hints("AIFF/Elle Wiesel/Night/02 Chapter 1.aif");
    const k = (try keysOf(a, .{ .codec = .pcm, .artist = "Elie Wiesel", .album = "Night", .track = 2, .composer = "Hal" }, h)).?;
    try std.testing.expectEqualStrings("a/elie-wiesel/night/pcm/2", k.track);
    const one = (try keysOf(a, .{ .codec = .aac, .declared_bps = 256_000, .artist = "Hugh Howey", .album = "Wool", .track = 1, .composer = "Edoardo Ballerini" }, .{})).?;
    const other = (try keysOf(a, .{ .codec = .aac, .declared_bps = 256_000, .artist = "Hugh Howey", .album = "Wool", .track = 1, .composer = "Amanda Sayle" }, .{})).?;
    try std.testing.expectEqualStrings("a/hugh-howey/wool/aac-256/1", one.track);
    try std.testing.expectEqualStrings(one.track, other.track);
}

test "fuzz: any track's path gives hints, and keys or none" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    try std.testing.fuzz({}, fuzzHints, .{ .corpus = try @import("../fuzz.zig").seeds(arena.allocator(), &.{
        "George R. R. Martin/A Song of Ice and Fire/3. A Storm of Swords/1-04 The Wall.m4b",
        "Hugh Howey/Wool/04 - Casting Off.mp3",
        "Gabriel Garc\xc3\xada M\xc3\xa1rquez/Cien a\xc3\xb1os/999999 _.aif",
        "/./3.5. /-1-.mp3",
    }) });
}

fn fuzzHints(_: void, smith: *std.testing.Smith) !void {
    var buf: [4096]u8 = undefined;
    const path = buf[0..smith.slice(&buf)];
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const h = hints(path);
    const k = try keysOf(arena.allocator(), .{}, h) orelse return;
    try std.testing.expect(std.mem.startsWith(u8, k.track, k.variant) and std.mem.startsWith(u8, k.variant, k.book) and std.mem.startsWith(u8, k.book, "a/"));
}
