//! What players show, as JSON shapes: the grid's tiles, and one title's
//! detail, with its covers and copies as URLs. The C interface returns
//! them to the apps, and the command-line app's web client to browsers.

const std = @import("std");
const Db = @import("ferry").api.Collection;
const video = @import("../video/video.zig");
const art = @import("../art/art.zig");
const url = @import("ferry").net.url;
const order = @import("order.zig");
const tiles_ = @import("tiles.zig");
const sources_ = @import("freight").sources;
const titles = @import("../video/titles.zig");
const series = @import("series.zig");
pub const Summary = series.Summary;
pub const Credited = series.Credited;
const height = video.height;
/// Freight over a collection, as Cinematheque gives it.
const freightOf = @import("../app/app.zig").freight;

/// A cover: its byte range at `url`, and the same range at `others`, in
/// order, the same file at other sources (see `coverJson`).
pub const CoverJson = struct { url: []const u8, others: []const []const u8, offset: u64, length: u64, stamp: []const u8 };
pub const TileJson = struct { key: []const u8, name: []const u8, year: ?u16, kind: titles.TitleKind, season: ?u16, cover: ?CoverJson, aspect: ?f64, watched: bool, progress: f64, elapsed: u64, runtime: u64, started: bool, items: usize, unavailable: bool, order: order.Order, details: []const u8 };

pub fn tiles(db: *Db, arena: std.mem.Allocator) ![]const TileJson {
    const bases = try sourceBases(db, arena);
    const list = try @import("tiles.zig").tiles(db, arena);
    const places = try order.orders(arena, list);
    const out = try arena.alloc(TileJson, list.len);
    for (list, out, places) |t, *o, place| o.* = .{
        .key = t.key,
        .name = t.name,
        .year = t.year,
        .kind = t.kind,
        .season = t.season,
        .cover = if (t.cover) |c| try coverJson(arena, bases, c, t.holders) else null,
        .aspect = t.aspect,
        .watched = t.watched,
        .progress = t.progress,
        .elapsed = t.played,
        .runtime = t.total,
        .started = t.started,
        .items = t.items,
        .unavailable = t.unavailable,
        .order = place,
        .details = t.details,
    };
    return out;
}

fn sourceBases(db: *Db, arena: std.mem.Allocator) !std.StringHashMapUnmanaged(sources_.Source) {
    var bases: std.StringHashMapUnmanaged(sources_.Source) = .empty;
    for (try sources_.sources(freightOf(db), arena)) |rp| try bases.put(arena, try arena.dupe(u8, &rp.id), rp);
    return bases;
}

/// How many places a cover gives, at most: its own and three others.
const max_cover_places = 4;

/// A cover's places: its own source's, if that's still in the library and
/// reached; then the same path at other sources holding its title's
/// copies (`holders`) there: an MP4's at the same path, an image in the
/// same folder or one holding it (a sidecar beside its videos), as a
/// source moved, or another holding the same files, has them. Available
/// ones first, servers' before devices'; at most `max_cover_places`, none
/// if there's no place.
fn coverJson(arena: std.mem.Allocator, bases: std.StringHashMapUnmanaged(sources_.Source), c: art.Cover, holders: []const tiles_.Holder) !?CoverJson {
    var places: std.ArrayList([]const u8) = .empty;
    var tried: std.StringHashMapUnmanaged(void) = .empty;
    try tried.put(arena, c.source, {});
    if (bases.get(c.source)) |rp| if (try rp.fileUrl(arena, c.path)) |u| try places.append(arena, u);
    const dir = std.fs.path.dirname(c.path) orelse "";
    const image = art.isImage(c.path);
    const sorted = try arena.dupe(tiles_.Holder, holders);
    std.mem.sort(tiles_.Holder, sorted, bases, struct {
        fn less(b: std.StringHashMapUnmanaged(sources_.Source), x: tiles_.Holder, y: tiles_.Holder) bool {
            if (x.unavailable != y.unavailable) return !x.unavailable;
            const x_device = if (b.get(x.source)) |s| s.device else true;
            const y_device = if (b.get(y.source)) |s| s.device else true;
            return !x_device and y_device;
        }
    }.less);
    for (sorted) |h| {
        if (places.items.len == max_cover_places) break;
        if (tried.contains(h.source)) continue;
        const there = if (image)
            dir.len == 0 or (std.mem.startsWith(u8, h.path, dir) and h.path.len > dir.len and h.path[dir.len] == '/')
        else
            std.mem.eql(u8, h.path, c.path);
        if (!there) continue;
        try tried.put(arena, h.source, {});
        const rp = bases.get(h.source) orelse continue;
        if (try rp.fileUrl(arena, c.path)) |u| try places.append(arena, u);
    }
    if (places.items.len == 0) return null;
    return .{ .url = places.items[0], .others = places.items[1..], .offset = c.offset, .length = c.length, .stamp = c.stamp };
}

pub const CopyJson = struct { url: []const u8, size: u64, mtime: []const u8, source: []const u8, unavailable: bool };
/// A quality: its `label` (as keyed), `name` (as its sources give it),
/// `short` name for a picker (see `shortNames`), and `height`, its
/// resolution's lines (2160 for 4K), if it says, for players to rank by.
/// A quality as players show it; whether Apple's players play one of its
/// copies, and one's there, as Play weighs it (`titles.weight`).
pub const QualityJson = struct { label: []const u8, name: []const u8, short: []const u8, height: ?u16, copies: []const CopyJson, plays: bool = false, present: bool = false };
/// An item, with what players call it, so none reads its key: an
/// episode's `season` and `number` (a special's number null; a dated one's
/// season its year, its number its month and day, and `aired` its date);
/// its `label` ("Episode 3", "Special", "March 12", or a version's name,
/// "Standard" or its edition); its `name` in a list ("3. Title", or a
/// special's or dated episode's title alone, else its label); and whether
/// it's `next`, the one Play plays of its season (or of the movie's
/// versions): the latest in progress, else the first unwatched after the
/// last watched, else the first unwatched, else the first; and the key of
/// the one played `after` it (see `markAfter`).
pub const ItemJson = struct {
    key: []const u8,
    season: ?u16,
    number: ?u16,
    aired: ?[]const u8,
    label: []const u8,
    name: []const u8,
    fields: std.json.ArrayHashMap([]const u8),
    qualities: []const QualityJson,
    position: u64,
    duration: u64,
    watched: bool,
    next: bool,
    /// A movie's item's version, its parts' alike ("Standard",
    /// "Extended"); empty for an episode.
    version: []const u8 = "",
    /// Whether it was described from one of its files as that file is now
    /// (its `read` field), else players describe it as it's shown.
    described: bool = false,
    /// The item that plays on after it, if any (`markAfter`).
    after: ?[]const u8 = null,
};

