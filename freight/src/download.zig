//! Downloads: an app's items' files, fetched into a directory of this
//! device's under their paths in the source that held them, so the
//! directory, crawled or served, names them as the collection did.
//!
//! Each file comes from its copies in the order copy racing gives (see
//! race.zig), the next tried when one fails. A file is fetched into
//! `<path>.part`, resumed by a range request where an earlier attempt left
//! off, and renamed once whole; one already there at its size is kept.
//!
//! A device's downloads (`reconcile`) go further: its directory is a
//! source of its own, `managed`, which it serves and no one crawls; each
//! file fetched is recorded as its copy at the very key it came from,
//! so devices see it and copy racing can use it. Items wanted by hand stay,
//! in this device's own state, until deleted; what else it keeps, and what
//! it's done with, its app plans (`Plan`), the rest left as it is. It keeps `floor_bytes` free.

const std = @import("std");
const Io = std.Io;
const cancel = @import("ferry").net.cancel;
const library = @import("sources.zig");
const deadline = @import("ferry").net.deadline;
const race = @import("race.zig");
const reach_ = @import("reach.zig");
const volumes = @import("volumes.zig");
const api = @import("ferry").api;
const strings_ = @import("ferry").strings;
const Strings = strings_.Strings;
const testkit = @import("testkit.zig");
const Freight = @import("app.zig").Freight;

/// One file to fetch.
pub const File = struct {
    /// The key of the copy it's fetched as and filed as, as its app files
    /// it (e.g., `s/hal/03-daisy/hq`).
    key: []const u8,
    /// Where it goes, relative to the directory: its path in the source.
    path: []const u8,
    size: u64,
    /// Its copies' URLs, those not under an unavailable directory first.
    urls: []const []const u8,
    /// The source of the copy its path and size are (its first available
    /// one's), to say which it waits on while it's away; empty if unknown.
    source: []const u8 = "",
    /// Whether a file already at its path, of another size, may be
    /// replaced: one this device's own downloads recorded. Else it's
    /// someone's own file, or another download's that a member's device
    /// gave the same path, and stays.
    replaces: bool = false,
};

/// Whether a source's path is one to fetch to, or delete: within the
/// directory, hidden nowhere along it, since a path comes from whichever
/// member's device crawled it (and could otherwise name, say,
/// `.ssh/authorized_keys`). Which files are its app's is the app's to plan.
pub fn safe(path: []const u8) bool {
    if (path.len == 0 or path[0] == '/' or std.mem.indexOfScalar(u8, path, '\\') != null) return false;
    var segments = std.mem.splitScalar(u8, path, '/');
    while (segments.next()) |s| {
        if (s.len == 0 or s[0] == '.') return false;
    }
    return true;
}

test "a path to fetch to is within the directory, hidden nowhere" {
    try std.testing.expect(safe("Hal/Part 1/Hal 01.smp"));
    try std.testing.expect(!safe("../Hal 01.smp"));
    try std.testing.expect(!safe("/Users/hal/Hal 01.smp"));
    try std.testing.expect(!safe(".ssh/authorized_keys"));
    try std.testing.expect(!safe("a/.hidden/Hal 01.smp"));
}

/// The largest file taken as a copy's size, past any real one (a
/// petabyte), so a size another device wrote can't overflow what's added.
pub const max_size = 1 << 50;

/// Whether a file is one to fetch: on a `safe` path, within `max_size`.
fn fit(file: File) bool {
    return safe(file.path) and file.size <= max_size;
}

/// How far a file has come, told as it does; told back whether to go on
/// (false: it's no longer wanted, and stops, its `.part` deleted).
pub const Progress = struct {
    context: *anyopaque,
    report: *const fn (context: *anyopaque, done: u64, total: u64) Verdict,

    /// Whether to go on, as told so far: `error.Unwanted` (its part to be
    /// deleted) or `error.Stopped` (its part kept, to resume) if not.
    fn ask(progress: ?Progress, done: u64, total: u64) !void {
        const p = progress orelse return;
        switch (p.report(p.context, done, total)) {
            .go_on => {},
            .unwanted => return error.Unwanted,
            .stop => return error.Stopped,
        }
    }
};

/// What a file under way is told as it comes: to go on, that it's no
/// longer wanted, or to stop for now.
pub const Verdict = enum { go_on, unwanted, stop };

pub const Fetched = enum { fetched, kept };

/// Fetches `file` into `dir`, from the first of its copies (raced) that
/// gives all of it, each connecting as `reach` scopes it; `error.UnsafePath`
/// for a path not `safe` or a size past `max_size`.
pub fn fetch(io: Io, gpa: std.mem.Allocator, arena: std.mem.Allocator, client: *std.http.Client, memory: *race.Memory, reach: reach_.Reach, dir: Io.Dir, file: File, now_ms: u64, progress: ?Progress) !Fetched {
    if (!fit(file)) return error.UnsafePath;
    if (cancel.lenient(io, dir.statFile(io, file.path, .{}))) |st| {
        if (st.size == file.size) return .kept;
        if (!file.replaces) return error.PathTaken;
    }
    if (std.fs.path.dirname(file.path)) |parent| try dir.createDirPath(io, parent);
    const part = try std.fmt.allocPrint(arena, "{s}.part", .{file.path});
    // However it ends (canceled, stopped, or none gave a byte), no part
    // left empty behind it; one renamed whole is gone already.
    defer dropEmpty(io, dir, part);
    var last: anyerror = error.NoCopies;
    for (try race.order(io, gpa, arena, memory, reach, file.urls, now_ms)) |u| {
        fetchFrom(io, arena, client, reach.of(u), dir, part, u, file.size, progress) catch |err| {
            if (err == error.Canceled) return err;
            if (err == error.Unwanted) {
                _ = cancel.lenient(io, dir.deleteFile(io, part));
                return err;
            }
            if (err == error.Stopped) return err;
            last = err;
            try memory.lost(io, gpa, u, now_ms);
            continue;
        };
        try dir.rename(part, dir, file.path, io);
        return .fetched;
    }
    return last;
}

/// A minute to answer, and a minute for each mebibyte after; 2 seconds in
/// tests, so a stalled server's test takes seconds.
const step_ms: i64 = if (@import("builtin").is_test) 2 * 1000 else 60 * 1000;

/// What an attempt cut short must bring for its file to be tried again in
/// the same pass: the mebibyte `step_ms` paces, so a pass lasts at most
/// about a minute a mebibyte fetched, and a couple a file, however a
/// server trickles.
const again_bytes = 1 << 20;

/// The most times a file is tried again in one pass, each attempt having
/// brought `again_bytes`: past it, away till the next pass, its part kept,
/// so one server can't hold a pass for as long as its file is large.
const max_again: u32 = if (@import("builtin").is_test) 2 else 64;

