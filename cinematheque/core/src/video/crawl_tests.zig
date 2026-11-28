//! Crawling's tests, through Ferry's Freight and video: a crawl
//! records when, reuses listings, and keeps an unplugged folder's copies.

const std = @import("std");
const Db = @import("ferry").api.Collection;
const Fixture = @import("../fixture.zig").Fixture;
const Io = std.Io;
const crawl = @import("freight").crawl;
const sources_ = @import("freight").sources;
const titles = @import("titles.zig");
const video = @import("video.zig");
const naming = @import("naming.zig");
const testkit = @import("freight").testkit;
/// Freight over a collection, as Cinematheque gives it.
const freightOf = @import("../app/app.zig").freight;
const testing = std.testing;
const Source = sources_.Source;
const sources = sources_.sources;
const CrawlStats = video.CrawlStats;
const unavailable_expiry_ms = sources_.unavailable_expiry_ms;
const detail = titles.detail;
const addSource = sources_.addSource;
const crawlSource = video.crawlSource;
const crawlSourceAfresh = video.crawlSourceAfresh;
const crawlEvery = sources_.crawlEvery;
const setCrawlEvery = sources_.setCrawlEvery;
const crawlWindow = sources_.crawlWindow;
const countCopies = sources_.countCopies;
const removeUnavailable = sources_.removeUnavailable;
const unavailableDirs = sources_.unavailableDirs;
const recordServed = sources_.recordServed;

test "a crawl records when it was, so refreshes not asked for skip it for a day" {
    const io = std.testing.io;
    const gpa = std.testing.allocator;
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const served = try testkit.Served.start(arena, "");
    defer served.stop();
    const dir = served.tmp.dir;
    try dir.writeFile(io, .{ .sub_path = "Alien (1979).mp4", .data = "x" });

    const fx = try Fixture.open(std.testing.io);
    defer fx.close();
    _ = try video.addSource(fx.c, served.url, .{});
    try std.testing.expectEqual(@as(?u64, 24), try crawlEvery(fx.c, arena));
    try setCrawlEvery(fx.c, 0);
    try std.testing.expectEqual(@as(?u64, null), try crawlEvery(fx.c, arena));
    try setCrawlEvery(fx.c, 3);
    try std.testing.expectEqual(@as(?u64, 3), try crawlEvery(fx.c, arena));
    const window = crawlWindow(io, 24);
    try std.testing.expect(window >= 23 * 3600 * 1000 and window <= 25 * 3600 * 1000);
    try std.testing.expect(!(try sources(freightOf(fx.c), arena))[0].crawledLately(1000, window));
    const before = fx.c.now();
    _ = try crawlSource(fx.c, io, arena, &served.client, (try sources(freightOf(fx.c), arena))[0], 4);
    const source = (try sources(freightOf(fx.c), arena))[0];
    // Marked as it was crawled, by the collection's clock.
    try std.testing.expect(source.crawled_ms >= before and source.crawled_ms <= fx.c.now());
    const at = source.crawled_ms;
    try std.testing.expect(source.crawledLately(at + window - 1, window));
    try std.testing.expect(!source.crawledLately(at + window, window));
}

test "a full crawl sees a file rewritten in place, which reusing listings misses" {
    const io = std.testing.io;
    const gpa = std.testing.allocator;
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const served = try testkit.Served.startWithoutIndex(arena, "");
    defer served.stop();
    const dir = served.tmp.dir;
    try dir.createDirPath(io, "Movies");
    try dir.writeFile(io, .{ .sub_path = "Movies/Alien (1979).mp4", .data = "x" });
    const fx = try Fixture.open(std.testing.io);
    defer fx.close();
    _ = try video.addSource(fx.c, served.url, .{});
    const source = (try sources(freightOf(fx.c), arena))[0];
    _ = try crawlSource(fx.c, io, arena, &served.client, source, 1);
    // Retagged: rewritten in place, its directory's time unchanged.
    try dir.writeFile(io, .{ .sub_path = "Movies/Alien (1979).mp4", .data = "xyz" });
    const reused = try crawlSource(fx.c, io, arena, &served.client, source, 1);
    try std.testing.expectEqual(@as(usize, 1), reused.crawl.skipped);
    try std.testing.expectEqual(@as(usize, 0), reused.ingest.copies_changed);
    const full = try crawlSourceAfresh(fx.c, io, arena, &served.client, source, 1);
    try std.testing.expectEqual(@as(usize, 0), full.crawl.skipped);
    try std.testing.expectEqual(@as(usize, 1), full.ingest.copies_changed);
}

