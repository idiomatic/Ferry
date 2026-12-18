//! What an app keeps downloaded, planned for every app the same way: the
//! items it's wanted by hand (in a variant), what's held here, the files
//! to fetch (but those on this device's own disks), their sizes, which
//! download is a source's only copy, what it all comes to, and removing
//! it. The app gives how its items map to files (`Items`), as a crawl's
//! app gives its listings' keys; which items it keeps beyond those wanted
//! (a series' next episodes) and which it's done with are its own.

const std = @import("std");
const Io = std.Io;
const api = @import("ferry").api;
const sources_ = @import("sources.zig");
const download = @import("download.zig");
const Freight = @import("app.zig").Freight;

/// A copy: a file at a source.
pub const Copy = struct {
    /// Its key, as its app filed it.
    key: []const u8,
    /// Its source's ID.
    source: []const u8,
    /// Where it's fetched from now, by a range request or a player; empty
    /// if its source can't be reached now (away).
    url: []const u8,
    /// Relative to its source, to show where it is.
    path: []const u8,
    size: u64,
    /// When the file was last modified, as its source's listing said, or
    /// empty.
    mtime: []const u8,
    /// Out of reach for now (its volume ejected), kept till it returns.
    unavailable: bool,
    /// Its source is a device's downloads (`managed`), served only while
    /// that device's app is (a phone's, at the front), so tried after
    /// servers'.
    downloads: bool = false,
};

/// What copies are read by, read once for any number of keys: every
/// source, by ID, and
/// their unavailable directories.
pub const Resolver = struct {
    by_id: std.StringHashMapUnmanaged(sources_.Source) = .empty,
    unavailable: sources_.UnavailableDirs,

    pub fn load(f: Freight, arena: std.mem.Allocator) !Resolver {
        var r: Resolver = .{ .unavailable = try sources_.UnavailableDirs.load(f.collection, arena) };
        for (try sources_.sources(f, arena)) |src| try r.by_id.put(arena, try arena.dupe(u8, &src.id), src);
        return r;
    }

    /// The copies at `key` and under it, each URL where its source is
    /// reached now (empty if it can't be).
    pub fn copies(r: *const Resolver, c: anytype, arena: std.mem.Allocator, key: []const u8) ![]const Copy {
        const own = try c.getFields(arena, key);
        const filed = (try c.scan(arena, try std.mem.concat(arena, u8, &.{ key, "/" }), &.{sources_.copy_field}, null, std.math.maxInt(u32))).entries;
        const all = try arena.alloc(api.Entry, filed.len + 1);
        all[0] = .{ .key = key, .fields = own };
        @memcpy(all[1..], filed);
        return r.copiesIn(arena, all);
    }

    /// The copies at `key` alone.
    pub fn copiesAt(r: *const Resolver, c: anytype, arena: std.mem.Allocator, key: []const u8) ![]const Copy {
        return r.copiesIn(arena, &.{.{ .key = key, .fields = try c.getFields(arena, key) }});
    }

    fn copiesIn(r: *const Resolver, arena: std.mem.Allocator, entries: []const api.Entry) ![]const Copy {
        var out: std.ArrayList(Copy) = .empty;
        for (entries) |e| for (e.fields) |f| {
            const held = sources_.copyIn(f.name, f.value) orelse continue;
            const src = r.by_id.get(held.source) orelse continue;
            try out.append(arena, .{
                .key = e.key,
                .source = held.source,
                .url = try src.fileUrl(arena, held.copy.path) orelse "",
                .path = held.copy.path,
                .size = held.copy.size orelse 0,
                .mtime = held.copy.mtime,
                .unavailable = r.unavailable.has(held.source, f.value),
                .downloads = src.managed,
            });
        };
        return out.items;
    }
};