/// A body passed on to `out` as it comes (never past `size`, if known,
/// whatever the server sends), asking `progress` as it goes, and counting
/// each mebibyte in `beat`, for `deadline.paced` to give each a minute.
const Receiving = struct {
    body: *Io.Reader,
    out: *Io.Writer,
    done: u64,
    size: ?u64,
    progress: ?Progress = null,
    /// Flushed as each read comes, as for a browser waiting on it.
    flushing: bool = false,
    beat: std.atomic.Value(u64) = .init(0),

    fn run(r: *Receiving) !void {
        defer r.beat.store(deadline.finished, .release);
        while (r.size == null or r.done < r.size.?) {
            const left = if (r.size) |s| s - r.done else std.math.maxInt(u64);
            const n = r.body.stream(r.out, .limited(@intCast(@min(left, 1 << 20)))) catch |err| switch (err) {
                error.EndOfStream => return,
                else => |e| return e,
            };
            if (n == 0) return;
            const before = r.done >> 20;
            r.done += n;
            if (r.done >> 20 != before) r.beat.store(r.done >> 20, .release);
            if (r.flushing) try r.out.flush();
            try Progress.ask(r.progress, r.done, r.size orelse 0);
        }
    }
};

/// Fetches `url` into `part`, resuming where it leaves off.
fn fetchFrom(io: Io, arena: std.mem.Allocator, client: *std.http.Client, scope: reach_.Scope, dir: Io.Dir, part: []const u8, url: []const u8, size: u64, progress: ?Progress) !void {
    const out = try dir.createFile(io, part, .{ .truncate = false });
    defer out.close(io);
    var have = try out.length(io);
    if (have > size) {
        try out.setLength(io, 0);
        have = 0;
    }
    try Progress.ask(progress, have, size);
    if (have < size) {
        var range_buf: [64]u8 = undefined;
        // A minute to answer, and a minute for each mebibyte after (at
        // least 17 KB/s): so long as bytes come, a large file goes on, but
        // a server sending one at a time doesn't hold reconciling.
        var relay: Relay = .{};
        try relay.open(io, arena, client, scope, url, if (have > 0) try std.fmt.bufPrint(&range_buf, "bytes={d}-", .{have}) else null);
        defer relay.deinit();
        // Only from where the file stands, else it would be corrupted;
        // whole, from the beginning. Either, of a file of `size` bytes: a
        // copy of another size (another device's record wrong) is no copy.
        if (relay.status == .partial_content) {
            const range = relay.content_range orelse return error.BadRange;
            if (rangeStart(range) != have) return error.BadRange;
            if (rangeTotal(range)) |total| if (total != size) return error.WrongSize;
        } else if (have > 0) {
            try out.setLength(io, 0);
            have = 0;
        }
        if (relay.length) |l| if (l != size - have) return error.WrongSize;
        const body = relay.response.reader(&relay.transfer);
        var write_buf: [64 * 1024]u8 = undefined;
        var writer = out.writer(io, &write_buf);
        try writer.seekTo(have);
        // Cut short (its deadline passed, its connection lost), what came is
        // kept, to resume from: else a copy slower than its buffer fills
        // each minute left its part empty, attempt after attempt.
        errdefer writer.interface.flush() catch {};
        var receiving: Receiving = .{ .body = body, .out = &writer.interface, .done = have, .size = size, .progress = progress };
        deadline.paced(io, step_ms, &receiving.beat, Receiving.run, .{&receiving}) catch |err| switch (err) {
            error.ReadFailed => return relay.response.bodyErr() orelse error.ReadFailed,
            error.WriteFailed => return writer.err orelse error.WriteFailed,
            else => |e| return e,
        };
        try writer.interface.flush();
    }
    if (try out.length(io) != size) return error.Truncated;
}

/// A copy's file passed on as it comes (to a browser saving it, through
/// this device, which can reach sources the browser may not): from its
/// beginning, or from a `range` asked for (a `Range` header's value, passed
/// on as is, so a browser resumes). The same deadlines as fetching: a
/// minute to answer, and a minute for each mebibyte after.
pub const Relay = struct {
    request: std.http.Client.Request = undefined,
    response: std.http.Client.Response = undefined,
    transfer: [64 * 1024]u8 = undefined,
    status: std.http.Status = .ok,
    /// Its bytes, if the source says; its `Content-Range`, for a range.
    length: ?u64 = null,
    content_range: ?[]const u8 = null,
    /// Whether `request` was made, for `open` to end one its deadline
    /// passed as it was answered.
    asked: bool = false,

    /// Asks the source for it, connecting as `scope` allows (reach.zig),
    /// within a minute of connecting; once it answers, `status`, `length`,
    /// and `content_range` say what comes.
    pub fn open(relay: *Relay, io: Io, arena: std.mem.Allocator, client: *std.http.Client, scope: reach_.Scope, url: []const u8, range: ?[]const u8) !void {
        const uri = try std.Uri.parse(url);
        deadline.within(io, step_ms, ask, .{ relay, client, scope, uri, range }) catch |err| {
            if (relay.asked) relay.request.deinit();
            return err;
        };
        errdefer relay.request.deinit();
        relay.status = relay.response.head.status;
        switch (relay.status) {
            .ok, .partial_content => {},
            .not_found => return error.NotFound,
            .range_not_satisfiable => return error.BadRange,
            else => return error.BadStatus,
        }
        relay.length = relay.response.head.content_length;
        var headers = relay.response.head.iterateHeaders();
        while (headers.next()) |h| if (std.ascii.eqlIgnoreCase(h.name, "content-range")) {
            relay.content_range = try arena.dupe(u8, h.value);
        };
    }

    /// Connects, asks, and takes the answer's head, as `open`'s deadline
    /// bounds them.
    fn ask(relay: *Relay, client: *std.http.Client, scope: reach_.Scope, uri: std.Uri, range: ?[]const u8) !void {
        relay.request = try client.request(.GET, uri, .{
            // No redirect: it could lead anywhere the server likes.
            .redirect_behavior = .not_allowed,
            // Bytes as stored, so lengths and ranges are the file's.
            .headers = .{ .accept_encoding = .{ .override = "identity" } },
            .extra_headers = if (range) |r| &.{.{ .name = "range", .value = r }} else &.{},
        });
        errdefer relay.request.deinit();
        try reach_.checkRequest(scope, &relay.request);
        try relay.request.sendBodiless();
        relay.response = try relay.request.receiveHead(&.{});
        relay.asked = true;
    }

    /// Passes its bytes on to `out`, flushing as they come.
    pub fn pump(relay: *Relay, io: Io, out: *Io.Writer) !void {
        const body = relay.response.reader(&relay.transfer);
        var receiving: Receiving = .{ .body = body, .out = out, .done = 0, .size = relay.length, .flushing = true };
        deadline.paced(io, step_ms, &receiving.beat, Receiving.run, .{&receiving}) catch |err| switch (err) {
            error.ReadFailed => return relay.response.bodyErr() orelse error.ReadFailed,
            else => |e| return e,
        };
        if (relay.length) |l| if (receiving.done != l) return error.Truncated;
    }

    pub fn deinit(relay: *Relay) void {
        relay.request.deinit();
    }
};

/// Where a `206` response says its bytes start (`Content-Range: bytes
/// 100-199/300`).
fn rangeStart(value: []const u8) ?u64 {
    const rest = std.mem.trimStart(u8, value, " ");
    if (!std.mem.startsWith(u8, rest, "bytes ")) return null;
    const spec = rest["bytes ".len..];
    const dash = std.mem.indexOfScalar(u8, spec, '-') orelse return null;
    return std.fmt.parseInt(u64, std.mem.trim(u8, spec[0..dash], " "), 10) catch null;
}

