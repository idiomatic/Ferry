//! Ferry's API: a collection (see api.zig), the app's part of one
//! library: its data, this device's own, syncing, and
//! this person's progress and lists.

const std = @import("std");
const api = @import("api.zig");
const common = @import("common.zig");
const Error = api.Error;
const limits = api.limits;
const Field = api.Field;
const FieldCount = api.FieldCount;
const Entry = api.Entry;
const Scan = api.Scan;
const Page = api.Page;
const Write = api.Write;
const Changes = api.Changes;
const CollectionStatus = api.CollectionStatus;
const Synced = api.Synced;
const Phase = api.Phase;
const Steps = api.Steps;
const DeviceProgress = api.DeviceProgress;
const Progress = api.Progress;
const Mode = api.Mode;
const List = api.List;
const replica_ = common.replica_;
const reads_ = common.reads_;
const names_ = common.names_;
const progress_ = common.progress_;
const wrap = common.wrap;
const lists_ = common.lists_;
const sync_ = common.sync_;
const keys_ = common.keys_;
const progress_field = common.progress_field;
const isProgress = common.isProgress;
const changesOf = common.changesOf;
const hex = common.hex;
const writerOf = common.writerOf;
const countsOf = common.countsOf;
const fieldsOf = common.fieldsOf;
const scanOf = common.scanOf;
const pageOf = common.pageOf;
const Suite = @import("suite.zig").Suite;
const carry_ = @import("../library/carry.zig");

