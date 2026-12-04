//! Crawls a source's listings breadth-first with concurrent workers,
//! reading JSON (Caddy's form), HTML autoindex (links' targets only), or an
//! `INDEX` file.

const std = @import("std");
const library = @import("sources.zig");
const reach = @import("reach.zig");
const api = @import("ferry").api;
const deadline = @import("ferry").net.deadline;
const Io = std.Io;
const http = std.http;
const url = @import("ferry").net.url;

/// `auto` reads an `INDEX` if the source has one, else JSON listings if
/// it gives them (Caddy's, nginx's), else HTML.
pub const Format = enum { auto, json, html, index };

/// One listed file or directory, by URL.
pub const Entry = struct {
    url: []const u8,
    parent: []const u8,
    is_dir: bool,
    size: u64,
    /// As the listing gives it, or empty (HTML listings).
    mtime: []const u8,
};

const Dir = struct { url: []const u8, mtime: []const u8 = "" };

/// A previous crawl, to skip directories that haven't changed.
pub const Snapshot = struct {
    entries: []const Entry,
    by_url: std.StringHashMapUnmanaged(usize) = .empty,
    children: std.StringHashMapUnmanaged(std.ArrayList(usize)) = .empty,

    pub fn init(arena: std.mem.Allocator, entries: []const Entry) !Snapshot {
        var s: Snapshot = .{ .entries = entries };
        for (entries, 0..) |e, i| {
            try s.by_url.put(arena, e.url, i);
            const gop = try s.children.getOrPut(arena, e.parent);
            if (!gop.found_existing) gop.value_ptr.* = .empty;
            try gop.value_ptr.append(arena, i);
        }
        return s;
    }

    /// The previous entries of a directory whose modification time hasn't
    /// changed and that held only files, so nothing below it can have
    /// changed either (short of files rewritten in place).
    pub fn unchangedLeaf(s: *const Snapshot, dir: Dir) ?[]const usize {
        if (dir.mtime.len == 0) return null;
        const i = s.by_url.get(dir.url) orelse return null;
        if (!std.mem.eql(u8, s.entries[i].mtime, dir.mtime)) return null;
        const kids = s.children.get(dir.url) orelse return &.{};
        for (kids.items) |k| if (s.entries[k].is_dir) return null;
        return kids.items;
    }

    /// Lines of `url<TAB>parent<TAB>d|f<TAB>size<TAB>mtime`.
    /// A tab or newline in a field (a hostile listing's) couldn't be read
    /// back, and leaving only that entry out would leave its directory
    /// looking whole, so then nothing is saved and the next crawl lists all.
    pub fn save(entries: []const Entry, w: *Io.Writer) !void {
        for (entries) |e| {
            if (std.mem.indexOfAny(u8, e.url, "\t\n") != null or std.mem.indexOfAny(u8, e.parent, "\t\n") != null or
                std.mem.indexOfAny(u8, e.mtime, "\t\n") != null) return;
        }
        for (entries) |e| try w.print("{s}\t{s}\t{s}\t{d}\t{s}\n", .{ e.url, e.parent, if (e.is_dir) "d" else "f", e.size, e.mtime });
    }

    /// A snapshot only saves work, so a damaged one (a line that doesn't
    /// read) is none at all: never an error, and never partial, since a
    /// directory missing children would be reused as it stands.
    pub fn load(arena: std.mem.Allocator, text: []const u8) ![]Entry {
        var entries: std.ArrayList(Entry) = .empty;
        var lines = std.mem.splitScalar(u8, text, '\n');
        while (lines.next()) |line| {
            if (line.len == 0) continue;
            const entry = parseLine(line) orelse return &.{};
            try entries.append(arena, entry);
        }
        return entries.items;
    }

    fn parseLine(line: []const u8) ?Entry {
        var f = std.mem.splitScalar(u8, line, '\t');
        const entry_url = f.next() orelse return null;
        const parent = f.next() orelse return null;
        const kind = f.next() orelse return null;
        const size = std.fmt.parseInt(u64, f.next() orelse return null, 10) catch return null;
        const mtime = f.next() orelse "";
        if (f.next() != null) return null;
        return .{ .url = entry_url, .parent = parent, .is_dir = std.mem.eql(u8, kind, "d"), .size = size, .mtime = mtime };
    }
};

pub const Result = struct {
    files: usize = 0,
    dirs: usize = 0,
    /// Sum of reported file sizes, where the format reports them.
    size: u64 = 0,
    requests: usize = 0,
    /// Directories whose previous listings were reused.
    skipped: usize = 0,
    retries: usize = 0,
    listing_bytes: usize = 0,
    /// The most its listings in flight held at once, in bytes.
    listings_peak: usize = 0,
    /// The first file's URL.
    sample: ?[]const u8 = null,

    fn add(r: *Result, o: Result) void {
        r.files += o.files;
        r.dirs += o.dirs;
        r.size +|= o.size;
        r.requests += o.requests;
        r.skipped += o.skipped;
        r.retries += o.retries;
        r.listing_bytes += o.listing_bytes;
        if (r.sample == null) r.sample = o.sample;
    }
};

