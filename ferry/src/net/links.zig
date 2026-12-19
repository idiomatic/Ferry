//! Sessions that stay open: changes arriving as they're made, not at the
//! next sync.
//!
//! Only the device with the lower ID keeps a link open, to each device of
//! its libraries with a higher one, so two never link to each other at once
//! (the one the lower ID began is the one that stays). It connects to
//! every device found or added, asking none what it holds (which would tell
//! each this device's person), and links with one only once the hello has
//! proved its key, and only if one of this device's libraries certifies
//! that key, not removed. Over it, a session asking to be told of changes
//! (`watch`), the device linking gets the other's certificate in each such
//! library (`certify`), then pulls and pushes each
//! library's membership and the app's collection as a sync does, each
//! request signed for its recipient as ever, so a session open for long
//! proves nothing stale. It does so again whenever either side changes: its
//! own changes it sees itself; the other device's, the other says
//! (`changed`, a replica the linking device has pulled). With nothing to
//! say, it pings every 20 seconds; a dropped link is made again, waiting
//! longer each time, up to a minute; a link to a device removed closes.
//!
//! Changes are seen by each replica's winners' numbering (`changes`), read
//! every second once its data version moved, as SQLite tells one
//! connection of another's commits (other apps', other threads') no other
//! way; a write winning nothing (a sync noting when it was) changes
//! nothing to tell.

const std = @import("std");
const priority = @import("priority.zig");
const Io = std.Io;
const session = @import("session.zig");

/// How often a link with nothing to say pings, and how long it waits for
/// the answer.
pub const ping_ms = 20 * 1000;
pub const pong_ms = 30 * 1000;
/// How long the device answering a link waits for its next message once
/// its peer is proved: a ping's interval and then some.
pub const idle_ms = 60 * 1000;

/// The sessions this device answers that stay open, and the replicas each
/// peer has pulled, to tell it of their changes.
pub const Watchers = struct {
    mutex: Io.Mutex = .init,
    list: std.ArrayList(*Watcher) = .empty,
    gpa: std.mem.Allocator,

    pub const Watcher = struct {
        session: *session.Session,
        /// The replicas it pulled, by ID, each with the device its request
        /// proved.
        ids: std.ArrayList(Pulled) = .empty,
        /// Those changed since it was last told, and set as one is, for
        /// its session's own task to tell it (`tell`), so a peer that stops
        /// reading holds up no other.
        due: std.ArrayList([16]u8) = .empty,
        pending: Io.Event = .unset,
        /// Set as its session ends, `tell` returning as it wakes: on Darwin,
        /// canceling a task waiting on an event (Zig 0.17.1's `Threaded`)
        /// leaves it waiting, and its canceler (stopping a server) with it.
        ending: std.atomic.Value(bool) = .init(false),

        /// Ends its `tell`: marked, then woken, so it returns of itself
        /// before it's canceled.
        pub fn end(w: *Watcher, io: Io) void {
            w.ending.store(true, .release);
            w.pending.set(io);
        }
    };

    pub const Pulled = struct { id: [16]u8, device: [32]u8 };

    /// Notes that the peer of `w` pulled replica `id`, as `device`.
    pub fn watch(ws: *Watchers, io: Io, w: *Watcher, id: [16]u8, device: [32]u8) !void {
        try ws.mutex.lock(io);
        defer ws.mutex.unlock(io);
        for (w.ids.items) |*x| if (std.mem.eql(u8, &x.id, &id)) {
            x.device = device;
            return;
        };
        try w.ids.append(ws.gpa, .{ .id = id, .device = device });
        for (ws.list.items) |x| if (x == w) return;
        try ws.list.append(ws.gpa, w);
    }

    /// No longer tells `w`'s peer anything, its session ending.
    pub fn forget(ws: *Watchers, io: Io, w: *Watcher) void {
        ws.mutex.lockUncancelable(io);
        defer ws.mutex.unlock(io);
        for (ws.list.items, 0..) |x, i| if (x == w) {
            _ = ws.list.swapRemove(i);
            break;
        };
        w.ids.deinit(ws.gpa);
        w.due.deinit(ws.gpa);
    }

    /// Tells `w`'s peer of each change due, as they come, until canceled:
    /// its session's own task.
    pub fn tell(ws: *Watchers, io: Io, w: *Watcher) Io.Cancelable!void {
        priority.background();
        var buf: [16 * 64]u8 = undefined;
        while (true) {
            try w.pending.wait(io);
            if (w.ending.load(.acquire)) return;
            w.pending.reset();
            var ids: std.ArrayList([16]u8) = .initBuffer(@ptrCast(&buf));
            {
                try ws.mutex.lock(io);
                defer ws.mutex.unlock(io);
                const n = @min(w.due.items.len, ids.capacity);
                ids.appendSliceAssumeCapacity(w.due.items[0..n]);
                // The rest, next time round.
                w.due.replaceRangeAssumeCapacity(0, n, &.{});
                if (w.due.items.len > 0) w.pending.set(io);
            }
            for (ids.items) |id| {
                var send_buf: [256]u8 = undefined;
                var fixed = std.heap.FixedBufferAllocator.init(&send_buf);
                // One that can't be told is one whose session is ending.
                w.session.send(fixed.allocator(), .changed, &.{&id}) catch return;
            }
        }
    }

    /// Tells each peer that pulled replica `id` that it changed, but
    /// `skip`'s (a device removed from its library, say).
    pub fn changed(ws: *Watchers, io: Io, id: [16]u8, context: anytype, comptime skip: fn (@TypeOf(context), [32]u8) bool) void {
        ws.mutex.lockUncancelable(io);
        defer ws.mutex.unlock(io);
        for (ws.list.items) |w| {
            const pulled = for (w.ids.items) |x| {
                if (std.mem.eql(u8, &x.id, &id)) break x;
            } else continue;
            if (skip(context, pulled.device)) continue;
            const due = for (w.due.items) |x| {
                if (std.mem.eql(u8, &x, &id)) break true;
            } else false;
            if (!due) w.due.append(ws.gpa, id) catch continue;
            w.pending.set(io);
        }
    }

    pub fn deinit(ws: *Watchers) void {
        ws.list.deinit(ws.gpa);
    }
};

