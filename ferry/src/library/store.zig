//! A device's data directory: its identity (`identity`, a random seed from
//! which its device keys derive, and `user`, its person's seed, shared with the
//! person's other devices, or else derived from the device's), the creator of
//! its library, its library's membership (`membership.db`), and the app's
//! collection of it (`collection.db`); `replica.db`, of a build before the
//! split, held both.

const std = @import("std");
const Io = std.Io;
const cancel = @import("../net/cancel.zig");
const replica_ = @import("../replica/replica.zig");
const Replica = replica_.Replica;
const pairing = @import("pairing.zig");
const migrate_ = @import("migrate.zig");
const strings_ = @import("../app/strings.zig");
const Strings = strings_.Strings;

/// The suite's common directory unless told otherwise: on Apple platforms,
/// none, as only the app knows its app group's container (`group.<suite>`)
/// and gives it; elsewhere `<suite>/shared` in the XDG data directory.
pub fn defaultCommonDir(arena: std.mem.Allocator, suite: []const u8, home: []const u8, xdg_data_home: ?[]const u8) !?[]const u8 {
    switch (@import("builtin").os.tag) {
        .macos, .ios, .tvos, .watchos, .visionos => return null,
        else => {},
    }
    if (xdg_data_home) |data| if (data.len > 0) return try std.fmt.allocPrint(arena, "{s}/{s}/shared", .{ data, suite });
    return try std.fmt.allocPrint(arena, "{s}/.local/share/{s}/shared", .{ home, suite });
}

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
    /// Where its seeds are: the suite's, every app's alike, else `dir`.
    identity_dir: []const u8,
    identity: replica_.Identity,
    /// The suite's common directory, where its apps on this device keep
    /// their libraries' membership in common (see common_dir.zig); none, if not given.
    common_dir: ?[]const u8 = null,

    /// Opens `dir`, creating it and a new identity if need be.
    pub fn open(io: Io, gpa: std.mem.Allocator, strings: *const Strings, arena: std.mem.Allocator, dir: []const u8) !Store {
        return openIn(io, gpa, strings, arena, dir, null);
    }

    /// Opens `dir`, its seeds in `identity_dir` (the suite's, every app's
    /// alike), if given, else in `dir`: the first app to open there moves its
    /// own in; one whose own differ keeps them, a device apart, as taking
    /// another's would leave its library.
    pub fn openIn(io: Io, gpa: std.mem.Allocator, strings: *const Strings, arena: std.mem.Allocator, dir: []const u8, identity_dir: ?[]const u8) !Store {
        const cwd = Io.Dir.cwd();
        _ = try cwd.createDirPathStatus(io, dir, private(0o700));
        const seeds = if (identity_dir) |d| try adopt(io, arena, dir, d) else dir;
        const file = try path(arena, seeds, "identity");
        var seed: [32]u8 = undefined;
        // Only a missing file means a new device; any other failure
        // (out of file descriptors, say) must not replace its identity.
        if (cwd.readFileAlloc(io, file, arena, .limited(128))) |text| {
            seed = try parseKey(std.mem.trim(u8, text, " \n"));
        } else |err| switch (err) {
            error.FileNotFound => {
                io.random(&seed);
                try writeSecret(io, file, &std.fmt.bytesToHex(seed, .lower));
            },
            else => |e| return e,
        }
        var identity: replica_.Identity = .from(strings, seed);
        if (cwd.readFileAlloc(io, try path(arena, seeds, "user"), arena, .limited(128))) |text| {
            identity.person = try parseKey(std.mem.trim(u8, text, " \n"));
        } else |err| switch (err) {
            error.FileNotFound => {},
            else => |e| return e,
        }
        try tighten(io, arena, dir);
        try tighten(io, arena, seeds);
        const membership_strings = try arena.create(Strings);
        membership_strings.* = try strings_.membership(arena, strings);
        return .{ .io = io, .gpa = gpa, .strings = strings, .membership_strings = membership_strings, .dir = dir, .identity_dir = seeds, .identity = identity };
    }

    /// Where the seeds are to be read: the suite's common directory, the app's own
    /// in `dir` moved in if it has none (`user`, then `identity`, which says
    /// it's done, then theirs in `dir` deleted); `dir` if both have seeds and
    /// they differ.
    fn adopt(io: Io, arena: std.mem.Allocator, dir: []const u8, common: []const u8) ![]const u8 {
        const cwd = Io.Dir.cwd();
        _ = try cwd.createDirPathStatus(io, common, private(0o700));
        const own = try readSeeds(io, arena, dir);
        const suite = try readSeeds(io, arena, common);
        if (own.identity == null) return common;
        if (suite.identity) |theirs| {
            const same = std.mem.eql(u8, theirs, own.identity.?) and std.mem.eql(u8, suite.user orelse "", own.user orelse "");
            if (!same) {
                std.log.warn("this app's identity differs from its suite's: kept apart, as another device", .{});
                return dir;
            }
        } else {
            if (own.user) |u| try writeSecret(io, try path(arena, common, "user"), u);
            try writeSecret(io, try path(arena, common, "identity"), own.identity.?);
        }
        for ([_][]const u8{ "user", "identity" }) |name|
            cwd.deleteFile(io, try path(arena, dir, name)) catch |err| switch (err) {
                error.FileNotFound => {},
                else => |e| return e,
            };
        return common;
    }

    const Seeds = struct { identity: ?[]const u8, user: ?[]const u8 };

    fn readSeeds(io: Io, arena: std.mem.Allocator, dir: []const u8) !Seeds {
        var out: Seeds = .{ .identity = null, .user = null };
        inline for (.{ "identity", "user" }) |name| {
            if (Io.Dir.cwd().readFileAlloc(io, try path(arena, dir, name), arena, .limited(128))) |text| {
                @field(out, name) = std.mem.trim(u8, text, " \n");
            } else |err| switch (err) {
                error.FileNotFound => {},
                else => |e| return e,
            }
        }
        return out;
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
        try writeSecret(s.io, try path(arena, s.identity_dir, "user"), &std.fmt.bytesToHex(secret, .lower));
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
            Io.Dir.cwd().deleteFile(s.io, try path(arena, s.identity_dir, name)) catch |err| switch (err) {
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
        r.common_dir = s.common_dir;
        return r;
    }

    /// The app's collection of the library at `place`, whose membership is
    /// `membership`, which must stay put and open while it is.
    pub fn openCollectionIn(s: *const Store, arena: std.mem.Allocator, place: []const u8, membership: *Replica) !Replica {
        var r = try Replica.open(s.gpa, s.io, s.strings, try collectionPathIn(arena, place), try s.creatorIn(arena, place), s.identity);
        r.collectionOf(membership, s.strings.app.service_type);
        return r;
    }

    /// Migrates a replica of a build before the split, if there is one, as
    /// a device does once, before it serves or syncs; `fields`, the app's
    /// renamed. Whether there was.
    pub fn migrate(s: *const Store, arena: std.mem.Allocator, fields: []const [2][]const u8, wall_ms: u64) !bool {
        const paths: migrate_.Paths = .{ .old = try s.replicaPath(arena), .membership = try s.membershipPath(arena), .collection = try s.collectionPath(arena) };
        if (!migrate_.needed(s.io, paths)) return false;
        defer tighten(s.io, arena, s.dir) catch {};
        return migrate_.migrate(s.gpa, s.io, paths, .{
            .strings = s.strings,
            .membership_strings = s.membership_strings,
            .creator = try s.creator(arena),
            .identity = s.identity,
            .service_type = s.strings.app.service_type,
            .fields = fields,
            .wall_ms = wall_ms,
        });
    }

    /// The app's collection, its library's membership opened with it, and
    /// closed with it, so the collection may be passed by value.
    pub fn openAll(s: *const Store, arena: std.mem.Allocator) !Replica {
        return s.openAllIn(arena, s.dir);
    }

    pub fn openAllIn(s: *const Store, arena: std.mem.Allocator, place: []const u8) !Replica {
        return openSplit(s.gpa, s.io, s.strings, s.membership_strings, try membershipPathIn(arena, place), try collectionPathIn(arena, place), try s.creatorIn(arena, place), s.identity, s.common_dir);
    }

    /// A build's before the split, membership and collection in one.
    pub fn replicaPath(s: *const Store, arena: std.mem.Allocator) ![:0]u8 {
        return std.fmt.allocPrintSentinel(arena, "{s}/replica.db", .{s.dir}, 0);
    }
};