/// The whole file's size a `206` response's `Content-Range` gives (`bytes
/// 100-199/300`); null for `*` or a value that isn't one.
fn rangeTotal(value: []const u8) ?u64 {
    const slash = std.mem.lastIndexOfScalar(u8, value, '/') orelse return null;
    return std.fmt.parseInt(u64, std.mem.trim(u8, value[slash + 1 ..], " "), 10) catch null;
}

test "a change to what's kept, as one file comes, is seen by each file planned before it" {
    var f: Fetching = .{};
    const planned = f.mark();
    try std.testing.expect(!f.changedSince(planned));
    // A deletion as the first file comes: it asks, and goes on.
    f.recheck();
    var seen = planned;
    try std.testing.expect(f.changedSince(seen));
    seen = f.mark();
    try std.testing.expect(!f.changedSince(seen));
    // The next file, planned before the deletion, is asked too.
    try std.testing.expect(f.changedSince(planned));
}

test "a Content-Range's start" {
    try std.testing.expectEqual(@as(?u64, 100), rangeStart("bytes 100-199/300"));
    try std.testing.expectEqual(@as(?u64, 0), rangeStart("bytes 0-9/*"));
    try std.testing.expectEqual(@as(?u64, null), rangeStart("bytes */300"));
    try std.testing.expectEqual(@as(?u64, null), rangeStart("items 1-2/3"));
    try std.testing.expectEqual(@as(?u64, 300), rangeTotal("bytes 100-199/300"));
    try std.testing.expectEqual(@as(?u64, null), rangeTotal("bytes 0-9/*"));
}

/// A local value, if set.
fn localValue(c: *api.Collection, arena: std.mem.Allocator, key: []const u8) !?[]const u8 {
    return c.getLocal(arena, key) catch |e| return if (e == error.NoSuchKey) null else e;
}

// A device's downloads.

const dir_key = "downloads/dir";
const source_key = "downloads/source";
const at_prefix = "downloads/at/";
/// This device's own record of each download's file, by its copy's key (its
/// path and size, tab-separated), which doesn't sync: what it plays and marks
/// from, whatever becomes of the shared records (`held:`, for other devices
/// to stream from), which a source's moving (a port changed) or going
/// (its drive's source removed) empties.
pub const file_prefix = "downloads/file/";

/// A download this device holds, by its own record: its copy's key, path,
/// and size.
pub const LocalFile = struct { key: []const u8, path: []const u8, size: u64 };

/// This device's downloads by its own records (`file_prefix`).
pub fn localFiles(db: *api.Collection, arena: std.mem.Allocator) ![]LocalFile {
    var out: std.ArrayList(LocalFile) = .empty;
    for ((try db.localKeys(arena, file_prefix, null, std.math.maxInt(u32))).keys) |k| {
        const value = try localValue(db, arena, k) orelse continue;
        var fields = std.mem.splitScalar(u8, value, '\t');
        const path = fields.next() orelse continue;
        const size = std.fmt.parseInt(u64, fields.next() orelse continue, 10) catch continue;
        // A record of another shape is no record (an app converts its own).
        if (fields.next() != null) continue;
        try out.append(arena, .{ .key = k[file_prefix.len..], .path = path, .size = size });
    }
    return out.items;
}

/// Free space a download never goes below: a computer's 20 GB; a phone's
/// or tablet's 2 GB, as 20 is more than many have free.
pub const floor_bytes: u64 = if (@import("builtin").os.tag == .ios) 2_000_000_000 else 20_000_000_000;

/// `floor_bytes`, unless the app's environment's `DOWNLOAD_FLOOR` gives
/// another (in bytes), for testing on a small disk, such as a VM's; none in
/// unit tests, so they pass whatever the computer's free space.
pub fn floor(arena: std.mem.Allocator, strings: *const Strings) !u64 {
    if (@import("builtin").is_test) return 0;
    const text = std.c.getenv(try strings_.environment(arena, strings, "DOWNLOAD_FLOOR")) orelse return floor_bytes;
    return std.fmt.parseInt(u64, std.mem.span(text), 10) catch floor_bytes;
}

pub const Settings = struct {
    dir: []const u8,
    source: library.Source,
};

/// Sets where this device keeps downloads (`dir`), the URL it serves them
/// at (made a source, `managed`, if it isn't one). It's marked again unless
/// its mark is newer than its address: other devices take the mark only
/// from the address's writer, so one that arrives before the address (as
/// syncing sends winners in the order written, and the address was written
/// again, as a removed source added back is) would be refused for good.
pub fn configure(freight: Freight, arena: std.mem.Allocator, dir: []const u8, served_at: []const u8) !void {
    const db = freight.collection;
    const source = try library.setDownloadsSource(freight, arena, served_at);
    try db.setLocal(dir_key, dir);
    try db.setLocal(source_key, source.url);
}

/// This device's downloads' settings, if configured.
pub fn settings(freight: Freight, arena: std.mem.Allocator) !?Settings {
    const db = freight.collection;
    const dir = try localValue(db, arena, dir_key) orelse return null;
    const served_at = try localValue(db, arena, source_key) orelse return null;
    const source = library.findSource(freight, arena, served_at) catch return null;
    return .{ .dir = dir, .source = source };
}

/// When a copy (its key) was last fetched or found fetched, in wall
/// milliseconds; 0 if never.
pub fn fetchedAt(db: *api.Collection, arena: std.mem.Allocator, key: []const u8) !u64 {
    return std.fmt.parseInt(u64, try localValue(db, arena, try std.fmt.allocPrint(arena, "{s}{s}", .{ at_prefix, key })) orelse "0", 10) catch 0;
}

/// A file this device's downloads hold.
pub const Held = struct {
    /// Its copy's key.
    key: []const u8,
    path: []const u8,
    size: u64,
};

/// Those this device itself recorded: another member's device may write a
/// copy of this device's downloads too, which mustn't have it delete (or
/// keep) a file of its choosing.
pub fn held(db: *api.Collection, arena: std.mem.Allocator, source: library.Source) ![]Held {
    var out: std.ArrayList(Held) = .empty;
    for (try library.ownCopies(db, arena, source)) |c| {
        const key = c.key;
        const copy = library.CopyValue.parse(c.value);
        // A path comes from whichever member's device wrote it.
        if (!safe(copy.path)) continue;
        const path = copy.path;
        const size = copy.size orelse 0;
        if (size > max_size) continue;
        try out.append(arena, .{ .key = key, .path = path, .size = size });
    }
    return out.items;
}

/// The size of the file at `path`, null if there's none to stat; canceled,
/// an error, as a file taken for gone would be forgotten.
/// Deletes `part` if it's there and empty, even as its task is canceled.
fn dropEmpty(io: Io, dir: Io.Dir, part: []const u8) void {
    const was = io.swapCancelProtection(.blocked);
    defer _ = io.swapCancelProtection(was);
    const st = dir.statFile(io, part, .{}) catch return;
    if (st.size == 0) dir.deleteFile(io, part) catch {};
}

