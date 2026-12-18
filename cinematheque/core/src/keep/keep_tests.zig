//! Tests of what downloading a title, season, or item would fetch ([keep.zig](keep.zig)).

const std = @import("std");
const Fixture = @import("../fixture.zig").Fixture;
const video = @import("../video/video.zig");
const sources_ = @import("freight").sources;
const download = @import("freight").download;
const keep = @import("keep.zig");
const testkit = @import("freight").testkit;
const titles = @import("../video/titles.zig");
const race = @import("freight").race;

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

test "a device's quality: the smaller of at least 720p, or the player's, of those it plays and there" {
    const testing = std.testing;
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const fx = try Fixture.open(std.testing.io);
    defer fx.close();
    const r = fx.replica();
    const nas = try video.addSource(fx.c, "http://nas/", .{});
    const held_field = try std.fmt.allocPrint(arena, sources_.copy_field ++ "{s}", .{&nas});
    try r.write(2, "t/s/firefly/-", "name", "Firefly");
    // The first episode in four MP4s and a 720p MKV; the second in 480p and
    // 2160p alone.
    const copies = [_][2][]const u8{
        .{ "e/s01e01/r/480p", "Firefly/S01E01 480p.mp4" },
        .{ "e/s01e01/r/720p", "Firefly/S01E01 720p.mkv" },
        .{ "e/s01e01/r/1080p", "Firefly/S01E01 1080p.mp4" },
        .{ "e/s01e01/r/2160p", "Firefly/S01E01 2160p.m4v" },
        .{ "e/s01e01/r/-", "Firefly/S01E01.mp4" },
        .{ "e/s01e02/r/480p", "Firefly/S01E02 480p.mp4" },
        .{ "e/s01e02/r/2160p", "Firefly/S01E02 2160p.mp4" },
    };
    for (copies) |c| try r.write(2, try std.fmt.allocPrint(arena, "t/s/firefly/-/{s}", .{c[0]}), held_field, try std.fmt.allocPrint(arena, "{s}\t1000\t1", .{c[1]}));
    const Got = struct {
        fn qualities(a: std.mem.Allocator, db: anytype, rule: keep.Quality) ![2][]const u8 {
            try (keep.Prefs{ .quality = rule }).save(db, a);
            const files = try keep.plan(db, a, "t/s/firefly/-/e/s01", null);
            return .{ titles.copyOf(files[0].key).?.quality, titles.copyOf(files[1].key).?.quality };
        }
    };
    // Smaller: 1080p, as 720p's an MKV; the second's 2160p, its least of 720p
    // or more.
    var got = try Got.qualities(arena, fx.c, .{ .smaller = 720 });
    try testing.expectEqualStrings("1080p", got[0]);
    try testing.expectEqualStrings("2160p", got[1]);
    // Of none that high, the least.
    got = try Got.qualities(arena, fx.c, .{ .smaller = 4320 });
    try testing.expectEqualStrings("480p", got[0]);
    // As the player picks on a 1080p display: the most of 1080p or less.
    got = try Got.qualities(arena, fx.c, .{ .playing = 1080 });
    try testing.expectEqualStrings("1080p", got[0]);
    try testing.expectEqualStrings("480p", got[1]);
    // None at or below: the least above.
    got = try Got.qualities(arena, fx.c, .{ .playing = 360 });
    try testing.expectEqualStrings("480p", got[0]);
    // The commonest, as before: one for both.
    got = try Got.qualities(arena, fx.c, .commonest);
    try testing.expectEqualStrings(got[0], got[1]);
}