/// The file to fetch for the copies at `key` (`copies`, read at it), but
/// this device's own downloads' (`downloads`), those whose path the app
/// doesn't take, and those unfit to fetch (a path not `download.safe`, a
/// size past `max_size`), so one member's bad record doesn't
/// stop the item: its path and size the first available one's (else the
/// first's), and the URLs of those of its size, servers' available first,
/// then other devices' downloads (served only while their app is), then
/// the unavailable (one whose source is away has none), as a copy of
/// another size is another file (or its record wrong); its source the one
/// it's fetched from first, in that order. Null if it has none.
pub fn fileOf(arena: std.mem.Allocator, all: []const Copy, key: []const u8, downloads: []const u8, takes: ?*const fn ([]const u8) bool) !?download.File {
    var chosen: ?Copy = null;
    for (all) |copy| {
        if (!candidate(copy, key, downloads, takes)) continue;
        if (chosen == null or (chosen.?.unavailable and !copy.unavailable)) chosen = copy;
    }
    const first = chosen orelse return null;
    var urls: std.ArrayList([]const u8) = .empty;
    var devices: std.ArrayList([]const u8) = .empty;
    var later: std.ArrayList([]const u8) = .empty;
    // The source it's fetched from first, in that order, its URL or not
    // (a device away gives none).
    var lead: ?struct { rank: u2, source: []const u8 } = null;
    for (all) |copy| {
        if (!candidate(copy, key, downloads, takes)) continue;
        if (copy.size != first.size) continue;
        const rank: u2 = if (copy.unavailable) 2 else if (copy.downloads) 1 else 0;
        if (lead == null or rank < lead.?.rank) lead = .{ .rank = rank, .source = copy.source };
        if (copy.url.len == 0) continue;
        try (if (copy.unavailable) &later else if (copy.downloads) &devices else &urls).append(arena, copy.url);
    }
    try urls.appendSlice(arena, devices.items);
    try urls.appendSlice(arena, later.items);
    return .{ .key = key, .path = first.path, .size = first.size, .urls = urls.items, .source = lead.?.source };
}

fn candidate(copy: Copy, key: []const u8, downloads: []const u8, takes: ?*const fn ([]const u8) bool) bool {
    if (std.mem.eql(u8, copy.source, downloads) or !std.mem.eql(u8, copy.key, key)) return false;
    if (!download.safe(copy.path) or copy.size > download.max_size) return false;
    return if (takes) |t| t(copy.path) else true;
}

// The app's side.

/// How an app's items map to files, which Freight plans by: an item (a
/// movie's version, an episode, a book) wanted in a variant (a quality,
/// an encoding) is the copies at some keys, the app's alone to say.
pub const Items = struct {
    context: *anyopaque,
    /// Where it records items wanted by hand.
    wants: Wants,
    /// The keys of the copies `item`'s files are filed at, in `variant`
    /// (empty: the one the app chooses), in the order to fetch them;
    /// `error.NotFound` if there's no such item.
    files: *const fn (context: *anyopaque, arena: std.mem.Allocator, item: []const u8, variant: []const u8) anyerror![]const []const u8,
    /// The item a copy's key is of, as the app keys its copies, each of
    /// its files kept once.
    item_of: *const fn (key: []const u8) []const u8,
    /// Whether a copy's path is a file of the app's, else it isn't
    /// fetched (another device may file anything at a key); null, any.
    takes: ?*const fn (path: []const u8) bool = null,
};

/// An item wanted kept by hand, in a variant (empty: the app's choice).
pub const Want = struct { item: []const u8, variant: []const u8 };

/// Items wanted kept by hand, in this device's own local values
/// (`<prefix><item>`, the variant wanted), the prefix the app's, never
/// changed once released, as devices on older builds read them.
pub const Wants = struct {
    prefix: []const u8,

    /// Wants `item` kept, in `variant`, until it's unwanted.
    pub fn set(w: Wants, db: *api.Collection, arena: std.mem.Allocator, item: []const u8, variant: []const u8) !void {
        try db.setLocal(try std.mem.concat(arena, u8, &.{ w.prefix, item }), variant);
    }

    /// Stops wanting `item` kept; not wanted, nothing.
    pub fn unset(w: Wants, db: *api.Collection, arena: std.mem.Allocator, item: []const u8) !void {
        db.removeLocal(try std.mem.concat(arena, u8, &.{ w.prefix, item })) catch |e| if (e != error.NoSuchKey) return e;
    }

    /// The variant `item` is wanted kept in, null if it isn't.
    pub fn of(w: Wants, db: *api.Collection, arena: std.mem.Allocator, item: []const u8) !?[]const u8 {
        return db.getLocal(arena, try std.mem.concat(arena, u8, &.{ w.prefix, item })) catch |e| if (e == error.NoSuchKey) null else e;
    }

    /// Every item wanted kept, in key order.
    pub fn all(w: Wants, db: *api.Collection, arena: std.mem.Allocator) ![]Want {
        var out: std.ArrayList(Want) = .empty;
        var after: ?[]const u8 = null;
        while (true) {
            const page = try db.localKeys(arena, w.prefix, after, 1000);
            for (page.keys) |k| {
                // Unwanted as it's read: not wanted.
                const variant = db.getLocal(arena, k) catch |e| if (e == error.NoSuchKey) continue else return e;
                try out.append(arena, .{ .item = k[w.prefix.len..], .variant = variant });
            }
            after = page.next orelse break;
        }
        return out.items;
    }
};

