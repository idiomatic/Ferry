//! Cinematheque as it gives itself to the core: its suite's name, service
//! type, and names, which every key and signature is made with; and to
//! Freight, its device sources' scheme, which their IDs hash.

const std = @import("std");

/// The key prefixes only video writes: titles and their items, and unparsed
/// files.
pub const video_prefixes = [_][]const u8{ "t/", "u/" };

/// Cinematheque as Ferry's API takes an app: its suite, service type, names,
/// and its one content type, video. Ferry derives its separators from the
/// suite's name and the service type's.
pub const ferry_app: @import("ferry").api.App = .{
    .suite = .{ .name = "com.rbrian.cinematheque" },
    .service_type = "_cinematheque._tcp",
    // Offers to pair, apart, so a device looking for them finds only them.
    .pair_type = "_cqpair._tcp",
    .strings = .{
        .instance_prefix = "cinematheque-",
        .environment_prefix = "CINEMATHEQUE_",
        .data_directory = "Cinematheque",
    },
    // Video, and Freight's sources beside it, with their rule.
    .types = &.{ .{ .name = "video", .prefixes = &video_prefixes }, @import("freight").content_type },
    // Its first list, as Cinematheque has always named it.
    .first_list = "Watchlist",
};

/// Cinematheque as Freight takes an app: its device sources' scheme
/// (`cqdevice://<device>/<path>/`), never changed, as their IDs hash it.
pub const freight_app: @import("freight").App = .{ .device_scheme = device_scheme };
pub const device_scheme = "cqdevice";

// Checked as it compiles, so `freight` needn't check it each time.
comptime {
    freight_app.check() catch @compileError("Cinematheque's device scheme is ill formed");
}

/// What a device carries from the suite Cinematheque's releases before were
/// in, shared with Phonotheque, as it creates or joins a library (Ferry's
/// `Carry`): its person's own, and, if it creates it, the library's sources;
/// the catalog is crawled again.
pub const carry: @import("ferry").api.Carry = .{
    .previous_suite = "com.rbrian.media",
    .shared = &.{@import("freight").api.carriedSources(freight_app)},
};

/// Freight over `collection` (or a reader), as Cinematheque gives it.
pub fn freight(collection: *@import("ferry").api.Collection) @import("freight").Freight {
    return .{ .collection = collection, .app = freight_app };
}

/// `ferry_app` with its build as a session's version answers it, made in
/// `arena`, as it opens its suite (which copies it): read from the stamp
/// object it links, so not known as it compiles.
pub fn ferryApp(arena: std.mem.Allocator) error{OutOfMemory}!@import("ferry").api.App {
    var a = ferry_app;
    a.build = try @import("version.zig").answer(arena);
    return a;
}

/// Opens Ferry's suite of this device on `data_dir` (else as Ferry finds
/// it), on the service types devices look for, which a mock library's
/// environment changes.
pub fn openSuite(gpa: std.mem.Allocator, io: std.Io, data_dir: ?[]const u8) !*@import("ferry").api.Suite {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const suite = try @import("ferry").api.Suite.open(gpa, io, try ferryApp(arena_state.allocator()), data_dir, null);
    suite.carry = carry;
    return suite;
}

test "every string Ferry makes of Cinematheque's names" {
    const t = std.testing;
    const strings_ = @import("ferry").strings;
    const internals = @import("ferry").testkit.internals;
    const replica = internals.replica;
    var arena_state: std.heap.ArenaAllocator = .init(t.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    try ferry_app.check();
    try freight_app.check();
    const made = try strings_.of(arena, ferry_app);
    const s = &made;
    const library: [16]u8 = @splat(1);
    const key: [32]u8 = @splat(2);
    try t.expectEqualSlices(u8, "com.rbrian.cinematheque device" ++ library ++ key, replica.certMessage(s, library, key, false).bytes());
    try t.expectEqualSlices(u8, "com.rbrian.cinematheque private" ++ library ++ key, replica.certMessage(s, library, key, true).bytes());
    // A person's seed, as it's derived.
    var person: [32]u8 = undefined;
    std.crypto.hash.Blake3.hash("com.rbrian.cinematheque person" ++ key, &person, .{});
    try t.expectEqualSlices(u8, &person, &replica.Identity.from(s, key).person);
    try t.expectEqualStrings("com.rbrian.cinematheque pairing", s.suite.pairing);
    try t.expectEqualStrings("cinematheque batch", s.app.batch);
    try t.expectEqualStrings("cinematheque frames", s.app.frames);
    try t.expectEqualStrings("cinematheque removed", s.app.removed);
    try t.expectEqualStrings("cinematheque request", s.app.request);
    try t.expectEqualStrings("cinematheque response", s.app.response);
    try t.expectEqualStrings("CINEMATHEQUE_DNSSD", try strings_.environment(arena, s, "DNSSD"));
    try t.expectEqualStrings("_cinematheque._tcp", s.app.service_type);
    try t.expectEqualStrings("_cqpair._tcp", ferry_app.pair_type);
    try t.expectEqual(s.owned.len, @import("freight").content_type.owned.len);
    // Its library's membership's.
    const m = try strings_.membership(arena, s);
    try t.expectEqualStrings("com.rbrian.cinematheque batch", m.app.batch);
    const device_key: [32]u8 = @splat(0xaa);
    try t.expectEqualStrings("cqdevice://" ++ @as([64]u8, @splat('a')) ++ "/x/", try @import("freight").url.deviceSource(arena, freight_app.device_scheme, device_key, "/x/"));
    const dir = try internals.store.defaultDataDir(arena, s, "/home/hal", "/home/hal/.data");
    switch (@import("builtin").os.tag) {
        .macos, .ios => try t.expectEqualStrings("/home/hal/Library/Application Support/Cinematheque", dir),
        .tvos => try t.expectEqualStrings("/home/hal/Library/Caches/Cinematheque", dir),
        else => try t.expectEqualStrings("/home/hal/.data/cinematheque", dir),
    }
}