/// Whether an item's `read` field (see `art.itemRead`) is one of its
/// copies as it is now: a file changed since (retagged) reads again.
fn describedFrom(arena: std.mem.Allocator, read: ?[]const u8, qualities: []const titles.Quality) !bool {
    const r = read orelse return false;
    for (qualities) |q| for (q.copies.items) |c| {
        if (std.mem.eql(u8, r, try art.itemRead(arena, c.source, c.path, c.size, c.mtime))) return true;
    };
    return false;
}

pub const Title = struct {
    key: []const u8,
    name: []const u8,
    year: ?u16,
    fields: std.json.ArrayHashMap([]const u8),
    covers: std.json.ArrayHashMap(CoverJson),
    /// In order: each season's episodes by number, specials last; a movie's
    /// versions as they are.
    items: []const ItemJson,
    /// A series' seasons, in order, specials (0) last.
    seasons: []const u16,
    /// A series' whole (`series.Summary`); null for a movie.
    summary: ?series.Summary = null,
    /// Each of a series' `seasons`' own (`series.ofSeason`), in its order.
    season_summaries: []const series.Summary = &.{},
};

pub const UnavailableJson = struct { dir: []const u8, since: u64 };
pub const SourceJson = struct { id: []const u8, url: []const u8, address: ?[]const u8, path: []const []const u8, owner: ?[]const u8, quality_from: std.meta.Tag(video.QualityFrom), quality: []const u8, skip: []const u8, copies: i64, unavailable: []const UnavailableJson, managed: bool, last: ?LastJson };
/// A source's last crawl on this device (Freight's `LastCrawl`): when, how
/// it went by name (`crawled`, `away`, `failed`, `declined`), and a
/// failure's or a decline's reason in words, made here as it leaves the
/// process.
pub const LastJson = struct { ms: u64, outcome: std.meta.Tag(sources_.Outcome), reason: ?[]const u8 };

/// The sources, in the order to list them, each with how many copies it
/// holds (all counted at once), its unavailable directories, and its last
/// crawl here.
pub fn sources(db: *Db, arena: std.mem.Allocator) ![]const SourceJson {
    const list = try sources_.sources(freightOf(db), arena);
    const out = try arena.alloc(SourceJson, list.len);
    const counts = try sources_.copyCounts(db, arena);
    for (list, out) |s, *o| {
        const gone = try sources_.unavailableDirs(db, arena, &s.id);
        const unavailable = try arena.alloc(UnavailableJson, gone.len);
        for (gone, unavailable) |a, *u| u.* = .{ .dir = a.dir, .since = a.since_ms };
        o.* = .{
            .id = try arena.dupe(u8, &s.id),
            .url = s.url,
            .address = s.at(),
            .path = try sources_.shownPath(arena, s),
            .owner = if (s.owner) |key| try arena.dupe(u8, &std.fmt.bytesToHex(key, .lower)) else null,
            .quality_from = video.layoutOf(s).quality,
            .quality = switch (video.layoutOf(s).quality) {
                .named => |n| n,
                .path, .unknown => "",
            },
            .skip = video.layoutOf(s).skip,
            .copies = counts.get(&s.id) orelse 0,
            .unavailable = unavailable,
            .managed = s.managed,
            .last = if (try sources_.lastCrawl(db, arena, s.id)) |l| .{
                .ms = l.ms,
                .outcome = l.outcome,
                .reason = switch (l.outcome) {
                    .failed => |f| reason(f),
                    // A reason another build gave, which this one doesn't
                    // know, in words still.
                    .declined => |d| causeReason(d.cause) orelse "a newer device set something this one can't read: update this one",
                    .crawled, .away => null,
                },
            } else null,
        };
    }
    return out;
}

/// A failed crawl's reason, as a person reads it: by its cause where that
/// says more (a server's status, a name not found), else as Ferry's API
/// names it.
pub fn reason(f: sources_.Failure) []const u8 {
    if (causeReason(f.cause)) |words| return words;
    return switch (f.err) {
        error.Unreachable => "it couldn't be reached",
        error.TooMany => "the server lists far more than any library holds",
        error.TooDeep => "the server's folders nest too deeply",
        error.Refused => "the server answered with something that isn't a listing",
        error.Storage => "this device couldn't keep what it found",
        else => @errorName(f.err),
    };
}

/// A failed or declined crawl's cause, by its name, in words, if it's one
/// that says more than Ferry's API's error.
fn causeReason(name: []const u8) ?[]const u8 {
    const Cause = enum { NotFound, AccessDenied, ServerError, BadStatus, ConnectionRefused, ConnectionTimedOut, Timeout, UnknownHostName, NameServerFailure, TemporaryNameServerFailure, NetworkUnreachable, HostUnreachable, SyntaxError, UnexpectedToken, UnexpectedEndOfInput, RedirectedElsewhere, TooManyHttpRedirects, UnknownQualitySetting };
    const cause = std.meta.stringToEnum(Cause, name) orelse return null;
    return switch (cause) {
        .NotFound => "the server has nothing at that address",
        .AccessDenied => "the server refused access",
        .ServerError => "the server had a problem",
        .BadStatus => "the server answered unexpectedly",
        .ConnectionRefused => "nothing answered there (is the server running?)",
        .ConnectionTimedOut, .Timeout => "it didn't answer in time",
        .UnknownHostName, .NameServerFailure, .TemporaryNameServerFailure => "no server by that name was found",
        .NetworkUnreachable, .HostUnreachable => "it can't be reached from this network",
        .SyntaxError, .UnexpectedToken, .UnexpectedEndOfInput => "its listing couldn't be read",
        .RedirectedElsewhere, .TooManyHttpRedirects => "it sent this device to another server",
        .UnknownQualitySetting => "a newer device set its quality: update this one",
    };
}

