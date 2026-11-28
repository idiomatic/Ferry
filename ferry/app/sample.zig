//! A content type and app for tests alone, as Ferry names no real one:
//! notes, keyed under `s/`, in an example suite with strings of its own.

const std = @import("std");
const content_type = @import("content_type.zig");
const App = @import("app.zig").App;

pub const sample: content_type.ContentType = .{ .name = "sample", .prefixes = &.{ "s/", "su/" } };

pub const app: App = .{
    .suite = .{ .name = "org.example.sample" },
    .service_type = "_sample._tcp",
    .strings = .{
        .instance_prefix = "sample-",
        .environment_prefix = "SAMPLE_",
        .data_directory = "Sample",
        .device_scheme = "sampledevice",
    },
    .types = &.{sample},
    .first_list = "Favorites",
};

test "the sample's prefixes pass Ferry's check" {
    try content_type.check(&.{sample});
}
