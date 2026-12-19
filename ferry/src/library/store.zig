//! A device's data directory: its identity (`identity`, a random seed from
//! which its device keys derive, and `user`, its person's seed, shared with the
//! person's other devices, or else derived from the device's), the creator of
//! its library, its library's membership (`membership.db`), and the app's
//! collection of it (`collection.db`); and `suite`, the suite they're of.
//! What a directory held of another suite is set aside, whole, in
//! `previous/` (`setAside`).

const std = @import("std");
const Io = std.Io;
const cancel = @import("../net/cancel.zig");
const replica_ = @import("../replica/replica.zig");
const Replica = replica_.Replica;
const pairing = @import("pairing.zig");
const strings_ = @import("../app/strings.zig");
const Strings = strings_.Strings;

/// A device's data directory unless told otherwise, named by the app's
/// `data_directory`: in Application Support on macOS and iOS; in the caches
/// on tvOS, the only place its apps may keep files (which it may purge); and
/// in the XDG data directory elsewhere, lowercase.
pub fn defaultDataDir(arena: std.mem.Allocator, strings: *const Strings, home: []const u8, xdg_data_home: ?[]const u8) ![]const u8 {
    const name = strings.app.data_directory;
    switch (@import("builtin").os.tag) {
        .macos, .ios => return std.fmt.allocPrint(arena, "{s}/Library/Application Support/{s}", .{ home, name }),
        .tvos => return std.fmt.allocPrint(arena, "{s}/Library/Caches/{s}", .{ home, name }),
        else => {},
    }
    const lower = try std.ascii.allocLowerString(arena, name);
    if (xdg_data_home) |data| if (data.len > 0)
        return std.fmt.allocPrint(arena, "{s}/{s}", .{ data, lower });
    return std.fmt.allocPrint(arena, "{s}/.local/share/{s}", .{ home, lower });
}

