//! Books as they're shown: each with its variants, and a variant's tracks
//! in order on one timeline, its chapters (its tracks, or their markers)
//! placed on it.

const std = @import("std");
const ferry = @import("ferry");
const sources = @import("freight").sources;
const keys = @import("keys.zig");

pub const Chapter = struct { start_ms: u64, title: []const u8 };

pub const TrackView = struct {
    key: []const u8,
    order: [2]u32,
    title: []const u8,
    start_ms: u64,
    duration_ms: u64,
    copies: usize,
};

pub const Variant = struct {
    key: []const u8,
    encoding: []const u8,
    bytes: u64 = 0,
    /// Its chapters as found or set (`chapters`, a line each: ms into the
    /// variant, then its title), taking the place of its tracks' own; and
    /// how they were found (`chapters-by`: `spoken` or `hand`).
    found_chapters: []const u8 = "",
    found_by: []const u8 = "",
    /// Whether its tracks name its chapters: markers in any, or titles that
    /// say something apart from the book and their numbers.
    chapters_named: bool = false,
    duration_ms: u64 = 0,
    tracks: []const TrackView = &.{},
    chapters: []const Chapter = &.{},
};

pub const Book = struct {
    key: []const u8,
    name: []const u8 = "",
    authors: []const u8 = "",
    narrators: []const u8 = "",
    series: []const u8 = "",
    place: []const u8 = "",
    year: []const u8 = "",
    genre: []const u8 = "",
    description: []const u8 = "",
    /// Its cover as its crawl recorded it (its source, path, range, and
    /// stamp), new as its cover is; empty if it has none.
    art: []const u8 = "",
    bonuses: []const []const u8 = &.{},
    /// Whether a source holds its transcript (`/t`, a `.vtt.gz`).
    transcript: bool = false,
    variants: []const Variant = &.{},
};

/// Every book, in order by author, then series and place, then name.
pub fn books(db: anytype, arena: std.mem.Allocator) ![]Book {
    const entries = try db.scanAll(arena, "a/", &.{});
    var by_key: std.StringArrayHashMapUnmanaged(Building) = .empty;
    for (entries) |e| {
        const of = keys.bookOf(e.key);
        const gop = try by_key.getOrPut(arena, of);
        if (!gop.found_existing) gop.value_ptr.* = .{ .book = .{ .key = of } };
        try gop.value_ptr.take(arena, e);
    }
    var out: std.ArrayList(Book) = .empty;
    for (by_key.values()) |*b| {
        const finished = try b.finish(arena);
        // A book none of whose tracks a source holds now, left by a crawl
        // that filed them elsewhere.
        if (finished.variants.len > 0) try out.append(arena, finished);
    }
    std.mem.sort(Book, out.items, {}, before);
    return out.items;
}

/// One book, by its key.
pub fn book(db: anytype, arena: std.mem.Allocator, key: []const u8) !?Book {
    const prefix = try std.mem.concat(arena, u8, &.{ key, "/" });
    var b: Building = .{ .book = .{ .key = key } };
    for (try db.scanAll(arena, key, &.{})) |e| {
        if (!std.mem.eql(u8, e.key, key) and !std.mem.startsWith(u8, e.key, prefix)) continue;
        try b.take(arena, e);
    }
    if (!b.seen) return null;
    return try b.finish(arena);
}

fn before(_: void, a: Book, b: Book) bool {
    const by = [_][2][]const u8{ .{ a.authors, b.authors }, .{ withoutArticle(a.series), withoutArticle(b.series) } };
    for (by) |p| switch (std.ascii.orderIgnoreCase(p[0], p[1])) {
        .lt => return true,
        .gt => return false,
        .eq => {},
    };
    const pa = std.fmt.parseFloat(f64, a.place) catch std.math.inf(f64);
    const pb = std.fmt.parseFloat(f64, b.place) catch std.math.inf(f64);
    if (pa != pb) return pa < pb;
    return std.ascii.orderIgnoreCase(a.name, b.name) == .lt;
}