pub fn title(db: *Db, arena: std.mem.Allocator, key: []const u8) !Title {
    const d = try titles.detail(db, arena, key) orelse return error.NoSuchTitle;
    const bases = try sourceBases(db, arena);
    const items = try arena.alloc(ItemJson, d.items.items.len);
    const parts = try partsOf(arena, d.items.items);
    for (d.items.items, items) |item, *io| {
        const qualities = try arena.alloc(QualityJson, item.qualities.items.len);
        for (item.qualities.items, qualities) |rn, *ro| {
            const copies = try arena.alloc(CopyJson, rn.copies.items.len);
            for (rn.copies.items, copies) |h, *c| {
                const rp = bases.get(h.source);
                c.* = .{ .url = if (rp) |b| (try b.fileUrl(arena, h.path)) orelse "" else "", .size = h.size, .mtime = h.mtime, .source = h.source, .unavailable = h.unavailable };
            }
            // The quality's name as its last copy's source gives one: its
            // folder's, or the source's; each a parse, so from the last back.
            var name = rn.label;
            var i = rn.copies.items.len;
            while (i > 0) {
                i -= 1;
                const h = rn.copies.items[i];
                const b = bases.get(h.source) orelse continue;
                switch (video.layoutOf(b).quality) {
                    .path => if ((try titles.named(arena, video.layoutOf(b), h.path)).folder) |f| {
                        name = f;
                        break;
                    },
                    .named => |n| {
                        name = n;
                        break;
                    },
                    .unknown => {},
                }
            }
            name = try fullName(arena, rn.label, name);
            const h = height(rn.label, name);
            const w = rn.weighed(h);
            ro.* = .{ .label = rn.label, .name = name, .short = "", .height = h, .copies = copies, .plays = w.plays, .present = w.present };
        }
        const code = episodeCode(item.key);
        const aired: ?[]const u8 = if (code) |c| if (c.season >= 1000 and c.number != null) try std.fmt.allocPrint(arena, "{d}-{d:0>2}-{d:0>2}", .{ c.season, c.number.? / 100, c.number.? % 100 }) else null else null;
        // A part named as such only beside another of its whole: an
        // episode whose file's name ends "(Part 2)", the second of a story
        // told in two episodes, is "Episode 13", not "Episode 13, Part 2".
        const label = if ((parts.get(wholeKey(item.key)) orelse 0) > 1)
            try itemLabel(arena, item.key, item.fields, code)
        else
            try wholeLabel(arena, item.key, item.fields, code);
        const own = item.fields.get("title");
        io.* = .{
            .key = item.key,
            .season = if (code) |c| c.season else null,
            .number = if (code) |c| c.number else null,
            .aired = aired,
            .label = label,
            .name = if (code) |c|
                (if (c.season == 0 or aired != null) own orelse label else try std.fmt.allocPrint(arena, "{d}. {s}", .{ c.number orelse 0, own orelse label }))
            else
                label,
            .fields = .{ .map = item.fields },
            .qualities = qualities,
            .position = item.progress.position_ms,
            .duration = item.progress.duration_ms,
            .watched = item.progress.watched,
            .next = false,
            .version = if (code == null) try wholeLabel(arena, item.key, item.fields, null) else "",
            .described = try describedFrom(arena, item.fields.get("read"), item.qualities.items),
        };
    }
    try shortNames(arena, items);
    std.mem.sort(ItemJson, items, {}, inOrder);
    const seasons = try markNext(arena, items);
    markAfter(items);
    var fields: std.StringArrayHashMapUnmanaged([]const u8) = .empty;
    var covers: std.StringArrayHashMapUnmanaged(CoverJson) = .empty;
    // Its copies, for its covers' other places.
    var holders: std.ArrayList(tiles_.Holder) = .empty;
    for (d.items.items) |item| for (item.qualities.items) |q| for (q.copies.items) |h|
        try holders.append(arena, .{ .source = h.source, .path = h.path, .unavailable = h.unavailable });
    for (d.fields.keys(), d.fields.values()) |k, v| {
        // A cover's (`art`, `art:s01`), not another beginning so (`artist`).
        if (std.mem.eql(u8, k, "art") or std.mem.startsWith(u8, k, "art:")) {
            const c = art.Cover.parse(v) orelse continue;
            if (c.length == 0) continue;
            if (try coverJson(arena, bases, c, holders.items)) |cj| try covers.put(arena, k, cj);
        } else try fields.put(arena, k, v);
    }
    const is_series = std.mem.startsWith(u8, d.key, "t/s/");
    const season_summaries = try arena.alloc(series.Summary, if (is_series) seasons.len else 0);
    for (season_summaries, seasons[0..season_summaries.len]) |*o, s| o.* = try series.ofSeason(arena, items, fields, d.year, s);
    return .{
        .key = d.key,
        .name = d.name,
        .year = d.year,
        .fields = .{ .map = fields },
        .covers = .{ .map = covers },
        .items = items,
        .seasons = seasons,
        .summary = if (is_series) try series.of(arena, items, fields, d.year) else null,
        .season_summaries = season_summaries,
    };
}

/// An item key's season and number: `e/s03e17` (dated, `e/s2024e0312`),
/// or a special's `e/s00-<name>`, number null; null for a movie's version.
const Code = struct { season: u16, number: ?u16 };

