//! Cinematheque as it gives itself to the core: its suite's name, service
//! type, and names, which every key and signature is made with; and to
//! Freight, its device sources' scheme, which their IDs hash.

const std = @import("std");

/// The key prefixes only video writes: titles and their items, and unparsed
/// files.
pub const video_prefixes = [_][]const u8{ "t/", "u/" };

/// Video's fields renamed with the split, which Ferry renames as it
/// migrates a replica of a build before it.
pub const renamed_fields = [_][2][]const u8{.{ "watched", "finished" }};

/// Cinematheque as Ferry's API takes an app: its suite, service type, names,
/// and its one content type, video. Ferry derives its separators from the
/// suite's name and the service type's.
pub const ferry_app: @import("ferry").api.App = .{
    .suite = .{ .name = "com.rbrian.media" },
    .service_type = "_cinematheque._tcp",
    .strings = .{
        .instance_prefix = "cinematheque-",
        .environment_prefix = "CINEMATHEQUE_",
        .data_directory = "Cinematheque",
    },
    // Video, and Freight's sources beside it, with their rule.
    .types = &.{ .{ .name = "video", .prefixes = &video_prefixes }, @import("freight").content_type },
    .renamed_fields = &renamed_fields,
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
    try t.expectEqualSlices(u8, "com.rbrian.media device" ++ library ++ key, replica.certMessage(s, library, key, false).bytes());
    try t.expectEqualSlices(u8, "com.rbrian.media private" ++ library ++ key, replica.certMessage(s, library, key, true).bytes());
    // A person's seed, as it's derived.
    var person: [32]u8 = undefined;
    std.crypto.hash.Blake3.hash("com.rbrian.media person" ++ key, &person, .{});
    try t.expectEqualSlices(u8, &person, &replica.Identity.from(s, key).person);
    try t.expectEqualStrings("com.rbrian.media pairing", s.suite.pairing);
    try t.expectEqualStrings("cinematheque batch", s.app.batch);
    try t.expectEqualStrings("cinematheque frames", s.app.frames);
    try t.expectEqualStrings("cinematheque removed", s.app.removed);
    try t.expectEqualStrings("cinematheque request", s.app.request);
    try t.expectEqualStrings("cinematheque response", s.app.response);
    try t.expectEqualStrings("CINEMATHEQUE_DNSSD", try strings_.environment(arena, s, "DNSSD"));
    try t.expectEqualStrings("_cinematheque._tcp", s.app.service_type);
    try t.expectEqual(s.owned.len, @import("freight").content_type.owned.len);
    // Its library's membership's, every app of the suite's alike.
    const m = try strings_.membership(arena, s);
    try t.expectEqualStrings("com.rbrian.media batch", m.app.batch);
    const device_key: [32]u8 = @splat(0xaa);
    try t.expectEqualStrings("cqdevice://" ++ @as([64]u8, @splat('a')) ++ "/x/", try @import("freight").url.deviceSource(arena, freight_app.device_scheme, device_key, "/x/"));
    const dir = try internals.store.defaultDataDir(arena, s, "/home/hal", "/home/hal/.data");
    switch (@import("builtin").os.tag) {
        .macos, .ios => try t.expectEqualStrings("/home/hal/Library/Application Support/Cinematheque", dir),
        .tvos => try t.expectEqualStrings("/home/hal/Library/Caches/Cinematheque", dir),
        else => try t.expectEqualStrings("/home/hal/.data/cinematheque", dir),
    }
}