fn sizeAt(io: Io, dir: Io.Dir, path: []const u8) Io.Cancelable!?u64 {
    const st = dir.statFile(io, path, .{}) catch |err| return if (@as(anyerror, err) == error.Canceled) error.Canceled else null;
    return st.size;
}

/// Whether another source holds a download alike (its copy's key and size,
/// not unavailable); if not, it's the only copy.
pub fn confirmed(db: *api.Collection, arena: std.mem.Allocator, sources: []const library.Source, unavailable: *const library.UnavailableDirs, h: Held) !bool {
    for (try db.getFields(arena, h.key)) |f| {
        const held_copy = library.copyIn(f.name, f.value) orelse continue;
        const source_id = held_copy.source;
        const source = for (sources) |rp| {
            if (std.mem.eql(u8, &rp.id, source_id)) break rp;
        } else continue;
        if (source.managed or unavailable.has(source_id, f.value)) continue;
        if ((held_copy.copy.size orelse continue) == h.size) return true;
    }
    return false;
}

/// Free bytes on the volume holding a directory (volumes.zig's): where it
/// can't be told, reconciling goes on unchecked, as a floor it can't
/// measure can't hold back a download a person asked for.
pub const freeBytes = volumes.freeBytes;

/// What reconciling did.
pub const Reconciled = struct {
    fetched: usize = 0,
    kept: usize = 0,
    deleted: usize = 0,
    failed: usize = 0,
    /// Files whose copies are all away (not found, or their servers out of
    /// reach: a drive unplugged, a server off), left for the next pass,
    /// unsaid, as being away is no failure.
    away: usize = 0,
    /// The source the last of those waits on (`File.source`), for its app
    /// to say "waiting for it to come back", if known.
    away_source: ?[]const u8 = null,
    /// Files left for want of space (keeping `floor_bytes` free).
    no_room: usize = 0,
    /// Files left while held (a stream playing), for when it isn't.
    held: usize = 0,
    /// Why the last file that failed did, as it failed (the API names it).
    @"error": ?anyerror = null,
    /// Which file that was: its copy's key, and its path in the folder
    /// (for `PathTaken`, the file in the way); null where it failed
    /// before it was a file to fetch (a kept item with no copy), and the
    /// path null where it isn't one fit to show (`UnsafePath`).
    failed_key: ?[]const u8 = null,
    failed_path: ?[]const u8 = null,
    /// What's kept changed as it ran (`Fetching.recheck`): it stopped
    /// before the next file, for its app to plan again and reconcile.
    replan: bool = false,

    /// Notes a file left as it's away, and the source it waits on.
    fn leftAway(r: *Reconciled, f: File) void {
        r.away += 1;
        if (f.source.len > 0) r.away_source = f.source;
    }

    /// Notes a file failing (the last failure, as `error` keeps it).
    fn fail(r: *Reconciled, err: anyerror, key: ?[]const u8, path: ?[]const u8) void {
        r.failed += 1;
        r.@"error" = err;
        r.failed_key = key;
        r.failed_path = path;
    }
};

/// How far reconciling has come, in megabytes, and the file under way.
pub const Counter = struct {
    done: *std.atomic.Value(u32),
    total: *std.atomic.Value(u32),
    fetching: ?*Fetching = null,
};

/// The file being fetched, if any: its item's full key, its size, and its
/// bytes here so far (a resumed file's earlier ones too), read from any
/// thread.
pub const Fetching = struct {
    mutex: Io.Mutex = .init,
    key: [1024]u8 = undefined,
    len: usize = 0,
    done: u64 = 0,
    size: u64 = 0,
    /// Counts changes to what's kept (something deleted, or what an app
    /// keeps), so each file planned before one is asked again
    /// whether it's still wanted: the one under way, which stops if not,
    /// and each after it, which isn't started. A count, not a flag one
    /// file's asking clears, which left the files after it unasked.
    changes: std.atomic.Value(u32) = .init(0),

    /// Set to stop reconciling: the file under way at its next mebibyte
    /// (its part kept, to resume), and none after.
    stopping: std.atomic.Value(bool) = .init(false),
    /// Items (full keys, or keys above them, as a title's) no longer kept
    /// since reconciling began (`unwant`), behind `mutex`: one under way
    /// stops, its part deleted, and none is begun.
    unwanted: std.ArrayList([]u8) = .empty,

    /// Notes that what's kept changed (something wanted, a series' choice):
    /// reconciling under way plans again once the file under way is done.
    /// Any thread.
    pub fn recheck(f: *Fetching) void {
        _ = f.changes.fetchAdd(1, .acq_rel);
    }

    /// Notes `item` (a full key, or a key above items, as a title's) no
    /// longer kept: one under way stops, its part deleted, and none is
    /// begun, until reconciling ends. Any thread.
    pub fn unwant(f: *Fetching, io: Io, gpa: std.mem.Allocator, item: []const u8) !void {
        const copy = try gpa.dupe(u8, item);
        errdefer gpa.free(copy);
        f.mutex.lockUncancelable(io);
        defer f.mutex.unlock(io);
        try f.unwanted.append(gpa, copy);
        _ = f.changes.fetchAdd(1, .acq_rel);
    }

    /// Whether `item` was unwanted since reconciling began.
    pub fn isUnwanted(f: *Fetching, io: Io, item: []const u8) bool {
        f.mutex.lockUncancelable(io);
        defer f.mutex.unlock(io);
        for (f.unwanted.items) |u| {
            if (std.mem.eql(u8, item, u)) return true;
            if (item.len > u.len and std.mem.startsWith(u8, item, u) and item[u.len] == '/') return true;
        }
        return false;
    }

    /// Forgets what was unwanted, as reconciling ends.
    fn clearUnwanted(f: *Fetching, io: Io, gpa: std.mem.Allocator) void {
        f.mutex.lockUncancelable(io);
        defer f.mutex.unlock(io);
        for (f.unwanted.items) |u| gpa.free(u);
        f.unwanted.clearRetainingCapacity();
    }

    pub fn deinit(f: *Fetching, gpa: std.mem.Allocator) void {
        for (f.unwanted.items) |u| gpa.free(u);
        f.unwanted.deinit(gpa);
    }

    /// Stops reconciling under way, and any after, until `start`. Any
    /// thread.
    pub fn stop(f: *Fetching) void {
        f.stopping.store(true, .release);
    }

    /// Lets reconciling run again, after `stop`.
    pub fn start(f: *Fetching) void {
        f.stopping.store(false, .release);
    }

    pub fn stopped(f: *const Fetching) bool {
        return f.stopping.load(.acquire);
    }

    /// The changes so far, to tell later ones by (`changedSince`).
    pub fn mark(f: *const Fetching) u32 {
        return f.changes.load(.acquire);
    }

    /// Whether what's kept changed since `seen` (a `mark`).
    fn changedSince(f: *const Fetching, seen: u32) bool {
        return f.mark() != seen;
    }

    /// Notes `item` under way (null: none), with `done` bytes; one whose key
    /// is too long to note isn't.
    pub fn note(f: *Fetching, io: Io, item: ?[]const u8, size: u64) void {
        f.mutex.lockUncancelable(io);
        defer f.mutex.unlock(io);
        if (item) |i| {
            if (i.len > f.key.len) {
                f.len = 0;
                return;
            }
            @memcpy(f.key[0..i.len], i);
            f.len = i.len;
        } else f.len = 0;
        f.done = 0;
        f.size = size;
    }

    pub fn progress(f: *Fetching, io: Io, done: u64) void {
        f.mutex.lockUncancelable(io);
        defer f.mutex.unlock(io);
        if (f.len > 0) f.done = done;
    }

    pub fn get(f: *Fetching, io: Io, arena: std.mem.Allocator) !?struct { key: []const u8, done: u64, size: u64 } {
        f.mutex.lockUncancelable(io);
        defer f.mutex.unlock(io);
        if (f.len == 0) return null;
        return .{ .key = try arena.dupe(u8, f.key[0..f.len]), .done = f.done, .size = f.size };
    }
};