fn episodeCode(key: []const u8) ?Code {
    if (!std.mem.startsWith(u8, key, "e/s")) return null;
    const rest = key[3..];
    var i: usize = 0;
    while (i < rest.len and std.ascii.isDigit(rest[i])) i += 1;
    const season = std.fmt.parseInt(u16, rest[0..i], 10) catch return null;
    if (i == rest.len or rest[i] != 'e') return .{ .season = season, .number = null };
    var j = i + 1;
    while (j < rest.len and std.ascii.isDigit(rest[j])) j += 1;
    return .{ .season = season, .number = std.fmt.parseInt(u16, rest[i + 1 .. j], 10) catch null };
}

const months = [_][]const u8{ "January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December" };

/// An item's key without its part: `e/s03e17/p/1` as `e/s03e17`.
pub fn wholeKey(key: []const u8) []const u8 {
    return key[0 .. std.mem.indexOf(u8, key, "/p/") orelse key.len];
}

/// How many of a title's items each whole (an episode, a version) has.
fn partsOf(arena: std.mem.Allocator, items: []const titles.Item) !std.StringHashMapUnmanaged(usize) {
    var counts: std.StringHashMapUnmanaged(usize) = .empty;
    for (items) |item| {
        const entry = try counts.getOrPut(arena, wholeKey(item.key));
        entry.value_ptr.* = if (entry.found_existing) entry.value_ptr.* + 1 else 1;
    }
    return counts;
}

/// What players call an item: "Episode 3", "Special", "March 12", or a
/// version's name ("Standard", or its edition as written); a part, with
/// its number ("Part 1" of a standard version, "Director's Cut, Part 1").
fn itemLabel(arena: std.mem.Allocator, key: []const u8, fields: std.StringArrayHashMapUnmanaged([]const u8), code: ?Code) ![]const u8 {
    const whole = try wholeLabel(arena, key, fields, code);
    const at = std.mem.indexOf(u8, key, "/p/") orelse return whole;
    const part = key[at + 3 ..];
    if (std.mem.eql(u8, whole, "Standard")) return std.fmt.allocPrint(arena, "Part {s}", .{part});
    return std.fmt.allocPrint(arena, "{s}, Part {s}", .{ whole, part });
}

fn wholeLabel(arena: std.mem.Allocator, key: []const u8, fields: std.StringArrayHashMapUnmanaged([]const u8), code: ?Code) ![]const u8 {
    if (code) |c| {
        const n = c.number orelse return "Special";
        if (c.season == 0) return "Special";
        if (c.season >= 1000 and n / 100 >= 1 and n / 100 <= 12) return std.fmt.allocPrint(arena, "{s} {d}", .{ months[n / 100 - 1], n % 100 });
        return std.fmt.allocPrint(arena, "Episode {d}", .{n});
    }
    if (fields.get("edition")) |e| return e;
    if (std.mem.startsWith(u8, key, "v/-")) return "Standard";
    // An edition's key, words capitalized ("v/directors-cut": "Directors Cut");
    // another device's shorter one ("x") whole.
    const start: usize = if (key.len >= 2) 2 else 0;
    const end = std.mem.indexOfScalarPos(u8, key, start, '/') orelse key.len;
    const out = try arena.dupe(u8, key[start..end]);
    for (out, 0..) |*ch, k| {
        if (ch.* == '-') ch.* = ' ';
        if (k == 0 or out[k - 1] == ' ') ch.* = std.ascii.toUpper(ch.*);
    }
    return out;
}

/// Each quality's short name for a picker: its resolution (2160p as 4K),
/// with HDR if it says so ("1080p", "4K HDR"); "Other" for one of unknown
/// quality; its full name where it gives no resolution; and where two of a
/// title's would read alike, each with what else its full name says, its
/// resolution and options (`--colorspace=bt709`) aside ("720p Very Fast"),
/// failing that with its options' values too, failing that its full name.
fn shortNames(arena: std.mem.Allocator, items: []ItemJson) !void {
    var labels: std.StringArrayHashMapUnmanaged([]const u8) = .empty;
    for (items) |it| for (it.qualities) |q| if (!labels.contains(q.label)) try labels.put(arena, q.label, q.name);
    const n = labels.count();
    const shorts = try arena.alloc([]const u8, n);
    for (labels.keys(), labels.values(), shorts) |label, full, *s| s.* = try short(arena, label, full);
    const plain = try arena.alloc([]const u8, n);
    for (labels.values(), shorts, plain) |full, s, *p|
        p.* = if (alike(shorts, s)) try withRest(arena, s, full, false) else s;
    const told = try arena.alloc([]const u8, n);
    for (labels.values(), shorts, plain, told) |full, s, p, *t|
        t.* = if (alike(plain, p)) try withRest(arena, s, full, true) else p;
    var names: std.StringHashMapUnmanaged([]const u8) = .empty;
    for (labels.keys(), labels.values(), told) |label, full, t|
        try names.put(arena, label, if (alike(told, t)) full else t);
    for (items) |it| for (it.qualities) |*q| {
        @constCast(q).short = names.get(q.label) orelse q.label;
    };
}

/// A quality's short name by its label alone, as a list of what's
/// downloaded shows it ("4K HDR", "1080p", "1080p 2", "Other"), where no
/// title's other qualities are at hand to tell it from: its full name
/// taken as its label.
pub fn shortName(arena: std.mem.Allocator, label: []const u8) ![]const u8 {
    return short(arena, label, label);
}

