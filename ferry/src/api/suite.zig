//! Ferry's API: a suite (see api.zig): identity, the device's libraries,
//! membership, pairing, the web's checks, and serving devices.

const std = @import("std");
const api = @import("api.zig");
const common = @import("common.zig");
const App = api.App;
const Error = api.Error;
const WebRequest = api.WebRequest;
const WebCheck = api.WebCheck;
const BrowserPairing = api.BrowserPairing;
const BrowserState = api.BrowserState;
const SuiteStatus = api.SuiteStatus;
const LibraryInfo = api.LibraryInfo;
const Member = api.Member;
const Form = api.Form;
const Description = api.Description;
const shownName = api.shownName;
const Device = api.Device;
const Relation = api.Relation;
const Nearby = api.Nearby;
const PairState = api.PairState;
const Browser = api.Browser;
const Paired = api.Paired;
const store_ = common.store_;
const replica_ = common.replica_;
const strings_ = common.strings_;
const discover_ = @import("../net/discover.zig");
const libraries_ = @import("../net/libraries.zig");
const links_ = @import("../net/links.zig");
const names_ = common.names_;
const id_ = common.id_;
const wrap = common.wrap;
const dupeApp = common.dupeApp;
const sync_ = common.sync_;
const Invited = common.Invited;
const Pairing = common.Pairing;
const keyArg = common.keyArg;
const keys_ = common.keys_;
const common_dir_ = common.common_dir_;
const browsers_ = common.browsers_;
const web_ = common.web_;
const Serving = common.Serving;
const hex = common.hex;