test "an unplugged directory is unavailable, its copies kept; a deleted one's go" {
    const io = std.testing.io;
    const gpa = std.testing.allocator;
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const served = try testkit.Served.start(arena, "");
    defer served.stop();
    const dir = served.tmp.dir;
    const fx = try Fixture.open(std.testing.io);
    defer fx.close();

    // Two drives' mount points, served without an INDEX, so listings stay live.
    try dir.createDirPath(io, "a");
    try dir.createDirPath(io, "b");
    try dir.writeFile(io, .{ .sub_path = "a/Alien (1979).mp4", .data = "x" });
    try dir.writeFile(io, .{ .sub_path = "b/Brazil (1985).mp4", .data = "x" });
    _ = try video.addSource(fx.c, served.url, .{});
    const source = (try sources(freightOf(fx.c), arena))[0];
    const t = std.testing;
    // Each crawl reads every listing afresh: within one second, a reused
    // one would look unchanged.
    const Fresh = struct {
        fn crawl(rr: *Db, io_: Io, a: std.mem.Allocator, c: *std.http.Client, rp: Source) !CrawlStats {
            return crawlSourceAfresh(rr, io_, a, c, rp, 1);
        }
    };

    _ = try Fresh.crawl(fx.c, io, arena, &served.client, source);
    try t.expectEqual(@as(i64, 2), try countCopies(fx.c, arena, source));
    // b unplugged: its mount point lists empty. One marker; its copy kept.
    // (Moved aside, hidden, so it comes back with its time unchanged.)
    try dir.rename("b/Brazil (1985).mp4", dir, ".Brazil (1985).mp4", io);
    var stats = (try Fresh.crawl(fx.c, io, arena, &served.client, source)).ingest;
    try t.expectEqual(@as(usize, 1), stats.unavailable);
    try t.expectEqual(@as(usize, 0), stats.copies_removed);
    try t.expectEqual(@as(i64, 2), try countCopies(fx.c, arena, source));
    var gone = try unavailableDirs(fx.c, arena, &source.id);
    try t.expectEqual(@as(usize, 1), gone.len);
    try t.expectEqualStrings("b", gone[0].dir);
    try t.expect(gone[0].since_ms > 0 and gone[0].since_ms <= fx.c.now());
    const shown = (try detail(fx.c, arena, "t/m/brazil/1985")).?;
    try t.expect(shown.items.items[0].qualities.items[0].copies.items[0].unavailable);
    // Plugged back in: the marker goes, and nothing else changes.
    try dir.rename(".Brazil (1985).mp4", dir, "b/Brazil (1985).mp4", io);
    stats = (try Fresh.crawl(fx.c, io, arena, &served.client, source)).ingest;
    try t.expectEqual(@as(usize, 0), stats.unavailable);
    try t.expectEqual(@as(usize, 0), stats.copies_added + stats.copies_changed);
    try t.expectEqual(@as(usize, 0), (try unavailableDirs(fx.c, arena, &source.id)).len);
    // Deleted, b leaves its parent's listing, and its copy goes.
    try dir.deleteFile(io, "b/Brazil (1985).mp4");
    try dir.deleteDir(io, "b");
    stats = (try Fresh.crawl(fx.c, io, arena, &served.client, source)).ingest;
    try t.expectEqual(@as(usize, 1), stats.copies_removed);
    try t.expectEqual(@as(i64, 1), try countCopies(fx.c, arena, source));
    // The whole source listing nothing is the root unavailable.
    try dir.deleteFile(io, "a/Alien (1979).mp4");
    stats = (try Fresh.crawl(fx.c, io, arena, &served.client, source)).ingest;
    gone = try unavailableDirs(fx.c, arena, &source.id);
    try t.expectEqual(@as(usize, 1), gone.len);
    try t.expectEqualStrings("", gone[0].dir);
    try t.expectEqual(@as(i64, 1), try countCopies(fx.c, arena, source));
    // A year on (its marker aged so, as Freight keeps the
    // collection's time), it's as if deleted.
    const aged = try std.fmt.allocPrint(arena, "{d}", .{fx.c.now() - unavailable_expiry_ms - 1});
    try fx.replica().write(fx.c.now() + 1, try std.fmt.allocPrint(arena, "sources/{s}", .{&source.id}), "absent:", aged);
    stats = (try Fresh.crawl(fx.c, io, arena, &served.client, source)).ingest;
    try t.expectEqual(@as(usize, 1), stats.copies_removed);
    try t.expectEqual(@as(usize, 0), (try unavailableDirs(fx.c, arena, &source.id)).len);
    // Forgotten by hand, too.
    try dir.writeFile(io, .{ .sub_path = "a/Alien (1979).mp4", .data = "x" });
    _ = try Fresh.crawl(fx.c, io, arena, &served.client, source);
    try dir.deleteFile(io, "a/Alien (1979).mp4");
    _ = try Fresh.crawl(fx.c, io, arena, &served.client, source);
    try t.expectEqual(@as(usize, 1), try removeUnavailable(fx.c, arena, source, "/"));
    try t.expectEqual(@as(i64, 0), try countCopies(fx.c, arena, source));
    try t.expectEqual(@as(usize, 0), (try unavailableDirs(fx.c, arena, &source.id)).len);

    // A folder served at a path of its own (as the apps serve theirs) that
    // goes altogether, as a share unmounted: it lists empty, so it's
    // unavailable, its copies kept, and back again once it returns.
    try dir.createDirPath(io, "share");
    try dir.writeFile(io, .{ .sub_path = "share/Casablanca (1942).mp4", .data = "x" });
    var folders: @import("freight").folders.Folders = try .init(io, gpa, &.{.{ .prefix = "movies", .path = try std.fmt.allocPrint(arena, "{s}/share", .{served.root}) }}, .{});
    defer folders.deinit();
    var folder: @import("ferry").net.host.Host = .{ .io = io, .gpa = gpa, .options = .{ .port = 0, .answers = .{ .http = .{ .handler = folders.handler() } } } };
    try folder.start();
    defer folder.stop();
    _ = try video.addSource(fx.c, try std.fmt.allocPrint(arena, "http://127.0.0.1:{d}/movies/", .{folder.port}), .{});
    const share = for (try sources(freightOf(fx.c), arena)) |rp| {
        if (std.mem.endsWith(u8, rp.url, "/movies/")) break rp;
    } else unreachable;
    _ = try Fresh.crawl(fx.c, io, arena, &served.client, share);
    try t.expectEqual(@as(i64, 1), try countCopies(fx.c, arena, share));
    try dir.rename("share", dir, "share-away", io);
    stats = (try Fresh.crawl(fx.c, io, arena, &served.client, share)).ingest;
    try t.expectEqual(@as(usize, 1), stats.unavailable);
    try t.expectEqual(@as(i64, 1), try countCopies(fx.c, arena, share));
    try t.expectEqualStrings("", (try unavailableDirs(fx.c, arena, &share.id))[0].dir);
    try dir.rename("share-away", dir, "share", io);
    stats = (try Fresh.crawl(fx.c, io, arena, &served.client, share)).ingest;
    try t.expectEqual(@as(usize, 0), stats.unavailable);
    try t.expectEqual(@as(usize, 0), (try unavailableDirs(fx.c, arena, &share.id)).len);
}