test "a cover gives the same file at other sources, its own first, a moved one's once its own is gone" {
    const Fixture = @import("../fixture.zig").Fixture;
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const fx = try Fixture.open(std.testing.io);
    defer fx.close();
    const r = fx.replica();
    const old = try video.addSource(fx.c, "http://nas/tv/", .{});
    const new = try video.addSource(fx.c, "http://nas2/tv/", .{});
    const elsewhere = try video.addSource(fx.c, "http://nas3/tv/", .{});
    const item = "t/m/alien/1979/v/-/r/-";
    try r.write(1, "t/m/alien/1979", "name", "Alien");
    for ([_][]const u8{ &old, &new }) |s|
        try r.write(1, item, try std.fmt.allocPrint(arena, "held:{s}", .{s}), "Alien (1979)/Alien (1979).m4v\t2\tt");
    // Another path there: not the same file.
    try r.write(1, item, try std.fmt.allocPrint(arena, "held:{s}", .{&elsewhere}), "Alien.m4v\t2\tt");
    try r.write(1, "t/m/alien/1979", "art", try (art.Cover{ .source = &old, .path = "Alien (1979)/Alien (1979).m4v", .offset = 9, .length = 9, .stamp = "2\tt" }).format(arena));
    const before = (try tiles(fx.c, arena))[0].cover.?;
    try std.testing.expectEqualStrings("http://nas/tv/Alien%20%281979%29/Alien%20%281979%29.m4v", before.url);
    try std.testing.expectEqual(@as(usize, 1), before.others.len);
    try std.testing.expectEqualStrings("http://nas2/tv/Alien%20%281979%29/Alien%20%281979%29.m4v", before.others[0]);
    // Its source removed (moved): the new's, at once.
    _ = try sources_.removeSource(freightOf(fx.c), arena, &old);
    const after = (try tiles(fx.c, arena))[0].cover.?;
    try std.testing.expectEqualStrings("http://nas2/tv/Alien%20%281979%29/Alien%20%281979%29.m4v", after.url);
    try std.testing.expectEqual(@as(usize, 0), after.others.len);
    // A sidecar's: at any source holding a copy in its folder or under it.
    try r.write(2, "t/m/alien/1979", "art", try (art.Cover{ .source = &old, .path = "Alien (1979)/poster.jpg", .offset = 0, .length = 9, .stamp = "9\tp\t2\tt" }).format(arena));
    // A field beginning as a cover's does (`artist`) is a field, not one.
    try r.write(2, "t/m/alien/1979", "artist", "Jerry Goldsmith");
    const detail = try title(fx.c, arena, "t/m/alien/1979");
    try std.testing.expectEqualStrings("Jerry Goldsmith", detail.fields.map.get("artist").?);
    try std.testing.expectEqual(null, detail.covers.map.get("artist"));
    const poster = detail.covers.map.get("art").?;
    try std.testing.expectEqualStrings("http://nas2/tv/Alien%20%281979%29/poster.jpg", poster.url);
    try std.testing.expectEqual(@as(usize, 0), poster.others.len);
}

test "a quality's short name by its label alone" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    try std.testing.expectEqualStrings("4K", try shortName(arena, "hq-2160p60-4k-hevc-surround"));
    try std.testing.expectEqualStrings("1080p", try shortName(arena, "hq-1080p30-surround-encoder-x265"));
    try std.testing.expectEqualStrings("4K HDR", try shortName(arena, "2160p-remux-hevc-hdr"));
    try std.testing.expectEqualStrings("1080p 2", try shortName(arena, "1080p~2"));
    try std.testing.expectEqualStrings("Other", try shortName(arena, "-"));
}

fn short(arena: std.mem.Allocator, label: []const u8, full: []const u8) ![]const u8 {
    // A duplicate (`1080p~2`), as its quality, numbered: "1080p 2".
    // Once: a label of many (`a~1~1~...`), written by another device,
    // can't recurse deep.
    const dup = duplicate(label);
    if (dup.n) |n| return std.fmt.allocPrint(arena, "{s} {s}", .{ try plainShort(arena, dup.base, full), n });
    return plainShort(arena, label, full);
}

fn plainShort(arena: std.mem.Allocator, label: []const u8, full: []const u8) ![]const u8 {
    if (std.mem.eql(u8, label, "-")) return "Other";
    const text = try std.ascii.allocLowerString(arena, try std.fmt.allocPrint(arena, "{s} {s}", .{ label, full }));
    const resolution: []const u8 = blk: {
        var i: usize = 0;
        while (i < text.len) : (i += 1) {
            var j = i;
            while (j < text.len and std.ascii.isDigit(text[j])) j += 1;
            if (j - i >= 3 and j - i <= 4 and j < text.len and text[j] == 'p' and (i == 0 or !std.ascii.isDigit(text[i - 1]))) {
                const digits = text[i..j];
                break :blk if (std.mem.eql(u8, digits, "2160")) "4K" else try std.fmt.allocPrint(arena, "{s}p", .{digits});
            }
            if (j > i) i = j;
        }
        if (std.mem.indexOf(u8, text, "4k") != null) break :blk "4K";
        return full;
    };
    const hdr = std.mem.indexOf(u8, text, "hdr") != null or std.mem.indexOf(u8, text, "dolby vision") != null or std.mem.indexOf(u8, text, "dovi") != null;
    return if (hdr) std.fmt.allocPrint(arena, "{s} HDR", .{resolution}) else resolution;
}

/// A label's quality, and if it's a duplicate's (`1080p~2`, a second file
/// of one quality in one source), its number.
fn duplicate(label: []const u8) struct { base: []const u8, n: ?[]const u8 } {
    const tilde = std.mem.lastIndexOfScalar(u8, label, '~') orelse return .{ .base = label, .n = null };
    const n = label[tilde + 1 ..];
    if (n.len == 0) return .{ .base = label, .n = null };
    for (n) |c| if (!std.ascii.isDigit(c)) return .{ .base = label, .n = null };
    return .{ .base = label[0..tilde], .n = n };
}

/// A quality's full name: as its sources give it, else its label's, an
/// unknown one's "Unknown quality"; a duplicate's, its quality's with its
/// number ("Unknown quality, copy 2").
fn fullName(arena: std.mem.Allocator, label: []const u8, name: []const u8) ![]const u8 {
    const dup = duplicate(label);
    var base = if (std.mem.eql(u8, name, label)) dup.base else name;
    if (std.mem.eql(u8, base, "-")) base = "Unknown quality";
    return if (dup.n) |n| std.fmt.allocPrint(arena, "{s}, copy {s}", .{ base, n }) else base;
}