pub const Suite = struct {
    gpa: std.mem.Allocator,
    io: std.Io,
    app: App,
    /// The app's strings, its own copies, which the store and replicas hold.
    strings: strings_.Strings,
    /// What the suite keeps while open: its data directory's path, its
    /// strings.
    arena: std.heap.ArenaAllocator,
    store: store_.Store,
    /// The service type it advertises and browses for.
    advertised: []const u8,
    /// The suite's common directory, where its apps on this device keep
    /// their libraries' membership in common; none on Apple platforms unless given.
    common_dir: ?[]const u8 = null,
    /// Where the suite's identity is: `<common>/identity`, else the app's
    /// data directory.
    identity_dir: ?[]const u8 = null,
    /// The `Io` it was opened with, if it owns it (a C caller's), to free as
    /// it closes.
    owned_io: ?*std.Io.Threaded = null,
    /// While it serves: its server, and what it answers.
    serving: ?*Serving = null,
    /// Browsers paired, and pairing, over its apps' front-ends.
    web_browsers: browsers_.Browsers = undefined,
    /// While it offers to pair.
    pairing: ?*Pairing = null,
    /// What the last `invitations` found, for `acceptInvitation`, in
    /// `invited_arena`.
    invited: std.ArrayList(Invited) = .empty,
    invited_arena: std.heap.ArenaAllocator,
    /// This device as its platform describes it (`describe`), in its own
    /// arena, with whether it's been applied since the suite opened (after
    /// the first sync, as a device whose replica was lost learns its own
    /// writes back before it writes again).
    description: ?Description = null,
    description_arena: ?std.heap.ArenaAllocator = null,
    described: std.atomic.Value(bool) = .init(false),
    description_lock: std.Io.Mutex = .init,
    /// Whether it advertises itself (serving), as any thread may ask, for
    /// its Bonjour host to be resolved only while there is one.
    advertising: std.atomic.Value(bool) = .init(false),
    /// Collections open, which leaving waits on.
    open_collections: std.atomic.Value(u32) = .init(0),
    /// The libraries a sync found this device removed from (another
    /// device's signed refusal, which nothing stores), since it opened:
    /// leaving one only forgets it, as no device would take its removal.
    removed_from: std.ArrayList([32]u8) = .empty,
    removed_mutex: std.Io.Mutex = .init,

    // Opening

    /// Opens the app's data directory (else its default) and the suite's
    /// common one (else its default), for `app`, refusing an app `App.check`
    /// refuses, and takes in the membership batches the suite's other apps
    /// have left there; it may hold no library yet. `advertised` overrides the
    /// service type it advertises and browses for (a test's, kept apart),
    /// `_ferry._tcp`, never the app's, which its collections' IDs derive
    /// from; null for `_ferry._tcp`.
    pub fn open(gpa: std.mem.Allocator, io: std.Io, app: App, data_dir: ?[]const u8, common_dir: ?[]const u8, advertised: ?[]const u8) Error!*Suite {
        try app.check();
        if (advertised) |t| if (!@import("../app/service.zig").valid(t)) return error.ServiceType;
        const self = try gpa.create(Suite);
        errdefer gpa.destroy(self);
        // Connecting as Ferry does, around Zig 0.17.1's panic on an
        // interrupted connect in Debug builds (net/connecting.zig).
        self.* = .{ .gpa = gpa, .io = @import("../net/connecting.zig").of(io), .app = app, .strings = undefined, .arena = .init(gpa), .invited_arena = .init(gpa), .store = undefined, .advertised = undefined };
        errdefer self.arena.deinit();
        errdefer self.invited_arena.deinit();
        const a = self.arena.allocator();
        self.app = try dupeApp(a, app);
        self.strings = try strings_.of(a, self.app);
        // Else as its environment names a mock library's, else every app's.
        self.advertised = try a.dupe(u8, advertised orelse discover_.serviceType(a, &self.strings) catch |e| return wrap(e));
        const named = data_dir orelse if (std.c.getenv(try strings_.environment(a, &self.strings, "DATA"))) |d| std.mem.span(d) else null;
        const dir = if (named) |d| try a.dupe(u8, d) else blk: {
            const home = std.c.getenv("HOME") orelse return error.InvalidArgument;
            const xdg = std.c.getenv("XDG_DATA_HOME");
            break :blk store_.defaultDataDir(a, &self.strings, std.mem.span(home), if (xdg) |x| std.mem.span(x) else null) catch |e| return wrap(e);
        };
        // The default common directory goes with the default data directory
        // alone: one named is a device apart (a test's several on one
        // computer), else they'd all take one identity there.
        self.common_dir = if (common_dir) |d| try a.dupe(u8, d) else if (named != null) null else blk: {
            const home = std.c.getenv("HOME") orelse break :blk null;
            const xdg = std.c.getenv("XDG_DATA_HOME");
            break :blk store_.defaultCommonDir(a, self.app.suite.name, std.mem.span(home), if (xdg) |x| std.mem.span(x) else null) catch |e| return wrap(e);
        };
        // The suite's identity, every app's alike, where its apps share.
        self.identity_dir = if (self.common_dir) |d| try std.fmt.allocPrint(a, "{s}/identity", .{d}) else null;
        self.store = store_.Store.openIn(self.io, gpa, &self.strings, a, dir, self.identity_dir) catch |e| return wrap(e);
        self.store.common_dir = self.common_dir;
        // A build's replica from before the split, migrated before anything
        // reads it.
        if (self.store.creator(a)) |_| {
            _ = self.store.migrate(a, self.app.renamed_fields, @intCast(self.now())) catch |e| return wrap(e);
        } else |e| if (e != error.NoLibrary) return wrap(e);
        self.web_browsers = .{ .gpa = gpa, .dir = self.store.identity_dir, .cookie = try std.fmt.allocPrint(a, "ferry-{s}", .{self.app.suite.name}) };
        // What the suite's other apps changed while this one was away.
        self.takeCommonMembership() catch |e| std.log.warn("taking the membership in common: {t}", .{e});
        return self;
    }

    /// Takes in the membership batches the suite's other apps have left in the
    /// common directory since, as the app comes to the front; a removal made
    /// through another app is then this one's too.
    pub fn takeCommonMembership(self: *Suite) Error!void {
        const root = self.common_dir orelse return;
        var arena_state: std.heap.ArenaAllocator = .init(self.gpa);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        for (try self.libraries(arena)) |l| {
            var r = try self.membershipOf(arena, l.id);
            defer r.close();
            const dir = common_dir_.directory(arena, root, r.library) catch |e| return wrap(e);
            _ = common_dir_.take(self.io, arena, &r, dir, self.now()) catch |e| return wrap(e);
            // And this one's, should it have learned what they haven't.
            _ = common_dir_.drop(self.io, arena, &r, dir, self.now()) catch |e| return wrap(e);
        }
    }

    /// Stops serving and pairing; its collections must be closed first, as
    /// each points at it.
    pub fn close(self: *Suite) void {
        self.stopServing();
        self.pairStop();
        self.invited_arena.deinit();
        if (self.description_arena) |*a| a.deinit();
        self.removed_from.deinit(self.gpa);
        const gpa = self.gpa;
        const owned = self.owned_io;
        self.arena.deinit();
        gpa.destroy(self);
        if (owned) |t| {
            t.deinit();
            gpa.destroy(t);
        }
    }

    /// This device's person and device, and how many libraries it's in.
    pub fn status(self: *Suite, arena: std.mem.Allocator) Error!SuiteStatus {
        return .{
            .person = try hex(arena, self.store.person() catch |e| return wrap(e)),
            .device = try hex(arena, self.store.device() catch |e| return wrap(e)),
            .paired = self.store.paired(),
            .libraries = @intCast((self.store.places(arena) catch |e| return wrap(e)).len),
            .instance = self.store.serviceName(arena) catch |e| return wrap(e),
        };
    }

    // Libraries: a device may be in several; each app keeps a collection of
    // each.

    /// The libraries this device is in.
    pub fn libraries(self: *Suite, arena: std.mem.Allocator) Error![]const LibraryInfo {
        const places = self.store.places(arena) catch |e| return wrap(e);
        const out = try arena.alloc(LibraryInfo, places.len);
        for (places, out) |place, *o| {
            var r = self.store.openMembershipIn(arena, place) catch |e| return wrap(e);
            defer r.close();
            const id = try hex(arena, r.library);
            const name = names_.nameOf(names_.names(&r, arena) catch |e| return wrap(e), id);
            o.* = .{ .id = id, .name = if (name) |n| if (n.len > 0) n else null else null, .members = @intCast((r.members(arena) catch |e| return wrap(e)).len) };
        }
        return out;
    }

    /// Long: libraries that list this device's person but that it hasn't
    /// joined, found by asking devices nearby (libraries in common).
    pub fn invitations(self: *Suite, arena: std.mem.Allocator) Error![]const LibraryInfo {
        self.forgetInvitations();
        const own = self.store.serviceName(arena) catch |e| return wrap(e);
        // Every device found, asked at once which libraries list this
        // person.
        // Its libraries' devices found first, as a person's other devices
        // likely tell of the same.
        const places = self.store.places(arena) catch |e| return wrap(e);
        var certified: std.ArrayList([32]u8) = .empty;
        for (places) |place| {
            var r = self.store.openMembershipIn(arena, place) catch |e| return wrap(e);
            defer r.close();
            try certified.appendSlice(arena, r.certifiedDevices(arena) catch |e| return wrap(e));
        }
        const discover = @import("../net/discover.zig");
        const known = try discover.Known.of(arena, self.store.strings.app.instance_prefix, certified.items);
        var urls: std.ArrayList([]const u8) = .empty;
        for (discover.browse(self.io, arena, try arena.dupeSentinel(u8, self.advertised, 0), 2000, known) catch |e| return wrap(e)) |s| {
            if (s.host.len == 0 or sync_.isOwn(s.name, own)) continue;
            try urls.append(arena, sync_.foundUrl(arena, s) catch continue);
        }
        for (urls.items, try self.askAll(arena, urls.items)) |u, answered| try self.keepInvited(arena, u, answered catch continue);
        return self.invitedInfo(arena);
    }

    /// As `invitations`, asking the device at `url` alone.
    pub fn invitationsFrom(self: *Suite, arena: std.mem.Allocator, url: []const u8) Error![]const LibraryInfo {
        self.forgetInvitations();
        try self.askInvitations(arena, sync_.baseUrl(url));
        return self.invitedInfo(arena);
    }

    /// Accepts an invitation the last `invitations` found, joining the
    /// library (each app opening its collection of it), and syncing it with the
    /// device that told of it.
    pub fn acceptInvitation(self: *Suite, library: []const u8) Error!void {
        const invited = for (self.invited.items) |i| {
            if (std.mem.eql(u8, &std.fmt.bytesToHex(id_.library(i.creator), .lower), library)) break i;
        } else return error.NoLibrary;
        var arena_state: std.heap.ArenaAllocator = .init(self.gpa);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        const place = self.store.newPlace(arena, invited.creator) catch |e| return if (e == error.LibraryExists) {} else wrap(e);
        self.store.setCreatorIn(arena, place, invited.creator) catch |e| return wrap(e);
        var r = self.store.openAllIn(arena, place) catch |e| return wrap(e);
        defer r.close();
        // Certified from the first, so the sync carries it, and the
        // library's devices, which link only with devices they certify,
        // link with this one.
        r.certifyHere(self.now()) catch |e| return wrap(e);
        // Joined either way; a sync that fails now comes later.
        _ = sync_.exchange(self.io, arena, &r, invited.url, self.now()) catch |e| switch (e) {
            error.Canceled => return error.Canceled,
            else => std.log.warn("syncing a library joined: {t}", .{e}),
        };
        _ = try self.applyDescription();
        // Served and watched too, if serving.
        try self.serveAgain(self.served());
    }

    /// Asks the device at `base` for invitations, keeping those of libraries
    /// this device isn't in.
    fn askInvitations(self: *Suite, arena: std.mem.Allocator, base: []const u8) Error!void {
        const answered = libraries_.ask(self.io, arena, try self.asker(), base, self.now(), 10 * 1000) catch |e| return wrap(e);
        try self.keepInvited(arena, base, answered);
    }

    /// Who this device asks other devices as: its person.
    pub fn asker(self: *Suite) Error!libraries_.Asker {
        return .{ .strings = self.store.membership_strings, .person = std.crypto.sign.Ed25519.KeyPair.generateDeterministic(self.store.identity.person) catch |e| return wrap(e) };
    }

    /// Asks each of `urls` at once which libraries list this person.
    fn askAll(self: *Suite, arena: std.mem.Allocator, urls: []const []const u8) Error![]const anyerror!libraries_.Answer {
        return libraries_.askAll(self.io, arena, try self.asker(), urls, self.now()) catch |e| wrap(e);
    }

    /// Keeps the libraries `answered` holds of this person's that this
    /// device isn't in, as told by the device at `base`.
    fn keepInvited(self: *Suite, arena: std.mem.Allocator, base: []const u8, answered: libraries_.Answer) Error!void {
        const a = self.invited_arena.allocator();
        for (answered.libraries) |i| {
            if (self.store.placeOf(arena, id_.library(i.creator)) catch |e| return wrap(e)) |_| continue;
            const known = for (self.invited.items) |k| {
                if (std.mem.eql(u8, &k.creator, &i.creator)) break true;
            } else false;
            if (known) continue;
            try self.invited.append(a, .{ .creator = i.creator, .members = i.members, .name = try a.dupe(u8, i.name), .url = try a.dupe(u8, base) });
        }
    }

    fn invitedInfo(self: *Suite, arena: std.mem.Allocator) Error![]const LibraryInfo {
        const out = try arena.alloc(LibraryInfo, self.invited.items.len);
        for (self.invited.items, out) |i, *o| o.* = .{ .id = try hex(arena, id_.library(i.creator)), .name = if (i.name.len > 0) try arena.dupe(u8, i.name) else null, .members = i.members };
        return out;
    }

    fn forgetInvitations(self: *Suite) void {
        self.invited_arena.deinit();
        self.invited_arena = .init(self.gpa);
        self.invited = .empty;
    }

    /// Creates a library, this person its first member, named `name` unless
    /// empty; its ID. A person creates one (its ID is of their ID):
    /// `TooMany` for another. Once it has a library, it no longer offers to
    /// pair.
    pub fn createLibrary(self: *Suite, arena: std.mem.Allocator, name: []const u8) Error![]const u8 {
        self.pairStop();
        const person = self.store.person() catch |e| return wrap(e);
        const place = self.store.newPlace(arena, person) catch |e| return if (e == error.LibraryExists) error.TooMany else wrap(e);
        self.store.setCreatorIn(arena, place, person) catch |e| return wrap(e);
        const id = try hex(arena, id_.library(person));
        if (std.mem.trim(u8, name, " \t\n").len > 0) try self.nameLibrary(id, name);
        _ = try self.applyDescription();
        try self.serveAgain(self.served());
        return id;
    }

    pub fn nameLibrary(self: *Suite, library: []const u8, name: []const u8) Error!void {
        var arena_state: std.heap.ArenaAllocator = .init(self.gpa);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        var r = try self.membershipOf(arena, library);
        defer r.close();
        r.write(self.now(), std.fmt.allocPrint(arena, keys_.names ++ "{s}", .{library}) catch |e| return wrap(e), "name", std.mem.trim(u8, name, " \t\n")) catch |e| return wrap(e);
    }

    /// Long: leaves a library, and each collection of it: removes this
    /// device from it (its streams cut just past this), syncs that with the
    /// devices it reaches, and forgets it; `NoOneReached`, keeping it, if no
    /// device took the removal. `Busy` while a collection of it is open.
    pub fn leaveLibrary(self: *Suite, library: []const u8) Error!void {
        var arena_state: std.heap.ArenaAllocator = .init(self.gpa);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        const place = try self.placeOf(arena, library);
        if (self.open_collections.load(.acquire) > 0) return error.Busy;
        // Served afresh after, but this library, as before if it was.
        const was = self.served();
        defer self.serveAgain(was) catch |e| std.log.warn("serving again, having left a library: {t}", .{e});
        self.stopServing();
        if (!self.takeRemoved(library)) {
            var r = self.store.openAllIn(arena, place) catch |e| return wrap(e);
            defer r.close();
            const own = self.store.serviceName(arena) catch |e| return wrap(e);
            sync_.leave(self.io, arena, &r, own, try arena.dupeSentinel(u8, self.advertised, 0)) catch |e| return wrap(e);
        }
        self.store.forgetLibraryIn(arena, place) catch |e| return wrap(e);
    }

    /// Notes that a sync found this device removed from `library`.
    /// (Its collections' too, not apps'.)
    pub fn noteRemoved(self: *Suite, library: []const u8) void {
        if (library.len != 32) return;
        self.removed_mutex.lockUncancelable(self.io);
        defer self.removed_mutex.unlock(self.io);
        for (self.removed_from.items) |*l| if (std.mem.eql(u8, l, library)) return;
        self.removed_from.append(self.gpa, library[0..32].*) catch {};
    }

    /// Whether a sync found this device removed from `library`, no longer
    /// noted once taken.
    fn takeRemoved(self: *Suite, library: []const u8) bool {
        self.removed_mutex.lockUncancelable(self.io);
        defer self.removed_mutex.unlock(self.io);
        for (self.removed_from.items, 0..) |*l, i| if (std.mem.eql(u8, l, library)) {
            _ = self.removed_from.swapRemove(i);
            return true;
        };
        return false;
    }

    /// Forget This Device: leaves every library and forgets the suite's
    /// identity, to pair afresh.
    pub fn forgetIdentity(self: *Suite) Error!void {
        var arena_state: std.heap.ArenaAllocator = .init(self.gpa);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        for (try self.libraries(arena)) |l| try self.leaveLibrary(l.id);
        self.pairStop();
        self.store.forget(arena) catch |e| return wrap(e);
        self.store = store_.Store.openIn(self.io, self.gpa, &self.strings, self.arena.allocator(), self.store.dir, self.identity_dir) catch |e| return wrap(e);
        self.store.common_dir = self.common_dir;
    }

    // Membership, per library.

    pub fn members(self: *Suite, arena: std.mem.Allocator, library: []const u8) Error![]const Member {
        var r = try self.membershipOf(arena, library);
        defer r.close();
        const me = r.personId();
        const list = r.members(arena) catch |e| return wrap(e);
        const named = names_.names(&r, arena) catch |e| return wrap(e);
        const out = try arena.alloc(Member, list.len);
        for (list, out) |m, *o| {
            const id = try hex(arena, m);
            o.* = .{ .id = id, .name = names_.nameOf(named, id), .you = std.mem.eql(u8, &m, &me) };
        }
        return out;
    }

    pub fn addMember(self: *Suite, library: []const u8, person: []const u8) Error!void {
        const key = try keyArg(person);
        var arena_state: std.heap.ArenaAllocator = .init(self.gpa);
        defer arena_state.deinit();
        var r = try self.membershipOf(arena_state.allocator(), library);
        defer r.close();
        r.addMember(self.now(), key) catch |e| return wrap(e);
    }

    /// For good: a person removed comes back only as someone new.
    pub fn removeMember(self: *Suite, library: []const u8, person: []const u8) Error!void {
        const key = try keyArg(person);
        var arena_state: std.heap.ArenaAllocator = .init(self.gpa);
        defer arena_state.deinit();
        var r = try self.membershipOf(arena_state.allocator(), library);
        defer r.close();
        r.removeMember(self.now(), key) catch |e| return wrap(e);
    }

    /// This person's named devices in a library, not removed.
    pub fn devices(self: *Suite, arena: std.mem.Allocator, library: []const u8) Error![]const Device {
        var r = try self.membershipOf(arena, library);
        defer r.close();
        const me = std.fmt.bytesToHex(r.personId(), .lower);
        // This device, its person's certified, and those named as theirs.
        var keys: std.AutoArrayHashMapUnmanaged([32]u8, ?names_.Name) = .empty;
        try keys.put(arena, r.device(), null);
        for (r.devicesOf(arena, r.personId()) catch |e| return wrap(e)) |d| try keys.put(arena, d, null);
        for (names_.names(&r, arena) catch |e| return wrap(e)) |n| {
            const p = n.person orelse continue;
            if (!std.mem.eql(u8, p, &me)) continue;
            const key = keyArg(n.key) catch continue;
            const held = try keys.getOrPut(arena, key);
            if (!held.found_existing or held.value_ptr.* == null) held.value_ptr.* = n;
        }
        var out: std.ArrayList(Device) = .empty;
        for (keys.keys(), keys.values()) |key, named| {
            // Those removed aren't this person's devices any more.
            if (r.revoked(key) catch |e| return wrap(e)) |_| continue;
            const n = named orelse names_.Name{ .key = "", .name = "" };
            try out.append(arena, .{
                .id = try hex(arena, key),
                .name = if (n.name.len > 0) n.name else null,
                .you = std.mem.eql(u8, &key, &r.device()),
                .model = n.model,
                .form = if (n.form) |f| std.meta.stringToEnum(Form, f) orelse .other else .other,
                .seen_ms = if (sync_.lastSeen(&r, arena, key) catch |e| return wrap(e)) |ms| @intCast(ms) else null,
            });
        }
        return out.items;
    }

    /// Removes another device, its writes past where this one has seen
    /// them refused everywhere, in the library and each collection of it,
    /// and its downloads with it.
    pub fn removeDevice(self: *Suite, library: []const u8, device: []const u8) Error!void {
        const key = try keyArg(device);
        var arena_state: std.heap.ArenaAllocator = .init(self.gpa);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        var r = self.store.openAllIn(arena, try self.placeOf(arena, library)) catch |e| return wrap(e);
        defer r.close();
        r.revokeDevice(self.now(), key) catch |e| return wrap(e);
    }

    /// Names a device, this one by its own ID (`status`), in every library
    /// of this device's that has it.
    pub fn nameDevice(self: *Suite, device: []const u8, name: []const u8) Error!void {
        const key = try keyArg(device);
        const own = self.store.device() catch |e| return wrap(e);
        const person: ?[32]u8 = if (std.mem.eql(u8, &key, &own)) self.store.person() catch |e| return wrap(e) else null;
        try self.nameIn(key, name, person);
    }

    /// Names a person, this one by their own ID, in every library of this
    /// device's that has them.
    pub fn namePerson(self: *Suite, person: []const u8, name: []const u8) Error!void {
        try self.nameIn(try keyArg(person), name, null);
    }

    fn nameIn(self: *Suite, key: [32]u8, name: []const u8, person: ?[32]u8) Error!void {
        var arena_state: std.heap.ArenaAllocator = .init(self.gpa);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        for (try self.libraries(arena)) |l| {
            var r = try self.membershipOf(arena, l.id);
            defer r.close();
            names_.setName(&r, arena, self.now(), key, name, person) catch |e| return wrap(e);
        }
    }

    /// This device as its platform describes it, as it starts: the name
    /// the platform gives it ("Apple TV", generic, as tvOS tells apps), its
    /// model (an Apple identifier, or a name), its class, and its person's
    /// name, if the platform knows it. Ferry records each in every library
    /// this device is in: model and class if changed; its name and its
    /// person's if they have none (a name it took from its host as the
    /// network names it, before Bonjour's was known, counting as none), a
    /// generic name giving way to its host's as Bonjour advertises it
    /// ("Not-Your-AppleTV.local", so "Not Your AppleTV"). After its first
    /// sync (each app syncs as it starts), as a device whose replica was
    /// lost learns its own writes back before it writes again; and as it
    /// creates or joins a library.
    pub fn describe(self: *Suite, d: Description) Error!void {
        var arena: std.heap.ArenaAllocator = .init(self.gpa);
        errdefer arena.deinit();
        const a = arena.allocator();
        const copy: Description = .{ .name = try a.dupe(u8, d.name), .model = try a.dupe(u8, d.model), .form = d.form, .person = if (d.person) |p| try a.dupe(u8, p) else null };
        self.description_lock.lockUncancelable(self.io);
        defer self.description_lock.unlock(self.io);
        if (self.description_arena) |*old| old.deinit();
        self.description_arena = arena;
        self.description = copy;
    }

    /// Records the description, once a run: after a sync, as Ferry calls it
    /// (as each app syncs as it starts); an app that writes without syncing
    /// first (the command line's `serve`) calls it itself.
    pub fn recordDescription(self: *Suite) void {
        if (self.described.load(.acquire)) return;
        // Done once recorded in a library: before it's in one, again later.
        const recorded = self.applyDescription() catch |e| blk: {
            if (e == error.Canceled) self.io.recancel() else std.log.warn("describing this device: {t}", .{e});
            break :blk false;
        };
        if (recorded) self.described.store(true, .release);
    }

    /// Records the description in every library (`describe`); whether there
    /// was one to record and a library to record it in.
    fn applyDescription(self: *Suite) Error!bool {
        self.description_lock.lockUncancelable(self.io);
        defer self.description_lock.unlock(self.io);
        const d = self.description orelse return false;
        var arena_state: std.heap.ArenaAllocator = .init(self.gpa);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        const libs = try self.libraries(arena);
        if (libs.len == 0) return false;
        const key = self.store.device() catch |e| return wrap(e);
        const person = self.store.person() catch |e| return wrap(e);
        const own_hex = try hex(arena, key);
        const person_hex = try hex(arena, person);
        var host_buf: [std.posix.HOST_NAME_MAX]u8 = undefined;
        const network_host: []const u8 = std.posix.gethostname(&host_buf) catch "";
        // As the network names its host, a name it may have taken before.
        const network_name = (shownName(arena, d.name, network_host) catch null) orelse "";
        var best: ?[]const u8 = null;
        for (libs) |l| {
            var r = try self.membershipOf(arena, l.id);
            defer r.close();
            names_.recordModel(&r, arena, self.now(), key, @import("../library/model.zig").shown(d.model)) catch |e| return wrap(e);
            names_.recordForm(&r, arena, self.now(), key, @tagName(d.form)) catch |e| return wrap(e);
            const named = names_.names(&r, arena) catch |e| return wrap(e);
            const current = names_.nameOf(named, own_hex);
            const taken_from_network = if (current) |c| std.mem.eql(u8, c, network_host) or std.mem.eql(u8, c, network_name) else true;
            if (taken_from_network) {
                if (best == null) best = try self.shownOwnName(arena, d.name, network_host);
                if (best) |b| if (current == null or !std.mem.eql(u8, current.?, b))
                    names_.setName(&r, arena, self.now(), key, b, person) catch |e| return wrap(e);
            }
            if (d.person) |p| if (p.len > 0 and names_.nameOf(named, person_hex) == null)
                names_.setName(&r, arena, self.now(), person, p, null) catch |e| return wrap(e);
        }
        return true;
    }

    /// The name this device goes by: the platform's, unless generic; then
    /// its host's as Bonjour advertises it (resolved from its own
    /// advertisement, while serving, within a second), else as the network
    /// names it; null if every one is generic.
    fn shownOwnName(self: *Suite, arena: std.mem.Allocator, name: []const u8, network_host: []const u8) Error!?[]const u8 {
        const discover = @import("../net/discover.zig");
        const own = try shownName(arena, name, "");
        if (own) |n| return n;
        const instance = self.store.serviceName(arena) catch |e| return wrap(e);
        const advertised = try arena.dupeSentinel(u8, self.advertised, 0);
        const bonjour: []const u8 = if (!self.advertising.load(.acquire)) "" else if (discover.resolve(self.io, arena, instance, advertised, 1000)) |found|
            (if (found) |s| s.host else "")
        else |e| if (e == error.Canceled) return error.Canceled else "";
        return shownName(arena, name, if (bonjour.len > 0) bonjour else network_host);
    }

    /// Long (up to about 9 seconds: 2 browsing, up to 4 resolving, and up
    /// to 3 asking): devices found and added by address.
    pub fn nearby(self: *Suite, arena: std.mem.Allocator) Error![]const Nearby {
        const own = self.store.serviceName(arena) catch |e| return wrap(e);
        // Its libraries, held open to judge each device found by its own
        // certificates, and their names and addresses added.
        const places = self.store.places(arena) catch |e| return wrap(e);
        const held = try arena.alloc(replica_.Replica, places.len);
        var opened: usize = 0;
        defer for (held[0..opened]) |*r| r.close();
        var named: std.ArrayList(names_.Name) = .empty;
        var added: std.ArrayList([]const u8) = .empty;
        for (places, held) |place, *r| {
            r.* = self.store.openAllIn(arena, place) catch |e| return wrap(e);
            opened += 1;
            try named.appendSlice(arena, names_.names(r, arena) catch |e| return wrap(e));
            try added.appendSlice(arena, sync_.addedAddresses(r, arena) catch |e| return wrap(e));
        }
        var out: std.ArrayList(Nearby) = .empty;
        // Libraries' devices and new devices' offers, each on its own
        // service type, looked for together.
        const discover = @import("../net/discover.zig");
        const pair_type = discover.roleType(arena, self.advertised, discover.pair_role) catch |e| return wrap(e);
        // Into the caller's arena, as what's returned is of them (an arena
        // takes allocations from two tasks at once).
        // Either failing (DNS-SD refusing an app a type it didn't declare)
        // is logged, and the other's found still listed.
        // Made before the offers' browsing starts, so none fails after it.
        const advertised = try arena.dupeSentinel(u8, self.advertised, 0);
        const known = sync_.knownIn(arena, held) catch |e| return wrap(e);
        var offers_future = self.io.concurrent(discover.browse, .{ self.io, arena, pair_type, 2000, discover.Known.none }) catch |e| return wrap(e);
        const libraries_found = discover.browse(self.io, arena, advertised, 2000, known) catch |e| found: {
            if (e == error.Canceled) {
                _ = offers_future.cancel(self.io) catch {};
                return error.Canceled;
            }
            std.log.warn("looking for devices on {s}: {t}", .{ self.advertised, e });
            break :found &.{};
        };
        const offers = offers_future.await(self.io) catch |e| found: {
            if (e == error.Canceled) return error.Canceled;
            std.log.warn("looking for offers to pair on {s}: {t}", .{ pair_type, e });
            break :found &.{};
        };
        // New devices' offers, as each advertises itself.
        for (offers) |s| {
            if (s.host.len == 0 or sync_.isOwn(s.name, own)) continue;
            const url = sync_.foundUrl(arena, s) catch continue;
            const name = s.shownName(arena) catch |e| return wrap(e);
            try out.append(arena, .{ .url = url, .device = name, .model = s.shownModel(name), .host = s.host, .person = null, .person_id = null, .relation = .offering, .added = false });
        }
        // Libraries' devices, each asked at once which libraries list this
        // person, and named as this device's libraries name them, else by
        // their hosts.
        var found: std.ArrayList(discover.Service) = .empty;
        var urls: std.ArrayList([]const u8) = .empty;
        for (libraries_found) |s| {
            if (s.host.len == 0 or sync_.isOwn(s.name, own)) continue;
            try urls.append(arena, sync_.foundUrl(arena, s) catch continue);
            try found.append(arena, s);
        }
        for (found.items, urls.items, try self.askAll(arena, urls.items)) |s, url, answered| {
            // Judged by its device ID, which the session's hello proved,
            // and this device's own certificates, never by what it says of
            // itself: a library's device if one of its libraries certifies
            // it (not removed) and it serves it; a member's elsewhere if one
            // certifies it but it serves none of them; else a stranger.
            var relation: Relation = .stranger;
            var person: ?[32]u8 = null;
            var device_id: ?[]const u8 = null;
            if (answered) |a| {
                device_id = try hex(arena, a.device);
                for (held) |*r| {
                    const library = r.membership orelse r;
                    const p = (library.certifiedPerson(a.device, &.{}) catch |e| return wrap(e)) orelse continue;
                    if ((library.revoked(a.device) catch |e| return wrap(e)) != null) continue;
                    person = p;
                    if (a.serves(r.certLibrary())) {
                        relation = .ours;
                        break;
                    }
                    relation = .member_elsewhere;
                }
            } else |_| {}
            const person_id: ?[]const u8 = if (person) |p| try hex(arena, p) else null;
            const name = (if (relation != .stranger) names_.nameOf(named.items, device_id.?) else null) orelse (s.shownName(arena) catch |e| return wrap(e));
            try out.append(arena, .{
                .url = url,
                .device = name,
                .model = null,
                .host = s.host,
                .person = if (person_id) |k| names_.nameOf(named.items, k) else null,
                .person_id = person_id,
                .relation = relation,
                .added = false,
            });
        }
        for (added.items) |u| try out.append(arena, .{ .url = u, .device = null, .model = null, .host = null, .person = null, .person_id = null, .relation = .ours, .added = true });
        return out.items;
    }

    // Pairing: a new device receives its person by a code, once in its suite.

    /// On a device in no library yet (else `PersonExists`): serves pairing and
    /// advertises it as `device_name`, of `model`, with a new code, until
    /// paired, closed, or `pairStop`; offering again starts over.
    pub fn pairOffer(self: *Suite, arena: std.mem.Allocator, device_name: []const u8, model: []const u8) Error!PairState {
        if ((try self.libraries(arena)).len > 0) return error.PersonExists;
        self.pairStop();
        const p = try self.gpa.create(Pairing);
        errdefer self.gpa.destroy(p);
        p.* = .{ .offer = @import("../net/pair.zig").Offer.of(&self.store, self.io) catch |e| return wrap(e), .arena = .init(self.gpa), .host = undefined };
        errdefer p.arena.deinit();
        const a = p.arena.allocator();
        p.host = .{
            .io = self.io,
            .gpa = self.gpa,
            .options = .{ .host = "::", .port = 0, .answers = .{ .http = .{ .handler = p.offer.handler() } } },
            .service_type = @import("../net/discover.zig").roleType(a, self.advertised, @import("../net/discover.zig").pair_role) catch |e| return wrap(e),
            .name = self.store.serviceName(a) catch |e| return wrap(e),
            .txt = @import("../net/pair.zig").offerRecord(a, device_name, model) catch |e| return wrap(e),
        };
        p.host.start() catch |e| return wrap(e);
        self.pairing = p;
        return .{ .offering = try arena.dupe(u8, &p.offer.code) };
    }

    /// Where an offer stands; once taken, the device has its person and
    /// library, and stops offering.
    pub fn pairState(self: *Suite, arena: std.mem.Allocator) Error!PairState {
        const p = self.pairing orelse return if ((try self.libraries(arena)).len > 0) .paired else .idle;
        const received, const closed = p.offer.outcome(self.io);
        if (received) |secrets| {
            self.pairStop();
            self.store.join(arena, secrets) catch |e| return wrap(e);
            _ = try self.applyDescription();
            return .paired;
        }
        if (closed) {
            self.pairStop();
            return .closed;
        }
        return .{ .offering = try arena.dupe(u8, &p.offer.code) };
    }

    /// The port an offer to pair is served on, while it's offered (for a
    /// device that can't find it nearby, at `/pair`).
    pub fn pairPort(self: *Suite) ?u16 {
        return (self.pairing orelse return null).host.port;
    }

    pub fn pairStop(self: *Suite) void {
        const p = self.pairing orelse return;
        p.host.stop();
        p.arena.deinit();
        self.gpa.destroy(p);
        self.pairing = null;
    }

    /// Long: makes the device offering at `url` another of this person's,
    /// sending it their seed; it then joins each of their libraries.
    pub fn pairOwnDevice(self: *Suite, arena: std.mem.Allocator, url: []const u8, code: []const u8) Error!Paired {
        const all = try self.libraries(arena);
        if (all.len == 0) return error.NoLibrary;
        // The first library's; it then learns of the others by invitation.
        const joined = try self.sendPairing(arena, url, .pair, code, self.store.creatorIn(arena, (self.store.places(arena) catch |e| return wrap(e))[0]) catch |e| return wrap(e));
        // Its person's, until it names itself.
        const person = self.store.person() catch |e| return wrap(e);
        for (all) |l| {
            var r = try self.membershipOf(arena, l.id);
            defer r.close();
            names_.recordPerson(&r, arena, self.now(), joined.device, person) catch |e| return wrap(e);
            // Certified here too, as the person's, so this device links with
            // it before it has synced.
            r.certifyDevice(self.now(), joined.device) catch |e| return wrap(e);
        }
        return .{ .person = try hex(arena, person), .device = try hex(arena, joined.device) };
    }

    /// Long: gives the device offering at `url` a new person of its own,
    /// sending no seed, and adds that person to `library`.
    pub fn pairNewPerson(self: *Suite, arena: std.mem.Allocator, library: []const u8, url: []const u8, code: []const u8) Error!Paired {
        const place = try self.placeOf(arena, library);
        const joined = try self.sendPairing(arena, url, .join, code, self.store.creatorIn(arena, place) catch |e| return wrap(e));
        var r = try self.membershipOf(arena, library);
        defer r.close();
        r.addMember(self.now(), joined.person) catch |e| return wrap(e);
        return .{ .person = try hex(arena, joined.person), .device = try hex(arena, joined.device) };
    }

    /// Pairs the browser showing `code` (its pairing begun by a front-end of
    /// the suite's on this device) as this person's.
    pub fn pairBrowser(self: *Suite, code: []const u8) Error!void {
        const person = self.store.person() catch |e| return wrap(e);
        self.web_browsers.approve(self.io, code, person, self.now()) catch |e| return wrap(e);
    }

    // The web, for a front-end's server: any thread.

    /// The web's checks of a browser's request, before a front-end answers
    /// it: by its host, by its origin if it changes anything, then by its
    /// browser, on this device or paired.
    pub fn checkWeb(self: *Suite, arena: std.mem.Allocator, request: WebRequest) Error!WebCheck {
        const verdict = web_.reachable(request);
        if (verdict != .allowed) return .{ .verdict = verdict };
        if (web_.local(request.from)) return .{ .verdict = .allowed };
        const person = self.web_browsers.personOf(self.io, arena, request.cookie) catch |e| return wrap(e);
        return if (person) |p| .{ .verdict = .allowed, .person = p } else .{ .verdict = .unpaired };
    }

    /// Begins pairing the browser that sent `request` (by its host and
    /// origin, as `checkWeb` reaches it; `Refused` if not), its code taken
    /// at this device within ten minutes (`pairBrowser`).
    pub fn beginBrowserPairing(self: *Suite, arena: std.mem.Allocator, request: WebRequest) Error!BrowserPairing {
        var asked = request;
        asked.method = .post;
        if (web_.reachable(asked) != .allowed) return error.Refused;
        const begun = self.web_browsers.begin(self.io, arena, self.now()) catch |e| return wrap(e);
        return .{ .code = try arena.dupe(u8, &begun.code), .set_cookie = begun.set_cookie };
    }

    /// Where the browser whose `Cookie` header this is stands.
    pub fn browserState(self: *Suite, arena: std.mem.Allocator, cookie: ?[]const u8) Error!BrowserState {
        return self.web_browsers.state(self.io, arena, cookie, self.now()) catch |e| wrap(e);
    }

    /// The browsers paired here, every app's of the suite on this host.
    pub fn browsers(self: *Suite, arena: std.mem.Allocator) Error![]const Browser {
        const kept = browsers_.list(self.io, arena, self.store.identity_dir) catch |e| return wrap(e);
        const out = try arena.alloc(Browser, kept.len);
        for (kept, out) |k, *o| o.* = .{ .id = k.id, .person = k.person, .paired_ms = k.paired_ms };
        return out;
    }

    pub fn forgetBrowser(self: *Suite, id: []const u8) Error!void {
        var arena_state: std.heap.ArenaAllocator = .init(self.gpa);
        defer arena_state.deinit();
        browsers_.forget(self.io, arena_state.allocator(), self.store.identity_dir, id) catch |e| return wrap(e);
    }

    /// Sends the device offering at `url` what pairing it as `kind` gives.
    fn sendPairing(self: *Suite, arena: std.mem.Allocator, url: []const u8, kind: @import("../net/pair.zig").Kind, code: []const u8, creator: [32]u8) Error!@import("../net/pair.zig").Joined {
        var client: std.http.Client = .{ .allocator = self.gpa, .io = self.io };
        defer client.deinit();
        return @import("../net/pair.zig").send(self.io, arena, &self.strings, &client, url, kind, std.mem.trim(u8, code, " \n"), .{ .person = self.store.identity.person, .creator = creator }) catch |e| wrap(e);
    }

    /// `library`'s membership, refusing a library this device isn't in.
    fn membershipOf(self: *Suite, arena: std.mem.Allocator, library: []const u8) Error!replica_.Replica {
        return self.store.openMembershipIn(arena, try self.placeOf(arena, library)) catch |e| wrap(e);
    }

    /// The place of `library` (its ID in hex), refusing one this device
    /// isn't in.
    /// (Its collections' too, not apps'.)
    pub fn placeOf(self: *Suite, arena: std.mem.Allocator, library: []const u8) Error![]const u8 {
        var id: [16]u8 = undefined;
        if ((std.fmt.hexToBytes(&id, library) catch return error.NoLibrary).len != id.len) return error.NoLibrary;
        return (self.store.placeOf(arena, id) catch |e| return wrap(e)) orelse error.NoLibrary;
    }

    fn now(self: *Suite) u64 {
        return @intCast(std.Io.Timestamp.now(self.io, .real).toMilliseconds());
    }

    // Serving, long, returning once listening.

    /// Serves devices: the libraries' memberships and the app's collections,
    /// and invitations, advertised by DNS-SD, on the port it last served on
    /// (kept in its data directory, so devices that knew it find it there),
    /// else, or if it's taken, any free port; the port. Serving already,
    /// it goes on as it is. (Folders are Freight's server's.) A session's
    /// version answers the app's build (`App.build`). No browser: those go
    /// to the app's front-end, which makes the web's checks (`checkWeb`).
    pub fn serve(self: *Suite) Error!u16 {
        if (self.serving) |s| return s.host.port;
        var arena_state: std.heap.ArenaAllocator = .init(self.gpa);
        defer arena_state.deinit();
        const got = try self.serveOn(self.store.lastPort(arena_state.allocator()));
        // Best effort: a port not kept is found again by DNS-SD.
        if (@import("../net/cancel.zig").lenient(self.io, self.store.setLastPort(arena_state.allocator(), got)) == null)
            std.log.warn("couldn't keep the port served on", .{});
        return got;
    }

    fn serveOn(self: *Suite, port: ?u16) Error!u16 {
        const serving = try self.gpa.create(Serving);
        errdefer self.gpa.destroy(serving);
        serving.* = .{ .arena = .init(self.gpa), .router = undefined, .host = undefined, .links = undefined };
        errdefer serving.arena.deinit();
        const a = serving.arena.allocator();
        const places = self.store.places(a) catch |e| return wrap(e);
        if (places.len == 0) return error.NoLibrary;
        const sharing = try a.alloc(sync_.Both, places.len);
        const collections = try a.alloc(replica_.Replica, places.len);
        var opened: usize = 0;
        defer for (collections[0..opened]) |*r| r.close();
        // Each opened, so each collection is there to serve.
        for (places, sharing, collections) |place, *both, *r| {
            both.* = sync_.Both.ofIn(&self.store, a, place) catch |e| return wrap(e);
            r.* = self.store.openAllIn(a, place) catch |e| return wrap(e);
            opened += 1;
        }
        // Each library's membership and its collection, side by side.
        const replicas = try a.alloc(sync_.Sharing, 2 * sharing.len);
        for (sharing, 0..) |both, i| {
            replicas[2 * i] = both.membership;
            replicas[2 * i + 1] = both.collection;
        }
        const instance = self.store.serviceName(a) catch |e| return wrap(e);
        const advertised = try a.dupeSentinel(u8, self.advertised, 0);
        serving.links = links_.Manager.init(self.io, self.gpa, &self.store, advertised, instance) catch |e| return wrap(e);
        serving.links.on_removed = .{ .context = self, .function = linkRemoved };
        serving.router = .{
            .strings = &self.strings,
            .identity = self.store.identity,
            .sharing = replicas,
            .store = &self.store,
            .version = self.app.build,
            .watchers = &serving.links.watchers,
            .links = &serving.links,
        };
        serving.host = .{
            .io = self.io,
            .gpa = self.gpa,
            .options = .{ .host = "::", .port = port orelse 0, .fallback = true, .answers = .{ .stream = serving.router.handler() } },
            .service_type = advertised,
            .name = instance,
            // Nothing of its libraries, people, or names: those it tells a
            // member's device on asking (libraries.zig).
            .txt = "",
        };
        serving.host.start() catch |e| return wrap(e);
        errdefer serving.host.stop();
        // Its links kept open, made to devices found or added.
        serving.links.start() catch |e| return wrap(e);
        self.serving = serving;
        self.advertising.store(true, .release);
        return serving.host.port;
    }

    /// Looks for devices now, linking with any not linked yet, while
    /// serving (as a sync does, besides).
    pub fn connectNow(self: *Suite) void {
        if (self.serving) |s| s.links.connectNow();
    }

    /// A link found this device removed from `library`.
    fn linkRemoved(context: ?*anyopaque, library: [16]u8) void {
        const self: *Suite = @ptrCast(@alignCast(context.?));
        self.noteRemoved(&std.fmt.bytesToHex(library, .lower));
    }

    /// How this suite serves, while it does: its port.
    const Served = struct { port: u16 };

    fn served(self: *Suite) ?Served {
        const s = self.serving orelse return null;
        return .{ .port = s.host.port };
    }

    /// Serves afresh as it did (`was`), its libraries changed, so each is
    /// served and watched; nothing if it wasn't, and none if none is left.
    fn serveAgain(self: *Suite, was: ?Served) Error!void {
        const w = was orelse return;
        self.stopServing();
        _ = self.serveOn(w.port) catch |e| switch (e) {
            error.NoLibrary => {},
            else => return e,
        };
    }

    pub fn stopServing(self: *Suite) void {
        const serving = self.serving orelse return;
        self.advertising.store(false, .release);
        // Its links first, then the sessions it answers, whose watchers
        // the links' manager holds.
        serving.links.stop();
        serving.host.stop();
        serving.links.deinit();
        serving.arena.deinit();
        self.gpa.destroy(serving);
        self.serving = null;
    }
};