const replica_ = @import("../replica/replica.zig");
const Replica = replica_.Replica;
const Store = @import("../library/store.zig").Store;
const sync_ = @import("sync.zig");
const deadline = @import("deadline.zig");
const discover_ = @import("discover.zig");

/// How often devices are looked for, to link with any newly found.
pub const discover_ms = 60 * 1000;
/// How often each replica's data version is read for changes.
const poll_ms = 1000;
/// How long a device whose link ended (a stranger) rests before it's
/// connected to again, unless devices are looked for at once.
const rest_ms = 10 * 60 * 1000;
/// The longest a dropped link waits before it's made again.
const max_backoff_ms = 60 * 1000;

/// What's told of a library this device was found removed from.
pub const OnRemoved = struct {
    context: ?*anyopaque,
    function: *const fn (?*anyopaque, library: [16]u8) void,
};

/// This device's links, while it serves: made to devices found or added,
/// told of changes, and stopped with serving.
pub const Manager = struct {
    io: Io,
    gpa: std.mem.Allocator,
    store: *const Store,
    /// The service type devices are looked for on, and this device's
    /// instance there, skipped.
    advertised: [:0]const u8,
    instance: []const u8,
    device: [32]u8,
    on_removed: ?OnRemoved = null,
    watchers: Watchers,
    mutex: Io.Mutex = .init,
    links: std.ArrayList(*Link) = .empty,
    /// The devices whose links ended (a stranger, a device not yet certified
    /// here, or one that links with this one instead, a lower ID), by URL,
    /// with when: connected to again only `rest_ms` on, as another device
    /// may answer at a URL since.
    ended: std.StringHashMapUnmanaged(i64) = .empty,
    /// Set to look for devices now (`connectNow`), and to wake the watch.
    look: Io.Event = .unset,
    /// Whether this look was asked for (`connectNow`).
    asked: std.atomic.Value(bool) = .init(false),
    /// Set as it stops, checked by the watch and each link besides their
    /// cancelation, as code beneath them not Ferry's (the standard
    /// library's) may swallow `Canceled`, leaving the rest of a task deaf to
    /// it; Ferry's own tells it again (`cancel.lenient`).
    stopping: std.atomic.Value(bool) = .init(false),
    task: ?Io.Future(Io.Cancelable!void) = null,

    pub fn init(io: Io, gpa: std.mem.Allocator, store: *const Store, advertised: [:0]const u8, instance: []const u8) !Manager {
        return .{ .io = io, .gpa = gpa, .store = store, .advertised = advertised, .instance = instance, .device = try store.device(), .watchers = .{ .gpa = gpa } };
    }

    /// Starts watching for changes and devices, on a task of its own.
    pub fn start(m: *Manager) !void {
        m.task = try m.io.concurrent(run, .{m});
    }

    /// Looks for devices now, linking with any not linked yet.
    pub fn connectNow(m: *Manager) void {
        m.look.set(m.io);
    }

    /// Makes every link waiting to be made again now, and looks for devices:
    /// a device has just reached this one, so one that couldn't be reached
    /// (an app suspended, now at the front) likely can.
    pub fn retryNow(m: *Manager) void {
        m.mutex.lockUncancelable(m.io);
        defer m.mutex.unlock(m.io);
        for (m.links.items) |l| l.retry.set(m.io);
        m.look.set(m.io);
    }

    /// Stops the watch and every link; their sessions closed.
    pub fn stop(m: *Manager) void {
        m.stopping.store(true, .release);
        m.look.set(m.io);
        m.wakeLinks();
        if (m.task) |*t| t.cancel(m.io) catch {};
        m.task = null;
        // Taken out under the lock, stopped after it: a link may wait for
        // the lock (noting a device) before it sees it's canceled.
        m.mutex.lockUncancelable(m.io);
        var stopping = m.links;
        m.links = .empty;
        m.mutex.unlock(m.io);
        defer stopping.deinit(m.gpa);
        for (stopping.items) |l| l.stop();
    }

    pub fn deinit(m: *Manager) void {
        m.stop();
        m.links.deinit(m.gpa);
        var ended = m.ended.keyIterator();
        while (ended.next()) |k| m.gpa.free(k.*);
        m.ended.deinit(m.gpa);
        m.watchers.deinit();
    }

    /// Links with the device at `url`, unless a link to it is under way.
    pub fn link(m: *Manager, url: []const u8) !void {
        try m.mutex.lock(m.io);
        defer m.mutex.unlock(m.io);
        // Those that ended (their device removed, or not ours) let go, and
        // rested a while.
        const now = Io.Timestamp.now(m.io, .awake).toMilliseconds();
        var i: usize = 0;
        while (i < m.links.items.len) {
            const l = m.links.items[i];
            if (l.done.load(.acquire)) {
                if (m.ended.getPtr(l.url)) |at| at.* = now else if (m.gpa.dupe(u8, l.url)) |copy| {
                    m.ended.put(m.gpa, copy, now) catch m.gpa.free(copy);
                } else |_| {}
                l.stop();
                _ = m.links.swapRemove(i);
            } else i += 1;
        }
        for (m.links.items) |l| if (std.mem.eql(u8, l.url, url)) return;
        if (m.ended.get(url)) |at| if (now - at < rest_ms and !m.asked.load(.acquire)) return;
        // Room first, as once its task runs it can't be let go here.
        try m.links.ensureUnusedCapacity(m.gpa, 1);
        const l = try m.gpa.create(Link);
        errdefer m.gpa.destroy(l);
        l.* = .{ .manager = m, .url = try m.gpa.dupe(u8, url), .task = undefined };
        errdefer m.gpa.free(l.url);
        l.task = try m.io.concurrent(Link.run, .{l});
        m.links.appendAssumeCapacity(l);
    }

    /// Wakes every link to sync, as something changed.
    fn wakeLinks(m: *Manager) void {
        m.mutex.lockUncancelable(m.io);
        defer m.mutex.unlock(m.io);
        for (m.links.items) |l| l.wake.set(m.io);
    }

    /// Watches until it stops, a failure (a replica busy, say) starting
    /// the watch over a moment later, so no change goes unseen for good.
    fn run(m: *Manager) Io.Cancelable!void {
        priority.background();
        // Told as it changes, not each time the watch starts over.
        var failed: ?anyerror = null;
        while (!m.stopping.load(.acquire)) {
            m.watch() catch |err| switch (err) {
                error.Canceled => return error.Canceled,
                // Stopping: what failed was its being stopped.
                else => if (!m.stopping.load(.acquire)) {
                    const again = if (failed) |f| f == @as(anyerror, err) else false;
                    if (!again) std.log.warn("watching for changes: {t}", .{err});
                    failed = err;
                },
            };
            try m.io.sleep(.fromMilliseconds(poll_ms), .awake);
        }
    }

    /// Watches each library's replicas for changes, telling links and
    /// watchers, and looks for devices every `discover_ms` (or as asked).
    fn watch(m: *Manager) !void {
        var arena_state: std.heap.ArenaAllocator = .init(m.gpa);
        defer arena_state.deinit();
        const a = arena_state.allocator();
        const places = try m.store.places(a);
        const held = try a.alloc(Replica, places.len);
        var opened: usize = 0;
        defer for (held[0..opened]) |*r| r.close();
        const versions = try a.alloc([2]Seen, places.len);
        for (places, held, versions) |place, *r, *v| {
            r.* = try m.store.openAllIn(a, place);
            opened += 1;
            v.* = try seenOf(r, null);
        }
        var looked: ?i64 = null;
        while (!m.stopping.load(.acquire)) {
            var any = false;
            for (held, versions) |*r, *v| {
                const now = try seenOf(r, v.*);
                const library = now[0].changed != v[0].changed;
                const own = now[1].changed != v[1].changed;
                if (library) m.watchers.changed(m.io, r.membership.?.library, r, removed);
                if (own) m.watchers.changed(m.io, r.library, r, removed);
                if (library or own) any = true;
                v.* = now;
            }
            if (any) m.wakeLinks();
            const at = Io.Timestamp.now(m.io, .awake).toMilliseconds();
            if (m.stopping.load(.acquire)) return;
            if (m.look.isSet() or looked == null or at - looked.? >= discover_ms) {
                // Asked for at once: rested devices connected to too.
                m.asked.store(m.look.isSet(), .release);
                m.look.reset();
                looked = at;
                m.discover(held) catch |err| switch (err) {
                    error.Canceled => return error.Canceled,
                    // DNS-SD's own failure said by discovery, as it changes.
                    error.DnsSd => {},
                    else => std.log.warn("looking for devices to link with: {t}", .{err}),
                };
            }
            m.look.waitTimeout(m.io, .{ .duration = .{ .raw = .fromMilliseconds(poll_ms), .clock = .awake } }) catch |err| switch (err) {
                error.Timeout => {},
                error.Canceled => return error.Canceled,
            };
        }
    }

    /// Whether `device` was removed from `r`'s library; if that can't be
    /// read, taken as removed, told nothing.
    fn removed(r: *Replica, device: [32]u8) bool {
        const l = r.membership orelse r;
        return (l.revoked(device) catch return true) != null;
    }

    /// Links with each device found or added (but those known to link with
    /// this one instead), asking none what it holds: each link judges its
    /// device by the key its hello proves.
    fn discover(m: *Manager, held: []Replica) !void {
        var arena_state: std.heap.ArenaAllocator = .init(m.gpa);
        defer arena_state.deinit();
        const a = arena_state.allocator();
        var urls: std.ArrayList([]const u8) = .empty;
        for (try discover_.browse(m.io, a, m.advertised, 2000, try sync_.knownIn(a, held))) |s| {
            if (s.host.len == 0 or sync_.isOwn(s.name, m.instance)) continue;
            try urls.append(a, sync_.foundUrl(a, s) catch continue);
        }
        for (held) |*r| try urls.appendSlice(a, try sync_.addedAddresses(r, a));
        for (urls.items) |url| {
            if (m.stopping.load(.acquire)) return;
            try m.link(url);
        }
    }
};

