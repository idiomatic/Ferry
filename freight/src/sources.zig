//! A collection's sources and the copies filed from them, over Ferry's
//! API alone: reads through a collection or a reader (`db`, either), writes
//! through a collection, under Freight's content type's keys and
//! the app's items; what resolves or adds sources takes Freight over one
//! (`freight`), for its app's device scheme.
//!
//! Keys:
//! * the keys an app files copies at (its copy keys, as it lays them out), read
//!   by none here: field `held:<source>`, the source's path, size, and
//!   modification time, tab-separated, or empty once no longer held.
//! * `sources/<source>`: fields `url`, `name` (as its owner calls it),
//!   `managed` (a device's downloads),
//!   `crawled` (when last crawled whole), and `absent:<directory>` (when it
//!   was noticed, in milliseconds), for each directory that held files and
//!   lists none now, its copies kept; any other field is its app's own
//!   setting (`Source.settings`).
//! * `sources/crawl`: `every`, the library's crawl interval in hours.
//!   Both carried from an app's earlier suite by the device creating the
//!   library (`carried`), but a device's own sources and when each was
//!   crawled.
//! * `servers/<device>/`: `address`, where a device serves its own sources
//!   now, from that device alone.
//!
//! This device's own (local, never synced): `snapshot:<source>`, its last
//! listing; `crawl:<source>`, how its last crawl here went (`LastCrawl`);
//! `folders/here`, where it reaches its own sources while it serves them
//! to itself alone (`here_key`).

const std = @import("std");
const Io = std.Io;
const ferry = @import("ferry");
const api = ferry.api;
const url = ferry.net.url;
const source_url = @import("url.zig");
const Freight = @import("app.zig").Freight;
const Blake3 = std.crypto.hash.Blake3;

/// The prefix of devices' addresses (`servers/<device>/`).
pub const servers = "servers/";

/// Sources' keys, `sources/<id>`, Freight's content type's.
pub const key_prefix = "sources/";
/// The key of the library's crawl interval.
const crawl_key = key_prefix ++ "crawl";

/// The suite of `db`, a collection (or a reader, a collection that only
/// reads).
fn suiteOf(db: *api.Collection) *api.Suite {
    return db.suite;
}

/// A field of `fields` by name, if set.
fn field(fields: []const api.Field, name: []const u8) ?api.Field {
    for (fields) |f| if (std.mem.eql(u8, f.name, name)) return f;
    return null;
}

/// Every page of a scan, as one.
fn scanAll(db: anytype, arena: std.mem.Allocator, prefix: []const u8, fields: []const []const u8) ![]const api.Entry {
    return (try db.scan(arena, prefix, fields, null, std.math.maxInt(u32))).entries;
}

/// A local value, if set.
fn local(db: anytype, arena: std.mem.Allocator, key: []const u8) !?[]const u8 {
    return db.getLocal(arena, key) catch |e| return if (e == error.NoSuchKey) null else e;
}

/// One of a source's settings that's its app's, not Freight's:
/// a field of its key stored and synced unread.
pub const Setting = struct {
    name: []const u8,
    value: []const u8,
};

/// The library's sources as the device that creates a library carries
/// them from its app's earlier suite (Ferry's `Carry`): each with its
/// settings and name, but not a device's own (that device adds its folders
/// again) nor its downloads, and none as crawled, so the library's first
/// crawl takes each whole; the crawl interval too (`sources/crawl`).
pub fn carried(app: @import("app.zig").App) api.Carry.Shared {
    return .{ .prefix = key_prefix, .keep = keepCarried, .context = app.device_scheme };
}

fn keepCarried(arena: std.mem.Allocator, scheme: []const u8, key: []const u8, fields: []const api.Carry.Op) anyerror![]const api.Carry.Op {
    _ = key;
    var out: std.ArrayList(api.Carry.Op) = .empty;
    for (fields) |f| {
        if (std.mem.eql(u8, f.field, "managed") and f.value.len > 0) return &.{};
        if (std.mem.eql(u8, f.field, "url") and f.value.len > scheme.len and std.mem.startsWith(u8, f.value, scheme) and f.value[scheme.len] == ':') return &.{};
        if (std.mem.eql(u8, f.field, "crawled") or std.mem.startsWith(u8, f.field, "absent:")) continue;
        try out.append(arena, f);
    }
    return out.items;
}

test "sources carried: a server's with its settings, never as crawled; no device's own" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const keep = carried(.{ .device_scheme = "haldevice" });
    const op = struct {
        fn of(name: []const u8, value: []const u8) api.Carry.Op {
            return .{ .kind = .lww, .hlc = 1, .key = "sources/0123456789abcdef", .field = name, .value = value };
        }
    }.of;
    const server = try keep.keep.?(arena, keep.context, "sources/0123456789abcdef", &.{ op("absent:/Old/", "5"), op("crawled", "9"), op("skip", "1"), op("url", "http://hal.local/Video/") });
    try std.testing.expectEqual(@as(usize, 2), server.len);
    try std.testing.expectEqualStrings("skip", server[0].field);
    try std.testing.expectEqual(@as(usize, 0), (try keep.keep.?(arena, keep.context, "sources/0123456789abcdef", &.{op("url", "haldevice://0123/Movies/")})).len);
    try std.testing.expectEqual(@as(usize, 0), (try keep.keep.?(arena, keep.context, "sources/0123456789abcdef", &.{ op("managed", "1"), op("url", "http://x/") })).len);
}

/// The fields of a source's key that are Freight's: any other is
/// its app's setting.
fn ownSourceField(name: []const u8) bool {
    for ([_][]const u8{ "url", "name", "managed", "crawled" }) |f| if (std.mem.eql(u8, name, f)) return true;
    return std.mem.startsWith(u8, name, "absent:");
}

pub const Source = struct {
    id: [16]u8,
    url: []const u8,
    /// Its app's settings, any fields of its key but Freight's,
    /// set (not empty), by name.
    settings: []const Setting = &.{},
    /// A device's downloads (`managed`, see download.zig): its copies are
    /// written as files are fetched, at the keys they came from, so it
    /// isn't crawled.
    managed: bool = false,
    /// The device that wrote its address, whose it is (and whose downloads,
    /// if `managed`).
    owner: ?[32]u8 = null,
    /// When a device last crawled it whole (`crawled`, wall-clock
    /// milliseconds), so others who've synced since needn't again soon.
    crawled_ms: u64 = 0,
    /// What its owner calls it (`name`), as a folder's own name ("TV
    /// Shows") its address had to put otherwise (`/tv-shows/`); empty if
    /// none. Taken only from its owner, as its address is.
    name: []const u8 = "",
    /// Where it's reached: its `url`, or for a device's own source (its URL
    /// the app's `device_scheme`'s), where its device serves it now; null if
    /// that device hasn't said, so it can't be reached (crawled, played,
    /// fetched).
    address: ?[]const u8 = null,

    /// Whether it's a device's own (its URL the app's `device_scheme`'s).
    device: bool = false,
    /// A copy's URL, `path` within it, where it's reached now; null if it
    /// can't be reached.
    pub fn fileUrl(source: Source, arena: std.mem.Allocator, path: []const u8) !?[]const u8 {
        const base = source.at() orelse return null;
        return try url.fileUrl(arena, base, path);
    }

    /// Where it's reached now: its address; or, read without one, its URL
    /// if that's an ordinary one; null for a device's own source its device
    /// hasn't said where it serves.
    pub fn at(source: Source) ?[]const u8 {
        return source.address orelse if (!source.device) source.url else null;
    }

    /// Whether a device crawled it within `window_ms` of `wall_ms` (see
    /// `crawlWindow`): a refresh, having synced, skips it, as its copies
    /// are here already.
    pub fn crawledLately(source: Source, wall_ms: u64, window_ms: u64) bool {
        return source.crawled_ms > 0 and wall_ms -| source.crawled_ms < window_ms;
    }
};