/// Which of a group's items (a series' episodes) an app keeps as they're
/// played: the `next` N after where this person is, or `all` of them, its
/// order and what's played its own. Stored as the number, or `all`.
pub const Choice = union(enum) {
    next: u32,
    all,

    /// The most `next` takes; more is taken for it.
    pub const most = 1000;

    /// Null for none (empty, `0`, or one that doesn't read).
    pub fn parse(text: []const u8) ?Choice {
        if (std.mem.eql(u8, text, "all")) return .all;
        const n = std.fmt.parseInt(u32, text, 10) catch return null;
        return if (n == 0) null else .{ .next = @min(n, most) };
    }

    pub fn write(c: Choice, arena: std.mem.Allocator) ![]const u8 {
        return switch (c) {
            .next => |n| std.fmt.allocPrint(arena, "{d}", .{n}),
            .all => "all",
        };
    }
};

/// A group's choice (`Choice`), by its key.
pub const Next = struct { group: []const u8, choice: Choice };

/// Groups' choices, in this device's own local values
/// (`<prefix><group>`, the choice written), the prefix the app's.
pub const Nexts = struct {
    prefix: []const u8,

    /// Chooses which of a group's items are kept; null, none.
    pub fn set(n: Nexts, db: *api.Collection, arena: std.mem.Allocator, group: []const u8, choice: ?Choice) !void {
        const k = try std.mem.concat(arena, u8, &.{ n.prefix, group });
        if (choice) |c| return db.setLocal(k, try c.write(arena));
        db.removeLocal(k) catch |e| if (e != error.NoSuchKey) return e;
    }

    /// Every group's choice, one that doesn't read taken for none.
    pub fn all(n: Nexts, db: *api.Collection, arena: std.mem.Allocator) ![]Next {
        var out: std.ArrayList(Next) = .empty;
        var after: ?[]const u8 = null;
        while (true) {
            const page = try db.localKeys(arena, n.prefix, after, 1000);
            for (page.keys) |k| {
                const text = db.getLocal(arena, k) catch |e| if (e == error.NoSuchKey) continue else return e;
                try out.append(arena, .{ .group = k[n.prefix.len..], .choice = Choice.parse(text) orelse continue });
            }
            after = page.next orelse break;
        }
        return out.items;
    }
};

// What's here.

/// This device's downloads by its own records, by their copies' keys.
pub const Here = std.StringHashMapUnmanaged(download.LocalFile);

pub fn heldHere(db: *api.Collection, arena: std.mem.Allocator) !Here {
    var out: Here = .empty;
    for (try download.localFiles(db, arena)) |f| try out.put(arena, f.key, f);
    return out;
}

/// This device's own folders' sources on its own disks (`sources.onDisk`)
/// and the unavailable directories, read once: a copy in one, not under
/// one of its unavailable directories, is here already, nothing to
/// download, as copying it beside itself gains nothing.
pub const OnDisk = struct {
    ids: std.StringHashMapUnmanaged(void),
    unavailable: sources_.UnavailableDirs,

    pub fn load(f: Freight, arena: std.mem.Allocator) !OnDisk {
        const ids = try sources_.onDisk(f, arena);
        return .{ .ids = ids, .unavailable = if (ids.count() == 0) .{} else try sources_.UnavailableDirs.load(f.collection, arena) };
    }

    /// Whether any of `copies` (`Resolver`'s, at one key) is here already.
    pub fn holds(o: *const OnDisk, copies: []const Copy) bool {
        for (copies) |c| if (!c.unavailable and o.ids.contains(c.source)) return true;
        return false;
    }

    /// Every key under `prefix` (the app's items') with a copy here
    /// already, by one scan a source here, for an app marking many items
    /// at once.
    pub fn keys(o: *const OnDisk, db: *api.Collection, arena: std.mem.Allocator, prefix: []const u8) !std.StringHashMapUnmanaged(void) {
        var out: std.StringHashMapUnmanaged(void) = .empty;
        var it = o.ids.keyIterator();
        while (it.next()) |id| {
            const field = try std.mem.concat(arena, u8, &.{ sources_.copy_field, id.* });
            for (try db.scanAll(arena, prefix, &.{field})) |e| for (e.fields) |f| {
                const c = sources_.copyIn(f.name, f.value) orelse continue;
                if (!std.mem.eql(u8, c.source, id.*) or o.unavailable.has(c.source, c.value)) continue;
                try out.put(arena, e.key, {});
            };
        }
        return out;
    }
};

