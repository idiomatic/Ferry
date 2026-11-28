//! An app, as it gives itself to Ferry: its suite, service type, strings,
//! and content types. Ferry holds no string naming an app or suite but
//! these, so an app's carry over byte for byte, and with them every key and
//! signature made with them.

const std = @import("std");
const content_type = @import("content_type.zig");
const service = @import("service.zig");
const suite_name = @import("suite_name.zig");
const strings_ = @import("strings.zig");

/// The separators that keep a suite's identities and certificates apart
/// from every other suite's, prefixed to what's hashed or signed: its name
/// and each role (`Suite.separators`).
pub const SuiteSeparators = struct {
    /// Derives a person's seed from a device's (`"<suite> person"`).
    person: []const u8,
    /// Begins what a device's certificate signs (`"<suite> device"`).
    device: []const u8,
    /// Begins what a private stream's certificate signs, and derives its
    /// seed from a device's (`"<suite> private"`).
    private: []const u8,
    /// Begins pairing's generator, and, with ` secrets` and ` reply` after
    /// it, what its sealed messages bind (`"<suite> pairing"`).
    pairing: []const u8,
};

pub const Suite = struct {
    /// In reverse DNS, its embedder's, never another's: its Keychain access
    /// group, identity directory, and app group (`group.<name>`).
    name: []const u8,

    /// Its separators: its name and each role, built in `buffers`.
    pub fn separators(self: Suite, buffers: *[4]strings_.Separator) SuiteSeparators {
        const roles = [4][]const u8{ " person", " device", " private", " pairing" };
        for (buffers, roles) |*b, role| b.* = .of(&.{ self.name, role });
        return .{ .person = buffers[0].bytes(), .device = buffers[1].bytes(), .private = buffers[2].bytes(), .pairing = buffers[3].bytes() };
    }
};

/// The separators that keep an app's collections' batches, seals, and
/// requests apart from other apps': its service type's name and each role
/// (`_hal._tcp`, `"hal batch"`, `App.separators`).
pub const AppSeparators = struct {
    /// Begins what a batch's signature covers.
    batch: []const u8,
    /// Seals a sync's frames.
    frames: []const u8,
    /// Begins what a removal's signature covers.
    removed: []const u8,
    /// Begins what a sync request's signature covers.
    request: []const u8,
    /// Seals a sync's response.
    response: []const u8,
};

/// The names an app gives itself by.
pub const AppStrings = struct {
    /// Before a device's DNS-SD instance name (`hal-`).
    instance_prefix: []const u8,
    /// Before each of its environment variables, uppercase, ending `_`
    /// (`HAL_`, so `HAL_DATA`).
    environment_prefix: []const u8,
    /// Its data directory's name, in the platform's place for it, lowercase
    /// under XDG (`Hal`, so `~/.local/share/hal`).
    data_directory: []const u8,
    /// The URL scheme of a device's own source (`haldevice`, so
    /// `haldevice://<key>/<path>/`), stored in the source's URL, which its ID
    /// hashes: a lowercase letter, then lowercase letters, digits, `+`, `-`,
    /// and `.`, never `http` or `https`.
    device_scheme: []const u8,
};

pub const App = struct {
    /// The suite whose identity and libraries it shares.
    suite: Suite,
    /// Its DNS-SD service type as released, which its collections' IDs
    /// derive from; for now, devices advertise and browse for `_ferry._tcp`
    /// alone (`service.channel`).
    service_type: []const u8,
    strings: AppStrings,
    /// Its content types; several only for an app gathering them.
    types: []const content_type.ContentType,
    /// The name of the list every person has first, until they rename it,
    /// as the app calls it ("Watchlist"): Ferry names no content.
    first_list: []const u8,
    /// Its fields renamed with the split (`{ old, new }`), which migrating a
    /// build's replica from before it renames.
    renamed_fields: []const [2][]const u8 = &.{},
    /// What a session's version answers: its build, as `ferry.build.answer`
    /// makes it (its bytes unread); empty for none.
    build: []const u8 = "",

    pub const Invalid = content_type.Conflict || error{ Suite, ServiceType, Strings };

    /// Its separators: its service type's name and each role, built in
    /// `buffers`.
    pub fn separators(self: App, buffers: *[5]strings_.Separator) AppSeparators {
        const name = service.name(self.service_type);
        for (buffers, strings_.membership_roles) |*b, role| b.* = .of(&.{ name, role });
        return .{ .batch = buffers[0].bytes(), .frames = buffers[1].bytes(), .removed = buffers[2].bytes(), .request = buffers[3].bytes(), .response = buffers[4].bytes() };
    }

    /// Refuses an app Ferry can't serve: a suite not in reverse DNS; a
    /// service type RFC 6335 refuses; names ill formed, or separators empty,
    /// over 64 bytes, or one beginning another (so none can pass for
    /// another); or content types' prefixes ill formed or meeting Ferry's
    /// or each other's. Opening checks it first.
    pub fn check(self: App) Invalid!void {
        if (!suite_name.valid(self.suite.name) or self.suite.name.len > strings_.max_suite_len) return error.Suite;
        if (!service.valid(self.service_type) or std.mem.eql(u8, self.service_type, service.channel)) return error.ServiceType;
        if (!self.stringsValid()) return error.Strings;
        if (self.first_list.len == 0 or self.first_list.len > 1024 or !std.unicode.utf8ValidateSlice(self.first_list)) return error.Strings;
        try content_type.check(self.types);
    }

    const suite_roles = strings_.membership_roles ++ .{@import("../library/signed.zig").role};

    /// Every separator: the suite's, the app's, the suite's membership's
    /// (`<name> batch` and on), and a signed request's (`<name> signed`,
    /// signed.zig), built in `buffers`.
    fn all(self: App, buffers: *Buffers) [9 + suite_roles.len][]const u8 {
        const s = self.suite.separators(&buffers.suite);
        const a = self.separators(&buffers.app);
        var out: [9 + suite_roles.len][]const u8 = .{ s.person, s.device, s.private, s.pairing, a.batch, a.frames, a.removed, a.request, a.response } ++ @as([suite_roles.len][]const u8, @splat(""));
        for (&buffers.membership, suite_roles, 9..) |*b, role, i| {
            b.* = .of(&.{ self.suite.name, role });
            out[i] = b.bytes();
        }
        return out;
    }

    const Buffers = struct {
        suite: [4]strings_.Separator = undefined,
        app: [5]strings_.Separator = undefined,
        membership: [suite_roles.len]strings_.Separator = undefined,
    };

    fn stringsValid(self: App) bool {
        var buffers: Buffers = .{};
        const every = self.all(&buffers);
        for (every, 0..) |x, i| {
            if (x.len == 0 or x.len > strings_.max_len) return false;
            for (every, 0..) |y, j| {
                if (i != j and std.mem.startsWith(u8, x, y)) return false;
            }
        }
        const a = self.strings;
        return lettered(a.environment_prefix, .upper, '_') and
            printable(a.instance_prefix) and
            directoryName(a.data_directory) and
            scheme(a.device_scheme);
    }
};