/// Whether another of `names` reads as `name` does.
fn alike(names: []const []const u8, name: []const u8) bool {
    var count: usize = 0;
    for (names) |o| if (std.mem.eql(u8, o, name)) {
        count += 1;
    };
    return count > 1;
}

/// A short name with what else the full name says: its words but for a
/// resolution (`720p30`) and options (`--encoder=x265`), or with options'
/// values (x265) if asked.
fn withRest(arena: std.mem.Allocator, s: []const u8, full: []const u8, options: bool) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    try out.appendSlice(arena, s);
    var words = std.mem.tokenizeScalar(u8, full, ' ');
    while (words.next()) |w0| {
        var w = w0;
        if (std.mem.startsWith(u8, w, "-")) {
            if (!options) continue;
            if (std.mem.indexOfScalar(u8, w, '=')) |eq| w = w[eq + 1 ..];
        }
        if (isResolution(w) or w.len == 0) continue;
        try out.append(arena, ' ');
        try out.appendSlice(arena, w);
    }
    return out.items;
}

fn isResolution(w: []const u8) bool {
    var i: usize = 0;
    while (i < w.len and std.ascii.isDigit(w[i])) i += 1;
    if (i < 3 or i > 4 or i >= w.len or (w[i] != 'p' and w[i] != 'P')) return false;
    for (w[i + 1 ..]) |c| if (!std.ascii.isDigit(c)) return false;
    return true;
}

/// Episodes by season, specials last, then by number (a special without
/// one last), then key; a movie's versions keep their order.
fn inOrder(_: void, a: ItemJson, b: ItemJson) bool {
    const sa: u32 = if (a.season) |n| (if (n == 0) std.math.maxInt(u32) else n) else 0;
    const sb: u32 = if (b.season) |n| (if (n == 0) std.math.maxInt(u32) else n) else 0;
    if (sa != sb) return sa < sb;
    if (a.season == null) return false;
    const na: u32 = a.number orelse std.math.maxInt(u32);
    const nb: u32 = b.number orelse std.math.maxInt(u32);
    if (na != nb) return na < nb;
    return std.mem.lessThan(u8, a.key, b.key);
}

/// Marks each season's next item (and the movie's), as `ItemJson.next`
/// says; returns the seasons, in order.
fn markNext(arena: std.mem.Allocator, items: []ItemJson) ![]const u16 {
    var seasons: std.ArrayList(u16) = .empty;
    var start: usize = 0;
    while (start < items.len) {
        var end = start + 1;
        while (end < items.len and std.meta.eql(items[end].season, items[start].season)) end += 1;
        if (items[start].season) |n| try seasons.append(arena, n);
        const group = items[start..end];
        var pick: ?usize = null;
        for (group, 0..) |it, k| if (it.position > 0 and !it.watched) {
            pick = k;
        };
        if (pick == null) {
            var last: ?usize = null;
            for (group, 0..) |it, k| if (it.watched) {
                last = k;
            };
            const from = if (last) |l| l + 1 else 0;
            for (group[from..], from..) |it, k| if (!it.watched) {
                pick = k;
                break;
            };
            if (pick == null) for (group, 0..) |it, k| if (!it.watched) {
                pick = k;
                break;
            };
        }
        group[pick orelse 0].next = true;
        start = end;
    }
    return seasons.items;
}

/// Marks what plays on after each episode, as `ItemJson.after`: the next
/// in order, its season's next, else the next season's first (past a gap
/// in seasons' numbers), so a series plays on to its last episode; none
/// after that, nor after a special (season 0, ordered last) or into one,
/// nor after a movie's version.
fn markAfter(items: []ItemJson) void {
    for (items, 0..) |*item, i| {
        item.after = null;
        const season = item.season orelse continue;
        if (season == 0 or i + 1 == items.len) continue;
        const next = items[i + 1];
        if ((next.season orelse 0) == 0) continue;
        item.after = next.key;
    }
}

test "what plays on after each episode, across seasons, to the last" {
    const blank: ItemJson = .{ .key = "", .season = null, .number = null, .aired = null, .label = "", .name = "", .fields = .{}, .qualities = &.{}, .position = 0, .duration = 0, .watched = false, .next = false };
    const Ep = struct { key: []const u8, season: ?u16, number: ?u16 };
    // Seasons 1, 2, and 4 (no 3), a special, out of order.
    const eps = [_]Ep{
        .{ .key = "e/s04e01", .season = 4, .number = 1 },
        .{ .key = "e/s00-pilot", .season = 0, .number = null },
        .{ .key = "e/s01e02", .season = 1, .number = 2 },
        .{ .key = "e/s02e01", .season = 2, .number = 1 },
        .{ .key = "e/s01e01", .season = 1, .number = 1 },
        .{ .key = "e/s02e02", .season = 2, .number = 2 },
        .{ .key = "e/s04e02", .season = 4, .number = 2 },
    };
    var items: [eps.len]ItemJson = @splat(blank);
    for (eps, &items) |e, *item| {
        item.key = e.key;
        item.season = e.season;
        item.number = e.number;
    }
    std.mem.sort(ItemJson, &items, {}, inOrder);
    markAfter(&items);
    const want = [_]struct { []const u8, ?[]const u8 }{
        .{ "e/s01e01", "e/s01e02" },
        // A season's last, the next season's first.
        .{ "e/s01e02", "e/s02e01" },
        .{ "e/s02e01", "e/s02e02" },
        // Past the gap: season 4's first.
        .{ "e/s02e02", "e/s04e01" },
        .{ "e/s04e01", "e/s04e02" },
        // The series' last: nothing, not the special after it.
        .{ "e/s04e02", null },
        // A special: nothing.
        .{ "e/s00-pilot", null },
    };
    for (want, items) |w, item| {
        try std.testing.expectEqualStrings(w[0], item.key);
        if (w[1]) |a| try std.testing.expectEqualStrings(a, item.after.?) else try std.testing.expect(item.after == null);
    }

    // A movie's versions: nothing after either.
    var versions = [_]ItemJson{ blank, blank };
    versions[0].key = "v/-";
    versions[1].key = "v/extended";
    markAfter(&versions);
    try std.testing.expect(versions[0].after == null and versions[1].after == null);

    // A series of specials alone, and one episode alone: nothing.
    var lone = [_]ItemJson{blank};
    lone[0].key = "e/s01e01";
    lone[0].season = 1;
    lone[0].number = 1;
    markAfter(&lone);
    try std.testing.expect(lone[0].after == null);
}