const Worker = struct {
    client: *http.Client,
    arena: std.mem.Allocator,
    format: Format,
    dirs: []const Dir,
    prev: ?*const Snapshot,
    /// Entries found so far by every worker, to stop at `max_entries`
    /// as they're found, not once a level's done.
    seen: *std.atomic.Value(usize),
    /// Listings' bytes so far by every worker, to stop at
    /// `max_crawl_bytes`.
    listed: *std.atomic.Value(usize),
    /// What its listings in flight may hold, shared with every worker.
    budget: *Budget,
    scope: reach.Scope,
    token: ?[]const u8 = null,
    next: std.ArrayList(Dir) = .empty,
    entries: std.ArrayList(Entry) = .empty,
    result: Result = .{},
    err: ?anyerror = null,

    fn run(w: *Worker) Io.Cancelable!void {
        @import("ferry").net.priority.background();
        for (w.dirs) |dir| {
            if (w.prev) |prev| if (prev.unchangedLeaf(dir)) |kids| {
                w.result.skipped += 1;
                for (kids) |k| {
                    const e = prev.entries[k];
                    w.found(e.url, e.parent, e.is_dir, e.size, e.mtime) catch |err| {
                        w.err = err;
                        return;
                    };
                }
                continue;
            };
            w.list(dir.url) catch |err| {
                w.err = err;
                return;
            };
        }
    }

    /// Lists `dir` within the crawl's budget: shared with others' listings,
    /// else, refused more as its listing grew, alone, listed afresh.
    fn list(w: *Worker, dir: []const u8) !void {
        var turn: Turn = .shared;
        while (true) {
            var lease = try w.budget.begin(w.client.io, turn, w.client.allocator);
            defer lease.end();
            w.listWithin(&lease, dir) catch |err| switch (err) {
                error.OutOfMemory => if (lease.refused) {
                    turn = .alone;
                    continue;
                } else return err,
                else => return err,
            };
            return;
        }
    }

    /// Lists `dir`, its listing held by `lease` until it's parsed.
    fn listWithin(w: *Worker, lease: *Lease, dir: []const u8) !void {
        const json = w.format == .json;
        const held = lease.allocator();
        // The listing and its parsing, freed once its entries are kept.
        var scratch_state: std.heap.ArenaAllocator = .init(w.client.allocator);
        defer scratch_state.deinit();
        const scratch = scratch_state.allocator();
        // A server may close a pooled keep-alive connection between
        // requests (e.g., Apache after 100), so retry on a fresh one.
        var attempts: usize = 0;
        const got = while (true) : (attempts += 1) {
            break get(scratch, held, w.client, w.scope, dir, try headersOf(scratch, json, w.token)) catch |err| switch (err) {
                error.HttpConnectionClosing, error.ConnectionResetByPeer, error.ReadFailed, error.WriteFailed => {
                    if (attempts == 3) return err;
                    w.result.retries += 1;
                    continue;
                },
                else => return err,
            };
        };
        defer held.free(got.body);
        if (got.status != .ok) {
            std.log.err("{s}: {d}", .{ dir, @backingInt(got.status) });
            return statusError(got.status);
        }
        const text = got.body;
        w.result.requests += 1;
        w.result.listing_bytes += text.len;
        if (w.listed.fetchAdd(text.len, .monotonic) +| text.len > max_crawl_bytes) return error.TooMany;
        if (!json) return w.parseHtml(scratch, dir, text);
        // A directory holding an index file (`index.html`), which a server
        // answers in place of its listing, lists nothing, rather than
        // failing the crawl; a listing begun but damaged still fails.
        if (!isJsonListing(text)) return std.log.info("{s}: a page, not a listing; nothing listed", .{dir});
        try w.parseJson(scratch, dir, text);
    }

    /// Parses in `scratch`, keeping only entries in the crawl's arena.
    fn parseJson(w: *Worker, scratch: std.mem.Allocator, dir: []const u8, text: []const u8) !void {
        // Caddy's items have `is_dir` and `mod_time`; nginx's, `type` and
        // `mtime`.
        const Item = struct {
            name: []const u8,
            size: u64 = 0,
            is_dir: ?bool = null,
            type: ?[]const u8 = null,
            mod_time: ?[]const u8 = null,
            mtime: ?[]const u8 = null,
        };
        const items = try std.json.parseFromSliceLeaky([]Item, scratch, text, .{ .ignore_unknown_fields = true });
        var href: std.ArrayList(u8) = .empty;
        for (items) |item| {
            // Caddy ends directories' names with a slash.
            const name = std.mem.trimEnd(u8, item.name, "/");
            // Never a name that leaves or loops within the tree.
            if (escapes(name)) continue;
            href.clearRetainingCapacity();
            try href.appendSlice(scratch, dir);
            try url.encode(scratch, &href, name);
            const is_dir = item.is_dir orelse std.mem.eql(u8, item.type orelse "", "directory");
            if (is_dir) try href.append(scratch, '/');
            try w.found(try w.arena.dupe(u8, href.items), dir, is_dir, item.size, try w.arena.dupe(u8, item.mod_time orelse item.mtime orelse ""));
        }
    }

    /// Reads only links' targets, since displayed names may be truncated
    /// (nginx, Apache) or decorated; parsing in `scratch`.
    fn parseHtml(w: *Worker, scratch: std.mem.Allocator, dir: []const u8, text: []const u8) !void {
        var rest = text;
        while (std.mem.indexOf(u8, rest, "href=\"")) |at| {
            rest = rest[at + 6 ..];
            const end = std.mem.indexOfScalar(u8, rest, '"') orelse break;
            const href = rest[0..end];
            rest = rest[end..];
            // Skip sort and download links, fragments, parents, and links
            // outside the tree.
            if (href.len == 0 or href[0] == '/' or std.mem.indexOfAny(u8, href, "?#") != null or
                std.mem.indexOf(u8, href, "://") != null) continue;
            const target = try unescapeHtml(scratch, if (std.mem.startsWith(u8, href, "./")) href[2..] else href);
            if (target.len == 0) continue;
            const is_dir = target[target.len - 1] == '/';
            // Decoded, checked, and encoded afresh, as JSON's and INDEX's
            // names are, so `%2e%2e` or an encoded control character can't
            // pass for a name.
            const name = url.decode(try scratch.dupe(u8, std.mem.trimEnd(u8, target, "/"))) catch continue;
            if (escapes(name)) continue;
            var link: std.ArrayList(u8) = .empty;
            try link.appendSlice(w.arena, dir);
            var segments = std.mem.splitScalar(u8, name, '/');
            var first = true;
            while (segments.next()) |seg| {
                if (!first) try link.append(w.arena, '/');
                first = false;
                try url.encode(w.arena, &link, seg);
            }
            if (is_dir) try link.append(w.arena, '/');
            try w.found(link.items, dir, is_dir, 0, "");
        }
    }

    fn found(w: *Worker, target: []const u8, parent: []const u8, is_dir: bool, size: u64, mtime: []const u8) !void {
        if (w.seen.fetchAdd(1, .monotonic) >= max_entries) return error.TooMany;
        try w.entries.append(w.arena, .{ .url = target, .parent = parent, .is_dir = is_dir, .size = size, .mtime = mtime });
        if (is_dir) {
            w.result.dirs += 1;
            try w.next.append(w.arena, .{ .url = target, .mtime = mtime });
        } else {
            w.result.files += 1;
            w.result.size +|= size;
            if (w.result.sample == null) w.result.sample = target;
        }
    }
};

/// Undoes the entities an HTML attribute may hold (e.g., Apache's `&amp;`).
fn unescapeHtml(arena: std.mem.Allocator, text: []const u8) ![]const u8 {
    if (std.mem.indexOfScalar(u8, text, '&') == null) return text;
    var out: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    while (i < text.len) {
        const entities = [_]struct { []const u8, u8 }{
            .{ "&amp;", '&' },
            .{ "&lt;", '<' },
            .{ "&gt;", '>' },
            .{ "&quot;", '"' },
            .{ "&#39;", '\'' },
        };
        for (entities) |e| {
            if (std.mem.startsWith(u8, text[i..], e[0])) {
                try out.append(arena, e[1]);
                i += e[0].len;
                break;
            }
        } else {
            try out.append(arena, text[i]);
            i += 1;
        }
    }
    return out.items;
}