/// Whether key `a` is lower than `b`, as bytes.
fn lower(a: [32]u8, b: [32]u8) bool {
    return std.mem.order(u8, &a, &b) == .lt;
}

/// What a replica's watch last saw of it: its data version (which moves
/// with any commit, a write winning nothing too) and its winners' last
/// change's number (which moves only as one changes).
const Seen = struct { data: i64, changed: i64 };

/// What's seen now of a collection's membership and of it, reading the
/// changes' numbering only where the data version moved since `last`.
fn seenOf(r: *Replica, last: ?[2]Seen) ![2]Seen {
    const library = r.membership orelse r;
    return .{ try seenIn(library, if (last) |l| l[0] else null), try seenIn(r, if (last) |l| l[1] else null) };
}

fn seenIn(r: *Replica, last: ?Seen) !Seen {
    const data = try r.db.scalar("PRAGMA data_version");
    if (last) |l| if (l.data == data) return l;
    return .{ .data = data, .changed = try r.db.scalar("SELECT coalesce(max(version), 0) FROM changes") };
}

/// A link with one device, on a task of its own: made, synced, kept open
/// while it answers, made again when it drops.
pub const Link = struct {
    manager: *Manager,
    url: []u8,
    /// Set as either side changes something, to sync.
    wake: Io.Event = .unset,
    /// Set as a device reaches this one (`Manager.retryNow`), so a link
    /// waiting to be made again is made at once, its waiting started over.
    retry: Io.Event = .unset,
    /// Its device removed, or not one to link with: let go.
    done: std.atomic.Value(bool) = .init(false),
    /// Whether this making of it synced, so a failure after is a drop.
    synced: bool = false,
    task: Io.Future(Io.Cancelable!void),

    fn stop(l: *Link) void {
        const m = l.manager;
        l.task.cancel(m.io) catch {};
        m.gpa.free(l.url);
        m.gpa.destroy(l);
    }

    const End = enum { stop, again };

    fn run(l: *Link) Io.Cancelable!void {
        priority.background();
        const io = l.manager.io;
        var backoff: i64 = 1000;
        // Told once, not each time it's tried: the last failure, until
        // another or the link's being made.
        var failed: ?anyerror = null;
        while (!l.manager.stopping.load(.acquire)) {
            const began = Io.Timestamp.now(io, .awake).toMilliseconds();
            l.synced = false;
            const end = l.once() catch |err| switch (err) {
                error.Canceled => return error.Canceled,
                else => blk: {
                    if (l.synced) failed = null;
                    const again = if (failed) |f| f == @as(anyerror, err) else false;
                    if (!again) std.log.debug("link with {s}: {t}{s}", .{ l.url, err, if (l.synced) ", dropped" else "" });
                    failed = err;
                    break :blk End.again;
                },
            };
            if (end == .stop) {
                l.done.store(true, .release);
                return;
            }
            // Once it held a while, a drop starts the waiting over.
            if (l.manager.stopping.load(.acquire)) return;
            if (Io.Timestamp.now(io, .awake).toMilliseconds() - began > max_backoff_ms) backoff = 1000;
            l.retry.waitTimeout(io, .{ .duration = .{ .raw = .fromMilliseconds(backoff), .clock = .awake } }) catch |err| switch (err) {
                error.Timeout => {
                    backoff = @min(backoff * 2, max_backoff_ms);
                    continue;
                },
                error.Canceled => return error.Canceled,
            };
            l.retry.reset();
            backoff = 1000;
        }
    }

    /// Makes the link, syncs, and keeps it until it drops.
    fn once(l: *Link) !End {
        const m = l.manager;
        const io = m.io;
        const buffers = try m.gpa.alloc(u8, 2 * 64 * 1024);
        defer m.gpa.free(buffers);
        var opening: sync_.Opening = undefined;
        var s = try opening.open(io, m.store.strings, l.url, session.hello_ms, buffers[0 .. 64 * 1024], buffers[64 * 1024 ..]);
        defer opening.close(io);
        const connection = opening.stream;
        // This device itself (another process of it), or one that links
        // with this one instead: rested, as a link that ended.
        if (!lower(m.device, s.device)) return .stop;
        // Told of changes to what it pulls, as it reads every message.
        {
            var buf: [256]u8 = undefined;
            var fixed = std.heap.FixedBufferAllocator.init(&buf);
            try s.send(fixed.allocator(), .watch, &.{});
        }
        var inbox: session.Inbox = undefined;
        inbox.init(m.gpa);
        defer inbox.deinit(io);
        s.inbox = &inbox;
        var reading = try io.concurrent(read, .{ l, &s, &inbox });
        defer {
            // Shut down first, so its blocked read returns, as a
            // cancelation alone doesn't interrupt one on tvOS.
            const was = io.swapCancelProtection(.blocked);
            @import("connecting.zig").shutDown(io, connection);
            _ = io.swapCancelProtection(was);
            reading.cancel(io) catch {};
        }
        while (!m.stopping.load(.acquire)) {
            l.wake.reset();
            if (try l.syncAll(&s)) |end| return end;
            if (!l.synced) std.log.debug("link with {s}: made", .{l.url});
            l.synced = true;
            // Until either side changes something, pinging meanwhile.
            while (true) {
                l.wake.waitTimeout(io, .{ .duration = .{ .raw = .fromMilliseconds(ping_ms), .clock = .awake } }) catch |err| switch (err) {
                    error.Timeout => {
                        var buf: [256]u8 = undefined;
                        var fixed = std.heap.FixedBufferAllocator.init(&buf);
                        try s.send(fixed.allocator(), .ping, &.{});
                        switch (try s.answer(io, fixed.allocator(), pong_ms, .pong)) {
                            .given => {},
                            .refused => return error.Refused,
                        }
                        continue;
                    },
                    error.Canceled => return error.Canceled,
                };
                break;
            }
        }
        return .stop;
    }

    /// Syncs every library the device shares in `s`; `stop` if it shares
    /// none (or was removed from all), or this device was removed.
    fn syncAll(l: *Link, s: *session.Session) !?End {
        const m = l.manager;
        var arena_state: std.heap.ArenaAllocator = .init(m.gpa);
        defer arena_state.deinit();
        const a = arena_state.allocator();
        var any = false;
        for (try m.store.places(a)) |place| {
            var r = try m.store.openAllIn(a, place);
            defer r.close();
            // Only a device this library certifies, not removed: no other
            // is told which libraries this device is in.
            const library = r.membership orelse &r;
            if (try library.certifiedPerson(s.device, &.{}) == null) continue;
            if (try library.revoked(s.device) != null) continue;
            const now: u64 = @intCast(Io.Timestamp.now(m.io, .real).toMilliseconds());
            _ = sync_.exchangeIn(m.io, a, s, &r, now) catch |err| switch (err) {
                error.UnknownLibrary => continue,
                error.Removed => {
                    if (m.on_removed) |o| o.function(o.context, r.certLibrary());
                    return .stop;
                },
                else => return err,
            };
            any = true;
        }
        return if (any) null else .stop;
    }

    /// Reads the session: changes the other device tells of wake the link;
    /// the rest are answers.
    fn read(l: *Link, s: *session.Session, inbox: *session.Inbox) Io.Cancelable!void {
        priority.background();
        const io = l.manager.io;
        defer inbox.close(io);
        var arena_state: std.heap.ArenaAllocator = .init(l.manager.gpa);
        defer arena_state.deinit();
        while (true) {
            _ = arena_state.reset(.retain_capacity);
            const m = s.receiveWithin(io, arena_state.allocator(), 10 * 60 * 1000) catch |err| switch (err) {
                error.Canceled => return error.Canceled,
                else => return,
            };
            if (m.kind == .changed) {
                l.wake.set(io);
                continue;
            }
            inbox.put(io, m) catch return;
        }
    }
};