/// How often refreshes not asked for (at launch, on a timer) look for new
/// files, in hours, for the whole library (`sources/crawl`'s `every`): 1,
/// 3, 24 (unset), or 168; null, never (Manually), as a consumer NAS's disks spin up for each
/// crawl, and Refresh Library crawls whenever a person knows there's
/// something new. Any member writes it, so one past `max_crawl_hours` is
/// taken for the default.
pub fn crawlEvery(db: anytype, arena: std.mem.Allocator) !?u64 {
    return everyOf(if (field(try db.getFields(arena, crawl_key), "every")) |f| f.value else "");
}

/// The crawl interval a member wrote (`value`), as `crawlEvery` reads it.
fn everyOf(value: []const u8) ?u64 {
    if (value.len == 0) return default_crawl_hours;
    const hours = std.fmt.parseInt(u64, value, 10) catch return default_crawl_hours;
    if (hours > max_crawl_hours) return default_crawl_hours;
    return if (hours == 0) null else hours;
}

pub const default_crawl_hours: u64 = 24;
/// The longest crawl interval taken: a year.
pub const max_crawl_hours: u64 = 365 * 24;

/// Sets how often refreshes not asked for look for new files (see
/// `crawlEvery`): hours, or 0 for Manually.
pub fn setCrawlEvery(c: *api.Collection, hours: u64) !void {
    var buf: [20]u8 = undefined;
    try c.setField(crawl_key, "every", try std.fmt.bufPrint(&buf, "{d}", .{hours}));
}

/// How lately a crawl spares refreshes not asked for theirs: `hours`, give
/// or take a 24th of it (a day's, an hour), drawn afresh each time so
/// devices that crawled together don't come due together.
pub fn crawlWindow(io: Io, hours: u64) u64 {
    const span = hours *| (3600 * 1000);
    const spread = span / 24;
    var n: u64 = undefined;
    io.random(std.mem.asBytes(&n));
    return (span - spread) +| n % (2 * spread + 1);
}

/// Why a crawl skipped a source: a device crawled it within the library's
/// interval, or looking is Manually (both only for refreshes not asked
/// for, `Due.skip`); it's a device's downloads, never crawled; or its device hasn't
/// said where it serves it, or doesn't answer (`away`), which is no failure.
pub const Skip = enum { lately, manual, downloads, away };

/// Which sources a refresh not asked for crawls, as of `now_ms`.
pub const Due = struct {
    /// `crawlEvery`'s hours, null for Manually.
    every: ?u64,
    window: u64,
    now_ms: u64,

    /// Why `source` isn't crawled now; null if it's due. A device's
    /// downloads are, to be told as such.
    pub fn skip(d: Due, source: Source) ?Skip {
        if (source.managed) return null;
        if (d.every == null) return .manual;
        return if (source.crawledLately(d.now_ms, d.window)) .lately else null;
    }
};

pub fn due(db: anytype, io: Io, arena: std.mem.Allocator, now_ms: u64) !Due {
    const every = try crawlEvery(db, arena);
    return .{ .every = every, .window = if (every) |hours| crawlWindow(io, hours) else 0, .now_ms = now_ms };
}

fn sourceId(target: []const u8) [16]u8 {
    var hash: [8]u8 = undefined;
    Blake3.hash(target, &hash, .{});
    return std.fmt.bytesToHex(hash, .lower);
}

fn sourceKey(arena: std.mem.Allocator, id: []const u8) ![]const u8 {
    return std.fmt.allocPrint(arena, key_prefix ++ "{s}", .{id});
}

/// Adds a source, with its app's `settings` (written in order, an empty one
/// as none).
pub fn addSource(freight: Freight, arena: std.mem.Allocator, target: []const u8, settings: []const Setting) ![16]u8 {
    const c = freight.collection;
    if (!source_url.fitForSource(freight.app.device_scheme, target)) return error.BadAddress;
    for (settings) |f| if (ownSourceField(f.name)) return error.InvalidArgument;
    const id = sourceId(target);
    const key = try sourceKey(arena, &id);
    var writes: std.ArrayList(api.Write) = .empty;
    try writes.append(arena, .{ .key = key, .field = "url", .value = target });
    for (settings) |f| try writes.append(arena, .{ .key = key, .field = f.name, .value = f.value });
    try c.writeAll(writes.items);
    // Added again (removed on another device), it starts afresh here.
    try forgetLastCrawl(c, arena, id);
    return id;
}

/// Begins moving `old` to `target` (escaped, ending in `/`): adds it with
/// the old's settings and name, refusing an address already a source's,
/// the old's own included, however typed (compared `normalized`:
/// `HTTP://NAS.local:80/x/` is `http://nas.local/x/`) (`SourceExists`),
/// as adding it would make a second source for one server, or overwrite
/// that source, and removing it after a failed crawl would remove it. The
/// caller crawls the new afresh, then removes the old once that reached
/// it, else the new.
pub fn addMoved(freight: Freight, arena: std.mem.Allocator, old: Source, target: []const u8) ![16]u8 {
    const compared = try source_url.normalized(arena, target);
    for (try sources(freight, arena)) |r| if (std.mem.eql(u8, try source_url.normalized(arena, r.url), compared)) return error.SourceExists;
    const id = try addSource(freight, arena, target, old.settings);
    if (old.name.len > 0) try setSourceName(freight, arena, &id, old.name);
    return id;
}

/// A source, by ID or URL as typed.
pub fn findSource(freight: Freight, arena: std.mem.Allocator, which: []const u8) !Source {
    const typed = try source_url.typed(arena, which);
    for (try sources(freight, arena)) |r| {
        if (std.mem.eql(u8, &r.id, which) or std.mem.eql(u8, r.url, typed)) return r;
    }
    return error.NoSuchSource;
}

/// Sets a source's app's settings (`settings`, in order, an empty one as
/// none), together, returning it as it is now.
pub fn setSourceSettings(freight: Freight, arena: std.mem.Allocator, which: []const u8, settings: []const Setting) !Source {
    const c = freight.collection;
    const source = try findSource(freight, arena, which);
    for (settings) |f| if (ownSourceField(f.name)) return error.InvalidArgument;
    const key = try sourceKey(arena, &source.id);
    var writes: std.ArrayList(api.Write) = .empty;
    for (settings) |f| try writes.append(arena, .{ .key = key, .field = f.name, .value = f.value });
    try c.writeAll(writes.items);
    return findSource(freight, arena, &source.id);
}

/// Removes a source, by ID or URL, from the library, for every device:
/// its settings, name, crawl, and unavailable directories, every copy it
/// held, and this device's last listing and crawl of it. Returns how many
/// copies it held.
pub fn removeSource(freight: Freight, arena: std.mem.Allocator, which: []const u8) !usize {
    const c = freight.collection;
    const source = try findSource(freight, arena, which);
    const held_field = try heldField(arena, &source.id);
    const held = try heldBy(c, arena, held_field);
    const key = try sourceKey(arena, &source.id);
    var writes: std.ArrayList(api.Write) = .empty;
    for (held) |h| try writes.append(arena, .{ .key = h.key, .field = held_field, .value = "" });
    // An empty URL marks the source removed; its settings go too.
    try writes.append(arena, .{ .key = key, .field = "url", .value = "" });
    for (source.settings) |f| try writes.append(arena, .{ .key = key, .field = f.name, .value = "" });
    for (try c.getFields(arena, key)) |f| {
        if (f.value.len == 0) continue;
        if (std.mem.eql(u8, f.name, "name") or std.mem.eql(u8, f.name, "crawled") or std.mem.startsWith(u8, f.name, "absent:"))
            try writes.append(arena, .{ .key = key, .field = f.name, .value = "" });
    }
    try c.writeAll(writes.items);
    try forgetSnapshot(c, arena, source.id);
    try forgetLastCrawl(c, arena, source.id);
    return held.len;
}

/// How a source's last crawl on this device went: crawled; away, its
/// device not saying where it serves or not answering, which is no
/// failure; failed; or declined, its app choosing not to crawl it, for a
/// reason it gives (crawl.zig's `declineSource`).
pub const Outcome = union(enum) {
    crawled,
    away,
    failed: Failure,
    declined: Declined,
};

/// Why a crawl failed: as Ferry's API names it (`crawlFailure`), and its
/// cause's own name, for display alone ("NotFound").
pub const Failure = struct { err: api.Error, cause: []const u8 };

/// Why an app didn't crawl a source: its error's name, for its app alone to
/// say in words ("UnknownSetting"); Freight reads none.
pub const Declined = struct { cause: []const u8 };