/// Whether a download is a source's only copy, read once for any number:
/// no other source (but devices' downloads) holds it alike (its key and
/// size, not unavailable), so deleting it loses it.
pub const Only = struct {
    sources: []const sources_.Source,
    unavailable: sources_.UnavailableDirs,

    pub fn load(f: Freight, arena: std.mem.Allocator) !Only {
        return .{ .sources = try sources_.sources(f, arena), .unavailable = try sources_.UnavailableDirs.load(f.collection, arena) };
    }

    pub fn is(o: *const Only, db: *api.Collection, arena: std.mem.Allocator, key: []const u8, size: u64) !bool {
        return !try download.confirmed(db, arena, o.sources, &o.unavailable, .{ .key = key, .path = "", .size = size });
    }
};

/// What downloading comes to: the files' total size, and of it, what isn't
/// held here yet (`needed`), which is what space it would take.
pub const Size = struct { size: u64 = 0, needed: u64 = 0 };

// Planning.

/// Plans what to keep, read once (the sources, what's here, and this
/// device's own disks), for any number of items: each item's files, in
/// order, resolved to their copies, but those on this device's own disks.
pub const Planner = struct {
    freight: Freight,
    items: Items,
    resolver: Resolver,
    on_disk: OnDisk,
    here: Here,
    /// This device's downloads source's ID, its copies no copies to fetch
    /// from; empty if downloads aren't set.
    downloads: []const u8,
    /// The files kept so far, in order.
    kept: std.ArrayList(download.File) = .empty,
    /// The items kept so far (`Items.item_of`), or left out (`leave`):
    /// each item's files kept once.
    done: std.StringHashMapUnmanaged(void) = .empty,
    /// Keys whose copies are none to fetch from (their sources gone, or
    /// none fit), each once however often it's asked: failed, saying so,
    /// as reconciling runs.
    missing: std.StringHashMapUnmanaged(void) = .empty,

    pub fn init(f: Freight, arena: std.mem.Allocator, items: Items) !Planner {
        const s = try download.settings(f, arena);
        return .{
            .freight = f,
            .items = items,
            .resolver = try Resolver.load(f, arena),
            .on_disk = try OnDisk.load(f, arena),
            .here = try heldHere(f.collection, arena),
            .downloads = if (s) |set| try arena.dupe(u8, &set.source.id) else "",
        };
    }

    /// The files of `item` in `variant` (empty: the app's choice), as the
    /// app maps it, but those here already on this device's own disks;
    /// `error.NotFound` if there's no such item. One with none, a key of it
    /// missing, is left out once counted, so it's counted once.
    pub fn filesOf(p: *Planner, arena: std.mem.Allocator, item: []const u8, variant: []const u8) ![]const download.File {
        const r = try p.resolve(arena, try p.items.files(p.items.context, arena, item, variant));
        try p.count(arena, r.missing);
        if (r.files.len == 0 and r.missing.len > 0) try p.leave(arena, item);
        return r.files;
    }

    /// The files of the copies at `keys`, in order, but those here already
    /// on this device's own disks, and those with none to fetch from
    /// (counted `missing`) but held here.
    pub fn files(p: *Planner, arena: std.mem.Allocator, keys: []const []const u8) ![]const download.File {
        const r = try p.resolve(arena, keys);
        try p.count(arena, r.missing);
        return r.files;
    }

    /// As `files`, its missing keys given rather than counted (for sizing
    /// what a reconcile won't run).
    pub fn resolve(p: *Planner, arena: std.mem.Allocator, keys: []const []const u8) !Resolved {
        var out: std.ArrayList(download.File) = .empty;
        var missing: std.ArrayList([]const u8) = .empty;
        for (keys) |k| {
            const copies = try p.resolver.copiesAt(p.freight.collection, arena, k);
            if (p.on_disk.holds(copies)) continue;
            // Held here alone (its source lost it): kept as it is.
            const file = try fileOf(arena, copies, k, p.downloads, p.items.takes) orelse if (p.here.get(k)) |h|
                download.File{ .key = k, .path = h.path, .size = h.size, .urls = &.{} }
            else {
                try missing.append(arena, k);
                continue;
            };
            try out.append(arena, file);
        }
        return .{ .files = out.items, .missing = missing.items };
    }

    pub const Resolved = struct {
        files: []const download.File,
        /// Keys with no copy to fetch from, none held here.
        missing: []const []const u8,
    };

    fn count(p: *Planner, arena: std.mem.Allocator, keys: []const []const u8) !void {
        for (keys) |k| try p.missing.put(arena, k, {});
    }

    /// Keeps `list` (an item's files), but files of an item kept already
    /// or left out, each key once.
    pub fn keep(p: *Planner, arena: std.mem.Allocator, list: []const download.File) !void {
        const start = p.kept.items.len;
        outer: for (list) |f| {
            if (p.done.contains(p.items.item_of(f.key))) continue;
            for (p.kept.items[start..]) |k| if (std.mem.eql(u8, k.key, f.key)) continue :outer;
            try p.kept.append(arena, f);
        }
        for (p.kept.items[start..]) |f| try p.done.put(arena, p.items.item_of(f.key), {});
    }

    /// Leaves `item` out of what's kept (one done with).
    pub fn leave(p: *Planner, arena: std.mem.Allocator, item: []const u8) !void {
        try p.done.put(arena, item, {});
    }

    /// Whether `item` is kept, or left out, already.
    pub fn has(p: *const Planner, item: []const u8) bool {
        return p.done.contains(item);
    }

    /// Keeps every item wanted by hand, in its variant, in key order; one
    /// gone, nothing.
    pub fn keepWanted(p: *Planner, arena: std.mem.Allocator) !void {
        for (try p.items.wants.all(p.freight.collection, arena)) |w| {
            if (p.done.contains(w.item)) continue;
            try p.keep(arena, p.filesOf(arena, w.item, w.variant) catch |e| if (e == error.NotFound) continue else return e);
        }
    }

    /// What `list` comes to, of what's held here.
    pub fn size(p: *const Planner, list: []const download.File) Size {
        var out: Size = .{};
        for (list) |f| {
            out.size +|= f.size;
            const whole = if (p.here.get(f.key)) |h| h.size == f.size else false;
            if (!whole) out.needed +|= f.size;
        }
        return out;
    }

    /// The plan for Freight's fetcher: what's kept, and `done`, this
    /// device's downloads the app's done with.
    pub fn plan(p: *const Planner, done: []const download.Held) download.Plan {
        return .{ .files = p.kept.items, .done = done, .missing = p.missing.count() };
    }
};