const TrackBuilding = struct { view: TrackView, markers: []const u8 = "" };

const Building = struct {
    book: Book,
    seen: bool = false,
    bonuses: std.ArrayList([]const u8) = .empty,
    variants: std.StringArrayHashMapUnmanaged(struct { v: Variant, tracks: std.ArrayList(TrackBuilding) = .empty }) = .empty,

    fn take(b: *Building, arena: std.mem.Allocator, e: ferry.api.Entry) !void {
        b.seen = true;
        const rest = if (e.key.len > b.book.key.len) e.key[b.book.key.len + 1 ..] else "";
        var parts: std.ArrayList([]const u8) = .empty;
        var it = std.mem.splitScalar(u8, rest, '/');
        if (rest.len > 0) while (it.next()) |p| try parts.append(arena, p);
        const p = parts.items;
        if (p.len == 0) {
            for (e.fields) |f| {
                const field = std.meta.stringToEnum(BookField, f.name) orelse continue;
                switch (field) {
                    inline else => |tag| @field(b.book, @tagName(tag)) = f.value,
                }
            }
        } else if (p.len == 2 and std.mem.eql(u8, p[0], "b")) {
            if (held(e) > 0) try b.bonuses.append(arena, p[1]);
        } else if (p.len == 1 and std.mem.eql(u8, p[0], keys.transcript_part)) {
            b.book.transcript = held(e) > 0;
        } else if (p.len == 1 or p.len == 2) {
            const vkey = e.key[0 .. b.book.key.len + 1 + p[0].len];
            const gop = try b.variants.getOrPut(arena, vkey);
            if (!gop.found_existing) gop.value_ptr.* = .{ .v = .{ .key = vkey, .encoding = p[0] } };
            if (p.len == 1) {
                for (e.fields) |f| {
                    if (std.mem.eql(u8, f.name, "bytes")) gop.value_ptr.v.bytes = std.fmt.parseInt(u64, f.value, 10) catch 0;
                    if (std.mem.eql(u8, f.name, "chapters")) gop.value_ptr.v.found_chapters = f.value;
                    if (std.mem.eql(u8, f.name, "chapters-by")) gop.value_ptr.v.found_by = f.value;
                }
            } else {
                const copies = held(e);
                if (copies == 0) return;
                var t: TrackBuilding = .{ .view = .{ .key = e.key, .order = order(p[1]), .title = p[1], .start_ms = 0, .duration_ms = 0, .copies = copies } };
                for (e.fields) |f| {
                    if (std.mem.eql(u8, f.name, "title")) t.view.title = f.value;
                    if (std.mem.eql(u8, f.name, "duration")) t.view.duration_ms = std.fmt.parseInt(u64, f.value, 10) catch 0;
                    if (std.mem.eql(u8, f.name, "markers")) t.markers = f.value;
                }
                try gop.value_ptr.tracks.append(arena, t);
            }
        }
    }

    fn finish(b: *Building, arena: std.mem.Allocator) !Book {
        var out = b.book;
        out.bonuses = b.bonuses.items;
        var variants: std.ArrayList(Variant) = .empty;
        for (b.variants.values()) |*vb| {
            if (vb.tracks.items.len == 0) continue;
            std.mem.sort(TrackBuilding, vb.tracks.items, {}, struct {
                fn lt(_: void, x: TrackBuilding, y: TrackBuilding) bool {
                    if (x.view.order[0] != y.view.order[0]) return x.view.order[0] < y.view.order[0];
                    if (x.view.order[1] != y.view.order[1]) return x.view.order[1] < y.view.order[1];
                    return std.mem.order(u8, x.view.key, y.view.key) == .lt;
                }
            }.lt);
            var v = vb.v;
            var tracks: std.ArrayList(TrackView) = .empty;
            var chapters: std.ArrayList(Chapter) = .empty;
            var at: u64 = 0;
            for (vb.tracks.items) |*t| {
                t.view.start_ms = at;
                try tracks.append(arena, t.view);
                if (t.markers.len > 0) {
                    var lines = std.mem.splitScalar(u8, t.markers, '\n');
                    while (lines.next()) |line| {
                        const tab = std.mem.indexOfScalar(u8, line, '\t') orelse continue;
                        const ms = std.fmt.parseInt(u64, line[0..tab], 10) catch continue;
                        try chapters.append(arena, .{ .start_ms = at +| ms, .title = line[tab + 1 ..] });
                    }
                } else try chapters.append(arena, .{ .start_ms = at, .title = t.view.title });
                at +|= t.view.duration_ms;
            }
            v.duration_ms = at;
            v.tracks = tracks.items;
            var marked = false;
            for (vb.tracks.items) |t| marked = marked or t.markers.len > 0;
            v.chapters_named = marked or try titlesName(arena, tracks.items, b.book.name);
            v.chapters = if (try parseChapters(arena, v.found_chapters, at)) |found| found else try joinRuns(arena, chapters.items);
            try variants.append(arena, v);
        }
        // Smallest first: the one to fetch.
        std.mem.sort(Variant, variants.items, {}, struct {
            fn lt(_: void, x: Variant, y: Variant) bool {
                return x.bytes < y.bytes;
            }
        }.lt);
        out.variants = variants.items;
        return out;
    }
};