/// A source's last crawl on this device (`crawl:<source>`, local, so it
/// survives relaunch and syncs nowhere): when, in wall-clock milliseconds,
/// and how it went. A crawl skipping a source as due (crawled lately,
/// Manually, a device's downloads) leaves it as it was.
pub const LastCrawl = struct { ms: u64, outcome: Outcome };

/// An error as Ferry's API names it, as Ferry's own are: its own;
/// `Unreachable` for a server not reached; `Refused` for a source's answer
/// that isn't one (a status, a listing, a file of another size, no
/// `INDEX`, or one at this device's own network that another device
/// added); `NoSuchKey` for a source or downloads folder unknown;
/// `InvalidArgument` for a path unfit to fetch to, or a copy filed from a
/// file not listed; else `Storage`, this device's files failing.
pub fn wrap(e: anyerror) api.Error {
    inline for (@typeInfo(api.Error).error_set.error_names.?) |name| if (e == @field(anyerror, name)) return @field(api.Error, name);
    if (ferry.net.client.unreachable_(e)) return error.Unreachable;
    return switch (e) {
        error.DeviceAway => error.Unreachable,
        error.NoSuchSource, error.NoDownloads => error.NoSuchKey,
        error.UnsafePath, error.NotListed => error.InvalidArgument,
        // A source's answer (crawl.zig's `statusError`, download.zig's).
        error.NotFound,
        error.ServerError,
        error.BadStatus,
        error.BadRange,
        error.WrongSize,
        error.Truncated,
        error.NoIndex,
        error.RedirectedElsewhere,
        error.TooManyHttpRedirects,
        error.HttpRedirectLocationMissing,
        error.HttpRedirectLocationInvalid,
        error.HttpHeadersInvalid,
        error.HttpHeadersOversize,
        error.HttpChunkInvalid,
        error.HttpChunkTruncated,
        error.HttpConnectionClosing,
        error.InvalidContentLength,
        error.UnsupportedCompressionMethod,
        error.StreamTooLong,
        error.EndOfStream,
        error.SyntaxError,
        error.UnexpectedEndOfInput,
        error.UnexpectedToken,
        error.TlsFailure,
        error.TlsAlert,
        error.BrokenPipe,
        // Another device's source at this device's own network (reach.zig).
        error.OwnNetwork,
        => error.Refused,
        else => error.Storage,
    };
}

/// A crawl's failure, as `wrap` names it, but never `Storage`: what a
/// crawl does on this device goes through the API, so a failure it doesn't
/// name (a server's refusing access, as `AccessDenied`) is its source's.
pub fn crawlFailure(e: anyerror) api.Error {
    const named = wrap(e);
    return if (named == error.Storage) error.Refused else named;
}

/// What a crawl of `source` failing with `err` comes to: away, for a
/// device's own source whose device hasn't said where it serves or doesn't
/// answer (an app suspended, a computer asleep); else failed.
pub fn outcomeOf(source: Source, err: anyerror) Outcome {
    if (err == error.DeviceAway or (source.device and ferry.net.client.unreachable_(err))) return .away;
    return .{ .failed = .{ .err = crawlFailure(err), .cause = @errorName(err) } };
}

/// Where this device keeps its last crawl of source `id`, which only a
/// crawl writes (crawl.zig's `listSource`, or `declineSource` for one its app
/// won't run), so no app's driver can forget it.
pub fn lastCrawlKey(arena: std.mem.Allocator, id: [16]u8) ![]u8 {
    return std.fmt.allocPrint(arena, "crawl:{s}", .{id});
}

/// A last crawl as it's kept, which `lastCrawl` reads back.
pub fn formatLastCrawl(arena: std.mem.Allocator, last: LastCrawl) ![]const u8 {
    return switch (last.outcome) {
        .crawled, .away => std.fmt.allocPrint(arena, "{d}\t{t}", .{ last.ms, last.outcome }),
        .failed => |f| std.fmt.allocPrint(arena, "{d}\tfailed\t{t}\t{s}", .{ last.ms, f.err, f.cause }),
        .declined => |d| std.fmt.allocPrint(arena, "{d}\tdeclined\t{s}", .{ last.ms, d.cause }),
    };
}

/// This device's last crawl of source `id`; null if none, or one this
/// build can't read (an outcome or error it doesn't know), refused rather
/// than taken for another.
pub fn lastCrawl(db: anytype, arena: std.mem.Allocator, id: [16]u8) !?LastCrawl {
    return parseLastCrawl(try local(db, arena, try lastCrawlKey(arena, id)) orelse return null);
}

fn parseLastCrawl(value: []const u8) ?LastCrawl {
    var parts = std.mem.splitScalar(u8, value, '\t');
    const ms = std.fmt.parseInt(u64, parts.first(), 10) catch return null;
    const outcome: Outcome = switch (std.meta.stringToEnum(std.meta.Tag(Outcome), parts.next() orelse return null) orelse return null) {
        .crawled => .crawled,
        .away => .away,
        .failed => .{ .failed = .{
            .err = errorNamed(parts.next() orelse return null) orelse return null,
            .cause = parts.next() orelse return null,
        } },
        .declined => .{ .declined = .{ .cause = parts.next() orelse return null } },
    };
    if (parts.next() != null) return null;
    return .{ .ms = ms, .outcome = outcome };
}

/// Ferry's API's error of that name.
fn errorNamed(name: []const u8) ?api.Error {
    inline for (@typeInfo(api.Error).error_set.error_names.?) |n| if (std.mem.eql(u8, name, n)) return @field(api.Error, n);
    return null;
}

fn forgetLastCrawl(c: *api.Collection, arena: std.mem.Allocator, id: [16]u8) !void {
    c.removeLocal(try lastCrawlKey(arena, id)) catch |e| if (e != error.NoSuchKey) return e;
}

/// A source's copies' field (`held:<id>`).
fn heldField(arena: std.mem.Allocator, id: []const u8) ![]const u8 {
    return std.mem.concat(arena, u8, &.{ copy_field, id });
}

/// A copy of a source, by its key, and its `held:` value; and whether this
/// device filed it.
pub const OwnCopy = struct { key: []const u8, value: []const u8, own: bool = true };

/// The copies a source holds (`held_field`, its `held:<id>`), by key.
fn heldBy(db: anytype, arena: std.mem.Allocator, held_field: []const u8) ![]const OwnCopy {
    var out: std.ArrayList(OwnCopy) = .empty;
    for (try scanAll(db, arena, "", &.{held_field})) |e| for (e.fields) |f| {
        if (std.mem.eql(u8, f.name, held_field)) try out.append(arena, .{ .key = e.key, .value = f.value, .own = f.own });
    };
    return out.items;
}

/// How many copies a source holds.
pub fn countCopies(db: anytype, arena: std.mem.Allocator, source: Source) !i64 {
    return (try copyCounts(db, arena)).get(&source.id) orelse 0;
}

/// How many copies each source holds, by its ID, in one pass.
pub fn copyCounts(db: anytype, arena: std.mem.Allocator) !std.StringHashMapUnmanaged(i64) {
    var out: std.StringHashMapUnmanaged(i64) = .empty;
    for (try db.countFields(arena, copy_field)) |n| try out.put(arena, n.field[copy_field.len..], @intCast(n.count));
    return out;
}

/// Where this device keeps its last crawl of a source, in its own state:
/// forgotten as the source is removed.
pub fn snapshotKey(arena: std.mem.Allocator, id: [16]u8) ![]u8 {
    return std.fmt.allocPrint(arena, "snapshot:{s}", .{id});
}

/// A source's last listing, kept on this device for its next crawl to
/// reuse: in pieces of at most a local value's limit, as a large source's
/// outgrows one (`<key>:<n>`), its key saying how many (`pieces:<n>`),
/// written last, so a save stopped part way leaves the last whole.
pub fn saveSnapshot(c: *api.Collection, arena: std.mem.Allocator, id: [16]u8, bytes: []const u8) !void {
    const key = try snapshotKey(arena, id);
    const old = try snapshotPieces(c, arena, key);
    const count = std.math.divCeil(usize, bytes.len, api.limits.value) catch unreachable;
    for (0..count) |i| {
        const piece = bytes[i * api.limits.value .. @min(bytes.len, (i + 1) * api.limits.value)];
        try c.setLocal(try pieceKey(arena, key, i), piece);
    }
    try c.setLocal(key, try std.fmt.allocPrint(arena, "{s}{d}", .{ pieces_prefix, count }));
    // A larger one's pieces past these.
    if (old) |n| if (n > count) for (count..n) |i| c.removeLocal(try pieceKey(arena, key, i)) catch |e| if (e != error.NoSuchKey) return e;
}

