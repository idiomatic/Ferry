//! Tests of what downloading a title, season, or item would fetch ([keep.zig](keep.zig)).

const std = @import("std");
const Fixture = @import("../fixture.zig").Fixture;
const video = @import("../video/video.zig");
const sources_ = @import("freight").sources;
const download = @import("freight").download;
const keep = @import("keep.zig");
const testkit = @import("freight").testkit;

test "a title's, season's, or item's files, in the quality most have" {
    const testing = std.testing;
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const fx = try Fixture.open(std.testing.io);
    defer fx.close();
    const r = fx.replica();
    const id = try video.addSource(fx.c, "http://nas/tv/", .{});
    const held_field = try std.fmt.allocPrint(arena, "held:{s}", .{&id});
    try r.write(2, "t/s/firefly/-", "name", "Firefly");
    try r.write(2, "t/s/firefly/-/e/s01e01/r/720p", held_field, "Firefly/S01E01 720p.mkv\t100\t1");
    try r.write(2, "t/s/firefly/-/e/s01e01/r/1080p", held_field, "Firefly/S01E01 1080p.mkv\t200\t1");
    try r.write(2, "t/s/firefly/-/e/s01e02/r/1080p", held_field, "Firefly/S01E02 1080p.mkv\t200\t1");
    try r.write(2, "t/s/firefly/-/e/s02e01/r/1080p", held_field, "Firefly/S02E01 1080p.mkv\t200\t1");
    try r.write(2, "t/s/firefly/-/e/s01e03/r/1080p", held_field, "../../etc/passwd\t200\t1");

    const season = try keep.plan(fx.c, arena, "t/s/firefly/-/e/s01", null);
    try testing.expectEqual(2, season.len);
    try testing.expectEqualStrings("Firefly/S01E01 1080p.mkv", season[0].path);
    try testing.expectEqualStrings("http://nas/tv/Firefly/S01E01%201080p.mkv", season[0].urls[0]);
    try testing.expectEqual(3, (try keep.plan(fx.c, arena, "t/s/firefly/-", null)).len);
    const one = try keep.plan(fx.c, arena, "t/s/firefly/-/e/s01e01", "720p");
    try testing.expectEqual(1, one.len);
    try testing.expectEqual(100, one[0].size);
    // Those without 720p come in the nearest quality: none lower, so 1080p.
    const all = try keep.plan(fx.c, arena, "t/s/firefly/-", "720p");
    try testing.expectEqual(3, all.len);
    try testing.expectEqualStrings("1080p", @import("../video/titles.zig").copyOf(all[1].key).?.quality);
    // A version with parts and a whole file: its key, the whole alone; a
    // version of parts alone, its parts.
    try r.write(2, "t/m/gandhi/1982/v/-/r/1080p", held_field, "Gandhi (1982).m4v\t300\t1");
    try r.write(2, "t/m/gandhi/1982/v/-/p/1/r/1080p", held_field, "Gandhi (1982) - Part 1.m4v\t150\t1");
    try r.write(2, "t/m/gandhi/1982/v/-/p/2/r/1080p", held_field, "Gandhi (1982) - Part 2.m4v\t150\t1");
    try r.write(2, "t/m/gandhi/1982/v/extended/p/1/r/1080p", held_field, "Gandhi (1982) - Extended Part 1.m4v\t150\t1");
    try r.write(2, "t/m/gandhi/1982/v/extended/p/2/r/1080p", held_field, "Gandhi (1982) - Extended Part 2.m4v\t150\t1");
    try testing.expectEqual(1, (try keep.plan(fx.c, arena, "t/m/gandhi/1982/v/-", null)).len);
    try testing.expectEqual(2, (try keep.plan(fx.c, arena, "t/m/gandhi/1982/v/extended", null)).len);
    try testing.expectEqual(5, (try keep.plan(fx.c, arena, "t/m/gandhi/1982", null)).len);
    try testing.expectError(error.NotFound, keep.plan(fx.c, arena, "t/s/serenity/2005", null));
}

test "Freight's planner through video's items: servers before other devices' downloads, one held here alone kept, and sizes by this device's own records" {
    const testing = std.testing;
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const fx = try Fixture.open(std.testing.io);
    defer fx.close();
    const f = @import("../app/app.zig").freight(fx.c);
    const nas = try video.addSource(fx.c, "http://nas/tv/", .{});
    // Another device's downloads (a phone's, served only while its app is
    // at the front).
    const phone = try video.addSource(fx.c, "http://phone.local:8008/downloads/", .{});
    try fx.c.setField(try std.fmt.allocPrint(arena, "sources/{s}", .{&phone}), "managed", "1");
    const downloads = try std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    try download.configure(f, arena, downloads, "http://hal.local:8008/downloads/");
    const own = (try download.settings(f, arena)).?.source.id;
    const at = struct {
        fn field(a: std.mem.Allocator, id: []const u8) ![]const u8 {
            return std.fmt.allocPrint(a, sources_.copy_field ++ "{s}", .{id});
        }
    };
    try fx.c.setField("t/s/firefly/-", "name", "Firefly");
    // The first episode on the phone, as recorded first, and the NAS; the
    // second on the phone alone; the third in this device's downloads alone,
    // held here.
    try fx.c.setField("t/s/firefly/-/e/s01e01/r/1080p", try at.field(arena, &phone), "Firefly/S01E01.mp4\t1000\t1");
    try fx.c.setField("t/s/firefly/-/e/s01e01/r/1080p", try at.field(arena, &nas), "Firefly/S01E01.mp4\t1000\t1");
    try fx.c.setField("t/s/firefly/-/e/s01e02/r/1080p", try at.field(arena, &phone), "Firefly/S01E02.mp4\t2000\t1");
    try fx.c.setField("t/s/firefly/-/e/s01e03/r/1080p", try at.field(arena, &own), "Firefly/S01E03.mp4\t3000\t1");
    try fx.c.setLocal(download.file_prefix ++ "t/s/firefly/-/e/s01e03/r/1080p", "Firefly/S01E03.mp4\t3000");

    const files = try keep.plan(fx.c, arena, "t/s/firefly/-/e/s01", null);
    try testing.expectEqual(3, files.len);
    try testing.expectEqual(2, files[0].urls.len);
    try testing.expectEqualStrings("http://nas/tv/Firefly/S01E01.mp4", files[0].urls[0]);
    try testing.expectEqualStrings("http://phone.local:8008/downloads/Firefly/S01E01.mp4", files[0].urls[1]);
    try testing.expectEqualStrings("http://phone.local:8008/downloads/Firefly/S01E02.mp4", files[1].urls[0]);
    try testing.expectEqual(0, files[2].urls.len);
    // What's needed, by this device's own records: the third's here.
    try testing.expectEqual(keep.Size{ .size = 6000, .needed = 3000 }, try keep.sizeOf(fx.c, arena, "t/s/firefly/-/e/s01", .{ .files = null }));
    // The first held here too, of its size: not needed either.
    try fx.c.setLocal(download.file_prefix ++ "t/s/firefly/-/e/s01e01/r/1080p", "Firefly/S01E01.mp4\t1000");
    try testing.expectEqual(keep.Size{ .size = 6000, .needed = 2000 }, try keep.sizeOf(fx.c, arena, "t/s/firefly/-/e/s01", .{ .files = null }));
}