test "a device's own source is reached where it serves, a new port changing only that" {
    const io = std.testing.io;
    const gpa = std.testing.allocator;
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const served = try testkit.Served.start(arena, "");
    defer served.stop();
    const dir = served.tmp.dir;
    const url = @import("freight").url;
    const fx = try Fixture.open(std.testing.io);
    defer fx.close();
    const r = fx.replica();
    try dir.writeFile(io, .{ .sub_path = "Alien (1979).mp4", .data = "x" });
    try dir.writeFile(io, .{ .sub_path = "Brazil (1985).mkv", .data = "x" });
    const t = std.testing;

    // Unreached until the device says where it serves.
    const me = r.device();
    const id = try video.addSource(fx.c, try url.deviceSource(arena, @import("../app/app.zig").freight_app.device_scheme, me, "/"), .{ .quality = .{ .named = "1080p" } });
    try t.expect((try sources(freightOf(fx.c), arena))[0].at() == null);
    // Said, it's reached there; a port changing is one field, the source
    // the same; and it crawls as before, its copies unchanged.
    try recordServed(fx.c, arena, served.url);
    _ = try crawlSourceAfresh(fx.c, io, arena, &served.client, (try sources(freightOf(fx.c), arena))[0], 1);
    try recordServed(fx.c, arena, "http://127.0.0.1:1/");
    try recordServed(fx.c, arena, served.url);
    const now = try sources(freightOf(fx.c), arena);
    try t.expectEqualSlices(u8, &id, &now[0].id);
    try t.expectEqualStrings(served.url, now[0].at().?);
    const stats = (try crawlSourceAfresh(fx.c, io, arena, &served.client, now[0], 1)).ingest;
    try t.expectEqual(@as(usize, 0), stats.copies_added + stats.copies_changed + stats.copies_removed);
    try t.expectEqual(@as(i64, 2), try countCopies(fx.c, arena, now[0]));
}