/// A source's last listing, as `saveSnapshot` kept it (or, from a build
/// before, whole at its key); null if there's none, or a piece is missing.
pub fn loadSnapshot(c: anytype, arena: std.mem.Allocator, id: [16]u8) !?[]const u8 {
    const key = try snapshotKey(arena, id);
    const value = try local(c, arena, key) orelse return null;
    const count = piecesOf(value) orelse return value;
    var out: std.ArrayList(u8) = .empty;
    for (0..count) |i| try out.appendSlice(arena, try local(c, arena, try pieceKey(arena, key, i)) orelse return null);
    return out.items;
}

/// Forgets a source's last listing, every piece.
pub fn forgetSnapshot(c: *api.Collection, arena: std.mem.Allocator, id: [16]u8) !void {
    const key = try snapshotKey(arena, id);
    if (try snapshotPieces(c, arena, key)) |n| for (0..n) |i| c.removeLocal(try pieceKey(arena, key, i)) catch |e| if (e != error.NoSuchKey) return e;
    c.removeLocal(key) catch |e| if (e != error.NoSuchKey) return e;
}

const pieces_prefix = "pieces:";

fn pieceKey(arena: std.mem.Allocator, key: []const u8, i: usize) ![]const u8 {
    return std.fmt.allocPrint(arena, "{s}:{d}", .{ key, i });
}

/// How many pieces a snapshot's key says it's in; null for one kept whole.
fn piecesOf(value: []const u8) ?usize {
    if (!std.mem.startsWith(u8, value, pieces_prefix)) return null;
    return std.fmt.parseInt(usize, value[pieces_prefix.len..], 10) catch null;
}

fn snapshotPieces(c: *api.Collection, arena: std.mem.Allocator, key: []const u8) !?usize {
    return piecesOf(try local(c, arena, key) orelse return null);
}

/// Notes that a device crawled a source whole now, so others who've synced
/// since needn't again soon (`Source.crawled_ms`).
pub fn markCrawled(c: *api.Collection, arena: std.mem.Allocator, source: Source) !void {
    var crawled_at: [20]u8 = undefined;
    try c.setField(try sourceKey(arena, &source.id), "crawled", try std.fmt.bufPrint(&crawled_at, "{d}", .{c.now()}));
}

/// Where the device `key` serves its own sources now (its `servers/`
/// address); null if it hasn't said.
fn servedBy(db: anytype, arena: std.mem.Allocator, key: [32]u8) !?[]const u8 {
    const own = try std.fmt.allocPrint(arena, servers ++ "{s}/", .{&std.fmt.bytesToHex(key, .lower)});
    return if (field(try db.getFields(arena, own), "address")) |f| f.value else null;
}

/// Records where this device serves its own sources now (`served`, an http
/// URL ending in `/`), under `servers/`, which only it writes.
pub fn recordServed(c: *api.Collection, arena: std.mem.Allocator, served: []const u8) !void {
    if (!source_url.fitForServed(served)) return error.BadAddress;
    const hex = std.fmt.bytesToHex(try suiteOf(c).store.device(), .lower);
    const key = try std.fmt.allocPrint(arena, servers ++ "{s}/", .{&hex});
    if (field(try c.getFields(arena, key), "address")) |f| if (std.mem.eql(u8, f.value, served)) return;
    try c.setField(key, "address", served);
}

/// This device's own value of where it reaches its own sources while its
/// server serves them to it alone (`server.Audience.this_device`): its
/// loopback address (`http://127.0.0.1:<port>/`), absent while they're
/// served to its network, as other devices reach them, at its `servers/`
/// address.
pub const here_key = "folders/here";

/// This device's own value of its folders' mounts on network volumes (a
/// NAS's share mounted here), one a line, as its server records them.
pub const network_key = "folders/network";

/// Records which of this device's folders (`paths`, by `mounts`, their
/// prefixes) are on network volumes, for `onDisk`; written only as it
/// changes.
pub fn recordNetwork(c: *api.Collection, arena: std.mem.Allocator, mounts: []const []const u8, paths: []const []const u8) !void {
    var text: std.ArrayList(u8) = .empty;
    for (mounts, paths) |m, p| if (@import("volumes.zig").onNetwork(arena, p)) {
        try text.appendSlice(arena, std.mem.trim(u8, m, "/"));
        try text.append(arena, '\n');
    };
    const was = c.getLocal(arena, network_key) catch |e| switch (e) {
        error.NoSuchKey => "",
        else => return e,
    };
    if (!std.mem.eql(u8, was, text.items)) try c.setLocal(network_key, text.items);
}

/// This device's own folders' sources on its own disks, by ID (as
/// `Source.id`'s bytes): what's in them is here already, nothing to
/// download; a NAS's share mounted here isn't, as a download keeps it
/// for when the share isn't.
pub fn onDisk(freight: Freight, arena: std.mem.Allocator) !std.StringHashMapUnmanaged(void) {
    const db = freight.collection;
    const me = try suiteOf(db).store.device();
    const network = db.getLocal(arena, network_key) catch |e| switch (e) {
        error.NoSuchKey => "",
        else => return e,
    };
    const sc = freight.app.device_scheme;
    var out: std.StringHashMapUnmanaged(void) = .empty;
    for (try sources(freight, arena)) |s| {
        const d = source_url.device(sc, s.url) orelse continue;
        if (s.managed or !std.mem.eql(u8, &d.key, &me)) continue;
        const mount = try @import("access.zig").mountOf(arena, d.path);
        var lines = std.mem.splitScalar(u8, network, '\n');
        const shared = while (lines.next()) |l| {
            if (std.mem.eql(u8, l, mount)) break true;
        } else false;
        if (!shared) try out.put(arena, try arena.dupe(u8, &s.id), {});
    }
    return out;
}

/// The sources, as apps list them: by the path they show
/// (`sourcePath`), devices' downloads last.
pub fn sources(freight: Freight, arena: std.mem.Allocator) ![]Source {
    const db = freight.collection;
    var out: std.ArrayList(Source) = .empty;
    const sc = freight.app.device_scheme;
    var served: std.AutoHashMapUnmanaged([32]u8, ?[]const u8) = .empty;
    // This device's own, while it serves them to itself alone.
    const here: ?[]const u8 = db.getLocal(arena, here_key) catch |e| switch (e) {
        error.NoSuchKey => null,
        else => return e,
    };
    if (here) |at| try served.put(arena, try suiteOf(db).store.device(), at);
    var shown: std.ArrayList([]const u8) = .empty;
    for (try scanAll(db, arena, key_prefix, &.{})) |e| {
        if (e.key.len != key_prefix.len + 16) continue;
        var r: Source = .{ .id = e.key[key_prefix.len..][0..16].*, .url = "" };
        var settings: std.ArrayList(Setting) = .empty;
        for (e.fields) |f| {
            if (std.mem.eql(u8, f.name, "url")) r.url = f.value //
            else if (std.mem.eql(u8, f.name, "managed")) r.managed = true //
            else if (std.mem.eql(u8, f.name, "name")) r.name = f.value //
            else if (std.mem.eql(u8, f.name, "crawled")) r.crawled_ms = std.fmt.parseInt(u64, f.value, 10) catch 0 //
            else if (!ownSourceField(f.name)) try settings.append(arena, .{ .name = f.name, .value = f.value });
        }
        r.settings = settings.items;
        // Dropped sources have no URL, and one whose URL isn't fit to fetch
        // from (as any member could write) is none.
        if (!source_url.fitForSource(sc, r.url)) continue;
        r.owner = try keyOf(try db.writer(arena, e.key, "url"));
        // Its name, only as its owner calls it.
        if (r.name.len > 0) {
            const namer = keyOf(try db.writer(arena, e.key, "name")) catch null;
            if (namer == null or !std.mem.eql(u8, &namer.?, &r.owner.?)) r.name = "";
        }
        // A device's own source reached where it serves it now; one is only
        // its device's to write, as any member could otherwise aim devices
        // at another's paths.
        if (source_url.device(sc, r.url)) |d| {
            r.device = true;
            if (!std.mem.eql(u8, &r.owner.?, &d.key)) continue;
            const gop = try served.getOrPut(arena, d.key);
            if (!gop.found_existing) gop.value_ptr.* = try servedBy(db, arena, d.key);
            r.address = if (gop.value_ptr.*) |at| try source_url.reach(arena, at, d.path) else null;
        } else r.address = r.url;
        try out.append(arena, r);
        try shown.append(arena, try std.ascii.allocLowerString(arena, try std.mem.join(arena, " › ", try shownPath(arena, r))));
    }
    const Order = struct {
        list: []const Source,
        shown: []const []const u8,
        pub fn lessThan(o: @This(), a: usize, b: usize) bool {
            if (o.list[a].managed != o.list[b].managed) return !o.list[a].managed;
            return std.mem.order(u8, o.shown[a], o.shown[b]) == .lt;
        }
    };
    const order = try arena.alloc(usize, out.items.len);
    for (order, 0..) |*i, n| i.* = n;
    std.mem.sort(usize, order, Order{ .list = out.items, .shown = shown.items }, Order.lessThan);
    const sorted = try arena.alloc(Source, order.len);
    for (order, sorted) |i, *o| o.* = out.items[i];
    return sorted;
}