/// What an app keeps downloaded, as it planned it, for the app alone knows
/// what its items are and which to keep: the files to keep, in order, each
/// item once; and this device's downloads it's done with, to delete and not
/// fetch again. A download in neither stays as it is. `missing`, files
/// kept that have no copy to fetch from, each failed (`NoSuchKey`).
pub const Plan = struct {
    files: []const File,
    done: []const Held = &.{},
    missing: usize = 0,
};

/// Brings this device's downloads in line with `plan`, as its app planned
/// it once `planned_at` (`Fetching.mark`) was the changes so far: forgets
/// copies whose files are gone (deleted by hand, or a directory changed),
/// deletes what its app's done with, and fetches what's kept, recording
/// each file as fetched. What's kept changing since (`Fetching.recheck`),
/// it stops before the next file, saying to plan again (`replan`); an item
/// no longer kept (`Fetching.unwant`) stops at once. `writer`, if given, is
/// held around each write, as other connections' writers are. While `hold`
/// is set (a stream playing, which a download would slow), no file is
/// begun: a file under way finishes, and the rest wait for the next
/// reconciling.
pub fn reconcile(io: Io, gpa: std.mem.Allocator, arena: std.mem.Allocator, client: *std.http.Client, memory: *race.Memory, freight: Freight, writer: ?*Io.Mutex, wall_ms: u64, plan: Plan, planned_at: u32, counter: ?Counter, hold: ?*const std.atomic.Value(bool)) !Reconciled {
    const db = freight.collection;
    defer if (counter) |c| if (c.fetching) |f| f.clearUnwanted(io, gpa);
    const s = try settings(freight, arena) orelse return error.NoDownloads;
    // Which copies may reach this device's own network, read once.
    const reach = try reach_.Reach.load(freight, arena);
    var out: Reconciled = .{};
    if (plan.missing > 0) {
        out.fail(error.NoSuchKey, null, null);
        out.failed += plan.missing - 1;
    }
    try Io.Dir.cwd().createDirPath(io, s.dir);
    var dir = try Io.Dir.cwd().openDir(io, s.dir, .{});
    defer dir.close(io);

    // Gone by hand: forgotten. The rest, as recorded, aren't recorded
    // again, which would write (and sync) an operation per file each time.
    var recorded: std.StringHashMapUnmanaged(Held) = .empty;
    for (try held(db, arena, s.source)) |h| {
        const there = try sizeAt(io, dir, h.path) == h.size;
        if (!there) try locked(writer, io, db, h.key, s.source, "") else try recorded.put(arena, h.key, h);
    }
    for (try localFiles(db, arena)) |f| {
        // A record of a path not fit to stat is forgotten unread.
        const there = safe(f.path) and try sizeAt(io, dir, f.path) == f.size;
        if (!there) try db.removeLocal(try std.fmt.allocPrint(arena, "{s}{s}", .{ file_prefix, f.key }));
    }

    // Done with: deleted, and not fetched again; a path not `safe`, failed.
    for (plan.done) |h| {
        if (!safe(h.path)) {
            out.fail(error.UnsafePath, h.key, null);
            continue;
        }
        try delete(io, arena, dir, db, writer, s.source, h, &out);
    }

    // What's kept, as its app planned it: each on a path fit to fetch to,
    // within `max_size`, else failed, as a plan's paths come from whichever
    // member's device crawled them.
    var fit_files: std.ArrayList(File) = .empty;
    for (plan.files) |f| {
        if (fit(f)) {
            try fit_files.append(arena, f);
            continue;
        }
        out.fail(error.UnsafePath, f.key, null);
    }
    const files = fit_files.items;

    // Fetched, keeping the floor free. How far it's come counts only what
    // still needs fetching, a file left (for want of room, or held back)
    // leaving the total rather than counting as done, so nothing fetched
    // never reads as all of it.
    var total_mb: u64 = 0;
    for (files) |f| {
        const have = try sizeAt(io, dir, f.path) orelse 0;
        if (have != f.size) total_mb += f.size / 1_000_000;
    }
    if (counter) |c| {
        c.done.store(0, .monotonic);
        c.total.store(@intCast(@min(total_mb, std.math.maxInt(u32))), .monotonic);
    }
    // In order; one cut short a mebibyte or more further along than it
    // began (a server stalling, or too slow for its deadline) after the
    // rest, resumed from its part, again while each attempt brings one, up
    // to `max_again` times.
    const Queued = struct { file: File, again: u32 = 0 };
    var queue: std.ArrayList(Queued) = .empty;
    for (files) |f| try queue.append(arena, .{ .file = f });
    var next: usize = 0;
    while (next < queue.items.len) : (next += 1) {
        const f = queue.items[next].file;
        // What an attempt allocates goes as it ends, so a pass's retries
        // don't add up.
        var attempt_state: std.heap.ArenaAllocator = .init(gpa);
        defer attempt_state.deinit();
        const attempt = attempt_state.allocator();
        const mb: u32 = @intCast(@min(f.size / 1_000_000, std.math.maxInt(u32)));
        const have = try sizeAt(io, dir, f.path) orelse 0;
        // Fetched (or failed, or found here meanwhile): done; left (held
        // back, or no room): out of the total; again: neither, yet.
        var end: enum { done, left, again } = .done;
        defer if (counter) |c| if (have != f.size) switch (end) {
            .done => _ = c.done.fetchAdd(mb, .monotonic),
            .left => _ = c.total.fetchSub(@min(mb, c.total.load(.monotonic)), .monotonic),
            .again => {},
        };
        if (have != f.size) if (hold) |h| if (h.load(.acquire)) {
            out.held += 1;
            end = .left;
            continue;
        };
        const part_path = try std.fmt.allocPrint(attempt, "{s}.part", .{f.path});
        const part = try sizeAt(io, dir, part_path) orelse 0;
        if (have != f.size) {
            const need = f.size -| part;
            if (freeBytes(arena, s.dir)) |free| if (free < need +| try floor(arena, &db.suite.strings)) {
                out.no_room += 1;
                end = .left;
                continue;
            };
        }
        const under_way = if (counter) |c| c.fetching else null;
        if (under_way) |u| if (u.stopped()) break;
        if (under_way) |u| if (u.isUnwanted(io, f.key)) continue;
        // What's kept changed since this was planned: planned again first.
        if (under_way) |u| if (u.changedSince(planned_at)) {
            out.replan = true;
            break;
        };
        var noted: struct {
            f: *Fetching,
            io: Io,
            key: []const u8,
            fn report(context: *anyopaque, done: u64, _: u64) Verdict {
                const n: *@This() = @ptrCast(@alignCast(context));
                n.f.progress(n.io, done);
                if (n.f.stopped()) return .stop;
                return if (n.f.isUnwanted(n.io, n.key)) .unwanted else .go_on;
            }
        } = undefined;
        if (under_way) |u| {
            u.note(io, f.key, f.size);
            noted = .{ .f = u, .io = io, .key = f.key };
        }
        defer if (under_way) |u| u.note(io, null, 0);
        var file = f;
        var owned = recorded.valueIterator();
        file.replaces = while (owned.next()) |h| {
            if (std.mem.eql(u8, h.path, f.path)) break true;
        } else false;
        const fetched = fetch(io, gpa, attempt, client, memory, reach, dir, file, wall_ms, if (under_way != null) .{ .context = &noted, .report = @TypeOf(noted).report } else null) catch |err| {
            if (err == error.Canceled) return err;
            // No longer wanted, as it came: stopped, nothing recorded.
            if (err == error.Unwanted) continue;
            // Stopped for now (as the device leaves): nothing after it.
            if (err == error.Stopped) break;
            // A mebibyte or more further along than it began: resumed
            // after the rest, `max_again` times at most. Less (a server
            // trickling), as one bringing none: its part kept for the next
            // pass, so each attempt again is paid for by a mebibyte, as
            // `fetchFrom` paces them.
            if ((try sizeAt(io, dir, part_path) orelse 0) >= part +| again_bytes) {
                const again = queue.items[next].again;
                if (again >= max_again) {
                    out.leftAway(f);
                    continue;
                }
                try queue.append(arena, .{ .file = f, .again = again + 1 });
                end = .again;
                continue;
            }
            if (away(err)) {
                out.leftAway(f);
                continue;
            }
            out.fail(err, f.key, f.path);
            continue;
        };
        if (fetched == .fetched) out.fetched += 1 else out.kept += 1;
        const at = try std.fmt.allocPrint(arena, "{s}{s}", .{ at_prefix, f.key });
        if (fetched == .fetched or try localValue(db, arena, at) == null) try db.setLocal(at, try std.fmt.allocPrint(arena, "{d}", .{wall_ms}));
        // Written only as it changes, so a download run finding all here
        // commits nothing (an app rereads as its data changes).
        const file_key = try std.fmt.allocPrint(arena, "{s}{s}", .{ file_prefix, f.key });
        const file_value = try std.fmt.allocPrint(arena, "{s}\t{d}", .{ f.path, f.size });
        const file_was = try localValue(db, arena, file_key);
        if (file_was == null or !std.mem.eql(u8, file_was.?, file_value)) try db.setLocal(file_key, file_value);
        const copy = f.key;
        if (fetched == .kept) if (recorded.get(copy)) |h| if (std.mem.eql(u8, h.path, f.path) and h.size == f.size) continue;
        const value = try std.fmt.allocPrint(arena, "{s}\t{d}\t{d}", .{ f.path, f.size, @divTrunc(Io.Timestamp.now(io, .real).toMilliseconds(), 1000) });
        try locked(writer, io, db, copy, s.source, value);
    }
    return out;
}