/// Crawls `base`, reusing `prev`'s listings of unchanged leaf directories,
/// and appends every entry found to `entries`.
pub const Options = struct {
    /// Which addresses its requests may connect to (reach.zig), as its
    /// source's writer says.
    scope: reach.Scope,
    format: Format = .auto,
    workers: usize = 16,
    /// A previous crawl whose unchanged leaf directories are reused.
    prev: ?*const Snapshot = null,
    /// Where to append every entry found.
    entries: ?*std.ArrayList(Entry) = null,
    /// A device's folder's token (server.zig), sent with every request, as
    /// a device's own folders answer the library's devices alone.
    token: ?[]const u8 = null,
    /// The most its listings in flight may hold at once, across its
    /// workers (`Budget`).
    listings_budget: usize = max_listings_in_flight,
};

/// What a request sends: a JSON listing asked for, if `json`; a device's
/// folder's token, if given.
fn headersOf(arena: std.mem.Allocator, json: bool, token: ?[]const u8) ![]const http.Header {
    var out: std.ArrayList(http.Header) = .empty;
    if (json) try out.append(arena, .{ .name = "accept", .value = "application/json" });
    if (token) |t| try out.append(arena, .{ .name = @import("access.zig").token_header, .value = t });
    return out.items;
}

/// Crawls `base`, reusing `prev`'s listings of unchanged leaf directories,
/// and appends every entry found to `entries`.
pub fn crawl(io: Io, arena: std.mem.Allocator, client: *http.Client, base: []const u8, options: Options) !Result {
    const workers = @max(1, options.workers);
    const prev = options.prev;
    const entries = options.entries;
    var format = options.format;
    if (format == .auto or format == .index) {
        if (try crawlIndex(arena, client, options.scope, base, entries, options.token)) |r| return r;
        if (format == .index) return error.NoIndex;
        format = try sniff(arena, client, options.scope, base, options.token);
    }
    var result: Result = .{};
    var level: []const Dir = &.{.{ .url = base }};
    const pool = try arena.alloc(Worker, workers);
    var seen: std.atomic.Value(usize) = .init(0);
    var listed: std.atomic.Value(usize) = .init(0);
    var budget: Budget = .{ .max = options.listings_budget };
    var depth: usize = 0;
    while (level.len > 0) : (depth += 1) {
        if (depth == max_depth) return error.TooDeep;
        var group: Io.Group = .init;
        // The workers use this frame's state, so none outlives an early return.
        errdefer group.cancel(io);
        const n = @min(workers, level.len);
        for (pool[0..n], 0..) |*w, i| {
            const chunk = (level.len + n - 1) / n;
            w.* = .{
                .client = client,
                .arena = arena,
                .format = format,
                .dirs = level[@min(level.len, i * chunk)..@min(level.len, (i + 1) * chunk)],
                .prev = prev,
                .seen = &seen,
                .listed = &listed,
                .budget = &budget,
                .scope = options.scope,
                .token = options.token,
            };
            try group.concurrent(io, Worker.run, .{w});
        }
        try group.await(io);
        var next: std.ArrayList(Dir) = .empty;
        for (pool[0..n]) |*w| {
            if (w.err) |err| return err;
            result.add(w.result);
            if (result.files +| result.dirs > max_entries) return error.TooMany;
            try next.appendSlice(arena, w.next.items);
            if (entries) |e| try e.appendSlice(arena, w.entries.items);
        }
        level = next.items;
    }
    result.listings_peak = budget.peak;
    return result;
}

/// The most a listing may be, and how deep a crawl goes, so a hostile or
/// broken server (or a symlink loop) can't exhaust memory or never finish.
const max_listing_bytes = 64 << 20;
/// The most a crawl's listings may be in all, each freed once parsed.
const max_crawl_bytes = 1 << 30;
/// The most a crawl's listings in flight may hold at once, across its
/// workers: any one may be its 64 MiB, but no more than that at once.
const max_listings_in_flight = max_listing_bytes;

/// Whether a listing shares its crawl's budget with others in flight, or,
/// refused more while sharing it, has it alone.
const Turn = enum { shared, alone };

/// What a crawl's listings in flight hold at once, across its workers: each
/// listing's body as it's allocated, from its read until it's parsed. A
/// listing shared takes more as it grows, never waiting while it holds any;
/// refused, it drops what it read and waits to go alone (`Turn.alone`), new
/// listings waiting meanwhile, so none waits on another that waits, and
/// the budget holds but for a listing alone, which keeps its own 64 MiB.
const Budget = struct {
    max: usize,
    mutex: Io.Mutex = .init,
    /// A listing ended, or one waiting to go alone stopped waiting.
    changed: Io.Condition = .init,
    held: usize = 0,
    /// The most held at once.
    peak: usize = 0,
    listings: usize = 0,
    /// Listings waiting to go alone.
    waiting: usize = 0,
    alone: bool = false,

    /// A listing's lease, once it may begin: shared, once none waits to go
    /// alone or goes alone; alone, once no other listing is in flight.
    fn begin(b: *Budget, io: Io, turn: Turn, child: std.mem.Allocator) Io.Cancelable!Lease {
        try b.mutex.lock(io);
        defer b.mutex.unlock(io);
        switch (turn) {
            .shared => while (b.alone or b.waiting > 0) try b.changed.wait(io, &b.mutex),
            .alone => {
                b.waiting += 1;
                defer {
                    b.waiting -= 1;
                    b.changed.broadcast(io);
                }
                while (b.alone or b.listings > 0) try b.changed.wait(io, &b.mutex);
                b.alone = true;
            },
        }
        b.listings += 1;
        return .{ .budget = b, .io = io, .turn = turn, .child = child };
    }
};

