//! Phonotheque as it gives itself to Ferry (its suite, service type, and
//! names, which every key and signature is made with) and to Freight (its
//! device sources' scheme, which their IDs hash). None changes once
//! released.

const std = @import("std");
const ferry = @import("ferry");
const freight_ = @import("freight");

/// Audiobooks' prefixes: books (`a/`) and files unparsed (`x/`).
pub const prefixes = [_][]const u8{ "a/", "x/" };

pub const ferry_app: ferry.api.App = .{
    // Its own, apart from Cinematheque's (`com.rbrian.cinematheque`), so its
    // identities, people, and libraries are too.
    .suite = .{ .name = "com.rbrian.phonotheque" },
    .service_type = "_phonotheque._tcp",
    // Offers to pair, apart, so a device looking for them finds only them.
    .pair_type = "_pqpair._tcp",
    .strings = .{
        .instance_prefix = "phonotheque-",
        .environment_prefix = "PHONOTHEQUE_",
        .data_directory = "Phonotheque",
    },
    .types = &.{ .{ .name = "audiobooks", .prefixes = &prefixes }, freight_.content_type },
    .first_list = "Want to Listen",
};

pub const device_scheme = "pqdevice";
pub const freight_app: freight_.App = .{ .device_scheme = device_scheme };

comptime {
    freight_app.check() catch @compileError("Phonotheque's device scheme is ill formed");
}

/// What a device carries from the suite Phonotheque's builds before were
/// in, shared with Cinematheque, as it creates or joins a library (Ferry's
/// `Carry`): its person's own, and, if it creates it, the library's sources;
/// the catalog is crawled again.
pub const carry: ferry.api.Carry = .{
    .previous_suite = "com.rbrian.media",
    .shared = &.{freight_.api.carriedSources(freight_app)},
};

/// Freight over `collection`, as Phonotheque gives it.
pub fn freight(collection: *ferry.api.Collection) freight_.Freight {
    return .{ .collection = collection, .app = freight_app };
}

/// `ferry_app` with its build, as a session's version answers it.
pub fn ferryApp(arena: std.mem.Allocator) error{OutOfMemory}!ferry.api.App {
    var a = ferry_app;
    a.build = try ferry.build.answer(arena, ferry.build.of(app_name));
    return a;
}

/// Which app this is: as the build's root names it, else the Apple app.
pub const app_name: []const u8 = if (@hasDecl(@import("root"), "app_name")) @import("root").app_name else switch (@import("builtin").os.tag) {
    .macos => "macOS app",
    .ios => "iOS app",
    else => @tagName(@import("builtin").os.tag) ++ " app",
};

test "Phonotheque's names are well formed" {
    try ferry_app.check();
    try freight_app.check();
    try std.testing.expectEqualStrings("com.rbrian.phonotheque", ferry_app.suite.name);
}

/// Opens Ferry's suite of this device on `data_dir` (else as Ferry finds
/// it), on the service types devices look for, which a mock library's
/// environment changes.
pub fn openSuite(gpa: std.mem.Allocator, io: std.Io, data_dir: ?[]const u8) !*ferry.api.Suite {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const suite = try ferry.api.Suite.open(gpa, io, try ferryApp(arena_state.allocator()), data_dir, null);
    suite.carry = carry;
    return suite;
}