test "Play's choice and Same as Playing's download, one ranking: a table of copies and devices" {
    const testing = std.testing;
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    // Each row: a display's lines (an iPhone's or Apple TV HD's 1080, a 4K
    // display's 2160), its qualities (label, extension, there or on a drive
    // unplugged), and the one Play plays, as the apps' Swift chose before it
    // asked the core (all but one row alike; the core's downloads then
    // weighed a format before being there, so took the unplugged 1080p).
    const Q = struct { []const u8, []const u8, bool };
    const rows = [_]struct { u32, []const Q, []const u8 }{
        .{ 1080, &.{ .{ "480p", "mp4", true }, .{ "720p", "mkv", true }, .{ "1080p", "mp4", true }, .{ "2160p", "m4v", true }, .{ "-", "mp4", true } }, "1080p" },
        .{ 2160, &.{ .{ "480p", "mp4", true }, .{ "720p", "mkv", true }, .{ "1080p", "mp4", true }, .{ "2160p", "m4v", true }, .{ "-", "mp4", true } }, "2160p" },
        .{ 1080, &.{ .{ "480p", "mp4", true }, .{ "2160p", "mp4", true } }, "480p" },
        .{ 2160, &.{ .{ "480p", "mp4", true }, .{ "2160p", "mp4", true } }, "2160p" },
        .{ 1080, &.{ .{ "720p", "mkv", true }, .{ "480p", "mp4", true } }, "480p" },
        .{ 1080, &.{.{ "1080p", "mkv", true }}, "1080p" },
        .{ 1080, &.{ .{ "1080p", "mp4", false }, .{ "720p", "mkv", true } }, "720p" },
        .{ 1080, &.{ .{ "1080p", "mp4", false }, .{ "720p", "mp4", true } }, "720p" },
        .{ 1080, &.{ .{ "2160p", "mp4", true }, .{ "4320p", "mp4", true } }, "2160p" },
        .{ 2160, &.{ .{ "2160p", "mp4", true }, .{ "4320p", "mp4", true } }, "2160p" },
        .{ 1080, &.{ .{ "-", "mp4", true }, .{ "720p", "mp4", true } }, "720p" },
        .{ 1080, &.{ .{ "-", "mp4", true }, .{ "-", "mkv", true } }, "-" },
        .{ 1080, &.{ .{ "1080p-a", "mp4", true }, .{ "1080p-b", "mp4", true } }, "1080p-a" },
        .{ 1080, &.{ .{ "1080p", "mp4", false }, .{ "720p", "mkv", false } }, "1080p" },
        .{ 1080, &.{ .{ "1080p", "mkv", true }, .{ "720p", "mp4", false }, .{ "480p", "mp4", true } }, "480p" },
        .{ 2160, &.{ .{ "1080p", "mov", true }, .{ "2160p", "mkv", true } }, "1080p" },
        .{ 2160, &.{ .{ "2160p", "mkv", false }, .{ "1080p", "mkv", true } }, "1080p" },
        .{ 1080, &.{ .{ "4k-hdr", "mp4", true }, .{ "1080p", "mp4", true } }, "1080p" },
        .{ 2160, &.{ .{ "4k-hdr", "mp4", true }, .{ "1080p", "mp4", true } }, "4k-hdr" },
    };
    for (rows) |row| {
        const lines, const qs, const want = row;
        var qualities: std.ArrayList(titles.Quality) = .empty;
        for (qs) |q| {
            var t: titles.Quality = .{ .label = q[0] };
            try t.copies.append(arena, .{ .source = "nas", .path = try std.fmt.allocPrint(arena, "Movie/Movie.{s}", .{q[1]}), .size = 1, .mtime = "1", .unavailable = !q[2] });
            try qualities.append(arena, t);
        }
        // A download's, by Same as Playing.
        try testing.expectEqualStrings(want, keep.pick(qualities.items, .{ .playing = lines }).?.label);
        // Play's, as the apps ask (cq_play_rank): the most, the first of equals.
        var best: ?[]const u8 = null;
        var most: i64 = 0;
        for (qualities.items) |q| {
            const w = titles.weight(.{ .playing = lines }, q.weighed(video.height(q.label, q.label)));
            if (best == null or w > most) {
                best = q.label;
                most = w;
            }
        }
        try testing.expectEqualStrings(want, best.?);
    }
}

test "a device's download settings: kept as set, written only as they change" {
    const testing = std.testing;
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const fx = try Fixture.open(std.testing.io);
    defer fx.close();
    try testing.expectEqual(keep.Prefs{}, try keep.Prefs.load(fx.c, arena));
    for ([_]keep.Prefs{
        .{ .quality = .{ .smaller = 720 }, .delete_watched = true },
        .{ .quality = .{ .playing = 1080 } },
        .{ .delete_watched = true },
        .{},
    }) |p| {
        try p.save(fx.c, arena);
        try testing.expectEqual(p, try keep.Prefs.load(fx.c, arena));
    }
    // A word this build doesn't know is passed over.
    try fx.c.setLocal("downloads/prefs", "playing 2160 someday delete-watched");
    try testing.expectEqual(keep.Prefs{ .quality = .{ .playing = 2160 }, .delete_watched = true }, try keep.Prefs.load(fx.c, arena));
}