/// This device's downloads, as an app shows them: `dir` and `source` (its
/// ID), as configured (null if not); `held`, the files held (by its
/// records: key, size, and whether it's a source's `only` copy); `free`
/// bytes on its volume, if known, and the `floor` kept free; the file
/// being `fetching` (its key, bytes `done`, and size); and `files`, its
/// own records, to play and mark from.
pub const Report = struct {
    dir: ?[]const u8,
    source: ?[]const u8,
    held: []const HeldReport,
    free: ?u64,
    floor: u64,
    fetching: ?Fetching,
    files: []const download.LocalFile,
};
pub const HeldReport = struct { key: []const u8, size: u64, only: bool };
pub const Fetching = struct { key: []const u8, done: u64, size: u64 };

pub fn report(io: Io, f: Freight, arena: std.mem.Allocator, fetching: ?*download.Fetching) !Report {
    const db = f.collection;
    const s = try download.settings(f, arena);
    var list: std.ArrayList(HeldReport) = .empty;
    if (s) |set| {
        const only = try Only.load(f, arena);
        for (try download.held(db, arena, set.source)) |h|
            try list.append(arena, .{ .key = h.key, .size = h.size, .only = try only.is(db, arena, h.key, h.size) });
    }
    const now = if (fetching) |x| try x.get(io, arena) else null;
    return .{
        .dir = if (s) |set| set.dir else null,
        .source = if (s) |set| try arena.dupe(u8, &set.source.id) else null,
        .held = list.items,
        .free = if (s) |set| download.freeBytes(arena, set.dir) else null,
        .floor = try download.floor(arena, &db.suite.strings),
        .fetching = if (now) |x| .{ .key = x.key, .done = x.done, .size = x.size } else null,
        .files = try download.localFiles(db, arena),
    };
}