/// A device's ID, from its hex.
fn keyOf(hex: []const u8) ![32]u8 {
    var out: [32]u8 = undefined;
    if (hex.len != 64) return error.InvalidArgument;
    _ = try std.fmt.hexToBytes(&out, hex);
    return out;
}

/// A source's server and folders as a person reads them ("art", "Notes",
/// "2026", to join with " › "): its host without `.local` (or its port),
/// then its folders, decoded, but a NAS's shared folder (as `Shared`), seldom
/// worth showing, where there are more than two.
pub fn sourcePath(arena: std.mem.Allocator, u: []const u8) ![]const []const u8 {
    const uri = std.Uri.parse(u) catch return arena.dupe([]const u8, &.{u});
    const host_raw = uri.host orelse return arena.dupe([]const u8, &.{u});
    var host = try host_raw.toRawMaybeAlloc(arena);
    if (std.ascii.endsWithIgnoreCase(host, ".local")) host = host[0 .. host.len - ".local".len];
    var parts: std.ArrayList([]const u8) = .empty;
    var folders = std.mem.tokenizeScalar(u8, try uri.path.toRawMaybeAlloc(arena), '/');
    while (folders.next()) |f| try parts.append(arena, url.decode(try arena.dupe(u8, f)) catch f);
    const shown = if (parts.items.len > 2) parts.items[1..] else parts.items;
    return std.mem.concat(arena, []const u8, &.{ &.{host}, shown });
}

/// A source's path as apps show it: `sourcePath`, its last folder named
/// as its owner calls it, if it does (`perihelion › Archive1841`, not
/// `archive1841`).
pub fn shownPath(arena: std.mem.Allocator, source: Source) ![]const []const u8 {
    // A device's own source by where it's served now, its host's name.
    const parts = try sourcePath(arena, source.address orelse source.url);
    if (source.name.len == 0 or parts.len < 2) return parts;
    const out = try arena.dupe([]const u8, parts);
    out[out.len - 1] = source.name;
    return out;
}

/// Names a source as its owner calls it (see `Source.name`), unless it's
/// named so already; refused from another device, whose naming would count
/// for nothing.
pub fn setSourceName(freight: Freight, arena: std.mem.Allocator, id: []const u8, name: []const u8) !void {
    const c = freight.collection;
    if (name.len > 255) return error.InvalidArgument;
    const this = try suiteOf(c).store.device();
    for (try sources(freight, arena)) |s| if (std.mem.eql(u8, &s.id, id)) {
        if (s.owner == null or !std.mem.eql(u8, &s.owner.?, &this)) return error.Refused;
        if (std.mem.eql(u8, s.name, name)) return;
        return c.setField(try sourceKey(arena, id), "name", name);
    };
    return error.NoSuchSource;
}

/// Removes `device`'s downloads (sources it marked as its own), as it's
/// removed from the library: no one would serve them again.
pub fn removeDownloadsOf(freight: Freight, arena: std.mem.Allocator, device: [32]u8) !void {
    for (try sources(freight, arena)) |s| {
        if (s.managed and s.owner != null and std.mem.eql(u8, &s.owner.?, &device)) _ = try removeSource(freight, arena, &s.id);
    }
}

/// A file of a source, as a crawl listed it: its path relative to the
/// source, size, and time.
pub const File = struct {
    path: []const u8,
    size: u64,
    mtime: []const u8,
};

/// What a crawl of a source listed, by paths relative to it: its files, and
/// its directories (without a trailing `/`), by which a directory
/// unavailable (listed, but holding nothing) is told from one gone.
pub const Listing = struct {
    files: []const File,
    dirs: []const []const u8,
};

/// A file filed as a copy: its path, relative to its source, and the key
/// its copy is filed at, as its app names it.
pub const CopyRecord = struct {
    path: []const u8,
    key: []const u8,
};

/// What filing changed.
pub const Filed = struct {
    added: usize = 0,
    changed: usize = 0,
    removed: usize = 0,
    /// Files filed at a key another file of the same source already had.
    duplicates: usize = 0,
    duplicate_example: ?[]const u8 = null,
    /// Directories that held files and list none now, their copies kept.
    unavailable: usize = 0,
};

