//! What an app gives Freight, and Freight over a collection with it.

const std = @import("std");
const api = @import("ferry").api;

/// What an app gives Freight: its names that only Freight uses.
pub const App = struct {
    /// The URL scheme of a device's own source (`haldevice`, so
    /// `haldevice://<key>/<path>/`), stored in the source's URL, which its ID
    /// hashes, so it never changes once released: a lowercase letter, then
    /// lowercase letters, digits, `+`, `-`, and `.`, never `http` or `https`.
    device_scheme: []const u8,

    /// Refuses an app whose device scheme is ill formed.
    pub fn check(a: App) error{DeviceScheme}!void {
        const s = a.device_scheme;
        if (s.len == 0 or !std.ascii.isLower(s[0])) return error.DeviceScheme;
        for (s) |c| if (!std.ascii.isLower(c) and !std.ascii.isDigit(c) and c != '+' and c != '-' and c != '.') return error.DeviceScheme;
        if (std.mem.eql(u8, s, "http") or std.mem.eql(u8, s, "https")) return error.DeviceScheme;
    }
};

/// Freight over a collection (or a reader), with its app's names: what
/// Freight's functions that resolve or add sources take.
pub const Freight = struct {
    collection: *api.Collection,
    app: App,

    /// `collection` with `app`, checked.
    pub fn init(collection: *api.Collection, app: App) error{DeviceScheme}!Freight {
        try app.check();
        return .{ .collection = collection, .app = app };
    }

    /// The same app's Freight over another collection of the library (a
    /// reader, or one of a fetcher's own).
    pub fn over(f: Freight, collection: *api.Collection) Freight {
        return .{ .collection = collection, .app = f.app };
    }
};

/// The app tests give, as Freight names no real one.
pub const sample: App = .{ .device_scheme = "sampledevice" };

test "an app is refused for its device scheme ill formed" {
    try sample.check();
    for ([_][]const u8{ "", "https", "http", "Sample", "2sample", "sample device", "sample/" }) |bad| {
        try std.testing.expectError(error.DeviceScheme, (App{ .device_scheme = bad }).check());
    }
}