/// Which items a removal covers (`covers`, given an item's key).
pub const Scope = struct {
    context: *const anyopaque,
    covers: *const fn (context: *const anyopaque, item: []const u8) bool,
};

/// Stops keeping what `scope` covers: deletes its files this device's
/// downloads hold (those only its own records know too, their shared
/// records gone with a source), and forgets wanting them, saying how many
/// it deleted. `writer`, if given, is held around each shared write.
pub fn remove(io: Io, arena: std.mem.Allocator, f: Freight, writer: ?*Io.Mutex, items: Items, scope: Scope) !usize {
    const db = f.collection;
    const s = try download.settings(f, arena) orelse return error.NoDownloads;
    var dir = try Io.Dir.cwd().openDir(io, s.dir, .{});
    defer dir.close(io);
    var out: download.Reconciled = .{};
    for (try download.held(db, arena, s.source)) |h| if (scope.covers(scope.context, items.item_of(h.key)))
        try download.delete(io, arena, dir, db, writer, s.source, h, &out);
    for (try download.localFiles(db, arena)) |l| if (scope.covers(scope.context, items.item_of(l.key))) {
        try download.deleteFile(io, dir, l.path);
        try download.forget(arena, db, l.key);
        out.deleted += 1;
    };
    // Wanted but not yet fetched, too.
    for (try items.wants.all(db, arena)) |w| if (scope.covers(scope.context, w.item)) try items.wants.unset(db, arena, w.item);
    return out.deleted;
}

// Tests, with a fake app: items `s/<album>/<song>` in a variant (`hq`,
// `lq`), each one file at `s/<album>/<song>/<variant>`.

const testkit = @import("testkit.zig");

const Fake = struct {
    fn files(_: *anyopaque, arena: std.mem.Allocator, item: []const u8, variant: []const u8) anyerror![]const []const u8 {
        if (!std.mem.startsWith(u8, item, "s/")) return error.NotFound;
        const v = if (variant.len > 0) variant else "hq";
        return arena.dupe([]const u8, &.{try std.fmt.allocPrint(arena, "{s}/{s}", .{ item, v })});
    }
    fn itemOf(key: []const u8) []const u8 {
        return key[0 .. std.mem.lastIndexOfScalar(u8, key, '/') orelse key.len];
    }
    var nothing: u8 = 0;
    const items: Items = .{ .context = &nothing, .wants = .{ .prefix = "fake/want/" }, .files = files, .item_of = itemOf };
};