/// Brings the library's copies for `source` in line with a crawl of it
/// (`listing`), as its app filed the files listed (`records`, each of a
/// `files` path): copies the source held that no record names are removed,
/// but under its unavailable directories. Notes it crawled in the same
/// batch (`markCrawled`), so a crawl that files nothing spares no device's.
pub fn fileCopies(c: *api.Collection, arena: std.mem.Allocator, source: Source, listing: Listing, records: []const CopyRecord) !Filed {
    var stats: Filed = .{};
    const held_field = try heldField(arena, &source.id);
    const wall_ms = c.now();

    // What the source holds now: copy key -> path, size, time.
    var listed_files: std.StringHashMapUnmanaged(File) = .empty;
    for (listing.files) |f| try listed_files.put(arena, f.path, f);
    var wanted: std.StringHashMapUnmanaged([]const u8) = .empty;
    for (records) |r| {
        const f = listed_files.get(r.path) orelse return error.NotListed;
        const value = try std.fmt.allocPrint(arena, "{s}\t{d}\t{s}", .{ f.path, f.size, f.mtime });
        var copy = r.key;
        // Two files filed at one key in one source are duplicates (or
        // misnamed); keep both, numbered.
        if (wanted.contains(copy)) {
            stats.duplicates += 1;
            var n: usize = 2;
            while (wanted.contains(try std.fmt.allocPrint(arena, "{s}~{d}", .{ copy, n }))) n += 1;
            copy = try std.fmt.allocPrint(arena, "{s}~{d}", .{ copy, n });
            if (stats.duplicate_example == null) stats.duplicate_example = r.path;
        }
        try wanted.put(arena, copy, value);
    }

    // What the library says the source holds.
    var current: std.StringHashMapUnmanaged([]const u8) = .empty;
    for (try heldBy(c, arena, held_field)) |h| try current.put(arena, h.key, h.value);

    // Directories listed now, and those with files beneath.
    var listed: std.StringHashMapUnmanaged(void) = .empty;
    var with_files: std.StringHashMapUnmanaged(void) = .empty;
    try listed.put(arena, "", {});
    for (listing.dirs) |dir| try listed.put(arena, dir, {});
    for (listing.files) |f| {
        var parents = parentsOf(f.path);
        while (parents.next()) |dir| try with_files.put(arena, dir, {});
    }
    // A directory that held files and is still listed but holds none (an
    // unplugged drive's empty mount point) is unavailable, its copies kept;
    // one gone from its parent's listing was deleted. Only the topmost of an
    // unavailable subtree is noted.
    var unavailable_now: std.StringArrayHashMapUnmanaged(void) = .empty;
    var held = current.valueIterator();
    while (held.next()) |value| {
        var parents = parentsOf(CopyValue.parse(value.*).path);
        while (parents.next()) |dir| {
            if (!listed.contains(dir)) break;
            if (with_files.contains(dir)) continue;
            try unavailable_now.put(arena, dir, {});
            break;
        }
    }
    var marked: std.StringHashMapUnmanaged(u64) = .empty;
    for (try unavailableDirs(c, arena, &source.id)) |a| try marked.put(arena, a.dir, a.since_ms);
    // Kept until it comes back, is deleted, is forgotten, or a year passes.
    var kept: std.ArrayList([]const u8) = .empty;
    for (unavailable_now.keys()) |dir| {
        const since = marked.get(dir) orelse wall_ms;
        if (wall_ms -| since < unavailable_expiry_ms) try kept.append(arena, dir);
    }
    stats.unavailable = kept.items.len;

    var writes: std.ArrayList(api.Write) = .empty;
    var it = wanted.iterator();
    while (it.next()) |e| {
        const old = current.get(e.key_ptr.*);
        if (old != null and std.mem.eql(u8, old.?, e.value_ptr.*)) continue;
        if (old == null) stats.added += 1 else stats.changed += 1;
        try writes.append(arena, .{ .key = e.key_ptr.*, .field = held_field, .value = e.value_ptr.* });
    }
    var cur = current.iterator();
    removing: while (cur.next()) |e| {
        if (wanted.contains(e.key_ptr.*)) continue;
        const path = CopyValue.parse(e.value_ptr.*).path;
        for (kept.items) |dir| if (under(path, dir)) continue :removing;
        stats.removed += 1;
        try writes.append(arena, .{ .key = e.key_ptr.*, .field = held_field, .value = "" });
    }
    const source_key = try sourceKey(arena, &source.id);
    for (kept.items) |dir| if (!marked.contains(dir))
        try writes.append(arena, .{ .key = source_key, .field = try unavailableField(arena, dir), .value = try std.fmt.allocPrint(arena, "{d}", .{wall_ms}) });
    var was = marked.keyIterator();
    clearing: while (was.next()) |dir| {
        for (kept.items) |k| if (std.mem.eql(u8, k, dir.*)) continue :clearing;
        try writes.append(arena, .{ .key = source_key, .field = try unavailableField(arena, dir.*), .value = "" });
    }
    try writes.append(arena, .{ .key = source_key, .field = "crawled", .value = try std.fmt.allocPrint(arena, "{d}", .{wall_ms}) });
    try c.writeAll(writes.items);
    return stats;
}

/// This device's downloads source, served at `served_at` (made a source,
/// `managed`, if it isn't one). It's marked again unless its mark is newer
/// than its address: other devices take the mark only from the address's
/// writer, so one that arrives before the address (as syncing sends
/// winners in the order written, and the address was written again, as a
/// removed source added back is) would be refused for good.
pub fn setDownloadsSource(freight: Freight, arena: std.mem.Allocator, served_at: []const u8) !Source {
    const c = freight.collection;
    const typed = try source_url.typed(arena, served_at);
    const source = findSource(freight, arena, typed) catch |err| switch (err) {
        error.NoSuchSource => blk: {
            _ = try addSource(freight, arena, typed, &.{});
            break :blk try findSource(freight, arena, typed);
        },
        else => |e| return e,
    };
    const key = try sourceKey(arena, &source.id);
    const fields = try c.getFields(arena, key);
    const marked = field(fields, "managed");
    const placed = field(fields, "url");
    if (!source.managed or marked == null or placed == null or marked.?.written_ms <= placed.?.written_ms) try c.setField(key, "managed", "1");
    return source;
}

/// Files one copy of this device's downloads source: `copy`, its key, holding `value` (`<path>\t<size>\t<time>`), or
/// none if empty. A downloads source isn't crawled, so it's filed a copy at
/// a time, not whole (`fileCopies`).
pub fn fileDownload(c: *api.Collection, source: Source, copy: []const u8, value: []const u8) !void {
    var buf: [5 + 16]u8 = undefined;
    try c.setField(copy, try std.fmt.bufPrint(&buf, copy_field ++ "{s}", .{&source.id}), value);
}

/// The copies of `source` (this device's own) this device filed itself:
/// another member's device may write one too, which mustn't have this one
/// fetch over or delete a file of its choosing.
pub fn ownCopies(db: anytype, arena: std.mem.Allocator, source: Source) ![]const OwnCopy {
    var out: std.ArrayList(OwnCopy) = .empty;
    for (try heldBy(db, arena, try heldField(arena, &source.id))) |h| if (h.own) try out.append(arena, h);
    return out.items;
}

/// How long a directory may be unavailable before its copies go, as if it
/// were deleted: a year.
pub const unavailable_expiry_ms: u64 = 365 * 24 * 60 * 60 * 1000;

/// A directory of a source that held files and lists none now (an
/// unplugged drive's mount point, say): `dir` relative to the source,
/// empty for the whole of it, and when it was noticed.
pub const Unavailable = struct { dir: []const u8, since_ms: u64 };

fn unavailableField(arena: std.mem.Allocator, dir: []const u8) ![]const u8 {
    return std.fmt.allocPrint(arena, "absent:{s}", .{dir});
}

/// A source's unavailable directories.
pub fn unavailableDirs(db: anytype, arena: std.mem.Allocator, source_id: []const u8) ![]Unavailable {
    var out: std.ArrayList(Unavailable) = .empty;
    for (try db.getFields(arena, try sourceKey(arena, source_id))) |f| {
        if (!std.mem.startsWith(u8, f.name, "absent:")) continue;
        try out.append(arena, .{ .dir = f.name["absent:".len..], .since_ms = std.fmt.parseInt(u64, f.value, 10) catch 0 });
    }
    return out.items;
}

/// Every source's unavailable directories, to tell which copies are under
/// one.
pub const UnavailableDirs = struct {
    by_source: std.StringHashMapUnmanaged(std.ArrayList([]const u8)) = .empty,

    pub fn load(db: anytype, arena: std.mem.Allocator) !UnavailableDirs {
        var a: UnavailableDirs = .{};
        for (try scanAll(db, arena, key_prefix, &.{"absent:"})) |e| {
            if (e.key.len != key_prefix.len + 16) continue;
            const gop = try a.by_source.getOrPut(arena, e.key[key_prefix.len..]);
            if (!gop.found_existing) gop.value_ptr.* = .empty;
            for (e.fields) |f| try gop.value_ptr.append(arena, f.name["absent:".len..]);
        }
        return a;
    }

    /// Whether a copy (`value`, as `held:<source>` holds it) is under one of
    /// its source's unavailable directories.
    pub fn has(a: *const UnavailableDirs, source_id: []const u8, value: []const u8) bool {
        const dirs = a.by_source.get(source_id) orelse return false;
        const path = CopyValue.parse(value).path;
        for (dirs.items) |dir| if (under(path, dir)) return true;
        return false;
    }
};

/// Forgets an unavailable directory, as if it were deleted: its copies go,
/// for every device. Returns how many.
pub fn removeUnavailable(c: *api.Collection, arena: std.mem.Allocator, source: Source, dir: []const u8) !usize {
    const d = std.mem.trim(u8, dir, "/");
    const held_field = try heldField(arena, &source.id);
    var writes: std.ArrayList(api.Write) = .empty;
    var gone: usize = 0;
    for (try heldBy(c, arena, held_field)) |h| if (under(CopyValue.parse(h.value).path, d)) {
        try writes.append(arena, .{ .key = h.key, .field = held_field, .value = "" });
        gone += 1;
    };
    try writes.append(arena, .{ .key = try sourceKey(arena, &source.id), .field = try unavailableField(arena, d), .value = "" });
    try c.writeAll(writes.items);
    return gone;
}

/// The field a copy is held by at its key, `held:<source>`, its value a
/// `CopyValue`: what an app scanning its collection for copies beside its
/// own fields, in one pass, asks for, reading each by `copyIn`.
pub const copy_field = "held:";