test "deleting what's watched: a movie downloaded by hand goes once watched, and is no longer wanted; an only copy stays, said" {
    const io = std.testing.io;
    const gpa = std.testing.allocator;
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const served = try testkit.Served.start(arena, "nas");
    defer served.stop();
    const dir = served.tmp.dir;
    const paths = [_][]const u8{ "Alien (1979).mp4", "Brazil (1985).mp4" };
    for (paths) |p| try dir.writeFile(io, .{ .sub_path = try std.fmt.allocPrint(arena, "nas/{s}", .{p}), .data = try arena.alloc(u8, 1000) });
    const fx = try Fixture.open(std.testing.io);
    defer fx.close();
    const r = fx.replica();
    const nas = try video.addSource(fx.c, served.url, .{});
    const nas_field = try std.fmt.allocPrint(arena, sources_.copy_field ++ "{s}", .{&nas});
    const keys = [_][]const u8{ "t/m/alien/1979/v/-", "t/m/brazil/1985/v/-" };
    try r.write(2, "t/m/alien/1979", "name", "Alien");
    try r.write(2, "t/m/brazil/1985", "name", "Brazil");
    for (keys, paths) |k, p| try r.write(2, try std.fmt.allocPrint(arena, "{s}/r/-", .{k}), nas_field, try std.fmt.allocPrint(arena, "{s}\t1000\t1", .{p}));
    const f = @import("../app/app.zig").freight(fx.c);
    try download.configure(f, arena, try std.fmt.allocPrint(arena, "{s}/downloads", .{served.root}), "http://hal.local:8008/downloads/");
    const s = (try download.settings(f, arena)).?;
    try keep.want(fx.c, arena, "t/m/alien/1979", "");
    try keep.want(fx.c, arena, "t/m/brazil/1985", "");
    var memory: race.Memory = .{};
    defer memory.deinit(gpa);
    _ = try download.reconcile(io, gpa, arena, &served.client, &memory, f, null, 5, try keep.planNow(fx.c, arena), 0, null, null);
    try std.testing.expectEqual(2, (try download.held(fx.c, arena, s.source)).len);

    // Both watched; the NAS has lost Brazil, so its download is the only copy.
    try titles.markWatched(fx.c, keys[0]);
    try titles.markWatched(fx.c, keys[1]);
    try r.write(9, try std.fmt.allocPrint(arena, "{s}/r/-", .{keys[1]}), nas_field, "");
    // Not deleting what's watched: both stay, wanted by hand.
    try std.testing.expectEqual(0, (try keep.finishedWith(fx.c, arena, s.source)).len);
    try std.testing.expectEqual(0, (try keep.report(io, fx.c, arena, .{})).kept_watched.len);

    try (keep.Prefs{ .delete_watched = true }).save(fx.c, arena);
    const done = try download.reconcile(io, gpa, arena, &served.client, &memory, f, null, 6, try keep.planNow(fx.c, arena), 0, null, null);
    try std.testing.expectEqual(1, done.deleted);
    const held = try download.held(fx.c, arena, s.source);
    try std.testing.expectEqual(1, held.len);
    try std.testing.expectEqualStrings(keys[1], titles.copyOf(held[0].key).?.item);
    // Alien's no longer wanted, so it doesn't come again.
    try std.testing.expectEqual(@as(?[]const u8, null), try keep.wants.of(fx.c, arena, keys[0]));
    _ = try download.reconcile(io, gpa, arena, &served.client, &memory, f, null, 7, try keep.planNow(fx.c, arena), 0, null, null);
    try std.testing.expectEqual(1, (try download.held(fx.c, arena, s.source)).len);
    // Brazil, the only copy, kept and said.
    const kept = (try keep.report(io, fx.c, arena, .{})).kept_watched;
    try std.testing.expectEqual(1, kept.len);
    try std.testing.expectEqualStrings(keys[1], kept[0]);
}

test "the floor: a download leaves the free space the app reads" {
    const io = std.testing.io;
    const gpa = std.testing.allocator;
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const served = try testkit.Served.start(arena, "nas");
    defer served.stop();
    try served.tmp.dir.writeFile(io, .{ .sub_path = "nas/Alien (1979).mp4", .data = try arena.alloc(u8, 1000) });
    const fx = try Fixture.open(std.testing.io);
    defer fx.close();
    const r = fx.replica();
    const nas = try video.addSource(fx.c, served.url, .{});
    try r.write(2, "t/m/alien/1979", "name", "Alien");
    try r.write(2, "t/m/alien/1979/v/-/r/-", try std.fmt.allocPrint(arena, sources_.copy_field ++ "{s}", .{&nas}), "Alien (1979).mp4\t1000\t1");
    const f = @import("../app/app.zig").freight(fx.c);
    try download.configure(f, arena, try std.fmt.allocPrint(arena, "{s}/downloads", .{served.root}), "http://hal.local:8008/downloads/");
    try keep.want(fx.c, arena, "t/m/alien/1979", "");
    // As iOS's reader would say a nearly full phone: 999 bytes free.
    const volumes = @import("freight").volumes;
    const Full = struct {
        fn free(_: [*:0]const u8) callconv(.c) i64 {
            return 999;
        }
    };
    volumes.readFreeBy(Full.free);
    defer volumes.readFreeBy(null);
    var memory: race.Memory = .{};
    defer memory.deinit(gpa);
    var done = try download.reconcile(io, gpa, arena, &served.client, &memory, f, null, 5, try keep.planNow(fx.c, arena), 0, null, null);
    try std.testing.expectEqual(0, done.fetched);
    try std.testing.expectEqual(1, done.no_room);
    try std.testing.expectEqual(@as(?u64, 999), (try keep.report(io, fx.c, arena, .{})).free);
    volumes.readFreeBy(null);
    done = try download.reconcile(io, gpa, arena, &served.client, &memory, f, null, 6, try keep.planNow(fx.c, arena), 0, null, null);
    try std.testing.expectEqual(1, done.fetched);
}