/// A listing's hold on its crawl's `Budget`, its allocator taking from it:
/// shared, refusing what would go past it (`refused`).
const Lease = struct {
    budget: *Budget,
    io: Io,
    turn: Turn,
    child: std.mem.Allocator,
    held: usize = 0,
    refused: bool = false,

    fn allocator(l: *Lease) std.mem.Allocator {
        return .{ .ptr = l, .vtable = &.{ .alloc = alloc, .resize = resize, .remap = remap, .free = free } };
    }

    /// Ends the listing, giving back what it held.
    fn end(l: *Lease) void {
        const b = l.budget;
        b.mutex.lockUncancelable(l.io);
        defer b.mutex.unlock(l.io);
        b.held -= l.held;
        l.held = 0;
        b.listings -= 1;
        if (l.turn == .alone) b.alone = false;
        b.changed.broadcast(l.io);
    }

    fn take(l: *Lease, n: usize) bool {
        const b = l.budget;
        b.mutex.lockUncancelable(l.io);
        defer b.mutex.unlock(l.io);
        if (l.turn == .shared and b.held +| n > b.max) {
            l.refused = true;
            return false;
        }
        b.held += n;
        l.held += n;
        b.peak = @max(b.peak, b.held);
        return true;
    }

    fn give(l: *Lease, n: usize) void {
        const b = l.budget;
        b.mutex.lockUncancelable(l.io);
        defer b.mutex.unlock(l.io);
        b.held -= n;
        l.held -= n;
    }

    fn alloc(context: *anyopaque, len: usize, alignment: std.mem.Alignment, ret_addr: usize) ?[*]u8 {
        const l: *Lease = @ptrCast(@alignCast(context));
        if (!l.take(len)) return null;
        return l.child.rawAlloc(len, alignment, ret_addr) orelse {
            l.give(len);
            return null;
        };
    }

    fn resize(context: *anyopaque, memory: []u8, alignment: std.mem.Alignment, new_len: usize, ret_addr: usize) bool {
        const l: *Lease = @ptrCast(@alignCast(context));
        if (new_len > memory.len and !l.take(new_len - memory.len)) return false;
        if (!l.child.rawResize(memory, alignment, new_len, ret_addr)) {
            if (new_len > memory.len) l.give(new_len - memory.len);
            return false;
        }
        if (new_len < memory.len) l.give(memory.len - new_len);
        return true;
    }

    fn remap(context: *anyopaque, memory: []u8, alignment: std.mem.Alignment, new_len: usize, ret_addr: usize) ?[*]u8 {
        const l: *Lease = @ptrCast(@alignCast(context));
        if (new_len > memory.len and !l.take(new_len - memory.len)) return null;
        const moved = l.child.rawRemap(memory, alignment, new_len, ret_addr) orelse {
            if (new_len > memory.len) l.give(new_len - memory.len);
            return null;
        };
        if (new_len < memory.len) l.give(memory.len - new_len);
        return moved;
    }

    fn free(context: *anyopaque, memory: []u8, alignment: std.mem.Alignment, ret_addr: usize) void {
        const l: *Lease = @ptrCast(@alignCast(context));
        l.child.rawFree(memory, alignment, ret_addr);
        l.give(memory.len);
    }
};
const max_depth = 64;
/// The most entries a crawl takes, many times the largest library it's
/// made for, so a server inventing directories can't exhaust memory.
const max_entries = 4 << 20;

/// A response: its status, `Content-Type` (empty if none), and body.
const Fetched = struct { status: http.Status, content_type: []const u8, body: []const u8 };

/// `fetch` into memory, at most `max_listing_bytes` of it (its body from
/// `body`, the rest `arena`'s), following up to
/// 3 redirects, each within the source's own origin: a listing's server
/// could otherwise aim a crawl at any other server it can reach. Each
/// connection is checked against `scope` before anything's sent.
fn get(arena: std.mem.Allocator, body: std.mem.Allocator, client: *http.Client, scope: reach.Scope, location: []const u8, extra_headers: []const http.Header) !Fetched {
    // Within two minutes: a listing of a large folder from a slow server
    // takes seconds, and one sent a byte at a time no longer holds a worker.
    return deadline.within(client.io, 2 * 60 * 1000, getNow, .{ arena, body, client, scope, location, extra_headers });
}

fn getNow(arena: std.mem.Allocator, body: std.mem.Allocator, client: *http.Client, scope: reach.Scope, location: []const u8, extra_headers: []const http.Header) !Fetched {
    const origin = try std.Uri.parse(location);
    var uri = origin;
    var hops: usize = 0;
    while (true) : (hops += 1) {
        var req = try client.request(.GET, uri, .{ .redirect_behavior = .unhandled, .extra_headers = extra_headers });
        defer req.deinit();
        try reach.checkRequest(scope, &req);
        try req.sendBodiless();
        var response = try req.receiveHead(&.{});
        if (response.head.status.class() == .redirect) {
            if (hops == 3) return error.TooManyHttpRedirects;
            const to = response.head.location orelse return error.HttpRedirectLocationMissing;
            // Room for the target resolved against where it came from.
            const aux = try arena.alloc(u8, 2 * to.len + 2 * location.len + 4096);
            @memcpy(aux[0..to.len], to);
            var rest: []u8 = aux;
            const next = uri.resolveInPlace(to.len, &rest) catch return error.HttpRedirectLocationInvalid;
            if (!url.sameOrigin(origin, next)) return error.RedirectedElsewhere;
            uri = next;
            continue;
        }
        return readBody(arena, body, &response);
    }
}

fn readBody(arena: std.mem.Allocator, body_allocator: std.mem.Allocator, response: *http.Client.Response) !Fetched {
    // Before the body's reader, which invalidates the head's strings.
    const content_type = try arena.dupe(u8, response.head.content_type orelse "");
    const decompress_buffer: []u8 = switch (response.head.content_encoding) {
        .identity => &.{},
        .zstd => try arena.alloc(u8, std.compress.zstd.default_window_len),
        .deflate, .gzip => try arena.alloc(u8, std.compress.flate.max_window_len),
        .compress => return error.UnsupportedCompressionMethod,
    };
    defer if (decompress_buffer.len > 0) arena.free(decompress_buffer);
    var transfer: [64]u8 = undefined;
    var decompress: http.Decompress = undefined;
    const reader = response.readerDecompressing(&transfer, &decompress, decompress_buffer);
    const status = response.head.status;
    const body = reader.allocRemaining(body_allocator, .limited(max_listing_bytes)) catch |err| switch (err) {
        error.ReadFailed => return response.bodyErr().?,
        else => |e| return e,
    };
    return .{ .status = status, .content_type = content_type, .body = body };
}

/// Whether a path segment would leave or loop within the tree.
fn dotSegment(s: []const u8) bool {
    return s.len == 0 or std.mem.eql(u8, s, ".") or std.mem.eql(u8, s, "..");
}

/// The longest name a crawl takes, and the longest path: what a file
/// system allows, well within what a signed write can carry (a key's 64
/// KiB), and short enough to parse quickly.
const max_segment_bytes = 255;
const max_path_bytes = 4096;

/// Whether a relative path is one a crawl refuses: one with an empty, `.`,
/// or `..` segment (a trailing slash aside), which could leave the
/// source's tree; one too long; or one with a control character, which
/// would cut the records it's written in short.
fn escapes(path: []const u8) bool {
    const trimmed = std.mem.trimEnd(u8, path, "/");
    if (trimmed.len > max_path_bytes) return true;
    for (trimmed) |ch| if (ch < 0x20 or ch == 0x7f) return true;
    var segments = std.mem.splitScalar(u8, trimmed, '/');
    while (segments.next()) |s| if (dotSegment(s) or s.len > max_segment_bytes) return true;
    return false;
}