/// A copy, as a field at its key holds it.
pub const FieldCopy = struct {
    /// Its source's ID.
    source: []const u8,
    /// As held, as `UnavailableDirs.has` reads it.
    value: []const u8,
    copy: CopyValue,
};

/// The copy a field holds; null for a field not a copy's, or one emptied
/// (its copy removed).
pub fn copyIn(name: []const u8, value: []const u8) ?FieldCopy {
    if (!std.mem.startsWith(u8, name, copy_field) or value.len == 0) return null;
    return .{ .source = name[copy_field.len..], .value = value, .copy = .parse(value) };
}

test "a copy read from its field" {
    const got = copyIn("held:abc", "Hal/03 Daisy.smp\t5\t2026").?;
    try std.testing.expectEqualStrings("abc", got.source);
    try std.testing.expectEqualStrings("Hal/03 Daisy.smp", got.copy.path);
    try std.testing.expectEqual(@as(?u64, 5), got.copy.size);
    try std.testing.expect(copyIn("held:abc", "") == null);
    try std.testing.expect(copyIn("name", "Daisy") == null);
}

/// A copy's value (`held:<source>`): its path, size, and time.
pub const CopyValue = struct {
    path: []const u8,
    /// Null if it isn't a number.
    size: ?u64,
    mtime: []const u8,

    pub fn parse(value: []const u8) CopyValue {
        var parts = std.mem.splitScalar(u8, value, '\t');
        const path = parts.first();
        const size = std.fmt.parseInt(u64, parts.next() orelse "", 10) catch null;
        return .{ .path = path, .size = size, .mtime = parts.rest() };
    }
};

/// Whether `path` is within `dir` (empty for the root).
fn under(path: []const u8, dir: []const u8) bool {
    return dir.len == 0 or (path.len > dir.len and std.mem.startsWith(u8, path, dir) and path[dir.len] == '/');
}

/// The directories a path is within, from the root (empty) down.
fn parentsOf(path: []const u8) Parents {
    return .{ .path = path };
}

const Parents = struct {
    path: []const u8,
    at: ?usize = 0,

    fn next(p: *Parents) ?[]const u8 {
        const at = p.at orelse return null;
        if (at == 0) {
            p.at = std.mem.indexOfScalar(u8, p.path, '/');
            return "";
        }
        const dir = p.path[0..at];
        p.at = if (std.mem.indexOfScalarPos(u8, p.path, at + 1, '/')) |i| i else null;
        return dir;
    }
};

pub fn relativeOrNull(arena: std.mem.Allocator, base: []const u8, target: []const u8) ?[]const u8 {
    if (!std.mem.startsWith(u8, target, base)) return null;
    return url.decode(arena.dupe(u8, target[base.len..]) catch return null) catch null;
}

/// A suite and a collection of a new library, in a test's own directory.
pub const Testing = struct {
    tmp: std.testing.TmpDir,
    suite: *api.Suite,
    c: *api.Collection,

    pub fn open(arena: std.mem.Allocator, io: Io) !Testing {
        var t: Testing = .{ .tmp = std.testing.tmpDir(.{}), .suite = undefined, .c = undefined };
        errdefer t.tmp.cleanup();
        const dir = try std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}", .{t.tmp.sub_path});
        t.suite = try api.Suite.open(std.testing.allocator, io, @import("root.zig").sample_app, dir, ferry.testkit.discovery("ft"));
        errdefer t.suite.close();
        t.c = try api.Collection.open(t.suite, try t.suite.createLibrary(arena, "Home"));
        return t;
    }

    /// Freight over its collection, as the sample app gives it.
    pub fn freight(t: *const Testing) Freight {
        return .{ .collection = t.c, .app = @import("app.zig").sample };
    }

    pub fn close(t: *Testing) void {
        t.c.close();
        t.suite.close();
        t.tmp.cleanup();
    }
};

test "a source's settings are its app's, kept unread, beside Freight's fields" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var t = try Testing.open(arena, std.testing.io);
    defer t.close();
    const c = t.c;
    const f = t.freight();
    const id = try addSource(f, arena, "http://nas.local/Notes/", &.{.{ .name = "grade", .value = "hq" }});
    var s = try findSource(f, arena, &id);
    try std.testing.expectEqualStrings("grade", s.settings[0].name);
    try std.testing.expectEqualStrings("hq", s.settings[0].value);
    try std.testing.expectEqualStrings(&std.fmt.bytesToHex(try t.suite.store.device(), .lower), &std.fmt.bytesToHex(s.owner.?, .lower));
    s = try setSourceSettings(f, arena, &id, &.{ .{ .name = "grade", .value = "" }, .{ .name = "shelf", .value = "2" } });
    try std.testing.expectEqual(@as(usize, 1), s.settings.len);
    try std.testing.expectEqualStrings("shelf", s.settings[0].name);
    // Freight's own fields are no app's to set.
    try std.testing.expectError(error.InvalidArgument, setSourceSettings(f, arena, &id, &.{.{ .name = "url", .value = "http://skynet/" }}));
    try std.testing.expectError(error.InvalidArgument, addSource(f, arena, "http://nas.local/Other/", &.{.{ .name = "absent:x", .value = "1" }}));
    // The crawl interval, the library's.
    try std.testing.expectEqual(@as(?u64, default_crawl_hours), try crawlEvery(c, arena));
    try setCrawlEvery(c, 3);
    try std.testing.expectEqual(@as(?u64, 3), try crawlEvery(c, arena));
    try setCrawlEvery(c, 0);
    try std.testing.expectEqual(@as(?u64, null), try crawlEvery(c, arena));
    // Past a year, as any member may write: the default, and no overflow.
    try setCrawlEvery(c, std.math.maxInt(u64));
    try std.testing.expectEqual(@as(?u64, default_crawl_hours), try crawlEvery(c, arena));
    _ = crawlWindow(std.testing.io, std.math.maxInt(u64));
    // Named by its owner; a source unknown, refused.
    try setSourceName(f, arena, &id, "Field Notes");
    try std.testing.expectEqualStrings("Field Notes", (try findSource(f, arena, &id)).name);
    try std.testing.expectError(error.NoSuchSource, setSourceName(f, arena, "0123456789abcdef", "Hal"));
    try std.testing.expectError(error.InvalidArgument, setSourceName(f, arena, &id, &@as([256]u8, @splat('x'))));
    try markCrawled(c, arena, try findSource(f, arena, &id));
    // Removed: its name and crawl go with it, so added back it's new.
    _ = try removeSource(f, arena, &id);
    try std.testing.expectError(error.NoSuchSource, findSource(f, arena, &id));
    _ = try addSource(f, arena, "http://nas.local/Notes/", &.{});
    const again = try findSource(f, arena, &id);
    try std.testing.expectEqualStrings("", again.name);
    try std.testing.expectEqual(@as(u64, 0), again.crawled_ms);
}

/// Notes a crawl of source `id` as a crawl does (crawl.zig's `noteCrawl`).
fn noted(c: *api.Collection, arena: std.mem.Allocator, id: [16]u8, outcome: Outcome) !void {
    try c.setLocal(try lastCrawlKey(arena, id), try formatLastCrawl(arena, .{ .ms = c.now(), .outcome = outcome }));
}