pub const Collection = struct {
    suite: *Suite,
    library: []const u8,
    /// Its library's place in the store.
    place: []const u8,
    /// What it keeps while open: its library's ID, its replica's path.
    arena: std.heap.ArenaAllocator,
    /// Its library's membership, which `replica` takes its members from.
    membership: replica_.Replica,
    replica: replica_.Replica,
    /// The devices the last sync found, for `syncRecent`, in `recent_arena`,
    /// behind `recent_mutex`, as syncs run on threads of their own.
    recent: []const []const u8 = &.{},
    recent_arena: ?std.heap.ArenaAllocator = null,
    recent_mutex: std.Io.Mutex = .init,
    /// How far a sync running has come (`steps`): its phase (0 for none,
    /// else `Phase`'s value and 1), and its devices.
    phase: std.atomic.Value(u8) = .init(0),
    count: progress_.Count = .{},

    // Opening

    /// The app's collection of `library`, joined or created as needed.
    pub fn open(suite: *Suite, library: []const u8) Error!*Collection {
        const self = try suite.gpa.create(Collection);
        errdefer suite.gpa.destroy(self);
        self.* = .{ .suite = suite, .library = undefined, .place = undefined, .arena = .init(suite.gpa), .membership = undefined, .replica = undefined };
        errdefer self.arena.deinit();
        const a = self.arena.allocator();
        self.place = try suite.placeOf(a, library);
        self.library = try a.dupe(u8, library);
        self.membership = suite.store.openMembershipIn(a, self.place) catch |e| return wrap(e);
        errdefer self.membership.close();
        self.replica = suite.store.openCollectionIn(a, self.place, &self.membership) catch |e| return wrap(e);
        _ = suite.open_collections.fetchAdd(1, .acq_rel);
        return self;
    }

    pub fn close(self: *Collection) void {
        const gpa = self.suite.gpa;
        if (self.recent_arena) |*a| a.deinit();
        _ = self.suite.open_collections.fetchSub(1, .acq_rel);
        self.replica.close();
        self.membership.close();
        self.arena.deinit();
        gpa.destroy(self);
    }

    pub fn status(self: *Collection, arena: std.mem.Allocator) Error!CollectionStatus {
        const others = names_.otherDevices(&self.replica, arena) catch |e| return wrap(e);
        return .{
            .person = try hex(arena, self.suite.store.person() catch |e| return wrap(e)),
            .device = try hex(arena, self.suite.store.device() catch |e| return wrap(e)),
            .library = self.library,
            .creator = try hex(arena, self.replica.genesis),
            .others = @intCast(others.len),
        };
    }

    /// A digest of everything the collection holds, as it's won: two
    /// devices synced alike hold the same.
    pub fn digest(self: *Collection, arena: std.mem.Allocator) Error![]const u8 {
        return hex(arena, self.replica.digest() catch |e| return wrap(e));
    }

    // Devices added by address, as found nowhere nearby (over a VPN, on
    // another network), kept on this device alone.

    /// Adds the device at `url` (`http://host:port`); its base URL, as kept.
    pub fn addDeviceAddress(self: *Collection, arena: std.mem.Allocator, url: []const u8) Error![]const u8 {
        return sync_.addAddress(&self.replica, arena, url) catch |e| wrap(e);
    }

    /// Forgets the device at `url`; its base URL, as it was kept.
    pub fn forgetDeviceAddress(self: *Collection, arena: std.mem.Allocator, url: []const u8) Error![]const u8 {
        return sync_.forgetAddress(&self.replica, arena, url) catch |e| wrap(e);
    }

    pub fn deviceAddresses(self: *Collection, arena: std.mem.Allocator) Error![]const []const u8 {
        return sync_.addedAddresses(&self.replica, arena) catch |e| wrap(e);
    }

    /// Any thread: how far the long operation running has come.
    pub fn steps(self: *Collection) Steps {
        const phase = self.phase.load(.monotonic);
        if (phase == 0) return .{ .phase = null, .done = 0, .total = 0 };
        return .{ .phase = @fromBackingInt(@intCast(phase - 1)), .done = self.count.done.load(.monotonic), .total = self.count.total.load(.monotonic) };
    }

    // Data inline: a content type's small values, one field of a key at a time,
    // under its content types' prefixes, values its own bytes (`limits`). The
    // private ones are this person's, on this device's private stream: their
    // keys are relative (`s/hal/03-daisy`, under the content type's prefixes as
    // any key), Ferry storing them under `private/<person>/` itself, so no
    // app builds a person's prefix; what they return is relative too.

    pub fn setField(self: *Collection, key: []const u8, field: []const u8, value: []const u8) Error!void {
        try self.writeFields(&.{.{ .key = key, .field = field, .value = value }});
    }

    pub fn clearField(self: *Collection, key: []const u8, field: []const u8) Error!void {
        try self.writeFields(&.{.{ .key = key, .field = field, .value = null }});
    }

    /// Writes many fields as one signed batch, waiting on the writer once: all
    /// or none, here and on every device, which takes a batch whole. At most a
    /// batch's worth (`limits.batch_writes`, `limits.batch`), else `TooLarge`;
    /// an import larger calls again, each call atomic, not the whole.
    pub fn writeFields(self: *Collection, writes: []const Write) Error!void {
        try self.checkBatch(writes);
        const r = &self.replica;
        const wall_ms = self.now();
        r.begin() catch |e| return wrap(e);
        errdefer r.rollback();
        for (writes) |w| r.write(wall_ms, w.key, w.field, w.value orelse "") catch |e| return wrap(e);
        r.commit() catch |e| return wrap(e);
    }

    /// A key's fields, as they've won.
    pub fn getFields(self: *Collection, arena: std.mem.Allocator, key: []const u8) Error![]const Field {
        return fieldsOf(arena, reads_.Reads.of(&self.replica).getFields(arena, key) catch |e| return wrap(e));
    }

    /// Keys under `prefix`, after `after` if given, at most `limit`.
    pub fn keys(self: *Collection, arena: std.mem.Allocator, prefix: []const u8, after: ?[]const u8, limit: u32) Error!Page {
        return pageOf(arena, try self.scan(arena, prefix, &.{}, after, limit));
    }

    /// A page of keys changed since data version `since` (0 for all), private
    /// ones among them, after `after` if given, at most `limit`: poll it, and
    /// reload what changed. A key changed while paging comes again next poll.
    pub fn changes(self: *Collection, arena: std.mem.Allocator, since: i64, after: ?[]const u8, limit: u32) Error!Changes {
        return changesOf(&self.replica, arena, self.suite.app, since, after, limit) catch |e| wrap(e);
    }

    pub fn setPrivateField(self: *Collection, key: []const u8, field: []const u8, value: []const u8) Error!void {
        try self.writePrivateFields(&.{.{ .key = key, .field = field, .value = value }});
    }

    pub fn clearPrivateField(self: *Collection, key: []const u8, field: []const u8) Error!void {
        try self.writePrivateFields(&.{.{ .key = key, .field = field, .value = null }});
    }

    pub fn writePrivateFields(self: *Collection, writes: []const Write) Error!void {
        try self.checkBatch(writes);
        const r = &self.replica;
        const wall_ms = self.now();
        var arena_state: std.heap.ArenaAllocator = .init(self.suite.gpa);
        defer arena_state.deinit();
        const a = arena_state.allocator();
        r.begin() catch |e| return wrap(e);
        errdefer r.rollback();
        for (writes) |w| {
            const full = keys_.privateKey(a, r.personId(), w.key) catch |e| return wrap(e);
            r.writePrivate(wall_ms, full, &.{.{ w.field, w.value orelse "" }}) catch |e| return wrap(e);
        }
        r.commit() catch |e| return wrap(e);
    }

    pub fn getPrivateFields(self: *Collection, arena: std.mem.Allocator, key: []const u8) Error![]const Field {
        return fieldsOf(arena, reads_.Reads.of(&self.replica).getPrivateFields(arena, key) catch |e| return wrap(e));
    }

    pub fn privateKeys(self: *Collection, arena: std.mem.Allocator, prefix: []const u8, after: ?[]const u8, limit: u32) Error!Page {
        return pageOf(arena, try self.scanPrivate(arena, prefix, &.{}, after, limit));
    }

    /// Keys under `prefix` with their fields, after `after` if given, at most
    /// `limit`: a collection read in one pass, not a call per key. With
    /// `fields`, only fields beginning one of them (`held:`, `art`), and only
    /// keys with one; empty, all. Ferry's own fields on a content type's
    /// keys (its copies' `held:<source>`) come as any.
    pub fn scan(self: *Collection, arena: std.mem.Allocator, prefix: []const u8, fields: []const []const u8, after: ?[]const u8, limit: u32) Error!Scan {
        return scanOf(arena, reads_.Reads.of(&self.replica).scan(arena, prefix, fields, after, limit) catch |e| return wrap(e));
    }

    pub fn scanPrivate(self: *Collection, arena: std.mem.Allocator, prefix: []const u8, fields: []const []const u8, after: ?[]const u8, limit: u32) Error!Scan {
        return scanOf(arena, reads_.Reads.of(&self.replica).scanPrivate(arena, prefix, fields, after, limit) catch |e| return wrap(e));
    }

    /// Every key under `prefix` with its fields beginning any of `fields`
    /// (all, if none), as they've won, cleared ones left out: a scan in
    /// one page.
    pub fn scanAll(self: *Collection, arena: std.mem.Allocator, prefix: []const u8, fields: []const []const u8) Error![]const Entry {
        return (try self.scan(arena, prefix, fields, null, std.math.maxInt(u32))).entries;
    }

    /// As `scanAll`, this person's private keys, relative to theirs.
    pub fn scanAllPrivate(self: *Collection, arena: std.mem.Allocator, prefix: []const u8, fields: []const []const u8) Error![]const Entry {
        return (try self.scanPrivate(arena, prefix, fields, null, std.math.maxInt(u32))).entries;
    }

    /// Writes `writes` in order, as batches within `limits` (`writeFields`
    /// takes one), each arriving whole at other devices, but not all
    /// together: what a crawl writes, say.
    pub fn writeAll(self: *Collection, writes: []const Write) Error!void {
        var start: usize = 0;
        while (start < writes.len) {
            var stop = start;
            var bytes: usize = 0;
            while (stop < writes.len and stop - start < limits.batch_writes) : (stop += 1) {
                const w = writes[stop];
                const size = w.key.len + w.field.len + (if (w.value) |v| v.len else 0);
                if (stop > start and bytes + size > limits.batch) break;
                bytes += size;
            }
            try self.writeFields(writes[start..stop]);
            start = stop;
        }
    }

    // This device's own: values never synced, under keys of the app's choosing
    // (downloads' state, a listing kept for the next crawl), each at most a
    // value's limit.

    pub fn setLocal(self: *Collection, key: []const u8, value: []const u8) Error!void {
        if (key.len > limits.key or value.len > limits.value) return error.TooLarge;
        reads_.Reads.of(&self.replica).setLocal(key, value) catch |e| return wrap(e);
    }

    /// `key`'s local value, or `NoSuchKey`.
    pub fn getLocal(self: *Collection, arena: std.mem.Allocator, key: []const u8) Error![]const u8 {
        return (reads_.Reads.of(&self.replica).getLocal(arena, key) catch |e| return wrap(e)) orelse error.NoSuchKey;
    }

    pub fn removeLocal(self: *Collection, key: []const u8) Error!void {
        reads_.Reads.of(&self.replica).removeLocal(key) catch |e| return wrap(e);
    }

    /// Local keys under `prefix`, after `after` if given, at most `limit`.
    pub fn localKeys(self: *Collection, arena: std.mem.Allocator, prefix: []const u8, after: ?[]const u8, limit: u32) Error!Page {
        const p = reads_.Reads.of(&self.replica).localKeys(arena, prefix, after, limit) catch |e| return wrap(e);
        return .{ .keys = p.keys, .next = p.next };
    }

    /// The device that wrote `key`'s `field` as it's won (its ID in hex);
    /// `NoSuchKey` if none's held.
    pub fn writer(self: *Collection, arena: std.mem.Allocator, key: []const u8, field: []const u8) Error![]const u8 {
        return writerOf(&self.replica, arena, key, field);
    }

    /// The person whose device wrote `key`'s `field` as it's won, by that
    /// device's certificate here, never by what the value says (their ID in
    /// hex); `NoSuchKey` if none's held, or its writer is certified by none.
    pub fn author(self: *Collection, arena: std.mem.Allocator, key: []const u8, field: []const u8) Error![]const u8 {
        const by = (reads_.Reads.of(&self.replica).writer(key, field) catch |e| return wrap(e)) orelse return error.NoSuchKey;
        const person = (self.replica.certifiedPerson(by, &.{}) catch |e| return wrap(e)) orelse return error.NoSuchKey;
        return common.hex(arena, person);
    }

    /// How many keys hold each field (not empty) beginning `prefix` (as
    /// `held:`, a source's copies), by name, in order.
    pub fn countFields(self: *Collection, arena: std.mem.Allocator, prefix: []const u8) Error![]const FieldCount {
        return countsOf(&self.replica, arena, prefix);
    }

    /// A number that changes as another connection (a sync, a long
    /// operation's, another app's) commits to the collection, so an app
    /// knows to read again; cheap enough to poll.
    pub fn dataVersion(self: *Collection) Error!i64 {
        return self.replica.db.scalar("PRAGMA data_version") catch |e| wrap(e);
    }

    /// As `dataVersion`, of its library's membership (its members, their
    /// devices, and their names), which another connection's commits (a
    /// sync's, a name written through the suite) change; cheap enough to
    /// poll.
    pub fn membershipVersion(self: *Collection) Error!i64 {
        return self.membership.db.scalar("PRAGMA data_version") catch |e| wrap(e);
    }

    pub fn now(self: *Collection) u64 {
        return @intCast(std.Io.Timestamp.now(self.suite.io, .real).toMilliseconds());
    }

    /// Refuses a batch of writes outside the app's content types' prefixes
    /// (`OutsideTypes`), or over a limit (`TooLarge`).
    fn checkBatch(self: *Collection, writes: []const Write) Error!void {
        if (writes.len == 0) return;
        if (writes.len > limits.batch_writes) return error.TooLarge;
        var bytes: usize = 0;
        for (writes) |w| {
            const value = w.value orelse "";
            if (w.key.len > limits.key or w.field.len > limits.field or value.len > limits.value) return error.TooLarge;
            bytes += w.key.len + w.field.len + value.len;
            if (!self.inTypes(w.key)) return error.OutsideTypes;
        }
        if (bytes > limits.batch) return error.TooLarge;
    }

    pub fn inTypes(self: *Collection, key: []const u8) bool {
        for (self.suite.app.types) |t| for (t.prefixes) |p| if (std.mem.startsWith(u8, key, p)) return true;
        return false;
    }

    /// A reader of this collection: the same, on connections of its own,
    /// its writes refused (`ReadOnly`), for reading off the thread that uses
    /// this one, by one thread at a time (open one per thread), never
    /// waiting on a writer. Each call reads one consistent state; pages of
    /// one scan may span commits, so a view built from them follows
    /// `changes` to catch up. `close` it.
    pub fn openReader(self: *Collection) Error!*Collection {
        const reader = try Collection.open(self.suite, self.library);
        reader.replica.read_only = true;
        reader.membership.read_only = true;
        return reader;
    }

    // Syncing, long: any thread, beside the collection's, each on
    // connections of its own.

    /// Syncs with every device found on the suite's advertised service type.
    pub fn sync(self: *Collection, arena: std.mem.Allocator) Error![]const Synced {
        var own: Connection = undefined;
        try self.connect(arena, &own);
        defer own.close();
        self.begin();
        defer self.end();
        const name = self.suite.store.serviceName(arena) catch |e| return wrap(e);
        const devices = sync_.everyDeviceOn(self.suite.io, arena, &own.replica, name, try arena.dupeSentinel(u8, self.suite.advertised, 0)) catch |e| return wrap(e);
        try self.remember(devices.urls);
        return self.syncAll(arena, &own, devices);
    }

    pub fn syncWith(self: *Collection, arena: std.mem.Allocator, url: []const u8) Error!Synced {
        var own: Connection = undefined;
        try self.connect(arena, &own);
        defer own.close();
        self.begin();
        defer self.end();
        const synced = try self.syncAll(arena, &own, sync_.oneDevice(arena, url) catch |e| return wrap(e));
        return synced[0];
    }

    /// As `sync`, with the devices the last one found, without looking.
    pub fn syncRecent(self: *Collection, arena: std.mem.Allocator) Error![]const Synced {
        const recent = try self.recentCopy(arena);
        if (recent.len == 0) return self.sync(arena);
        var own: Connection = undefined;
        try self.connect(arena, &own);
        defer own.close();
        self.begin();
        defer self.end();
        return self.syncAll(arena, &own, .{ .urls = recent, .names = .empty });
    }

    /// A sync's own connections: its library's membership, and its
    /// collection of it.
    const Connection = struct {
        membership: replica_.Replica,
        replica: replica_.Replica,

        fn close(c: *Connection) void {
            c.replica.close();
            c.membership.close();
        }
    };

    /// Opens `c` in place, as its collection's replica points at its
    /// membership.
    fn connect(self: *Collection, arena: std.mem.Allocator, c: *Connection) Error!void {
        c.membership = self.suite.store.openMembershipIn(arena, self.place) catch |e| return wrap(e);
        errdefer c.membership.close();
        c.replica = self.suite.store.openCollectionIn(arena, self.place, &c.membership) catch |e| return wrap(e);
    }

    fn begin(self: *Collection) void {
        self.count.start(0);
        self.phase.store(@as(u8, @backingInt(Phase.syncing)) + 1, .monotonic);
    }

    fn end(self: *Collection) void {
        self.phase.store(0, .monotonic);
    }

    /// Keeps the devices a sync found, for `syncRecent`.
    fn remember(self: *Collection, urls: []const []const u8) !void {
        self.recent_mutex.lockUncancelable(self.suite.io);
        defer self.recent_mutex.unlock(self.suite.io);
        if (self.recent_arena) |*a| a.deinit();
        self.recent_arena = .init(self.suite.gpa);
        const a = self.recent_arena.?.allocator();
        const kept = try a.alloc([]const u8, urls.len);
        for (urls, kept) |u, *k| k.* = try a.dupe(u8, u);
        self.recent = kept;
    }

    fn recentCopy(self: *Collection, arena: std.mem.Allocator) ![]const []const u8 {
        self.recent_mutex.lockUncancelable(self.suite.io);
        defer self.recent_mutex.unlock(self.suite.io);
        const out = try arena.alloc([]const u8, self.recent.len);
        for (self.recent, out) |u, *o| o.* = try arena.dupe(u8, u);
        return out;
    }

    /// Syncs with each of `devices` in turn, until one says this device was
    /// removed.
    fn syncAll(self: *Collection, arena: std.mem.Allocator, own: *Connection, devices: sync_.Devices) Error![]const Synced {
        const each = sync_.exchangeEach(self.suite.io, arena, &own.replica, devices.urls, .{ .count = &self.count }) catch |e| return wrap(e);
        const out = try arena.alloc(Synced, each.len);
        // Each device by its name in the library, for the key that
        // answered, not as anyone at its address may have advertised it;
        // as advertised only if it's unnamed, or it didn't answer.
        const named = names_.names(&own.replica, arena) catch |e| return wrap(e);
        for (each, out) |x, *o| {
            o.* = .{ .url = x.url, .name = devices.names.get(x.url), .new = 0, .sent = 0, .failure = null, .ms = x.ms };
            if (x.result) |done| {
                o.new = done.stats.won;
                o.sent = done.sent;
                const st = done.stats;
                o.counts = .{ .received = st.sent, .won = st.won, .lost = st.lost, .known = st.known, .rejected = st.rejected, .refused = st.refused, .batches = st.batches, .bytes = st.wire_bytes };
                if (names_.nameOf(named, &std.fmt.bytesToHex(done.device, .lower))) |n| o.name = n;
            } else |e| {
                o.failure = wrap(e);
                if (e == error.Removed) self.suite.noteRemoved(self.library);
            }
        }
        self.suite.recordDescription();
        var reached = false;
        for (out) |o| reached = reached or o.failure == null;
        self.carryIfDue(&own.replica, &own.membership, reached);
        return out;
    }

    /// Carries what was set aside (`Suite.carry`) once it's due: as the
    /// device that created the library, at once (as it creates it, else
    /// after its next sync); as one that joined, once a sync has reached
    /// another of the library's devices, so it knows what the library holds
    /// already. A failure is logged, and tried again after the next sync.
    pub fn carryIfDue(self: *Collection, replica: *replica_.Replica, membership: *replica_.Replica, reached: bool) void {
        const given = self.suite.carry orelse return;
        self.carryNow(replica, membership, given, reached) catch |e| std.log.warn("carrying what was set aside: {t}", .{e});
    }

    fn carryNow(self: *Collection, replica: *replica_.Replica, membership: *replica_.Replica, given: api.Carry, reached: bool) !void {
        const suite = self.suite;
        var arena_state: std.heap.ArenaAllocator = .init(suite.gpa);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        if (!try suite.store.carryPending(arena)) return;
        const shared = try suite.store.carriesShared(arena);
        if (!shared and !reached) return;
        try suite.carry_mutex.lock(suite.io);
        defer suite.carry_mutex.unlock(suite.io);
        if (!try suite.store.carryPending(arena)) return;
        self.phase.store(@as(u8, @backingInt(Phase.carrying)) + 1, .monotonic);
        var previous_app = suite.app;
        previous_app.suite.name = given.previous_suite;
        const previous_strings = try @import("../app/strings.zig").of(arena, previous_app);
        const carried = try carry_.carry(suite.gpa, suite.io, replica, membership, .{
            .previous = (try suite.store.previous(arena)).?,
            .previous_strings = &previous_strings,
            .shared = if (shared) given.shared else null,
            .wall_ms = self.now(),
        });
        try suite.store.setCarried(arena, self.library);
        std.log.info("carried what was set aside: {d} of this person's, {d} of the library's, {d} names; {d} held already", .{ carried.own, carried.shared, carried.names, carried.skipped });
    }

    // This person's progress and lists.

    /// Sets this person's place in `key`, progress being its content
    /// type's own bytes, carried unread.
    pub fn setProgress(self: *Collection, key: []const u8, place: []const u8) Error!void {
        // This person's, and this device's last, beside each other.
        var field: [progress_field.len + 1 + 64]u8 = undefined;
        const mine = std.fmt.bufPrint(&field, "{s}:{s}", .{ progress_field, &std.fmt.bytesToHex(self.replica.device(), .lower) }) catch unreachable;
        try self.writePrivateFields(&.{
            .{ .key = key, .field = progress_field, .value = place },
            .{ .key = key, .field = mine, .value = place },
        });
    }

    /// Forgets this person's progress in `key`, as if never begun.
    pub fn clearProgress(self: *Collection, key: []const u8) Error!void {
        var arena_state: std.heap.ArenaAllocator = .init(self.suite.gpa);
        defer arena_state.deinit();
        const a = arena_state.allocator();
        var cleared: std.ArrayList(Write) = .empty;
        for (try self.getPrivateFields(a, key)) |f| if (isProgress(f.name)) try cleared.append(a, .{ .key = key, .field = f.name, .value = null });
        if (cleared.items.len > 0) try self.writePrivateFields(cleared.items);
    }

    pub fn progress(self: *Collection, arena: std.mem.Allocator, key: []const u8) Error!Progress {
        var out: Progress = .{ .place = null, .devices = &.{} };
        var devices: std.ArrayList(DeviceProgress) = .empty;
        for (try self.getPrivateFields(arena, key)) |f| {
            if (std.mem.eql(u8, f.name, progress_field)) {
                out.place = f.value;
                out.written_ms = f.written_ms;
            } //
            else if (isProgress(f.name)) try devices.append(arena, .{ .device = f.name[progress_field.len + 1 ..], .place = f.value });
        }
        out.devices = devices.items;
        return out;
    }

    /// This person's lists, then other members' shared ones, by name.
    pub fn lists(self: *Collection, arena: std.mem.Allocator) Error![]const List {
        const all = lists_.lists(&self.replica, arena, self.suite.app.first_list) catch |e| return wrap(e);
        const out = try arena.alloc(List, all.len);
        for (all, out) |l, *o| o.* = .{
            .id = l.id,
            .name = l.name,
            .owner = l.owner,
            .owner_name = if (l.ownerName.len > 0) l.ownerName else null,
            .mine = l.mine,
            .mode = switch (l.mode) {
                .private => .private,
                .shared => .shared,
                .collaborative => .collaborative,
            },
            .entries = l.entries,
        };
        return out;
    }

    /// A new list's ID.
    pub fn createList(self: *Collection, arena: std.mem.Allocator, name: []const u8) Error![]const u8 {
        return lists_.create(self.suite.io, &self.replica, arena, self.now(), name) catch |e| wrap(e);
    }

    pub fn renameList(self: *Collection, id: []const u8, name: []const u8) Error!void {
        var arena_state: std.heap.ArenaAllocator = .init(self.suite.gpa);
        defer arena_state.deinit();
        lists_.rename(&self.replica, arena_state.allocator(), self.now(), id, name) catch |e| return wrap(e);
    }

    pub fn removeList(self: *Collection, id: []const u8) Error!void {
        var arena_state: std.heap.ArenaAllocator = .init(self.suite.gpa);
        defer arena_state.deinit();
        lists_.remove(&self.replica, arena_state.allocator(), self.now(), id) catch |e| return wrap(e);
    }

    /// Puts an entry on one of this person's lists, or another member's
    /// collaborative one (`<owner>/<id>`), its value the app's, or takes it
    /// off (an empty value).
    pub fn setListEntry(self: *Collection, id: []const u8, key: []const u8, value: []const u8) Error!void {
        if (!self.inTypes(key)) return error.OutsideTypes;
        if (key.len > limits.key or value.len > limits.value) return error.TooLarge;
        var arena_state: std.heap.ArenaAllocator = .init(self.suite.gpa);
        defer arena_state.deinit();
        lists_.setEntry(&self.replica, arena_state.allocator(), self.now(), id, key, value) catch |e| return wrap(e);
    }

    /// Shares one of this person's lists with every member (to see, or to
    /// change its entries too), or makes it theirs alone again.
    pub fn setListMode(self: *Collection, id: []const u8, mode: Mode) Error!void {
        var arena_state: std.heap.ArenaAllocator = .init(self.suite.gpa);
        defer arena_state.deinit();
        const m: lists_.Mode = switch (mode) {
            .private => .private,
            .shared => .shared,
            .collaborative => .collaborative,
        };
        lists_.setMode(self.suite.io, &self.replica, arena_state.allocator(), self.now(), id, m) catch |e| return wrap(e);
    }
};