/// Whether a copy's failing says only that it's away for now: none
/// reachable (their sources' devices not saying where they serve), not
/// found (as a drive unplugged lists nothing), or its server out of reach.
fn away(err: anyerror) bool {
    return err == error.NoCopies or err == error.NotFound or @import("ferry").net.client.unreachable_(err);
}

/// Writes `source`'s copy of `key` as `value` (empty: none), holding
/// `writer`, if given.
fn locked(writer: ?*Io.Mutex, io: Io, db: *api.Collection, key: []const u8, source: library.Source, value: []const u8) !void {
    if (writer) |w| try w.lock(io);
    defer if (writer) |w| w.unlock(io);
    try library.fileDownload(db, source, key, value);
}

/// Deletes a download, and forgets fetching it.
pub fn delete(io: Io, arena: std.mem.Allocator, dir: Io.Dir, db: *api.Collection, writer: ?*Io.Mutex, source: library.Source, h: Held, out: *Reconciled) !void {
    try deleteFile(io, dir, h.path);
    try locked(writer, io, db, h.key, source, "");
    try forget(arena, db, h.key);
    out.deleted += 1;
}

/// Deletes a download's file, if it's there.
pub fn deleteFile(io: Io, dir: Io.Dir, path: []const u8) !void {
    if (!safe(path)) return error.UnsafePath;
    dir.deleteFile(io, path) catch |err| switch (err) {
        error.FileNotFound => {},
        else => |e| return e,
    };
}

/// Forgets fetching a copy (wanting it is its app's to forget).
pub fn forget(arena: std.mem.Allocator, db: *api.Collection, key: []const u8) !void {
    for ([_][]const u8{ at_prefix, file_prefix }) |prefix|
        try db.removeLocal(try std.fmt.allocPrint(arena, "{s}{s}", .{ prefix, key }));
}

test "fetches a file, resuming a part, and keeps one whole" {
    const io = std.testing.io;
    const gpa = std.testing.allocator;
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const served = try testkit.Served.start(arena, "media");
    defer served.stop();
    const dir = served.tmp.dir;
    const content = try arena.alloc(u8, 10_000);
    for (content, 0..) |*b, i| b.* = '0' + @as(u8, @intCast(i % 10));
    try dir.createDirPath(io, "media/Hal");
    try dir.writeFile(io, .{ .sub_path = "media/Hal/03 Daisy.smp", .data = content });
    var memory: race.Memory = .{};
    defer memory.deinit(gpa);
    const live = try std.fmt.allocPrint(arena, "{s}Hal/03%20Daisy.smp", .{served.url});
    const file: File = .{ .key = "s/hal/03-daisy/-", .path = "Hal/03 Daisy.smp", .size = content.len, .urls = &.{ "http://127.0.0.1:1/gone.mp4", live } };

    try dir.createDirPath(io, "out/Hal");
    var out = try dir.openDir(io, "out", .{});
    defer out.close(io);
    // A source of another device's at this one's own address: refused.
    try std.testing.expectError(error.OwnNetwork, fetch(io, gpa, arena, &served.client, &memory, .{}, out, file, 1000, null));
    // Of this device's.
    const own: reach_.Reach = .{ .own = &.{served.url} };
    // As an attempt cut short would leave it.
    try out.writeFile(io, .{ .sub_path = "Hal/03 Daisy.smp.part", .data = content[0..1234] });
    try std.testing.expectEqual(.fetched, try fetch(io, gpa, arena, &served.client, &memory, own, out, file, 1000, null));
    const got = try out.readFileAlloc(io, file.path, arena, .limited(1 << 20));
    try std.testing.expectEqualStrings(content, got);
    try std.testing.expectEqual(.kept, try fetch(io, gpa, arena, &served.client, &memory, own, out, file, 1000, null));

    // Told it's no longer wanted as it comes: it stops, its part deleted.
    const unwanted: File = .{ .key = file.key, .path = "Hal/Again.smp", .size = file.size, .urls = &.{live} };
    var drop = struct {
        fn report(_: *anyopaque, _: u64, _: u64) Verdict {
            return .unwanted;
        }
    }{};
    try std.testing.expectError(error.Unwanted, fetch(io, gpa, arena, &served.client, &memory, own, out, unwanted, 1000, .{ .context = &drop, .report = @TypeOf(drop).report }));
    try std.testing.expectError(error.FileNotFound, out.statFile(io, "Hal/Again.smp.part", .{}));
    try std.testing.expectError(error.FileNotFound, out.statFile(io, "Hal/Again.smp", .{}));

    // Told to stop for now: it stops, its part kept to resume.
    try out.writeFile(io, .{ .sub_path = "Hal/Again.smp.part", .data = content[0..1234] });
    var pause = struct {
        fn report(_: *anyopaque, _: u64, _: u64) Verdict {
            return .stop;
        }
    }{};
    try std.testing.expectError(error.Stopped, fetch(io, gpa, arena, &served.client, &memory, own, out, unwanted, 1000, .{ .context = &pause, .report = @TypeOf(pause).report }));
    try std.testing.expectEqual(@as(u64, 1234), (try out.statFile(io, "Hal/Again.smp.part", .{})).size);
}