test "a source's last crawl here, kept on this device, read back, and gone with it" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var t = try Testing.open(arena, std.testing.io);
    defer t.close();
    const f = t.freight();
    const id = try addSource(f, arena, "http://nas.local/Notes/", &.{});
    try std.testing.expect(try lastCrawl(t.c, arena, id) == null);
    const before = t.c.now();
    try noted(t.c, arena, id, .crawled);
    const crawled = (try lastCrawl(t.c, arena, id)).?;
    try std.testing.expect(crawled.outcome == .crawled and crawled.ms >= before);
    // A failure, as the API names it, with its cause's name.
    const source = try findSource(f, arena, &id);
    try noted(t.c, arena, id, outcomeOf(source, error.NotFound));
    const failed = (try lastCrawl(t.c, arena, id)).?.outcome.failed;
    try std.testing.expectEqual(error.Refused, failed.err);
    try std.testing.expectEqualStrings("NotFound", failed.cause);
    // A server not answering failed; a device's own folder's device, away.
    try std.testing.expect(outcomeOf(source, error.ConnectionRefused) == .failed);
    try std.testing.expect(outcomeOf(.{ .id = id, .url = "", .device = true }, error.ConnectionRefused) == .away);
    try std.testing.expect(outcomeOf(source, error.DeviceAway) == .away);
    // Declined by its app, with its reason's name, read back as written.
    try noted(t.c, arena, id, .{ .declined = .{ .cause = "UnknownSetting" } });
    const declined = (try lastCrawl(t.c, arena, id)).?;
    try std.testing.expectEqualStrings("UnknownSetting", declined.outcome.declined.cause);
    try std.testing.expectEqualStrings((try local(t.c, arena, try lastCrawlKey(arena, id))).?, try formatLastCrawl(arena, declined));
    try t.c.setLocal(try lastCrawlKey(arena, id), "5\tdeclined");
    try std.testing.expect(try lastCrawl(t.c, arena, id) == null);
    // What another build wrote, unknown, is refused.
    try t.c.setLocal(try lastCrawlKey(arena, id), "5\tvanished");
    try std.testing.expect(try lastCrawl(t.c, arena, id) == null);
    try t.c.setLocal(try lastCrawlKey(arena, id), "5\tfailed\tNoSuchError\tx");
    try std.testing.expect(try lastCrawl(t.c, arena, id) == null);
    try noted(t.c, arena, id, .away);
    // Kept as the app opens again.
    const library = try arena.dupe(u8, t.c.library);
    t.c.close();
    t.suite.close();
    const dir = try std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}", .{t.tmp.sub_path});
    t.suite = try api.Suite.open(std.testing.allocator, std.testing.io, @import("root.zig").sample_app, dir, ferry.testkit.discovery("ft"));
    t.c = try api.Collection.open(t.suite, library);
    try std.testing.expect((try lastCrawl(t.c, arena, id)).?.outcome == .away);
    // Removed, it goes.
    _ = try removeSource(t.freight(), arena, &id);
    try std.testing.expect(try lastCrawl(t.c, arena, id) == null);
}

test "a source's last listing, over a local value's limit, kept in pieces and read whole" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var t = try Testing.open(arena, std.testing.io);
    defer t.close();
    const id: [16]u8 = @splat('a');
    // A build before's, whole: read as it is.
    try t.c.setLocal(try snapshotKey(arena, id), "http://hal/\tx\n");
    try std.testing.expectEqualStrings("http://hal/\tx\n", (try loadSnapshot(t.c, arena, id)).?);
    // Grown from one piece to three, read whole.
    try saveSnapshot(t.c, arena, id, "http://hal/\tw\n");
    const big = try arena.alloc(u8, api.limits.value * 5 / 2);
    for (big, 0..) |*b, i| b.* = @intCast(i % 251);
    try saveSnapshot(t.c, arena, id, big);
    try std.testing.expectEqualSlices(u8, big, (try loadSnapshot(t.c, arena, id)).?);
    // Smaller again: the pieces past it gone.
    try saveSnapshot(t.c, arena, id, "http://hal/\ty\n");
    try std.testing.expectEqualStrings("http://hal/\ty\n", (try loadSnapshot(t.c, arena, id)).?);
    try std.testing.expectEqual(@as(usize, 2), (try t.c.localKeys(arena, try snapshotKey(arena, id), null, 0)).keys.len);
    // Forgotten, every piece.
    try forgetSnapshot(t.c, arena, id);
    try std.testing.expectEqual(@as(usize, 0), (try t.c.localKeys(arena, try snapshotKey(arena, id), null, 0)).keys.len);
    try std.testing.expect(try loadSnapshot(t.c, arena, id) == null);
}

test "a device's own source, reached where it serves it, its copies its own" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var t = try Testing.open(arena, std.testing.io);
    defer t.close();
    const c = t.c;
    const f = t.freight();
    const at = try source_url.deviceSource(arena, f.app.device_scheme, try t.suite.store.device(), "/downloads/");
    const source = try setDownloadsSource(f, arena, at);
    try std.testing.expect((try findSource(f, arena, at)).managed);
    try std.testing.expect((try findSource(f, arena, at)).address == null);
    try recordServed(c, arena, "http://hal.local:8008/");
    try std.testing.expectEqualStrings("http://hal.local:8008/downloads/", (try findSource(f, arena, at)).address.?);
    try std.testing.expectError(error.BadAddress, recordServed(c, arena, "ftp://hal/"));
    try fileDownload(c, source, "s/hal/03-daisy/r/hq", "Hal/03 Daisy.smp\t5\t1");
    const own = try ownCopies(c, arena, source);
    try std.testing.expectEqual(@as(usize, 1), own.len);
    try std.testing.expectEqual(@as(i64, 1), try countCopies(c, arena, source));
    // Removed, then served there again (as the Mac does as its port comes
    // back): marked as its downloads again.
    _ = try removeSource(f, arena, &source.id);
    _ = try setDownloadsSource(f, arena, at);
    try std.testing.expect((try findSource(f, arena, at)).managed);
    try std.testing.expectEqual(@as(i64, 0), try countCopies(c, arena, source));
}

test "a move onto a source's address, however typed, is refused" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var t = try Testing.open(arena, std.testing.io);
    defer t.close();
    const f = t.freight();
    const nas = try addSource(f, arena, "http://nas.local/My%20Videos/", &.{});
    const hal = try addSource(f, arena, "http://hal.local/Video/", &.{});
    const old = try findSource(f, arena, &hal);
    for ([_][]const u8{ "http://nas.local/My%20Videos/", "HTTP://NAS.local/My%20Videos/", "http://nas.local:80/My%20Videos/", "http://HAL.local:80/Video/" }) |same|
        try std.testing.expectError(error.SourceExists, addMoved(f, arena, old, same));
    // Another port, scheme, or path is another source.
    const moved = try addMoved(f, arena, old, "http://nas.local:8080/My%20Videos/");
    try std.testing.expect(!std.mem.eql(u8, &moved, &nas));
    _ = try addMoved(f, arena, old, "https://nas.local/My%20Videos/");
}

test "a source's path, as a person reads it" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const join = struct {
        fn of(a: std.mem.Allocator, u: []const u8) ![]const u8 {
            return std.mem.join(a, " › ", try sourcePath(a, u));
        }
    }.of;
    try std.testing.expectEqualStrings("hal › Shared › Field Notes", try join(arena, "http://hal/Shared/Field%20Notes/"));
    try std.testing.expectEqualStrings("art › Notes › 2026", try join(arena, "http://art.local/Shared/Notes/2026/"));
    try std.testing.expectEqualStrings("perihelion › podcasts", try join(arena, "http://perihelion.local:58208/podcasts/"));
    // Its last folder as its owner calls it, where its address couldn't.
    const folder: Source = .{ .id = @splat('0'), .url = "http://perihelion.local:8008/archive1841/", .name = "Archive1841" };
    try std.testing.expectEqualStrings("perihelion › Archive1841", try std.mem.join(arena, " › ", try shownPath(arena, folder)));
}

// Fuzz target: values another member's device writes (a copy, the crawl
// interval) and this device's own kept (its last crawl, a snapshot's
// pieces), as `std.testing.fuzz` varies them.

fn fuzzValues(_: void, smith: *std.testing.Smith) !void {
    var buf: [2048]u8 = undefined;
    const value = buf[0..smith.slice(&buf)];
    _ = CopyValue.parse(value);
    if (everyOf(value)) |hours| try std.testing.expect(hours <= max_crawl_hours);
    _ = parseLastCrawl(value);
    _ = piecesOf(value);
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    _ = relativeOrNull(arena_state.allocator(), "http://hal.local/", value);
}

test "fuzz: sources' values" {
    try std.testing.fuzz({}, fuzzValues, .{ .corpus = @import("testkit.zig").seeds(&.{
        &.{"Hal 01.smp\t1024\t1795689543"},
        &.{"8760"},
        &.{"1795689543000\tfailed\tRefused\tOwnNetwork"},
        &.{"1795689543000\tdeclined\tUnknownSetting"},
        &.{"http://hal.local/a%20b"},
    }) });
}