/// The app's collection at `collection_path`, its library's membership at
/// `membership_path` opened with it, and closed with it, so the collection
/// may be passed by value; `common_dir`, the suite's common directory, if any.
pub fn openSplit(gpa: std.mem.Allocator, io: Io, strings: *const Strings, membership_strings: *const Strings, membership_path: [:0]const u8, collection_path: [:0]const u8, creator_id: [32]u8, identity: replica_.Identity, common_dir: ?[]const u8) !Replica {
    const membership = try gpa.create(Replica);
    errdefer gpa.destroy(membership);
    membership.* = try Replica.open(gpa, io, membership_strings, membership_path, creator_id, identity);
    errdefer membership.close();
    membership.role = .library;
    membership.common_dir = common_dir;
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
    try std.testing.expect(!try s.migrate(arena, &.{}, 2));
}

test "the suite's identity: the first app's moved in, another's taken, one differing kept apart" {
    const io = std.testing.io;
    const gpa = std.testing.allocator;
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    const strings = &@import("../testkit.zig").strings;
    const suite = try Store.path(arena, root, "suite/identity");

    // An app from before, with its own seeds, paired as another's device.
    const hal = try Store.open(io, gpa, strings, arena, try Store.path(arena, root, "hal"));
    var paired = hal;
    try paired.pair(arena, &std.fmt.bytesToHex(@as([32]u8, @splat(7)), .lower));
    const device = try hal.device();

    // Opened with the suite's: its seeds moved in, its own gone.
    var moved = try Store.openIn(io, gpa, strings, arena, hal.dir, suite);
    try std.testing.expectEqualSlices(u8, &device, &try moved.device());
    try std.testing.expect(moved.paired());
    try std.testing.expectError(error.FileNotFound, Io.Dir.cwd().access(io, try Store.path(arena, hal.dir, "identity"), .{}));
    try Io.Dir.cwd().access(io, try Store.path(arena, suite, "user"), .{});

    // Another app, new: the same device, and person.
    const perihelion = try Store.openIn(io, gpa, strings, arena, try Store.path(arena, root, "perihelion"), suite);
    try std.testing.expectEqualSlices(u8, &device, &try perihelion.device());
    try std.testing.expectEqualSlices(u8, &try moved.person(), &try perihelion.person());

    // One with seeds of its own, unlike the suite's: kept, a device apart.
    const art = try Store.open(io, gpa, strings, arena, try Store.path(arena, root, "art"));
    // Its warning expected, kept off stderr, which `zig build` shows as a
    // failed command even when the tests pass.
    const apart = quiet: {
        const level = std.testing.log_level;
        std.testing.log_level = .err;
        defer std.testing.log_level = level;
        break :quiet try Store.openIn(io, gpa, strings, arena, art.dir, suite);
    };
    try std.testing.expectEqualSlices(u8, &try art.device(), &try apart.device());
    try std.testing.expect(!std.mem.eql(u8, &device, &try apart.device()));
    try Io.Dir.cwd().access(io, try Store.path(arena, art.dir, "identity"), .{});

    // Forgetting forgets the suite's, and the browsers paired as its person's.
    try Io.Dir.cwd().writeFile(io, .{ .sub_path = try Store.path(arena, suite, "browsers"), .data = "" });
    try moved.forget(arena);
    try std.testing.expectError(error.FileNotFound, Io.Dir.cwd().access(io, try Store.path(arena, suite, "identity"), .{}));
    try std.testing.expectError(error.FileNotFound, Io.Dir.cwd().access(io, try Store.path(arena, suite, "browsers"), .{}));
}
