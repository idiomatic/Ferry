//! The strings that name an app or its suite, as Ferry uses them: an
//! app's ([app.zig](app.zig)'s `App`), its separators its own or derived
//! from its names, so Ferry's files name no app: every key derivation,
//! signature, and name Ferry makes takes them from here.

const std = @import("std");

/// The suite's: its apps share each device's identity and libraries.
pub const Suite = struct {
    /// In reverse DNS; its libraries' membership's separators begin with it.
    name: []const u8,
    /// Derives a person's seed from a device's.
    person: []const u8,
    /// Begins what a person signs for a device's own stream.
    device: []const u8,
    /// Derives a device's private stream's seed, and begins what a person
    /// signs for it.
    private: []const u8,
    /// Begins pairing's generator and, with ` secrets` and ` reply`, its
    /// sealed messages' associated data.
    pairing: []const u8,
};

/// The app's: they keep its collection's batches, seals, and requests apart
/// from other apps', and name its service, instances, environment, data,
/// and devices' own sources.
pub const App = struct {
    batch: []const u8,
    frames: []const u8,
    removed: []const u8,
    request: []const u8,
    response: []const u8,
    /// Its DNS-SD instances', before a device's (`<prefix>6c30b441`).
    instance_prefix: []const u8,
    /// Its environment variables', before each name (`DNSSD`).
    environment_prefix: []const u8,
    /// Its data directory's name: as it is on Apple platforms, lowercase
    /// under XDG.
    data_directory: []const u8,
    /// The URL scheme of a device's own source (`<scheme>://<ID>/<path>/`),
    /// stored in its URL, whose hash its ID is.
    device_scheme: []const u8,
    /// Its DNS-SD service type.
    service_type: []const u8,
};

pub const Strings = struct {
    suite: Suite,
    app: App,
    /// The rules its content types' keys carry (owned.zig), beside
    /// Ferry's; each the same on every device.
    owned: []const @import("owned.zig").Owned = &.{},
};

/// An app's strings, copied into `arena`, as Ferry takes them, its
/// separators of its suite's name and service type's (`Suite.separators`,
/// `App.separators`).
pub fn of(arena: std.mem.Allocator, a: @import("app.zig").App) !Strings {
    var suite_buffers: [4]Separator = undefined;
    var app_buffers: [5]Separator = undefined;
    const s = a.suite.separators(&suite_buffers);
    const p = a.separators(&app_buffers);
    const n = a.strings;
    return .{
        .suite = .{ .name = try arena.dupe(u8, a.suite.name), .person = try arena.dupe(u8, s.person), .device = try arena.dupe(u8, s.device), .private = try arena.dupe(u8, s.private), .pairing = try arena.dupe(u8, s.pairing) },
        .app = .{
            .batch = try arena.dupe(u8, p.batch),
            .frames = try arena.dupe(u8, p.frames),
            .removed = try arena.dupe(u8, p.removed),
            .request = try arena.dupe(u8, p.request),
            .response = try arena.dupe(u8, p.response),
            .instance_prefix = try arena.dupe(u8, n.instance_prefix),
            .environment_prefix = try arena.dupe(u8, n.environment_prefix),
            .data_directory = try arena.dupe(u8, n.data_directory),
            .device_scheme = try arena.dupe(u8, n.device_scheme),
            .service_type = try arena.dupe(u8, a.service_type),
        },
        .owned = try ownedOf(arena, a),
    };
}

/// Every content type's rules, as one list; the rules themselves `a`'s.
fn ownedOf(arena: std.mem.Allocator, a: @import("app.zig").App) ![]const @import("owned.zig").Owned {
    var out: std.ArrayList(@import("owned.zig").Owned) = .empty;
    for (a.types) |t| try out.appendSlice(arena, t.owned);
    return out.items;
}

/// The longest a string may be, so what's built of them fits a buffer.
pub const max_len = 64;

/// What follows the suite's name in each of its membership's separators,
/// as the app's `batch` to `response` are.
pub const membership_roles = [5][]const u8{ " batch", " frames", " removed", " request", " response" };

/// The longest a suite's name may be, for every separator of it (the
/// longest, a libraries-in-common ask's, `<suite> libraries`) to fit
/// `max_len`.
pub const max_suite_len = max_len - " libraries".len;

/// A separator, built of a name and a role.
pub const Separator = Message(max_len);

/// Strings for a library's membership, which every app of the suite serves
/// and syncs alike: separators of the suite's name (`<suite> batch`); an
/// app's names otherwise.
pub fn membership(arena: std.mem.Allocator, s: *const Strings) !Strings {
    var out = s.*;
    var separators: [membership_roles.len][]const u8 = undefined;
    for (&separators, membership_roles) |*sep, role| sep.* = try std.mem.concat(arena, u8, &.{ s.suite.name, role });
    out.app.batch = separators[0];
    out.app.frames = separators[1];
    out.app.removed = separators[2];
    out.app.request = separators[3];
    out.app.response = separators[4];
    return out;
}

test "a membership's strings: the suite's separators, the app's names" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const m = try membership(arena_state.allocator(), &sample);
    try std.testing.expectEqualStrings("com.example.hal batch", m.app.batch);
    try std.testing.expectEqualStrings("com.example.hal response", m.app.response);
    try std.testing.expectEqualStrings(sample.app.instance_prefix, m.app.instance_prefix);
    try std.testing.expectEqualStrings(sample.suite.device, m.suite.device);
}

/// Bytes built of a few strings and fixed fields, up to `capacity`.
pub fn Message(comptime capacity: usize) type {
    return struct {
        buf: [capacity]u8 = undefined,
        len: usize = 0,

        const Self = @This();

        pub fn of(parts: []const []const u8) Self {
            var m: Self = .{};
            for (parts) |p| m.add(p);
            return m;
        }

        pub fn add(m: *Self, part: []const u8) void {
            @memcpy(m.buf[m.len..][0..part.len], part);
            m.len += part.len;
        }

        pub fn bytes(m: *const Self) []const u8 {
            return m.buf[0..m.len];
        }
    };
}

/// An environment variable's name, NUL-terminated: the app's prefix, then
/// `name` (`DNSSD`).
pub fn environment(arena: std.mem.Allocator, s: *const Strings, name: []const u8) ![:0]const u8 {
    return std.mem.concatWithSentinel(arena, u8, &.{ s.app.environment_prefix, name }, 0);
}

/// Strings for tests alone, as Ferry names no real app.
pub const sample: Strings = .{
    .suite = .{ .name = "com.example.hal", .person = "hal user", .device = "hal device ", .private = "hal private", .pairing = "Hal pairing" },
    .app = .{
        .batch = "hal batch",
        .frames = "hal frames",
        .removed = "hal removed",
        .request = "hal request",
        .response = "hal response",
        .instance_prefix = "hal-",
        .environment_prefix = "HAL_",
        .data_directory = "Hal",
        .device_scheme = "haldevice",
        .service_type = "_hal._tcp",
    },
};

test "a message joins its parts" {
    var m: Message(32) = .of(&.{ "hal ", "batch" });
    m.add("!");
    try std.testing.expectEqualStrings("hal batch!", m.bytes());
}