test "planning an app's items: wanted, held, here already, sizes, only copies, and removing" {
    const io = std.testing.io;
    const gpa = std.testing.allocator;
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var t = try sources_.Testing.open(arena, io);
    defer t.close();
    const f = t.freight();
    const db = f.collection;
    const served = try testkit.Served.start(arena, "nas");
    defer served.stop();
    try served.tmp.dir.createDirPath(io, "nas/Hal");
    try served.tmp.dir.writeFile(io, .{ .sub_path = "nas/Hal/03 Daisy.smp", .data = "daisy" });
    try served.tmp.dir.writeFile(io, .{ .sub_path = "nas/Hal/04 Bicycle.smp", .data = "bicycle built for two" });
    _ = try sources_.addSource(f, arena, served.url, &.{});
    const nas = (try sources_.sources(f, arena))[0];
    // This device's own folder on its own disk, holding the second song.
    _ = try sources_.addSource(f, arena, try @import("url.zig").deviceSource(arena, f.app.device_scheme, try db.suite.store.device(), "/Music/"), &.{});
    const own = for (try sources_.sources(f, arena)) |s| {
        if (s.device) break s;
    } else unreachable;
    const listing: sources_.Listing = .{ .files = &.{ .{ .path = "Hal/03 Daisy.smp", .size = 5, .mtime = "1" }, .{ .path = "Hal/04 Bicycle.smp", .size = 21, .mtime = "1" } }, .dirs = &.{"Hal"} };
    _ = try sources_.fileCopies(db, arena, nas, listing, &.{ .{ .path = "Hal/03 Daisy.smp", .key = "s/hal/03-daisy/hq" }, .{ .path = "Hal/04 Bicycle.smp", .key = "s/hal/04-bicycle/hq" } });
    _ = try sources_.fileCopies(db, arena, own, .{ .files = listing.files[1..], .dirs = &.{"Hal"} }, &.{.{ .path = "Hal/04 Bicycle.smp", .key = "s/hal/04-bicycle/hq" }});
    const downloads = try std.fmt.allocPrint(arena, "{s}/downloads", .{served.root});
    try download.configure(f, arena, downloads, "http://hal.local:8008/downloads/");

    // Wanted, read back; unwanted, gone (twice, nothing).
    const items = Fake.items;
    const w = items.wants;
    try w.set(db, arena, "s/hal/03-daisy", "");
    try w.set(db, arena, "s/hal/04-bicycle", "hq");
    try w.set(db, arena, "s/hal/05-pod-bay", "");
    try std.testing.expectEqual(3, (try w.all(db, arena)).len);
    try std.testing.expectEqualStrings("hq", (try w.of(db, arena, "s/hal/04-bicycle")).?);
    try w.unset(db, arena, "s/hal/05-pod-bay");
    try w.unset(db, arena, "s/hal/05-pod-bay");
    try std.testing.expectEqual(null, try w.of(db, arena, "s/hal/05-pod-bay"));

    // Planned: the first; the second's in this device's own folder.
    var p = try Planner.init(f, arena, items);
    try p.keepWanted(arena);
    try std.testing.expectEqual(1, p.kept.items.len);
    try std.testing.expectEqualStrings("Hal/03 Daisy.smp", p.kept.items[0].path);
    try std.testing.expectEqual(Size{ .size = 5, .needed = 5 }, p.size(p.kept.items));
    // An item kept once, its files once, however often it's asked.
    try p.keep(arena, try p.filesOf(arena, "s/hal/03-daisy", ""));
    try std.testing.expectEqual(1, p.kept.items.len);
    // A key with no copies: missing, once however often it's asked, and
    // failed as it runs, the rest fetched still.
    _ = try p.files(arena, &.{"s/hal/05-pod-bay/hq"});
    _ = try p.files(arena, &.{"s/hal/05-pod-bay/hq"});
    try std.testing.expectEqual(1, p.missing.count());
    try std.testing.expectEqual(0, (try p.resolve(arena, &.{"s/hal/06-hal/hq"})).files.len);
    try std.testing.expectEqual(1, p.missing.count());
    // An item of no file but that key: counted once, and left out.
    try std.testing.expectEqual(0, (try p.filesOf(arena, "s/hal/05-pod-bay", "")).len);
    try std.testing.expect(p.has("s/hal/05-pod-bay"));
    try std.testing.expectEqual(1, p.missing.count());
    try std.testing.expectError(error.NotFound, p.filesOf(arena, "x/nothing", ""));

    // Fetched: held, none needed; the NAS has it too, so no only copy.
    var memory: @import("race.zig").Memory = .{};
    defer memory.deinit(gpa);
    const done = try download.reconcile(io, gpa, arena, &served.client, &memory, f, null, 5, p.plan(&.{}), 0, null, null);
    try std.testing.expectEqual(1, done.fetched);
    try std.testing.expectEqual(1, done.failed);
    try std.testing.expectEqual(@as(?anyerror, error.NoSuchKey), done.@"error");
    p = try Planner.init(f, arena, items);
    try p.keepWanted(arena);
    try std.testing.expectEqual(Size{ .size = 5, .needed = 0 }, p.size(p.kept.items));
    var r = try report(io, f, arena, null);
    try std.testing.expectEqual(1, r.held.len);
    try std.testing.expect(!r.held[0].only);
    try std.testing.expectEqual(1, r.files.len);
    // The NAS loses it: the only copy.
    _ = try sources_.fileCopies(db, arena, nas, .{ .files = listing.files[1..], .dirs = &.{"Hal"} }, &.{.{ .path = "Hal/04 Bicycle.smp", .key = "s/hal/04-bicycle/hq" }});
    r = try report(io, f, arena, null);
    try std.testing.expect(r.held[0].only);

    // Still kept, held here alone; and a NAS's share mounted here is no
    // disk of its own: its copies come.
    try db.setLocal(sources_.network_key, "Music\n");
    p = try Planner.init(f, arena, items);
    try p.keepWanted(arena);
    try std.testing.expectEqual(2, p.kept.items.len);
    try std.testing.expectEqual(0, p.missing.count());

    // Removed: deleted, and no longer wanted.
    const Album = struct {
        fn covers(_: *const anyopaque, item: []const u8) bool {
            return std.mem.startsWith(u8, item, "s/hal/");
        }
    };
    try std.testing.expectEqual(1, try remove(io, arena, f, null, items, .{ .context = &Fake.nothing, .covers = Album.covers }));
    try std.testing.expectEqual(0, (try w.all(db, arena)).len);
    try std.testing.expectEqual(0, (try download.localFiles(db, arena)).len);
}