pub const Store = struct {
    io: Io,
    gpa: std.mem.Allocator,
    strings: *const Strings,
    /// Its library's membership's (`strings.membership`), every app's alike.
    membership_strings: *const Strings,
    dir: []const u8,
    identity: replica_.Identity,

    /// Opens `dir`, creating it and a new identity if need be, after
    /// setting aside what it held of another suite (`setAside`);
    /// `NoIdentity` if it holds a library but no seed, as a new identity
    /// there would be in no library it holds (its seeds lost).
    pub fn open(io: Io, gpa: std.mem.Allocator, strings: *const Strings, arena: std.mem.Allocator, dir: []const u8) !Store {
        const cwd = Io.Dir.cwd();
        _ = try cwd.createDirPathStatus(io, dir, private(0o700));
        _ = try setAside(io, arena, dir, strings.suite.name);
        const file = try path(arena, dir, "identity");
        var seed: [32]u8 = undefined;
        // Only a missing file means a new device; any other failure
        // (out of file descriptors, say) must not replace its identity.
        if (cwd.readFileAlloc(io, file, arena, .limited(128))) |text| {
            seed = try parseKey(std.mem.trim(u8, text, " \n"));
        } else |err| switch (err) {
            error.FileNotFound => {
                if (try holdsLibrary(io, arena, dir)) return error.NoIdentity;
                io.random(&seed);
                try writeSecret(io, file, &std.fmt.bytesToHex(seed, .lower));
            },
            else => |e| return e,
        }
        var identity: replica_.Identity = .from(strings, seed);
        if (cwd.readFileAlloc(io, try path(arena, dir, "user"), arena, .limited(128))) |text| {
            identity.person = try parseKey(std.mem.trim(u8, text, " \n"));
        } else |err| switch (err) {
            error.FileNotFound => {},
            else => |e| return e,
        }
        try tighten(io, arena, dir);
        const membership_strings = try arena.create(Strings);
        membership_strings.* = try strings_.membership(arena, strings);
        return .{ .io = io, .gpa = gpa, .strings = strings, .membership_strings = membership_strings, .dir = dir, .identity = identity };
    }

    /// Whether `dir` holds a library: its first place's, others', or a
    /// replica of a build before the split.
    fn holdsLibrary(io: Io, arena: std.mem.Allocator, dir: []const u8) !bool {
        for ([_][]const u8{ "library", "libraries", "replica.db" }) |name| {
            if (cancel.lenient(io, Io.Dir.cwd().access(io, try path(arena, dir, name), .{}))) |_| return true;
        }
        return false;
    }

    /// The file naming the suite a data directory is of.
    pub const suite_file = "suite";
    /// Where what a data directory held of another suite goes: `previous`,
    /// else `previous-2` to `previous-9` beside an earlier one.
    pub const previous_name = "previous";

    /// Sets aside what `dir` holds of another suite than `suite` (its
    /// `suite` file naming another, or none, as no release before the
    /// suites were each app's wrote one) if it holds Ferry's files: every
    /// entry but earlier ones set aside moved, whole, into `previous/`,
    /// never deleted, as nothing of one suite opens under another (every
    /// signature, and its person's ID, derive from the suite's name). Then
    /// `dir` says it's `suite`'s. Where it went, if anywhere.
    pub fn setAside(io: Io, arena: std.mem.Allocator, dir: []const u8, suite: []const u8) !?[]const u8 {
        const cwd = Io.Dir.cwd();
        const marker = try path(arena, dir, suite_file);
        if (cancel.lenient(io, cwd.readFileAlloc(io, marker, arena, .limited(256)))) |text| {
            if (std.mem.eql(u8, std.mem.trim(u8, text, " \n"), suite)) return null;
        }
        var moved: ?[]const u8 = null;
        for ([_][]const u8{ "identity", "user", "browsers", "library", "libraries", "membership.db", "collection.db", "replica.db", suite_file }) |name| {
            if (cancel.lenient(io, cwd.access(io, try path(arena, dir, name), .{})) == null) continue;
            moved = try moveAside(io, arena, dir);
            break;
        }
        try cwd.writeFile(io, .{ .sub_path = marker, .data = try std.fmt.allocPrint(arena, "{s}\n", .{suite}) });
        return moved;
    }

    /// Moves every entry of `dir` but those set aside before into the next
    /// free `previous` beside them; its path.
    fn moveAside(io: Io, arena: std.mem.Allocator, dir: []const u8) ![]const u8 {
        const cwd = Io.Dir.cwd();
        const to = for (1..10) |n| {
            const name = if (n == 1) previous_name else try std.fmt.allocPrint(arena, previous_name ++ "-{d}", .{n});
            const p = try path(arena, dir, name);
            if (cancel.lenient(io, cwd.access(io, p, .{})) == null) break p;
        } else return error.PathAlreadyExists;
        _ = try cwd.createDirPathStatus(io, to, private(0o700));
        var d = try cwd.openDir(io, dir, .{ .iterate = true });
        defer d.close(io);
        var names: std.ArrayList([]const u8) = .empty;
        var it = d.iterate();
        while (try it.next(io)) |entry| {
            if (isPrevious(entry.name)) continue;
            try names.append(arena, try arena.dupe(u8, entry.name));
        }
        for (names.items) |name| try cwd.rename(try path(arena, dir, name), cwd, try path(arena, to, name), io);
        std.log.info("set aside {s}'s data of another suite in {s}", .{ dir, to });
        return to;
    }

    fn isPrevious(name: []const u8) bool {
        if (std.mem.eql(u8, name, previous_name)) return true;
        return name.len == previous_name.len + 2 and std.mem.startsWith(u8, name, previous_name ++ "-") and name[name.len - 1] >= '2' and name[name.len - 1] <= '9';
    }

    /// The latest data set aside (`setAside`) that holds a library, if any.
    pub fn previous(s: *const Store, arena: std.mem.Allocator) !?[]const u8 {
        var found: ?[]const u8 = null;
        for (1..10) |n| {
            const name = if (n == 1) previous_name else try std.fmt.allocPrint(arena, previous_name ++ "-{d}", .{n});
            const p = try path(arena, s.dir, name);
            if (cancel.lenient(s.io, Io.Dir.cwd().access(s.io, try path(arena, p, "library"), .{})) != null) found = p;
        }
        return found;
    }

    /// The file saying what was set aside has been carried into the library
    /// joined since (library/carry.zig): its ID.
    pub const carried_file = "carried";

    /// Whether what was set aside has been carried.
    pub fn carried(s: *const Store, arena: std.mem.Allocator) !bool {
        return cancel.lenient(s.io, Io.Dir.cwd().access(s.io, try path(arena, s.dir, carried_file), .{})) != null;
    }

    /// Says what was set aside has been carried into `library`, the
    /// library's own too if it was to be (`carry_shared_file`).
    pub fn setCarried(s: *const Store, arena: std.mem.Allocator, library: []const u8) !void {
        try Io.Dir.cwd().writeFile(s.io, .{ .sub_path = try path(arena, s.dir, carried_file), .data = library });
        Io.Dir.cwd().deleteFile(s.io, try path(arena, s.dir, carry_shared_file)) catch |err| if (err != error.FileNotFound) return err;
    }

    /// The file saying this device created the library what was set aside
    /// is carried into, so it carries the library's own too.
    pub const carry_shared_file = "carry-shared";

    pub fn carriesShared(s: *const Store, arena: std.mem.Allocator) !bool {
        return cancel.lenient(s.io, Io.Dir.cwd().access(s.io, try path(arena, s.dir, carry_shared_file), .{})) != null;
    }

    pub fn setCarriesShared(s: *const Store, arena: std.mem.Allocator) !void {
        try Io.Dir.cwd().writeFile(s.io, .{ .sub_path = try path(arena, s.dir, carry_shared_file), .data = "" });
    }

    /// Whether what was set aside waits to be carried.
    pub fn carryPending(s: *const Store, arena: std.mem.Allocator) !bool {
        return try s.previous(arena) != null and !try s.carried(arena);
    }

    /// Makes a data directory, its seeds, and its replica (which holds
    /// people's progress) its owner's alone, as SQLite makes its files
    /// readable by others.
    fn tighten(io: Io, arena: std.mem.Allocator, dir: []const u8) !void {
        if (!@hasDecl(Io.File.Permissions, "fromMode")) return;
        const cwd = Io.Dir.cwd();
        // Every one, canceled or not, as a file left open to others leaks.
        const was = io.swapCancelProtection(.blocked);
        defer _ = io.swapCancelProtection(was);
        cwd.setFilePermissions(io, dir, private(0o700), .{}) catch {};
        for ([_][]const u8{ "identity", "user", "library", "membership.db", "membership.db-wal", "membership.db-shm", "collection.db", "collection.db-wal", "collection.db-shm", "replica.db", "replica.db-wal", "replica.db-shm" }) |name|
            cwd.setFilePermissions(io, try path(arena, dir, name), private(0o600), .{ .follow_symlinks = false }) catch {};
    }

    /// Permissions only the owner has, where the platform has such modes.
    fn private(mode: std.posix.mode_t) Io.File.Permissions {
        return if (@hasDecl(Io.File.Permissions, "fromMode")) .fromMode(mode) else .default_file;
    }

    /// Writes a seed, which only its owner may read.
    fn writeSecret(io: Io, file: []const u8, data: []const u8) !void {
        try Io.Dir.cwd().writeFile(io, .{ .sub_path = file, .data = data, .flags = .{ .permissions = private(0o600) } });
    }

    /// Makes this device act as the person whose secret `hex` is (as pairing
    /// sends it), before it opens or joins a library.
    pub fn pair(s: *Store, arena: std.mem.Allocator, hex: []const u8) !void {
        for ([_][]const u8{ "membership.db", "replica.db" }) |name|
            if (cancel.lenient(s.io, Io.Dir.cwd().access(s.io, try path(arena, s.dir, name), .{})) != null) return error.AlreadyInUse;
        if ((try s.places(arena)).len > 0) return error.AlreadyInUse;
        const secret = try parseKey(hex);
        try writeSecret(s.io, try path(arena, s.dir, "user"), &std.fmt.bytesToHex(secret, .lower));
        s.identity.person = secret;
    }

    fn path(arena: std.mem.Allocator, dir: []const u8, name: []const u8) ![]u8 {
        return std.fmt.allocPrint(arena, "{s}/{s}", .{ dir, name });
    }

    pub fn person(s: *const Store) ![32]u8 {
        return (try std.crypto.sign.Ed25519.KeyPair.generateDeterministic(s.identity.person)).public_key.toBytes();
    }

    /// Whether this device acts as another device's person (`pair`), rather
    /// than the one its own seed derives.
    pub fn paired(s: *const Store) bool {
        return !std.mem.eql(u8, &s.identity.person, &replica_.Identity.from(s.strings, s.identity.device).person);
    }

    /// This device's ID.
    pub fn device(s: *const Store) ![32]u8 {
        return (try std.crypto.sign.Ed25519.KeyPair.generateDeterministic(s.identity.device)).public_key.toBytes();
    }

    /// The name this device advertises by DNS-SD, and knows itself by when
    /// browsing: its device's ID, shortened, so a person's devices are told
    /// apart.
    pub fn serviceName(s: *const Store, arena: std.mem.Allocator) ![:0]u8 {
        return std.fmt.allocPrintSentinel(arena, "{s}{s}", .{ s.strings.app.instance_prefix, std.fmt.bytesToHex(try s.device(), .lower)[0..8] }, 0);
    }

    /// Takes what a member's device sent in adding this one: the library,
    /// and its person's secret, if added as another of the person's devices.
    pub fn join(s: *Store, arena: std.mem.Allocator, secrets: pairing.Secrets) !void {
        if (!secrets.joining()) try s.pair(arena, &std.fmt.bytesToHex(secrets.person, .lower));
        const place = try s.newPlace(arena, secrets.creator);
        try s.setCreatorIn(arena, place, secrets.creator);
        // Certified from the first, so its first sync carries it.
        var r = try s.openMembershipIn(arena, place);
        defer r.close();
        try r.certifyHere(@intCast(Io.Timestamp.now(s.io, .real).toMilliseconds()));
    }

    // A library's place: a directory of its files (`library`, its creator's
    // key; `membership.db`; `collection.db`): the data directory for the
    // first library, as a build before more held, and `libraries/<ID>/` for
    // each other, so the first's files never move.

    /// The first library's place.
    pub fn home(s: *const Store) []const u8 {
        return s.dir;
    }

    /// Every library's place, the first's first.
    pub fn places(s: *const Store, arena: std.mem.Allocator) ![]const []const u8 {
        var out: std.ArrayList([]const u8) = .empty;
        if (try s.has(arena, s.dir)) try out.append(arena, s.dir);
        const others = try path(arena, s.dir, "libraries");
        var d = Io.Dir.cwd().openDir(s.io, others, .{ .iterate = true }) catch |err| switch (err) {
            error.FileNotFound => return out.items,
            else => |e| return e,
        };
        defer d.close(s.io);
        var it = d.iterate();
        while (try it.next(s.io)) |entry| {
            if (entry.kind != .directory) continue;
            const place = try path(arena, others, entry.name);
            if (try s.has(arena, place)) try out.append(arena, place);
        }
        return out.items;
    }

    /// The place of the library `id`, if this device is in it.
    pub fn placeOf(s: *const Store, arena: std.mem.Allocator, id: [16]u8) !?[]const u8 {
        for (try s.places(arena)) |place| {
            if (std.mem.eql(u8, &replica_.libraryId(try s.creatorIn(arena, place)), &id)) return place;
        }
        return null;
    }

    /// Where a library created by `creator_id` goes: the first's place if
    /// it's free, else its own under `libraries/`; `LibraryExists` if this
    /// device is in it.
    pub fn newPlace(s: *const Store, arena: std.mem.Allocator, creator_id: [32]u8) ![]const u8 {
        const id = replica_.libraryId(creator_id);
        if (try s.placeOf(arena, id) != null) return error.LibraryExists;
        if (!try s.has(arena, s.dir)) return s.dir;
        const place = try std.fmt.allocPrint(arena, "{s}/libraries/{s}", .{ s.dir, std.fmt.bytesToHex(id, .lower) });
        _ = try Io.Dir.cwd().createDirPathStatus(s.io, place, private(0o700));
        return place;
    }

    /// Whether `place` holds a library.
    fn has(s: *const Store, arena: std.mem.Allocator, place: []const u8) !bool {
        Io.Dir.cwd().access(s.io, try path(arena, place, "library"), .{}) catch |err| switch (err) {
            error.FileNotFound => return false,
            else => |e| return e,
        };
        return true;
    }

    pub fn creator(s: *const Store, arena: std.mem.Allocator) ![32]u8 {
        return s.creatorIn(arena, s.dir);
    }

    pub fn creatorIn(s: *const Store, arena: std.mem.Allocator, place: []const u8) ![32]u8 {
        // Only a missing file means no library; any other failure (out of
        // file descriptors, say) is itself, not taken for one.
        const text = Io.Dir.cwd().readFileAlloc(s.io, try path(arena, place, "library"), arena, .limited(128)) catch |err| switch (err) {
            error.FileNotFound => return error.NoLibrary,
            else => |e| return e,
        };
        return parseKey(std.mem.trim(u8, text, " \n"));
    }

    /// The port this device last served on (`port`, in its data directory),
    /// for devices that knew it to find it there again; null if none or
    /// unreadable.
    pub fn lastPort(s: *const Store, arena: std.mem.Allocator) ?u16 {
        const file = path(arena, s.dir, "port") catch return null;
        const text = cancel.lenient(s.io, Io.Dir.cwd().readFileAlloc(s.io, file, arena, .limited(16))) orelse return null;
        return std.fmt.parseInt(u16, std.mem.trim(u8, text, " \n"), 10) catch null;
    }

    pub fn setLastPort(s: *const Store, arena: std.mem.Allocator, port: u16) !void {
        if (s.lastPort(arena) == port) return;
        var buf: [8]u8 = undefined;
        try Io.Dir.cwd().writeFile(s.io, .{ .sub_path = try path(arena, s.dir, "port"), .data = try std.fmt.bufPrint(&buf, "{d}\n", .{port}) });
    }

    /// Records the library this device belongs to, by its creator's ID.
    pub fn setCreator(s: *const Store, arena: std.mem.Allocator, key: [32]u8) !void {
        return s.setCreatorIn(arena, s.dir, key);
    }

    pub fn setCreatorIn(s: *const Store, arena: std.mem.Allocator, place: []const u8, key: [32]u8) !void {
        const file = try path(arena, place, "library");
        if (cancel.lenient(s.io, Io.Dir.cwd().access(s.io, file, .{})) != null) return error.LibraryExists;
        try Io.Dir.cwd().writeFile(s.io, .{ .sub_path = file, .data = &std.fmt.bytesToHex(key, .lower) });
    }

    /// Forgets the library and this device's identity, its seeds and its
    /// replica, as a device removed from its library does to pair afresh as
    /// a new device; a new identity is made when the data directory is next
    /// opened. The browsers paired as its person's go with it.
    pub fn forget(s: *const Store, arena: std.mem.Allocator) !void {
        for (try s.places(arena)) |place| try s.forgetLibraryIn(arena, place);
        for ([_][]const u8{ "user", "identity", @import("browsers.zig").file_name }) |name|
            Io.Dir.cwd().deleteFile(s.io, try path(arena, s.dir, name)) catch |err| switch (err) {
                error.FileNotFound => {},
                else => |e| return e,
            };
    }

    /// Forgets the library at `place`, its membership and the app's
    /// collection of it, keeping this device's identity, as it leaves one.
    pub fn forgetLibraryIn(s: *const Store, arena: std.mem.Allocator, place: []const u8) !void {
        for ([_][]const u8{ "membership.db", "membership.db-wal", "membership.db-shm", "collection.db", "collection.db-wal", "collection.db-shm", "replica.db", "replica.db-wal", "replica.db-shm", "library" }) |name|
            Io.Dir.cwd().deleteFile(s.io, try path(arena, place, name)) catch |err| switch (err) {
                error.FileNotFound => {},
                else => |e| return e,
            };
        // A place of its own, but the first's, the data directory itself.
        if (!std.mem.eql(u8, place, s.dir)) _ = cancel.lenient(s.io, Io.Dir.cwd().deleteDir(s.io, place));
    }

    pub fn membershipPath(s: *const Store, arena: std.mem.Allocator) ![:0]u8 {
        return membershipPathIn(arena, s.dir);
    }

    pub fn collectionPath(s: *const Store, arena: std.mem.Allocator) ![:0]u8 {
        return collectionPathIn(arena, s.dir);
    }

    pub fn membershipPathIn(arena: std.mem.Allocator, place: []const u8) ![:0]u8 {
        return std.fmt.allocPrintSentinel(arena, "{s}/membership.db", .{place}, 0);
    }

    pub fn collectionPathIn(arena: std.mem.Allocator, place: []const u8) ![:0]u8 {
        return std.fmt.allocPrintSentinel(arena, "{s}/collection.db", .{place}, 0);
    }

    /// The membership of the library at `place`.
    pub fn openMembershipIn(s: *const Store, arena: std.mem.Allocator, place: []const u8) !Replica {
        var r = try Replica.open(s.gpa, s.io, s.membership_strings, try membershipPathIn(arena, place), try s.creatorIn(arena, place), s.identity);
        r.role = .library;
        return r;
    }

    /// The app's collection of the library at `place`, whose membership is
    /// `membership`, which must stay put and open while it is.
    pub fn openCollectionIn(s: *const Store, arena: std.mem.Allocator, place: []const u8, membership: *Replica) !Replica {
        var r = try Replica.open(s.gpa, s.io, s.strings, try collectionPathIn(arena, place), try s.creatorIn(arena, place), s.identity);
        r.collectionOf(membership, s.strings.app.service_type);
        return r;
    }

    /// The app's collection, its library's membership opened with it, and
    /// closed with it, so the collection may be passed by value.
    pub fn openAll(s: *const Store, arena: std.mem.Allocator) !Replica {
        return s.openAllIn(arena, s.dir);
    }

    pub fn openAllIn(s: *const Store, arena: std.mem.Allocator, place: []const u8) !Replica {
        return openSplit(s.gpa, s.io, s.strings, s.membership_strings, try membershipPathIn(arena, place), try collectionPathIn(arena, place), try s.creatorIn(arena, place), s.identity);
    }
};