test "items in order, each season's next, and qualities' heights" {
    const gpa = std.testing.allocator;
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const blank: ItemJson = .{ .key = "", .season = null, .number = null, .aired = null, .label = "", .name = "", .fields = .{}, .qualities = &.{}, .position = 0, .duration = 0, .watched = false, .next = false };
    var items = [_]ItemJson{ blank, blank, blank, blank, blank };
    items[0].key = "e/s00-pilot";
    items[0].season = 0;
    items[1].key = "e/s01e03";
    items[1].season = 1;
    items[1].number = 3;
    items[2].key = "e/s01e01";
    items[2].season = 1;
    items[2].number = 1;
    items[2].watched = true;
    items[3].key = "e/s01e02";
    items[3].season = 1;
    items[3].number = 2;
    items[4].key = "e/s02e01";
    items[4].season = 2;
    items[4].number = 1;
    // Episode 1 watched: 2, after it, is next.
    std.mem.sort(ItemJson, &items, {}, inOrder);
    try std.testing.expectEqualStrings("e/s01e01", items[0].key);
    try std.testing.expectEqualStrings("e/s00-pilot", items[4].key);
    const seasons = try markNext(arena, &items);
    try std.testing.expectEqualSlices(u16, &.{ 1, 2, 0 }, seasons);
    try std.testing.expect(items[1].next and !items[0].next and !items[2].next);
    // 3 watched too, 2 skipped: nothing's after the last watched, so the
    // first unwatched, 2.
    items[1].next = false;
    items[2].watched = true;
    _ = try markNext(arena, &items);
    try std.testing.expect(items[1].next);
    // In progress wins.
    items[1].next = false;
    items[2].watched = false;
    items[2].position = 60_000;
    _ = try markNext(arena, &items);
    try std.testing.expect(items[2].next);

    try std.testing.expectEqual(@as(?u16, 1080), height("1080p", "HQ 1080p30 Surround"));
    try std.testing.expectEqual(@as(?u16, 2160), height("-", "4K HDR"));
    try std.testing.expectEqual(@as(?u16, null), height("-", "-"));
}

test "an item is described as of the file it was read from, so a retagged one reads again" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var q: titles.Quality = .{ .label = "-" };
    try q.copies.append(arena, .{ .source = "s1", .path = "Show/Show 101.m4v", .size = 10, .mtime = "2026-06-04T19:51:29Z" });
    const qualities = [_]titles.Quality{q};
    try std.testing.expect(!try describedFrom(arena, null, &qualities));
    const read = try art.itemRead(arena, "s1", "Show/Show 101.m4v", 10, "2026-06-04T19:51:29Z");
    try std.testing.expect(try describedFrom(arena, read, &qualities));
    qualities[0].copies.items[0].size = 11;
    try std.testing.expect(!try describedFrom(arena, read, &qualities));
}

test "items' labels and names, and qualities' short names" {
    const gpa = std.testing.allocator;
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var none: std.StringArrayHashMapUnmanaged([]const u8) = .empty;
    try std.testing.expectEqualStrings("Episode 17", try itemLabel(arena, "e/s03e17", none, episodeCode("e/s03e17")));
    try std.testing.expectEqualStrings("Special", try itemLabel(arena, "e/s00-the-gathering", none, episodeCode("e/s00-the-gathering")));
    try std.testing.expectEqualStrings("March 12", try itemLabel(arena, "e/s2024e0312", none, episodeCode("e/s2024e0312")));
    try std.testing.expectEqualStrings("Standard", try itemLabel(arena, "v/-", none, null));
    try std.testing.expectEqualStrings("Directors Cut", try itemLabel(arena, "v/directors-cut", none, null));
    try std.testing.expectEqualStrings("Part 2", try itemLabel(arena, "v/-/p/2", none, null));
    try std.testing.expectEqualStrings("Directors Cut, Part 1", try itemLabel(arena, "v/directors-cut/p/1", none, null));
    try std.testing.expectEqualStrings("Episode 17, Part 1", try itemLabel(arena, "e/s03e17/p/1", none, episodeCode("e/s03e17/p/1")));
    try none.put(arena, "edition", "Director's Cut");
    try std.testing.expectEqualStrings("Director's Cut", try itemLabel(arena, "v/directors-cut", none, null));
    // Another device's item of one letter (a copy `t/m/x/2000/x/r/1080p`).
    try std.testing.expectEqualStrings("X", try itemLabel(arena, "x", .empty, null));
    try std.testing.expectEqualStrings("", try itemLabel(arena, "", .empty, null));

    try std.testing.expectEqualStrings("4K HDR", try short(arena, "2160p-hdr", "2160p-hdr"));
    try std.testing.expectEqualStrings("Other", try short(arena, "-", "-"));
    try std.testing.expectEqualStrings("Other 2", try short(arena, "-~2", "Unknown quality, copy 2"));
    try std.testing.expectEqualStrings("1080p 2", try short(arena, "1080p~2", "1080p, copy 2"));
    try std.testing.expectEqualStrings("Unknown quality, copy 2", try fullName(arena, "-~2", "-~2"));
    try std.testing.expectEqualStrings("HQ 1080p30 Surround", try fullName(arena, "hq-1080p30-surround", "HQ 1080p30 Surround"));
    var qualities = [_]QualityJson{
        .{ .label = "a", .name = "HQ 720p30 Surround", .short = "", .height = 720, .copies = &.{} },
        .{ .label = "b", .name = "Very Fast 720p30 --colorspace=bt709", .short = "", .height = 720, .copies = &.{} },
        .{ .label = "c", .name = "HQ 1080p30 Surround --encoder=x265", .short = "", .height = 1080, .copies = &.{} },
    };
    var items = [_]ItemJson{.{ .key = "v/-", .season = null, .number = null, .aired = null, .label = "Standard", .name = "Standard", .fields = .{}, .qualities = &qualities, .position = 0, .duration = 0, .watched = false, .next = false }};
    try shortNames(arena, &items);
    try std.testing.expectEqualStrings("720p HQ Surround", qualities[0].short);
    try std.testing.expectEqualStrings("720p Very Fast", qualities[1].short);
    try std.testing.expectEqualStrings("1080p", qualities[2].short);
    // Told apart only by an option: its value.
    var by_option = [_]QualityJson{
        .{ .label = "a", .name = "HQ 1080p30 --encoder=x264", .short = "", .height = 1080, .copies = &.{} },
        .{ .label = "b", .name = "HQ 1080p30 --encoder=x265", .short = "", .height = 1080, .copies = &.{} },
    };
    items[0].qualities = &by_option;
    try shortNames(arena, &items);
    try std.testing.expectEqualStrings("1080p HQ x264", by_option[0].short);
    try std.testing.expectEqualStrings("1080p HQ x265", by_option[1].short);
}