/// What a server's status says went wrong, as an error a person can read
/// (see the apps' messages): nothing there, refused, or the server's fault.
pub fn statusError(status: http.Status) anyerror {
    return switch (status) {
        .not_found, .gone => error.NotFound,
        .unauthorized, .forbidden => error.AccessDenied,
        else => if (@backingInt(status) >= 500) error.ServerError else error.BadStatus,
    };
}

/// Whether a listing asked for as JSON is one (an array), as a page served
/// in its place isn't.
fn isJsonListing(body: []const u8) bool {
    const text = std.mem.trimStart(u8, body, " \t\r\n");
    return text.len > 0 and text[0] == '[';
}

/// Whether a response is a web page (HTML, by its type or its first byte),
/// as a server answering any path with one sends for an `INDEX` it lacks.
fn isPage(got: Fetched) bool {
    if (std.ascii.startsWithIgnoreCase(std.mem.trimStart(u8, got.content_type, " "), "text/html")) return true;
    const text = std.mem.trimStart(u8, got.body, " \t\r\n");
    return text.len > 0 and text[0] == '<';
}

/// Asks for a listing as JSON and sees whether that's what came back.
fn sniff(arena: std.mem.Allocator, client: *http.Client, scope: reach.Scope, base: []const u8, token: ?[]const u8) !Format {
    const got = try get(arena, arena, client, scope, base, try headersOf(arena, true, token));
    if (got.status != .ok) return statusError(got.status);
    return if (isJsonListing(got.body)) .json else .html;
}

/// Reads the source's `INDEX`, if it has one: a path per line, relative
/// to the base (as `find .` writes them, `./` and all), optionally followed
/// by a tab, the size, a tab, and the modification time. Returns null when
/// there's none.
fn crawlIndex(arena: std.mem.Allocator, client: *http.Client, scope: reach.Scope, base: []const u8, entries: ?*std.ArrayList(Entry), token: ?[]const u8) !?Result {
    const got = try get(arena, arena, client, scope, try std.mem.concat(arena, u8, &.{ base, "INDEX" }), try headersOf(arena, false, token));
    const status = got.status;
    // A server that refuses or rejects the probe (403, 405) has no INDEX to
    // give; only a refusal to be asked at all (401) or a failure is one.
    if (status == .not_found or (@backingInt(status) >= 400 and @backingInt(status) < 500 and status != .unauthorized)) return null;
    if (status != .ok) return statusError(status);
    // A page in its place (a server answering every path with one) is none.
    if (isPage(got)) return null;
    return try parseIndex(arena, base, got.body, entries);
}

/// An `INDEX`'s entries (`body`), under `base`, appended to `entries`.
fn parseIndex(arena: std.mem.Allocator, base: []const u8, body: []const u8, entries: ?*std.ArrayList(Entry)) !Result {
    var result: Result = .{ .requests = 1, .listing_bytes = body.len };
    var lines = std.mem.splitScalar(u8, body, '\n');
    while (lines.next()) |line| {
        if (line.len == 0) continue;
        var fields = std.mem.splitScalar(u8, line, '\t');
        var path = fields.first();
        if (std.mem.startsWith(u8, path, "./")) path = path[2..];
        if (path.len == 0 or std.mem.eql(u8, path, "INDEX")) continue;
        // A directory, as Ferry's own server lists them, so an empty
        // one (an unplugged drive's mount point) shows it's still there.
        const is_dir = std.mem.endsWith(u8, path, "/");
        if (is_dir) path = path[0 .. path.len - 1];
        if (escapes(path) or path.len == 0) continue;
        if (result.files +| result.dirs >= max_entries) return error.TooMany;
        const size = if (fields.next()) |f| std.fmt.parseInt(u64, f, 10) catch 0 else 0;
        const mtime = fields.next() orelse "";
        var href: std.ArrayList(u8) = .empty;
        try href.appendSlice(arena, base);
        var parent_len = base.len;
        var segments = std.mem.splitScalar(u8, path, '/');
        var first = true;
        while (segments.next()) |seg| {
            if (!first) {
                try href.append(arena, '/');
                parent_len = href.items.len;
            }
            first = false;
            try url.encode(arena, &href, seg);
        }
        if (is_dir) {
            try href.append(arena, '/');
            result.dirs += 1;
        } else {
            result.files += 1;
            result.size +|= size;
            if (result.sample == null) result.sample = href.items;
        }
        if (entries) |e| try e.append(arena, .{ .url = href.items, .parent = href.items[0..parent_len], .is_dir = is_dir, .size = size, .mtime = mtime });
    }
    return result;
}

/// A listing's modification time in Unix milliseconds: RFC 3339 (Caddy's,
/// and this app's JSON listings), Unix seconds (an `INDEX`'s), or an HTTP
/// date (nginx's, `Sat, 24 Oct 2026 04:44:00 GMT`); null for none or
/// another form (HTML listings give none). Offsets are taken as UTC.
pub fn timeMs(text: []const u8) ?u64 {
    const t = std.mem.trim(u8, text, " ");
    if (t.len == 0) return null;
    if (std.fmt.parseInt(u64, t, 10)) |seconds| return seconds *| 1000 else |_| {}
    const num = struct {
        fn at(s: []const u8, from: usize, len: usize) ?u32 {
            if (from + len > s.len) return null;
            return std.fmt.parseInt(u32, s[from .. from + len], 10) catch null;
        }
    }.at;
    var y: u32 = 0;
    var mo: u32 = 0;
    var d: u32 = 0;
    var clock: usize = 0;
    if (t.len >= 19 and t[4] == '-' and t[7] == '-' and (t[10] == 'T' or t[10] == ' ')) {
        y = num(t, 0, 4) orelse return null;
        mo = num(t, 5, 2) orelse return null;
        d = num(t, 8, 2) orelse return null;
        clock = 11;
    } else if (t.len >= 25 and t[3] == ',') {
        // `Sat, 24 Oct 2026 04:44:00 GMT`
        d = num(t, 5, 2) orelse return null;
        const months = "JanFebMarAprMayJunJulAugSepOctNovDec";
        const m = std.mem.indexOf(u8, months, t[8..11]) orelse return null;
        if (m % 3 != 0) return null;
        mo = @intCast(m / 3 + 1);
        y = num(t, 12, 4) orelse return null;
        clock = 17;
    } else return null;
    const h = num(t, clock, 2) orelse return null;
    const mi = num(t, clock + 3, 2) orelse return null;
    const sec = num(t, clock + 6, 2) orelse return null;
    if (mo < 1 or mo > 12 or d < 1 or d > 31 or y < 1970 or h > 23 or mi > 59 or sec > 60) return null;
    // Days from the civil date (Howard Hinnant's algorithm).
    const yy: i64 = @as(i64, y) - @intFromBool(mo <= 2);
    const era = @divFloor(yy, 400);
    const yoe = yy - era * 400;
    const mp: i64 = @mod(@as(i64, mo) + 9, 12);
    const doy = @divFloor(153 * mp + 2, 5) + @as(i64, d) - 1;
    const doe = yoe * 365 + @divFloor(yoe, 4) - @divFloor(yoe, 100) + doy;
    const days = era * 146097 + doe - 719468;
    return @intCast(((days * 24 + h) * 60 + mi) * 60_000 + @as(i64, sec) * 1000);
}