/// The app's collection at `collection_path`, its library's membership at
/// `membership_path` opened with it, and closed with it, so the collection
/// may be passed by value.
pub fn openSplit(gpa: std.mem.Allocator, io: Io, strings: *const Strings, membership_strings: *const Strings, membership_path: [:0]const u8, collection_path: [:0]const u8, creator_id: [32]u8, identity: replica_.Identity) !Replica {
    const membership = try gpa.create(Replica);
    errdefer gpa.destroy(membership);
    membership.* = try Replica.open(gpa, io, membership_strings, membership_path, creator_id, identity);
    errdefer membership.close();
    membership.role = .library;
    var r = try Replica.open(gpa, io, strings, collection_path, creator_id, identity);
    r.collectionOf(membership, strings.app.service_type);
    r.owns_membership = true;
    return r;
}

pub fn parseKey(hex: []const u8) ![32]u8 {
    var key: [32]u8 = undefined;
    if (hex.len != 64) return error.BadKey;
    _ = std.fmt.hexToBytes(&key, hex) catch return error.BadKey;
    return key;
}

test "a collection opened with its membership carries it by value, and closes it" {
    const io = std.testing.io;
    const gpa = std.testing.allocator;
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const dir = try std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    const strings = &@import("../testkit.zig").strings;
    var s = try Store.open(io, gpa, strings, arena, dir);
    try s.setCreator(arena, try s.person());
    const moved = blk: {
        var r = try s.openAll(arena);
        errdefer r.close();
        try r.write(1, "s/1", "name", "Daisy");
        break :blk r;
    };
    var r = moved;
    defer r.close();
    try std.testing.expectEqual(@as(i64, 1), try r.db.scalar("SELECT count(*) FROM winners WHERE key = 's/1'"));
    try std.testing.expect(try r.membership.?.db.scalar("SELECT count(*) FROM winners WHERE key LIKE 'certificates/%'") > 0);
}