test "a fetch canceled before its server answers leaves no part behind" {
    const io = std.testing.io;
    const gpa = std.testing.allocator;
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const served = try testkit.Served.startWith(arena, "", .{ .context = null, .function = Stalling.answer });
    defer served.stop();
    try served.tmp.dir.createDirPath(io, "out");
    var out = try served.tmp.dir.openDir(io, "out", .{});
    defer out.close(io);
    var memory: race.Memory = .{};
    defer memory.deinit(gpa);
    const own: reach_.Reach = .{ .own = &.{served.url} };
    const file: File = .{ .key = "s/hal/05/-", .path = "Hal/05.smp", .size = stalled_size, .urls = &.{try std.fmt.allocPrint(arena, "{s}silent/Hal/05.smp", .{served.url})} };
    var fetching = try io.concurrent(fetch, .{ io, gpa, arena, &served.client, &memory, own, out, file, 1000, null });
    // Its part made, its request waiting on the server.
    for (0..100) |_| {
        if (try sizeAt(io, out, "Hal/05.smp.part") != null) break;
        try io.sleep(.fromMilliseconds(10), .awake);
    } else return error.NoPart;
    try io.sleep(.fromMilliseconds(100), .awake);
    try std.testing.expectError(error.Canceled, fetching.cancel(io));
    try std.testing.expectError(error.FileNotFound, out.statFile(io, "Hal/05.smp.part", .{}));
}

/// A server stalling under `/silent/` (a request taken, never answered),
/// `/trickle/` (a file's head and its first mebibyte and 1,000 bytes, then
/// nothing, but a range asked for, a resume, served whole by the folder),
/// `/drip/` (a byte from where it's asked, then nothing, every time), and
/// `/creep/` (a mebibyte and 1,000 bytes from where it's asked, of
/// `crept_size`, then nothing, every time).
const Stalling = struct {
    const sent = again_bytes + 1000;

    fn answer(_: ?*anyopaque, io: Io, _: std.mem.Allocator, request: *std.http.Server.Request, _: Io.net.IpAddress) anyerror!bool {
        const target = request.head.target;
        if (std.mem.startsWith(u8, target, "/silent/")) {
            try io.sleep(.fromSeconds(600), .awake);
            return error.Timeout;
        }
        const creep = std.mem.startsWith(u8, target, "/creep/");
        const drip = creep or std.mem.startsWith(u8, target, "/drip/");
        const size: u64 = if (creep) crept_size else stalled_size;
        if (!(drip or std.mem.startsWith(u8, target, "/trickle/")) or request.head.method != .GET) return false;
        var from: ?u64 = null;
        var headers = request.iterateHeaders();
        while (headers.next()) |h| if (std.ascii.eqlIgnoreCase(h.name, "range")) {
            const spec = std.mem.trimEnd(u8, h.value["bytes=".len..], "-");
            from = try std.fmt.parseInt(u64, spec, 10);
        };
        var buf: [4096]u8 = undefined;
        var body = if (!drip) body: {
            if (from != null) return false;
            break :body try request.respondStreaming(&buf, .{ .content_length = trickled_size });
        } else if (from) |start| body: {
            var range_buf: [64]u8 = undefined;
            const range = try std.fmt.bufPrint(&range_buf, "bytes {d}-{d}/{d}", .{ start, size - 1, size });
            break :body try request.respondStreaming(&buf, .{ .content_length = size - start, .respond_options = .{ .status = .partial_content, .extra_headers = &.{.{ .name = "content-range", .value = range }} } });
        } else try request.respondStreaming(&buf, .{ .content_length = size });
        try body.writer.splatByteAll('x', if (creep) sent else if (drip) 1 else sent);
        try body.writer.flush();
        try body.flush();
        try io.sleep(.fromSeconds(600), .awake);
        return error.Timeout;
    }
};

const stalled_size = 100_000;
const trickled_size = again_bytes + stalled_size;
const crept_size = 8 * again_bytes;