/// What a crawl of a source found, for its app to file
/// (`library.fileCopies`, given `listing`) and describe.
pub const Listed = struct {
    crawl: Result,
    entries: []const Entry,
    crawl_ms: i64,
};

/// Lists a source, reusing this device's last crawl of it where its
/// directories haven't changed, and keeps the listing for next time, noting
/// how its crawl went on this device as it ends (`LastCrawl`): crawled once
/// listed and its listing kept, else away or failed (`outcomeOf`; a failure
/// to note it logged, the crawl's own error returned); canceled, nothing. Filing
/// what it found is its app's (`fileCopies`, which notes it crawled for
/// every device), as describing it is.
pub fn listSource(db: *api.Collection, io: Io, arena: std.mem.Allocator, client: *std.http.Client, source: library.Source, workers: usize) !Listed {
    var prev: ?Snapshot = null;
    if (try library.loadSnapshot(db, arena, source.id)) |saved| {
        prev = try Snapshot.init(arena, try Snapshot.load(arena, saved));
    }
    return listFrom(db, io, arena, client, source, workers, if (prev) |*p| p else null);
}

/// As `listSource`, but listing every directory afresh, reusing none of
/// the last crawl, as a directory's time doesn't change as a file in it is
/// rewritten in place (retagged).
pub fn listSourceAfresh(db: *api.Collection, io: Io, arena: std.mem.Allocator, client: *std.http.Client, source: library.Source, workers: usize) !Listed {
    return listFrom(db, io, arena, client, source, workers, null);
}

/// Lists a source, reusing `prev`'s listings where they're unchanged, and
/// notes how it went (`listSource`).
fn listFrom(db: *api.Collection, io: Io, arena: std.mem.Allocator, client: *std.http.Client, source: library.Source, workers: usize, prev: ?*const Snapshot) !Listed {
    var entries: std.ArrayList(Entry) = .empty;
    const start = Io.Timestamp.now(io, .awake);
    const result = reached(db, io, arena, client, source, workers, prev, &entries) catch |err| return noteFailed(db, arena, source, err);
    const crawled = Io.Timestamp.now(io, .awake);
    // Crawled once its listing's kept for next time.
    var saved: Io.Writer.Allocating = .init(arena);
    Snapshot.save(entries.items, &saved.writer) catch |err| return noteFailed(db, arena, source, err);
    library.saveSnapshot(db, arena, source.id, saved.written()) catch |err| return noteFailed(db, arena, source, err);
    try noteCrawl(db, arena, source.id, .crawled);
    return .{ .crawl = result, .entries = entries.items, .crawl_ms = start.durationTo(crawled).toMilliseconds() };
}

/// Notes a crawl that failed as `err` (`outcomeOf`), unless canceled, and
/// returns `err`, a failure to note it logged rather than said in its
/// place.
fn noteFailed(db: *api.Collection, arena: std.mem.Allocator, source: library.Source, err: anyerror) anyerror {
    if (err != error.Canceled) noteCrawl(db, arena, source.id, library.outcomeOf(source, err)) catch |e|
        std.log.warn("noting how crawling {s} went: {t}", .{ source.url, e });
    return err;
}

/// Notes that this device's app chose not to crawl source `id` now, as
/// `why` (`LastCrawl`'s `declined`, its cause `why`'s name): in a crawl's
/// place, for a reason the app's own (a setting this build can't read),
/// which its app says in words and Freight never reads.
pub fn declineSource(db: *api.Collection, arena: std.mem.Allocator, id: [16]u8, why: anyerror) !void {
    try noteCrawl(db, arena, id, .{ .declined = .{ .cause = @errorName(why) } });
}

/// Notes how this device's crawl of source `id` went, now (`LastCrawl`):
/// a crawl's alone, so every app's crawls note it.
fn noteCrawl(db: *api.Collection, arena: std.mem.Allocator, id: [16]u8, outcome: library.Outcome) !void {
    try db.setLocal(try library.lastCrawlKey(arena, id), try library.formatLastCrawl(arena, .{ .ms = db.now(), .outcome = outcome }));
}

/// Crawls a source where it's served, `DeviceAway` if its device hasn't
/// said where.
fn reached(db: *api.Collection, io: Io, arena: std.mem.Allocator, client: *std.http.Client, source: library.Source, workers: usize, prev: ?*const Snapshot, entries: *std.ArrayList(Entry)) !Result {
    return crawl(io, arena, client, source.at() orelse return error.DeviceAway, .{
        .scope = reach.scopeOf(source, try db.suite.store.device()),
        .token = source.token,
        .workers = workers,
        .prev = prev,
        .entries = entries,
    });
}

/// What `entries`, crawled from `base`, list, by paths relative to it.
pub fn listing(arena: std.mem.Allocator, base: []const u8, entries: []const Entry) !library.Listing {
    var files: std.ArrayList(library.File) = .empty;
    var dirs: std.ArrayList([]const u8) = .empty;
    for (entries) |entry| {
        const rel = library.relativeOrNull(arena, base, entry.url) orelse continue;
        if (entry.is_dir) try dirs.append(arena, std.mem.trimEnd(u8, rel, "/")) else try files.append(arena, .{ .path = rel, .size = entry.size, .mtime = entry.mtime });
    }
    return .{ .files = files.items, .dirs = dirs.items };
}