test "another suite's data set aside whole, once; a library without its seeds refused" {
    const io = std.testing.io;
    const gpa = std.testing.allocator;
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    const strings = &@import("../testkit.zig").strings;
    const cwd = Io.Dir.cwd();

    // New: nothing set aside, the directory saying whose it is.
    const fresh = try Store.open(io, gpa, strings, arena, try Store.path(arena, root, "fresh"));
    try std.testing.expectEqual(@as(?[]const u8, null), try fresh.previous(arena));
    try std.testing.expectEqualStrings(strings.suite.name ++ "\n", try cwd.readFileAlloc(io, try Store.path(arena, fresh.dir, Store.suite_file), arena, .limited(64)));

    // A release's before the suites were each app's: no `suite`, a library.
    const hal = try Store.path(arena, root, "hal");
    var old = try Store.open(io, gpa, strings, arena, hal);
    try old.setCreator(arena, try old.person());
    const old_device = try old.device();
    try cwd.deleteFile(io, try Store.path(arena, hal, Store.suite_file));
    try cwd.writeFile(io, .{ .sub_path = try Store.path(arena, hal, "art"), .data = "cached" });
    const s = try Store.open(io, gpa, strings, arena, hal);
    // A new device, in no library; the old one's whole, kept.
    try std.testing.expect(!std.mem.eql(u8, &old_device, &try s.device()));
    try std.testing.expectEqual(@as(usize, 0), (try s.places(arena)).len);
    const aside = (try s.previous(arena)).?;
    try std.testing.expectEqualStrings(try Store.path(arena, hal, "previous"), aside);
    for ([_][]const u8{ "identity", "library", "art" }) |name| try cwd.access(io, try Store.path(arena, aside, name), .{});
    try std.testing.expect(!try s.carried(arena));
    // Once: opened again, nothing moves.
    const again = try Store.open(io, gpa, strings, arena, hal);
    try std.testing.expectEqualSlices(u8, &try s.device(), &try again.device());
    // Another suite's again: beside the first, which stays.
    try cwd.writeFile(io, .{ .sub_path = try Store.path(arena, hal, Store.suite_file), .data = "com.example.other\n" });
    _ = try Store.open(io, gpa, strings, arena, hal);
    try cwd.access(io, try Store.path(arena, hal, "previous-2/identity"), .{});
    try cwd.access(io, try Store.path(arena, hal, "previous/library"), .{});

    // Of this suite, holding a library but no seeds: refused, left as it was.
    const art = try Store.path(arena, root, "art");
    try cwd.createDirPath(io, art);
    try cwd.writeFile(io, .{ .sub_path = try Store.path(arena, art, Store.suite_file), .data = strings.suite.name });
    try cwd.writeFile(io, .{ .sub_path = try Store.path(arena, art, "library"), .data = "creator" });
    try std.testing.expectError(error.NoIdentity, Store.open(io, gpa, strings, arena, art));
    try std.testing.expectError(error.FileNotFound, cwd.access(io, try Store.path(arena, art, "identity"), .{}));
}