test "a copy that stalls is given up on within its deadline, the rest fetched, and resumed after them" {
    const io = std.testing.io;
    const gpa = std.testing.allocator;
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var t = try library.Testing.open(arena, io);
    defer t.close();
    const f = t.freight();
    const served = try testkit.Served.startWith(arena, "", .{ .context = null, .function = Stalling.answer });
    defer served.stop();
    const content: [stalled_size]u8 = @splat('x');
    const trickled = try arena.alloc(u8, trickled_size);
    @memset(trickled, 'x');
    for ([_][]const u8{ "nas/Hal/01.smp", "nas/Hal/07.smp", "trickle/Hal/08.smp" }) |p| {
        try served.tmp.dir.createDirPath(io, std.fs.path.dirname(p).?);
        try served.tmp.dir.writeFile(io, .{ .sub_path = p, .data = if (std.mem.startsWith(u8, p, "trickle/")) trickled else &content });
    }
    // A source of this device's, so its loopback copies are reached.
    _ = try library.addSource(f, arena, served.url, &.{});
    const downloads = try std.fmt.allocPrint(arena, "{s}/downloads", .{served.root});
    try configure(f, arena, downloads, "http://hal.local:8008/downloads/");
    const at = struct {
        fn url(a: std.mem.Allocator, base: []const u8, path: []const u8) ![]const u8 {
            return std.fmt.allocPrint(a, "{s}{s}", .{ base, path });
        }
    }.url;
    const files = [_]File{
        // Sends a mebibyte and more, then stalls: cut short, its first
        // bytes kept, and resumed once the rest are fetched.
        .{ .key = "s/hal/08/-", .path = "Hal/08.smp", .size = trickled_size, .urls = &.{try at(arena, served.url, "trickle/Hal/08.smp")} },
        .{ .key = "s/hal/01/-", .path = "Hal/01.smp", .size = stalled_size, .urls = &.{try at(arena, served.url, "nas/Hal/01.smp")} },
        // Silent alone: away, no part left behind, its source said.
        .{ .key = "s/hal/06/-", .path = "Hal/06.smp", .size = stalled_size, .urls = &.{try at(arena, served.url, "silent/Hal/06.smp")}, .source = "perihelion" },
        // Silent, then another copy: from the other.
        .{ .key = "s/hal/07/-", .path = "Hal/07.smp", .size = stalled_size, .urls = &.{ try at(arena, served.url, "silent/Hal/07.smp"), try at(arena, served.url, "nas/Hal/07.smp") } },
    };
    var memory: race.Memory = .{};
    defer memory.deinit(gpa);
    const began = Io.Timestamp.now(io, .awake);
    const done = try reconcile(io, gpa, arena, &served.client, &memory, f, null, 5, .{ .files = &files }, 0, null, null);
    try std.testing.expectEqual(3, done.fetched);
    try std.testing.expectEqual(1, done.away);
    try std.testing.expectEqualStrings("perihelion", done.away_source.?);
    try std.testing.expectEqual(0, done.failed);
    // Each stall given up on within its deadline (2 seconds in tests): two
    // stalls, two races waiting out a silent copy, and room for a busy
    // computer, nowhere near a stalled copy held for good.
    try std.testing.expect(began.durationTo(Io.Timestamp.now(io, .awake)).toMilliseconds() < 4 * step_ms + 2 * race.timeout_ms);
    var out = try Io.Dir.cwd().openDir(io, downloads, .{});
    defer out.close(io);
    for ([_][]const u8{ "Hal/01.smp", "Hal/07.smp", "Hal/08.smp" }) |p| {
        const got = try out.readFileAlloc(io, p, arena, .limited(2 << 20));
        try std.testing.expectEqualSlices(u8, if (std.mem.eql(u8, p, "Hal/08.smp")) trickled else &content, got);
    }
    try std.testing.expectError(error.FileNotFound, out.statFile(io, "Hal/06.smp.part", .{}));
    try std.testing.expectError(error.FileNotFound, out.statFile(io, "Hal/08.smp.part", .{}));
}

test "a copy that trickles a byte at a time ends its pass at once, its part kept for the next" {
    const io = std.testing.io;
    const gpa = std.testing.allocator;
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var t = try library.Testing.open(arena, io);
    defer t.close();
    const f = t.freight();
    const served = try testkit.Served.startWith(arena, "", .{ .context = null, .function = Stalling.answer });
    defer served.stop();
    _ = try library.addSource(f, arena, served.url, &.{});
    const downloads = try std.fmt.allocPrint(arena, "{s}/downloads", .{served.root});
    try configure(f, arena, downloads, "http://hal.local:8008/downloads/");
    const url = try std.fmt.allocPrint(arena, "{s}drip/Hal/09.smp", .{served.url});
    const files = [_]File{.{ .key = "s/hal/09/-", .path = "Hal/09.smp", .size = stalled_size, .urls = &.{url} }};
    var memory: race.Memory = .{};
    defer memory.deinit(gpa);
    // Each pass one attempt, a byte further along: away till the next,
    // not tried again for each byte it brings.
    for (1..3) |pass| {
        const began = Io.Timestamp.now(io, .awake);
        const done = try reconcile(io, gpa, arena, &served.client, &memory, f, null, 5, .{ .files = &files }, 0, null, null);
        try std.testing.expectEqual(0, done.fetched);
        try std.testing.expectEqual(1, done.away);
        try std.testing.expect(began.durationTo(Io.Timestamp.now(io, .awake)).toMilliseconds() < 2 * step_ms + race.timeout_ms);
        var out = try Io.Dir.cwd().openDir(io, downloads, .{});
        defer out.close(io);
        try std.testing.expectEqual(@as(u64, pass), (try out.statFile(io, "Hal/09.smp.part", .{})).size);
        memory.deinit(gpa);
        memory = .{};
    }
}

test "a copy that brings a mebibyte each attempt, then stalls, is tried again only so often in a pass" {
    const io = std.testing.io;
    const gpa = std.testing.allocator;
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var t = try library.Testing.open(arena, io);
    defer t.close();
    const f = t.freight();
    const served = try testkit.Served.startWith(arena, "", .{ .context = null, .function = Stalling.answer });
    defer served.stop();
    _ = try library.addSource(f, arena, served.url, &.{});
    const downloads = try std.fmt.allocPrint(arena, "{s}/downloads", .{served.root});
    try configure(f, arena, downloads, "http://hal.local:8008/downloads/");
    const url = try std.fmt.allocPrint(arena, "{s}creep/Hal/10.smp", .{served.url});
    const files = [_]File{.{ .key = "s/hal/10/-", .path = "Hal/10.smp", .size = crept_size, .urls = &.{url} }};
    var memory: race.Memory = .{};
    defer memory.deinit(gpa);
    const began = Io.Timestamp.now(io, .awake);
    const done = try reconcile(io, gpa, arena, &served.client, &memory, f, null, 5, .{ .files = &files }, 0, null, null);
    try std.testing.expectEqual(0, done.fetched);
    try std.testing.expectEqual(1, done.away);
    try std.testing.expectEqual(0, done.failed);
    // Its first attempt and `max_again` more, each a stall's deadline.
    try std.testing.expect(began.durationTo(Io.Timestamp.now(io, .awake)).toMilliseconds() < (max_again + 2) * step_ms + race.timeout_ms);
    var out = try Io.Dir.cwd().openDir(io, downloads, .{});
    defer out.close(io);
    try std.testing.expectEqual(@as(u64, (max_again + 1) * Stalling.sent), (try out.statFile(io, "Hal/10.smp.part", .{})).size);
}

// Fuzz target: what a source answers a download with (`Content-Range`),
// and a copy's path as another device filed it, as `std.testing.fuzz`
// varies them.

fn fuzzDownload(_: void, smith: *std.testing.Smith) !void {
    var buf: [1024]u8 = undefined;
    const text = buf[0..smith.slice(&buf)];
    _ = rangeStart(text);
    _ = rangeTotal(text);
    // Nothing hidden along it, so nothing above its folder (`..`).
    if (safe(text)) {
        var segments = std.mem.splitScalar(u8, text, '/');
        while (segments.next()) |s| try std.testing.expect(s.len > 0 and s[0] != '.');
    }
    const copy = library.CopyValue.parse(text);
    try std.testing.expect(copy.path.len <= text.len);
}

test "fuzz: downloads' answers and paths" {
    try std.testing.fuzz({}, fuzzDownload, .{ .corpus = @import("testkit.zig").seeds(&.{
        &.{"bytes 100-199/300"},
        &.{"Hal/Part 1/Hal 01.smp\t1024\t2026-10-24T04:44:00Z"},
        &.{"../.ssh/authorized_keys"},
    }) });
}