test "a source's crawl notes how it went: crawled, a server not answering failed, a device's folder away, its app's declining it declined" {
    var threaded: std.Io.Threaded = .init(std.testing.allocator, .{});
    defer threaded.deinit();
    const io = threaded.io();
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var t = try library.Testing.open(arena, io);
    defer t.close();
    const f = t.freight();
    var client: std.http.Client = .{ .allocator = std.testing.allocator, .io = io };
    defer client.deinit();
    const served = try @import("testkit.zig").Served.start(arena, "");
    defer served.stop();
    try served.tmp.dir.writeFile(std.testing.io, .{ .sub_path = "Daisy.smp", .data = "daisy" });
    // Served where nothing listens now: a port taken, then let go.
    const port = port: {
        var server = try (std.Io.net.IpAddress{ .ip4 = .loopback(0) }).listen(io, .{});
        defer server.deinit(io);
        break :port server.socket.address.getPort();
    };
    const gone = try std.fmt.allocPrint(arena, "http://127.0.0.1:{d}/", .{port});
    const hal = try library.addSource(f, arena, served.url, &.{});
    const perihelion = try library.addSource(f, arena, gone, &.{});
    const art = try library.addSource(f, arena, try @import("url.zig").deviceSource(arena, f.app.device_scheme, try t.suite.store.device(), "/Art/"), &.{});

    _ = try listSource(t.c, io, arena, &client, try library.findSource(f, arena, &hal), 1);
    try std.testing.expect((try library.lastCrawl(t.c, arena, hal)).?.outcome == .crawled);
    try std.testing.expectError(error.ConnectionRefused, listSourceAfresh(t.c, io, arena, &client, try library.findSource(f, arena, &perihelion), 1));
    const failed = (try library.lastCrawl(t.c, arena, perihelion)).?.outcome.failed;
    try std.testing.expectEqual(error.Unreachable, failed.err);
    try std.testing.expectEqualStrings("ConnectionRefused", failed.cause);
    // A device's own folder: its device not saying where it serves, then
    // not answering where it said, away, no failure.
    try std.testing.expectError(error.DeviceAway, listSource(t.c, io, arena, &client, try library.findSource(f, arena, &art), 1));
    try std.testing.expect((try library.lastCrawl(t.c, arena, art)).?.outcome == .away);
    try library.recordServed(t.c, arena, gone);
    try std.testing.expectError(error.ConnectionRefused, listSource(t.c, io, arena, &client, try library.findSource(f, arena, &art), 1));
    try std.testing.expect((try library.lastCrawl(t.c, arena, art)).?.outcome == .away);
    // Its app choosing not to crawl it, for its own reason, in a crawl's
    // place.
    try declineSource(t.c, arena, hal, error.UnknownSetting);
    try std.testing.expectEqualStrings("UnknownSetting", (try library.lastCrawl(t.c, arena, hal)).?.outcome.declined.cause);

    // Canceled, at a server that takes the connection and never answers:
    // its last crawl left as it was.
    var silent = try (std.Io.net.IpAddress{ .ip4 = .loopback(0) }).listen(io, .{});
    defer silent.deinit(io);
    const quiet = try library.addSource(f, arena, try std.fmt.allocPrint(arena, "http://127.0.0.1:{d}/", .{silent.socket.address.getPort()}), &.{});
    try declineSource(t.c, arena, quiet, error.UnknownSetting);
    var listing_ = try io.concurrent(listSource, .{ t.c, io, arena, &client, try library.findSource(f, arena, &quiet), 1 });
    try io.sleep(.fromMilliseconds(100), .awake);
    try std.testing.expectError(error.Canceled, listing_.cancel(io));
    try std.testing.expectEqualStrings("UnknownSetting", (try library.lastCrawl(t.c, arena, quiet)).?.outcome.declined.cause);
}

test "a listing shared is refused past its crawl's budget, and alone isn't" {
    const io = std.testing.io;
    const gpa = std.testing.allocator;
    var budget: Budget = .{ .max = 1000 };
    var hal = try budget.begin(io, .shared, gpa);
    const daisy = try hal.allocator().alloc(u8, 600);
    var bell = try budget.begin(io, .shared, gpa);
    try std.testing.expectError(error.OutOfMemory, bell.allocator().alloc(u8, 500));
    try std.testing.expect(bell.refused);
    bell.end();
    hal.allocator().free(daisy);
    hal.end();
    // Alone, past it, as its own limit allows.
    var alone = try budget.begin(io, .alone, gpa);
    const big = try alone.allocator().alloc(u8, 1500);
    alone.allocator().free(big);
    alone.end();
    try std.testing.expectEqual(0, budget.held);
    try std.testing.expectEqual(1500, budget.peak);
}

test "a crawl's listings in flight stay within its budget" {
    const io = std.testing.io;
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const served = try @import("testkit.zig").Served.startWithoutIndex(arena, "");
    defer served.stop();
    // Listings (JSON) of some 80 KB each, four at once well past the budget.
    const name: [150]u8 = @splat('h');
    const dirs = 8;
    const files = 200;
    for (0..dirs) |d| for (0..files) |f| {
        const path = try std.fmt.allocPrint(arena, "Hal {d}/{s} {d:0>3}.smp", .{ d, &name, f });
        if (f == 0) try served.tmp.dir.createDirPath(io, std.fs.path.dirname(path).?);
        try served.tmp.dir.writeFile(io, .{ .sub_path = path, .data = "" });
    };
    const budget = 256 << 10;
    const result = try crawl(io, arena, &served.client, served.url, .{ .scope = .any, .format = .json, .workers = 4, .listings_budget = budget });
    try std.testing.expectEqual(dirs * files, result.files);
    try std.testing.expectEqual(dirs, result.dirs);
    try std.testing.expect(result.listing_bytes > 2 * budget);
    try std.testing.expect(result.listings_peak > 0 and result.listings_peak <= budget);
}

test "a page served in a listing's place isn't one" {
    try std.testing.expect(isJsonListing(" \n[{\"name\":\"Hal/\"}]"));
    try std.testing.expect(!isJsonListing("<!doctype html5>\n<html>"));
    try std.testing.expect(!isJsonListing("http://hal.example/daisy.mov\n"));
    try std.testing.expect(!isJsonListing(""));
}

test "a page answered for an INDEX isn't one" {
    try std.testing.expect(isPage(.{ .status = .ok, .content_type = "text/html; charset=utf-8", .body = "Hal/\n" }));
    try std.testing.expect(isPage(.{ .status = .ok, .content_type = "", .body = "\n<!DOCTYPE html>" }));
    try std.testing.expect(!isPage(.{ .status = .ok, .content_type = "text/plain; charset=utf-8", .body = "Hal/\nHal/03 Daisy.smp\t5\t1\n" }));
    try std.testing.expect(!isPage(.{ .status = .ok, .content_type = "", .body = "" }));
}