test "a key's file skips copies unfit to fetch, taking a fit one beside them" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const key = "s/hal/03-daisy/hq";
    const good: Copy = .{ .key = key, .source = "b", .url = "http://b/Hal/03 Daisy.smp", .path = "Hal/03 Daisy.smp", .size = 5, .mtime = "", .unavailable = false };
    const unsafe: Copy = .{ .key = key, .source = "a", .url = "http://a/.ssh/authorized_keys", .path = ".ssh/authorized_keys", .size = 5, .mtime = "", .unavailable = false };
    const huge: Copy = .{ .key = key, .source = "c", .url = "http://c/Hal/03 Daisy.smp", .path = "Hal/03 Daisy.smp", .size = download.max_size + 1, .mtime = "", .unavailable = false };
    const file = (try fileOf(arena, &.{ unsafe, huge, good }, key, "d", null)).?;
    try std.testing.expectEqualStrings("Hal/03 Daisy.smp", file.path);
    try std.testing.expectEqual(5, file.size);
    try std.testing.expectEqual(1, file.urls.len);
    try std.testing.expectEqualStrings(good.url, file.urls[0]);

    // Another device's downloads after a server's, though listed first;
    // the unavailable last.
    var phone = good;
    phone.source = "e";
    phone.url = "http://phone/Hal/03 Daisy.smp";
    phone.downloads = true;
    var ejected = good;
    ejected.source = "f";
    ejected.url = "http://f/Hal/03 Daisy.smp";
    ejected.unavailable = true;
    const ordered = (try fileOf(arena, &.{ ejected, phone, good }, key, "d", null)).?;
    try std.testing.expectEqual(3, ordered.urls.len);
    try std.testing.expectEqualStrings(good.url, ordered.urls[0]);
    try std.testing.expectEqualStrings(phone.url, ordered.urls[1]);
    try std.testing.expectEqualStrings(ejected.url, ordered.urls[2]);
    try std.testing.expectEqualStrings("b", ordered.source);
    // Unfit alone: none to fetch.
    try std.testing.expectEqual(null, try fileOf(arena, &.{ unsafe, huge }, key, "d", null));
}

test "a group's choice reads back as written, else is none" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    for ([_][]const u8{ "1", "2", "all" }) |text| try std.testing.expectEqualStrings(text, try Choice.parse(text).?.write(arena));
    try std.testing.expectEqual(Choice{ .next = Choice.most }, Choice.parse("1000000").?);
    for ([_][]const u8{ "", "0", "s02", "unwatched", "none" }) |none| try std.testing.expectEqual(@as(?Choice, null), Choice.parse(none));
}

test "fuzz: any group's choice reads back as written, or is none" {
    try std.testing.fuzz({}, fuzzChoice, .{ .corpus = testkit.seeds(&.{ &.{"all"}, &.{"3"}, &.{"1000000"}, &.{"0"} }) });
}

fn fuzzChoice(_: void, smith: *std.testing.Smith) !void {
    var buf: [256]u8 = undefined;
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const text = buf[0..smith.slice(&buf)];
    if (Choice.parse(text)) |c| {
        if (c == .next) try std.testing.expect(c.next >= 1 and c.next <= Choice.most);
        try std.testing.expectEqual(c, Choice.parse(try c.write(arena_state.allocator())).?);
    }
}