const BookField = enum { name, authors, narrators, series, place, year, genre, description, art };

/// How many sources hold a copy at `e`.
fn held(e: ferry.api.Entry) usize {
    var n: usize = 0;
    for (e.fields) |f| {
        if (sources.copyIn(f.name, f.value) != null) n += 1;
    }
    return n;
}

/// A track's place in order: `4` as disc 1, track 4; `2-4`; else last.
fn order(which_: []const u8) [2]u32 {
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

/// Chapters as a variant's `chapters` field holds them (a line each: ms
/// into the variant, a tab, its title), in order, each within the variant's
/// length; null for none, or for one malformed, so its tracks' stand.
pub fn parseChapters(arena: std.mem.Allocator, text: []const u8, duration_ms: u64) !?[]const Chapter {
    if (text.len == 0) return null;
    var out: std.ArrayList(Chapter) = .empty;
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |line| {
        if (line.len == 0) continue;
        const tab = std.mem.indexOfScalar(u8, line, '\t') orelse return null;
        const ms = std.fmt.parseInt(u64, line[0..tab], 10) catch return null;
        if (ms >= @max(duration_ms, 1)) return null;
        if (out.items.len > 0 and ms <= out.items[out.items.len - 1].start_ms) return null;
        try out.append(arena, .{ .start_ms = ms, .title = line[tab + 1 ..] });
    }
    if (out.items.len == 0 or out.items[0].start_ms != 0) return null;
    return out.items;
}

/// Chapters with consecutive ones whose titles, less a part's suffix, read
/// alike joined into one, titled as the first less its suffix ("Chapter 3",
/// "Chapter 3 (Part 2)", "Chapter 3 (cont.)" as "Chapter 3"): a CD's tracks
/// cut every few minutes. As they are if titles name nothing apart from the
/// book (all of them joining into one, "Track 07" and the book's name with
/// a number), as then nothing tells the chapters apart.
pub fn joinRuns(arena: std.mem.Allocator, chapters: []const Chapter) ![]const Chapter {
    if (chapters.len < 2) return chapters;
    var out: std.ArrayList(Chapter) = .empty;
    var joined: std.ArrayList(bool) = .empty;
    var last: []const u8 = "";
    for (chapters) |c| {
        const key = try std.ascii.allocLowerString(arena, withoutPart(c.title));
        if (out.items.len > 0 and key.len > 0 and std.mem.eql(u8, key, last)) {
            joined.items[joined.items.len - 1] = true;
            continue;
        }
        try out.append(arena, c);
        try joined.append(arena, false);
        last = key;
    }
    if (out.items.len == 1) return chapters;
    // One that others joined is named less its suffix; one alone, as it is.
    for (out.items, joined.items) |*o, j| {
        if (j) o.title = withoutPart(o.title);
    }
    return out.items;
}

/// A chapter's title less what marks a part of it: a trailing "(cont.)",
/// "continued", "Part 2" or "Pt. 2" (when something's before it), "2 of 3",
/// "(2/3)", a letter after its number ("3a"), and a track's leading number
/// ("03 - "); as it is where nothing would be left.
pub fn withoutPart(title: []const u8) []const u8 {
    var t = std.mem.trim(u8, title, " ");
    // A leading track number: `03 `, `03 - `, `1-03 `, followed by more.
    {
        var i: usize = 0;
        while (i < t.len and (std.ascii.isDigit(t[i]) or t[i] == '-')) i += 1;
        if (i > 0 and std.ascii.isDigit(t[0])) {
            const rest = std.mem.trimStart(u8, t[i..], " -_.");
            if (rest.len > 0 and rest.len < t.len and i < t.len and (t[i] == ' ' or t[i] == '.' or t[i] == '_')) t = rest;
        }
    }
    var changed = true;
    while (changed) {
        changed = false;
        const was = t;
        t = trimEnd(t);
        for ([_][]const u8{ "(cont.)", "(cont)", "(continued)", "continued", "cont." }) |w| {
            if (endsWithIgnoreCase(t, w) and t.len > w.len) t = trimEnd(t[0 .. t.len - w.len]);
        }
        // `2 of 3`, `(2/3)`, `2/3`.
        if (stripCount(t)) |rest| t = rest;
        // `Part 2`, `Pt. 2`, `Pt 2`, `Part II`, after something.
        if (stripPart(t)) |rest| t = rest;
        // `3a` after a number: the letter.
        if (t.len >= 2 and std.ascii.isAlphabetic(t[t.len - 1]) and std.ascii.isDigit(t[t.len - 2])) t = t[0 .. t.len - 1];
        if (t.len == 0) return std.mem.trim(u8, title, " ");
        if (!std.mem.eql(u8, t, was)) changed = true;
    }
    return t;
}

/// `t` less trailing separators: spaces, ASCII punctuation that joins a
/// suffix, and the en and em dashes, matched whole (their bytes alone would
/// cut a letter's last byte).
fn trimEnd(t: []const u8) []const u8 {
    var s = t;
    while (true) {
        const was = s.len;
        s = std.mem.trimEnd(u8, s, " -:,;_([");
        for ([_][]const u8{ "–", "—" }) |d| {
            if (std.mem.endsWith(u8, s, d)) s = s[0 .. s.len - d.len];
        }
        if (s.len == was) return s;
    }
}

fn endsWithIgnoreCase(t: []const u8, w: []const u8) bool {
    return t.len >= w.len and std.ascii.eqlIgnoreCase(t[t.len - w.len ..], w);
}

/// `t` less a trailing `N of M`, `(N/M)`, or `N/M`, if what's before is
/// something.
fn stripCount(t: []const u8) ?[]const u8 {
    var s = std.mem.trimEnd(u8, t, " )]");
    var i = s.len;
    while (i > 0 and std.ascii.isDigit(s[i - 1])) i -= 1;
    if (i == s.len) return null;
    s = s[0..i];
    if (std.mem.endsWith(u8, s, "/")) {
        s = s[0 .. s.len - 1];
    } else if (endsWithIgnoreCase(s, " of ")) {
        s = s[0 .. s.len - 4];
    } else return null;
    var j = s.len;
    while (j > 0 and std.ascii.isDigit(s[j - 1])) j -= 1;
    if (j == s.len) return null;
    const rest = trimEnd(s[0..j]);
    return if (rest.len > 0) rest else null;
}

/// `t` less a trailing `Part 2`, `Pt. 2`, `Pt 2`, or `Part II`, if what's
/// before is something.
fn stripPart(full: []const u8) ?[]const u8 {
    const t = std.mem.trimEnd(u8, full, " )]");
    var i = t.len;
    while (i > 0 and (std.ascii.isDigit(t[i - 1]) or std.mem.indexOfScalar(u8, "IVXivx", t[i - 1]) != null)) i -= 1;
    if (i == t.len or i == 0 or t[i - 1] != ' ') return null;
    const s = std.mem.trimEnd(u8, t[0..i], " ");
    for ([_][]const u8{ "part", "pt.", "pt" }) |w| {
        if (endsWithIgnoreCase(s, w) and (s.len == w.len or s[s.len - w.len - 1] == ' ' or s[s.len - w.len - 1] == '(' or s[s.len - w.len - 1] == '-')) {
            const rest = trimEnd(s[0 .. s.len - w.len]);
            return if (rest.len > 0) rest else null;
        }
    }
    return null;
}

test "a chapter's title less a part's suffix" {
    const cases = [_][2][]const u8{
        .{ "Chapter 3 (Part 2)", "Chapter 3" },
        .{ "Chapter 3 - Part 2", "Chapter 3" },
        .{ "Chapter 3, Pt. 2", "Chapter 3" },
        .{ "Chapter 3 (cont.)", "Chapter 3" },
        .{ "Chapter 3 continued", "Chapter 3" },
        .{ "Chapter 3 (2 of 3)", "Chapter 3" },
        .{ "Chapter 3 (2/3)", "Chapter 3" },
        .{ "Chapter 3a", "Chapter 3" },
        .{ "03 - Chapter 3", "Chapter 3" },
        .{ "1-03 Chapter Three", "Chapter Three" },
        .{ "Chapter 12", "Chapter 12" },
        .{ "Part 2", "Part 2" },
        .{ "Part Two: The Ship", "Part Two: The Ship" },
        .{ "Chapter 7: Astrophage", "Chapter 7: Astrophage" },
        .{ "07", "07" },
        .{ "Chapter 3 – Part 2", "Chapter 3" },
        .{ "Voilà", "Voilà" },
    };
    for (cases) |c| try std.testing.expectEqualStrings(c[1], withoutPart(c[0]));
}

test "runs of tracks of one chapter joined; titles that name nothing left alone" {
    var state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer state.deinit();
    const a = state.allocator();
    const joined = try joinRuns(a, &.{
        .{ .start_ms = 0, .title = "Chapter 1" },
        .{ .start_ms = 100, .title = "Chapter 2 (Part 1)" },
        .{ .start_ms = 200, .title = "Chapter 2 (Part 2)" },
        .{ .start_ms = 300, .title = "Chapter 3" },
    });
    try std.testing.expectEqual(@as(usize, 3), joined.len);
    try std.testing.expectEqualStrings("Chapter 2", joined[1].title);
    try std.testing.expectEqual(@as(u64, 100), joined[1].start_ms);
    try std.testing.expectEqualStrings("Chapter 3", joined[2].title);
    try std.testing.expectEqualStrings("Chapter 1", joined[0].title);
    // The book's name and a number on each: one chapter, so left as tracks.
    const unnamed = try joinRuns(a, &.{
        .{ .start_ms = 0, .title = "Wool - 01" },
        .{ .start_ms = 100, .title = "Wool - 02" },
    });
    try std.testing.expectEqual(@as(usize, 2), unnamed.len);
    // Found chapters, in order from 0, or none.
    try std.testing.expectEqual(@as(usize, 2), (try parseChapters(a, "0\tPrologue\n5000\tChapter 1", 9000)).?.len);
    try std.testing.expect(try parseChapters(a, "5000\tChapter 1", 9000) == null);
    try std.testing.expect(try parseChapters(a, "0\tA\n9500\tB", 9000) == null);
}

/// Whether tracks' titles name chapters: some title says "chapter" or
/// names a section ("Chapter 7", "Prologue"), or, less the book's name, its
/// numbers, punctuation, and "track", "disc", and "cd", they say something
/// not all alike ("The Ship", "The Station"); not "Track 07", "<book> - 07",
/// "Disc 2 Track 3".
pub fn titlesName(arena: std.mem.Allocator, tracks: []const TrackView, book_name: []const u8) !bool {
    var first: ?[]const u8 = null;
    for (tracks) |t| {
        const left = try whatTitleSays(arena, t.title, book_name);
        if (left.len == 0) continue;
        // "Chapter 3" names one, though "Chapter 4" reads alike, numbers
        // gone; so do a book's sections.
        var words = std.mem.tokenizeScalar(u8, left, ' ');
        while (words.next()) |w| for (sections) |section| {
            if (std.mem.eql(u8, w, section)) return true;
        };
        if (first) |f| {
            if (!std.mem.eql(u8, f, left)) return true;
        } else first = left;
    }
    // One title saying something, the rest nothing or alike: alike names
    // nothing, but one alone (a single track) does.
    return first != null and tracks.len == 1;
}

/// Words that name a chapter or a book's section.
const sections = [_][]const u8{ "chapter", "prologue", "epilogue", "part", "interlude", "introduction", "foreword", "preface", "afterword", "acknowledgments", "acknowledgements" };

/// A title's words but the book's name's, numbers, and "track", "disc", and
/// "cd", lowercase, a space between.
fn whatTitleSays(arena: std.mem.Allocator, title: []const u8, book_name: []const u8) ![]const u8 {
    const lower = try std.ascii.allocLowerString(arena, title);
    const name = try std.ascii.allocLowerString(arena, book_name);
    const rest = if (name.len > 0) try std.mem.replaceOwned(u8, arena, lower, name, " ") else lower;
    var out: std.ArrayList(u8) = .empty;
    var words = std.mem.tokenizeAny(u8, rest, " \t-_.,:;()[]#/");
    while (words.next()) |w| {
        var digits = true;
        for (w) |c| digits = digits and std.ascii.isDigit(c);
        if (digits) continue;
        if (std.mem.eql(u8, w, "track") or std.mem.eql(u8, w, "disc") or std.mem.eql(u8, w, "cd")) continue;
        if (out.items.len > 0) try out.append(arena, ' ');
        try out.appendSlice(arena, w);
    }
    return out.items;
}

test "tracks' titles name chapters, or nothing" {
    var state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer state.deinit();
    const a = state.allocator();
    const tv = struct {
        fn of(titles: []const []const u8, arena: std.mem.Allocator) ![]const TrackView {
            const out = try arena.alloc(TrackView, titles.len);
            for (titles, out) |t, *o| o.* = .{ .key = "", .order = .{ 1, 1 }, .title = t, .start_ms = 0, .duration_ms = 0, .copies = 1 };
            return out;
        }
    }.of;
    try std.testing.expect(try titlesName(a, try tv(&.{ "Chapter 1", "Chapter 2" }, a), "Wool"));
    try std.testing.expect(try titlesName(a, try tv(&.{ "Prologue", "Chapter 1: Holden" }, a), "Abaddon's Gate"));
    try std.testing.expect(!try titlesName(a, try tv(&.{ "Track 01", "Track 02" }, a), "Wool"));
    try std.testing.expect(!try titlesName(a, try tv(&.{ "Abaddon's Gate - 01", "Abaddon's Gate - 02" }, a), "Abaddon's Gate"));
    try std.testing.expect(!try titlesName(a, try tv(&.{ "Disc 1 Track 3", "Disc 2 Track 1" }, a), "Dune"));
    try std.testing.expect(!try titlesName(a, try tv(&.{ "01", "02", "03" }, a), "Dune"));
}

/// A name less its leading article, as it sorts ("The Expanse" among the
/// E's), as Cinematheque orders titles; one that's only an article, as it
/// is.
pub fn withoutArticle(name: []const u8) []const u8 {
    for ([_][]const u8{ "the ", "a ", "an " }) |article| {
        if (name.len > article.len and std.ascii.startsWithIgnoreCase(name, article)) return name[article.len..];
    }
    return name;
}

test "a name sorts without its leading article" {
    try std.testing.expectEqualStrings("Expanse", withoutArticle("The Expanse"));
    try std.testing.expectEqualStrings("Song of Ice and Fire", withoutArticle("A Song of Ice and Fire"));
    try std.testing.expectEqualStrings("Ember in the Ashes", withoutArticle("an Ember in the Ashes"));
    try std.testing.expectEqualStrings("The", withoutArticle("The"));
    try std.testing.expectEqualStrings("Anathem", withoutArticle("Anathem"));
    try std.testing.expectEqualStrings("Theodore Boone", withoutArticle("Theodore Boone"));
}

test "tracks in order, disc before track" {
    try std.testing.expectEqual([2]u32{ 1, 4 }, order("4"));
    try std.testing.expectEqual([2]u32{ 2, 1 }, order("2-1"));
    try std.testing.expect(order("intro")[0] == std.math.maxInt(u32));
    try std.testing.expectEqual([2]u32{ 1, 4 }, order("4~2"));
}

test "fuzz: any chapters field gives chapters in order within the variant, or none" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    try std.testing.fuzz({}, fuzzChapters, .{ .corpus = try @import("../fuzz.zig").seeds(arena.allocator(), &.{
        "0\tOpening Credits\n120000\tChapter 1\n18446744073709551615\tLast",
        "0\tA\n\n5\t\n",
    }) });
}