test "fuzz: any item key and quality (another device's) is labeled and named" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    // An item's key, its quality's label, and its quality's name, by tabs.
    try std.testing.fuzz({}, fuzzLabels, .{ .corpus = try @import("../fuzz.zig").seeds(arena_state.allocator(), &.{
        "e/s03e17/p/1\t1080p~2\tHQ 1080p30 Surround --encoder=x265",
        "e/s2024e0312\t2160p-hdr\t2160p-hdr",
        "e/s00-the-gathering\t-\t-",
        "v/directors-cut\thq-720p30\tVery Fast 720p30 --colorspace=bt709",
        "v/-/p/2\t-~2\t4K Dolby Vision",
    }) });
}

fn fuzzLabels(_: void, smith: *std.testing.Smith) !void {
    var buf: [1024]u8 = undefined;
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var parts = std.mem.splitScalar(u8, @import("../fuzz.zig").bytes(smith, &buf), '\t');
    const key = parts.first();
    const label = parts.next() orelse "";
    const name = parts.rest();
    const code = episodeCode(key);
    _ = try itemLabel(arena, key, .empty, code);
    _ = try wholeLabel(arena, key, .empty, null);
    const full = try fullName(arena, label, name);
    _ = height(label, full);
    var qualities = [_]QualityJson{
        .{ .label = label, .name = full, .short = "", .height = null, .copies = &.{} },
        .{ .label = name, .name = label, .short = "", .height = null, .copies = &.{} },
    };
    var items = [_]ItemJson{.{ .key = key, .season = null, .number = null, .aired = null, .label = "", .name = "", .fields = .{}, .qualities = &qualities, .position = 0, .duration = 0, .watched = false, .next = false }};
    try shortNames(arena, &items);
}

test "a source's last crawl here, declined, says why in words, as a failure does" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const fx = try @import("../fixture.zig").Fixture.open(std.testing.io);
    defer fx.close();
    const id = try video.addSource(fx.c, "http://nas.local/Movies/", .{});
    try @import("freight").crawl.declineSource(fx.c, arena, id, error.UnknownQualitySetting);
    const last = (try sources(fx.c, arena))[0].last.?;
    try std.testing.expect(last.outcome == .declined);
    try std.testing.expectEqualStrings("a newer device set its quality: update this one", last.reason.?);
    // A reason this build doesn't know, in words, not by its name.
    try @import("freight").crawl.declineSource(fx.c, arena, id, error.SomeNewSetting);
    try std.testing.expectEqualStrings("a newer device set something this one can't read: update this one", (try sources(fx.c, arena))[0].last.?.reason.?);
}

test "a part is named as such only beside another of its whole" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const fx = try @import("../fixture.zig").Fixture.open(std.testing.io);
    defer fx.close();
    const r = fx.replica();
    // A story told in two episodes, the second's file ending "(Part 2)",
    // kept as its part 2 (`Archer 413 Sea Tunt (Part 2).m4v`).
    try r.write(1, "t/s/archer/-", "name", "Archer");
    try r.write(1, "t/s/archer/-/e/s04e12/r/-", "held:0123456789abcdef", "Archer/Archer 412 Sea Tunt (Part 1).m4v\t1\t-");
    try r.write(1, "t/s/archer/-/e/s04e13/p/2/r/-", "held:0123456789abcdef", "Archer/Archer 413 Sea Tunt (Part 2).m4v\t1\t-");
    // An episode in two files.
    try r.write(1, "t/s/archer/-/e/s04e14/p/1/r/-", "held:0123456789abcdef", "Archer/Archer S04E14 part1.m4v\t1\t-");
    try r.write(1, "t/s/archer/-/e/s04e14/p/2/r/-", "held:0123456789abcdef", "Archer/Archer S04E14 part2.m4v\t1\t-");
    const t = try title(fx.c, arena, "t/s/archer/-");
    var labels: std.StringHashMapUnmanaged([]const u8) = .empty;
    for (t.items) |it| try labels.put(arena, it.key, it.label);
    try std.testing.expectEqualStrings("Episode 12", labels.get("e/s04e12").?);
    try std.testing.expectEqualStrings("Episode 13", labels.get("e/s04e13/p/2").?);
    try std.testing.expectEqualStrings("Episode 14, Part 1", labels.get("e/s04e14/p/1").?);
    try std.testing.expectEqualStrings("Episode 14, Part 2", labels.get("e/s04e14/p/2").?);
}