const Case = enum { lower, upper };

/// Letters of `case`, digits, and `end`, ending with `end`.
fn lettered(text: []const u8, case: Case, end: u8) bool {
    if (text.len < 2 or text[text.len - 1] != end) return false;
    for (text) |c| {
        const letter = switch (case) {
            .lower => std.ascii.isLower(c),
            .upper => std.ascii.isUpper(c),
        };
        if (!letter and !std.ascii.isDigit(c) and c != end) return false;
    }
    return true;
}

fn printable(text: []const u8) bool {
    if (text.len == 0) return false;
    for (text) |c| if (c < 0x20 or c == 0x7f) return false;
    return true;
}

/// A URL scheme (RFC 3986), lowercase, but the web's own.
fn scheme(text: []const u8) bool {
    if (text.len == 0 or !std.ascii.isLower(text[0])) return false;
    for (text) |c| if (!std.ascii.isLower(c) and !std.ascii.isDigit(c) and c != '+' and c != '-' and c != '.') return false;
    return !std.mem.eql(u8, text, "http") and !std.mem.eql(u8, text, "https");
}

fn directoryName(text: []const u8) bool {
    if (!printable(text) or std.mem.eql(u8, text, ".") or std.mem.eql(u8, text, "..")) return false;
    return std.mem.indexOfAny(u8, text, "/\\:") == null;
}

const sample = @import("sample.zig").sample;
const sample_app = @import("sample.zig").app;

test "the sample app passes its check" {
    try sample_app.check();
}

test "an app is refused for its suite, its service type, or its content types' prefixes" {
    var a = sample_app;
    a.suite.name = "sample";
    try std.testing.expectError(error.Suite, a.check());
    // Too long for its membership's separators.
    a.suite.name = "org." ++ @as([strings_.max_suite_len - 4 + 1]u8, @splat('a'));
    try std.testing.expectError(error.Suite, a.check());
    a = sample_app;
    a.service_type = "_a--b._tcp";
    try std.testing.expectError(error.ServiceType, a.check());
    a.service_type = "_ferry._tcp";
    try std.testing.expectError(error.ServiceType, a.check());
    a = sample_app;
    a.types = &.{ sample, sample };
    try std.testing.expectError(error.SharedPrefix, a.check());
    const core: content_type.ContentType = .{ .name = "core", .prefixes = &.{"names/"} };
    a.types = &.{core};
    try std.testing.expectError(error.ReservedPrefix, a.check());
}

test "an app is refused for names ill formed" {
    var a = sample_app;
    a.strings.environment_prefix = "SAMPLE";
    try std.testing.expectError(error.Strings, a.check());
    a = sample_app;
    a.strings.data_directory = "../Sample";
    try std.testing.expectError(error.Strings, a.check());
    for ([_][]const u8{ "", "https", "Sample", "2sample", "sample device" }) |bad| {
        a = sample_app;
        a.strings.device_scheme = bad;
        try std.testing.expectError(error.Strings, a.check());
    }
}

test "separators of the suite's name and the service type's" {
    var suite: [4]strings_.Separator = undefined;
    var app: [5]strings_.Separator = undefined;
    const s = sample_app.suite.separators(&suite);
    const a = sample_app.separators(&app);
    try std.testing.expectEqualStrings("org.example.sample person", s.person);
    try std.testing.expectEqualStrings("org.example.sample pairing", s.pairing);
    try std.testing.expectEqualStrings("sample batch", a.batch);
    try std.testing.expectEqualStrings("sample response", a.response);
}