test "qualities come from the source, or else from the file's name, or its folders'" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    // Parses share nothing with each other but their scratch space.
    var scratch: [3][512]u8 = undefined;
    const sd = naming.parse("Movies/Alien (1979)/Alien (1979) - 720p.mkv", &scratch[0]);
    const uhd = naming.parse("Movies/Alien (1979)/Alien (1979) - 4K HDR.mkv", &scratch[1]);
    try testing.expectEqualStrings((try titles.keys(a, sd)).item, (try titles.keys(a, uhd)).item);
    try testing.expectEqualStrings("720p", try titles.qualityOf(a, .{}, sd, null));
    try testing.expectEqualStrings("2160p-hdr", try titles.qualityOf(a, .{}, uhd, null));
    try testing.expectEqualStrings("very-fast-720p30", try titles.qualityOf(a, .{ .quality = .{ .named = "Very Fast 720p30" } }, uhd, null));
    try testing.expectEqualStrings("-", try titles.qualityOf(a, .{}, naming.parse("Alien (1979).mkv", &scratch[2]), null));
    // By default, names and folders: the nearest that says one, a folder by
    // its whole name, unless it reads as a title's.
    const Case = struct { []const u8, []const u8, []const u8 };
    for ([_]Case{
        .{ "Video/TV Shows/1080p/30 Rock/30 Rock 101 Pilot.mkv", "Video/TV Shows/30 Rock/30 Rock 101 Pilot.mkv", "1080p" },
        .{ "HQ 1080p30 Surround/Firefly/Season 01/Firefly S01E02.m4v", "Firefly/Season 01/Firefly S01E02.m4v", "hq-1080p30-surround" },
        .{ "Downloaded 1080p/Hamilton.2020.2160p.WEBRip.x264.mp4", "Downloaded 1080p/Hamilton.2020.2160p.WEBRip.x264.mp4", "2160p-web-h264" },
        .{ "Very Fast 720p30/Madame Web (2024).m4v", "Madame Web (2024).m4v", "very-fast-720p30" },
        .{ "TV Shows/30 Rock (2006) 1080p/30 Rock 101 Pilot.mkv", "TV Shows/30 Rock (2006) 1080p/30 Rock 101 Pilot.mkv", "1080p" },
        .{ "Video/Alien (1979).mkv", "Video/Alien (1979).mkv", "-" },
    }) |c| {
        const layout: video.Layout = .{};
        const at = try titles.named(a, layout, c[0]);
        try testing.expectEqualStrings(c[1], at.path);
        try testing.expectEqualStrings(c[2], try titles.qualityOf(a, layout, naming.parse(at.path, &scratch[2]), at.folder));
    }
}