fn fuzzChapters(_: void, smith: *std.testing.Smith) !void {
    var buf: [4096]u8 = undefined;
    const text = buf[0..smith.slice(&buf)];
    const duration = smith.value(u64);
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const chapters = try parseChapters(arena.allocator(), text, duration) orelse return;
    try std.testing.expect(chapters.len > 0 and chapters[0].start_ms == 0);
    for (chapters[1..], chapters[0 .. chapters.len - 1]) |c, prior| try std.testing.expect(c.start_ms > prior.start_ms and c.start_ms < @max(duration, 1));
}

test "durations and markers synced past any length add up to the longest, not past it" {
    const Field = ferry.api.Field;
    const Entry = ferry.api.Entry;
    const max = "18446744073709551615";
    const copy: Field = .{ .name = "held:s", .value = "a.mp3\t1\t0", .written_ms = 0 };
    const entries = [_]Entry{
        .{ .key = "a/hal/b", .fields = &.{.{ .name = "name", .value = "B", .written_ms = 0 }} },
        .{ .key = "a/hal/b/mp3-64", .fields = &.{} },
        .{ .key = "a/hal/b/mp3-64/1", .fields = &.{ copy, .{ .name = "duration", .value = max, .written_ms = 0 }, .{ .name = "markers", .value = max ++ "\tLate", .written_ms = 0 } } },
        .{ .key = "a/hal/b/mp3-64/2", .fields = &.{ copy, .{ .name = "duration", .value = max, .written_ms = 0 }, .{ .name = "markers", .value = max ++ "\tLater", .written_ms = 0 } } },
    };
    const Db = struct {
        fn scanAll(_: @This(), _: std.mem.Allocator, _: []const u8, _: []const []const u8) ![]const Entry {
            return &entries;
        }
    };
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const b = (try book(Db{}, arena.allocator(), "a/hal/b")).?;
    try std.testing.expectEqual(@as(u64, std.math.maxInt(u64)), b.variants[0].duration_ms);
}