test "listing times in each form" {
    try std.testing.expectEqual(@as(?u64, 1_792_817_040_000), timeMs("2026-10-24T04:44:00.8443915Z"));
    try std.testing.expectEqual(@as(?u64, 1_792_817_040_000), timeMs("Sat, 24 Oct 2026 04:44:00 GMT"));
    try std.testing.expectEqual(@as(?u64, 1_792_817_040_000), timeMs("1792817040"));
    try std.testing.expectEqual(@as(?u64, 951_782_400_000), timeMs("2000-02-29T00:00:00Z"));
    try std.testing.expectEqual(@as(?u64, null), timeMs(""));
    try std.testing.expectEqual(@as(?u64, null), timeMs("yesterday"));
}

test "a damaged snapshot loads as none, and a hostile entry isn't saved" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    try std.testing.expectEqual(@as(usize, 0), (try Snapshot.load(arena, "http://a/\thttp://\td\tnope\t\n")).len);
    try std.testing.expectEqual(@as(usize, 1), (try Snapshot.load(arena, "http://a/\thttp://\td\t0\tx\n")).len);

    var buf: Io.Writer.Allocating = .init(arena);
    const bad: Entry = .{ .url = "http://a/b", .parent = "http://a/", .is_dir = false, .size = 1, .mtime = "x\ty" };
    const good: Entry = .{ .url = "http://a/c", .parent = "http://a/", .is_dir = false, .size = 1, .mtime = "" };
    try Snapshot.save(&.{ good, bad }, &buf.writer);
    try std.testing.expectEqual(@as(usize, 0), buf.written().len);
}

test "paths that leave or loop within the tree are refused" {
    try std.testing.expect(escapes("a/../../x"));
    try std.testing.expect(escapes(".."));
    try std.testing.expect(escapes("./a"));
    try std.testing.expect(escapes(""));
    try std.testing.expect(escapes("a//b"));
    try std.testing.expect(!escapes("a/b/"));
    try std.testing.expect(!escapes("a.b/..c"));
    // Nor a name too long, or with a control character.
    const long: [256]u8 = @splat('x');
    try std.testing.expect(escapes("a/" ++ long));
    try std.testing.expect(!escapes("a/" ++ long[1..]));
    var deep: [21 * 201]u8 = @splat('x');
    for (1..22) |i| deep[i * 201 - 1] = '/';
    try std.testing.expect(escapes(&deep));
    try std.testing.expect(escapes("a\tb.smp"));
    try std.testing.expect(escapes("a\x00.smp"));
}

// Fuzz targets: a source's listings, as `std.testing.fuzz` varies them.

const seeds = @import("testkit.zig").seeds;

/// Whether every entry found is under `base`, its path there one a crawl
/// takes, as no listing may name a file outside its tree.
fn expectWithin(arena: std.mem.Allocator, base: []const u8, entries: []const Entry) !void {
    for (entries) |e| {
        try std.testing.expect(std.mem.startsWith(u8, e.url, base));
        try std.testing.expect(std.mem.startsWith(u8, e.parent, base));
        const rel = try url.decode(try arena.dupe(u8, e.url[base.len..]));
        try std.testing.expect(rel.len > 0 and !escapes(rel));
    }
}

fn fuzzIndex(_: void, smith: *std.testing.Smith) !void {
    var buf: [64 << 10]u8 = undefined;
    const body = buf[0..smith.slice(&buf)];
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const base = "http://hal.local/Shared/";
    var entries: std.ArrayList(Entry) = .empty;
    const result = parseIndex(arena, base, body, &entries) catch return;
    try std.testing.expectEqual(result.files + result.dirs, entries.items.len);
    try expectWithin(arena, base, entries.items);
}

test "fuzz: INDEX listings" {
    try std.testing.fuzz({}, fuzzIndex, .{ .corpus = seeds(&.{
        &.{"./a/\n./a/Hal 01.smp\t1024\t1795689543\nINDEX\n"},
        &.{"../etc/passwd\n./a/./b\n/abs\nx\x01y\t-1\n"},
    }) });
}

/// A worker parsing a listing alone, as its crawl's worker would.
fn fuzzWorker(arena: std.mem.Allocator, seen: *std.atomic.Value(usize), listed: *std.atomic.Value(usize), format: Format) Worker {
    return .{ .client = undefined, .arena = arena, .format = format, .dirs = &.{}, .prev = null, .seen = seen, .listed = listed, .budget = undefined, .scope = undefined };
}

fn fuzzListing(format: Format, smith: *std.testing.Smith) !void {
    var buf: [64 << 10]u8 = undefined;
    const text = buf[0..smith.slice(&buf)];
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var seen: std.atomic.Value(usize) = .init(0);
    var listed: std.atomic.Value(usize) = .init(0);
    var w = fuzzWorker(arena, &seen, &listed, format);
    const dir = "http://hal.local/Shared/";
    switch (format) {
        .json => if (isJsonListing(text)) w.parseJson(arena, dir, text) catch return,
        else => w.parseHtml(arena, dir, text) catch return,
    }
    try expectWithin(arena, dir, w.entries.items);
}

test "fuzz: JSON listings" {
    try std.testing.fuzz(Format.json, fuzzListing, .{ .corpus = seeds(&.{
        &.{
            \\[{"name":"a/","size":0,"is_dir":true,"mod_time":"2026-10-24T04:44:00Z"},
            \\ {"name":"Hal 01.smp","size":1024,"type":"file","mtime":"Sat, 24 Oct 2026 04:44:00 GMT"},
            \\ {"name":"..","is_dir":true}]
        },
        &.{"[{\"name\":\"\\u0000\"}, 1, {}]"},
    }) });
}

test "fuzz: HTML listings" {
    try std.testing.fuzz(Format.html, fuzzListing, .{ .corpus = seeds(&.{
        &.{"<a href=\"../\">Parent</a><a href=\"a/\">a/</a><a href=\"Hal%2001.smp\">Hal 01</a><a href=\"?C=N\">x</a>"},
        &.{"<a href=\"./%2e%2e/\"><a href=\"a&amp;b/\"><a href=\"%\"><a href=\"&#39;"},
    }) });
}

/// Listings' times, and a crawl's snapshot as kept (its listings' text).
fn fuzzTimes(_: void, smith: *std.testing.Smith) !void {
    var buf: [4096]u8 = undefined;
    const text = buf[0..smith.slice(&buf)];
    _ = timeMs(text);
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const entries = try Snapshot.load(arena_state.allocator(), text);
    _ = try Snapshot.init(arena_state.allocator(), entries);
}

test "fuzz: listings' times and snapshots" {
    try std.testing.fuzz({}, fuzzTimes, .{ .corpus = seeds(&.{
        &.{"2026-10-24T04:44:00Z"},
        &.{"Sat, 24 Oct 2026 04:44:00 GMT"},
        &.{"1795689543"},
        &.{"9999-12-31 23:59:60"},
        &.{"http://hal.local/a/\thttp://hal.local/\td\t0\t\n"},
    }) });
}
