//! Describing's tests from files end to end: MP4s served, read, and
//! what's written of them (art.zig).

const std = @import("std");
const Fixture = @import("../fixture.zig").Fixture;
const sources_ = @import("freight").sources;
const video = @import("../video/video.zig");
const mp4 = @import("mp4.zig");
const jpeg = @import("jpeg.zig");
const reach = @import("freight").reach;
const testkit = @import("freight").testkit;
const freightOf = @import("../app/app.zig").freight;
const art = @import("art.zig");
const Cover = art.Cover;
const Crawled = art.Crawled;
const Job = art.Job;
const plan = art.plan;
const planItems = art.planItems;
const run = art.run;
const isUnread = art.isUnread;
const tried = art.tried;

/// A minimal MP4: `ftyp`, then `moov` holding `udta` with a cover, if
/// given, as tagged files have.
fn testMp4(arena: std.mem.Allocator, cover: ?[]const u8) ![]u8 {
    return testMp4Described(arena, cover, null);
}

/// `testMp4`, with a description (`ldes`), if given.
fn testMp4Described(arena: std.mem.Allocator, cover: ?[]const u8, description: ?[]const u8) ![]u8 {
    const covr = if (cover) |c| try testAtom(arena, "covr", try testAtom(arena, "data", try std.mem.concat(arena, u8, &.{ &.{ 0, 0, 0, 13, 0, 0, 0, 0 }, c }))) else "";
    const ldes = if (description) |d| try testText(arena, "ldes", d) else "";
    return testMp4Items(arena, try std.mem.concat(arena, u8, &.{ covr, ldes }));
}

/// A minimal MP4 holding `items`, an `ilst`'s.
fn testMp4Items(arena: std.mem.Allocator, items: []const u8) ![]u8 {
    const ftyp = try testAtom(arena, "ftyp", "M4V \x00\x00\x00\x00");
    const meta = try testAtom(arena, "meta", try std.mem.concat(arena, u8, &.{ &.{ 0, 0, 0, 0 }, try testAtom(arena, "hdlr", &@as([25]u8, @splat(0))), try testAtom(arena, "ilst", items) }));
    return std.mem.concat(arena, u8, &.{ ftyp, try testAtom(arena, "moov", try testAtom(arena, "udta", meta)) });
}

fn testAtom(arena: std.mem.Allocator, kind: []const u8, body: []const u8) ![]u8 {
    var size: [4]u8 = undefined;
    std.mem.writeInt(u32, &size, @intCast(8 + body.len), .big);
    return std.mem.concat(arena, u8, &.{ &size, kind, body });
}

/// A text item, or a freeform one (`----:com.apple.iTunes:<name>`) if
/// `kind` is longer than an atom's.
fn testText(arena: std.mem.Allocator, kind: []const u8, value: []const u8) ![]u8 {
    const data = try testAtom(arena, "data", try std.mem.concat(arena, u8, &.{ &.{ 0, 0, 0, 1, 0, 0, 0, 0 }, value }));
    if (kind.len == 4) return testAtom(arena, kind, data);
    return testAtom(arena, "----", try std.mem.concat(arena, u8, &.{
        try testAtom(arena, "mean", "\x00\x00\x00\x00com.apple.iTunes"),
        try testAtom(arena, "name", try std.mem.concat(arena, u8, &.{ "\x00\x00\x00\x00", kind })),
        data,
    }));
}

test "credits, an artist, and a rating: a movie's on its title, an episode's on it, its series' rating on the series" {
    const io = std.testing.io;
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const served = try testkit.Served.start(arena, "");
    defer served.stop();
    const movi = "<plist><dict><key>directors</key><array><dict><key>name</key><string>Ridley Scott</string></dict></array>" ++
        "<key>cast</key><array><dict><key>name</key><string>Sigourney Weaver</string></dict><dict><key>name</key><string>Tom Skerritt</string></dict></array></dict></plist>";
    try served.tmp.dir.writeFile(io, .{ .sub_path = "Alien (1979).m4v", .data = try testMp4Items(arena, try std.mem.concat(arena, u8, &.{
        try testText(arena, "iTunMOVI", movi),
        try testText(arena, "iTunEXTC", "mpaa|R|400|"),
        try testText(arena, "\xa9ART", "Jerry Goldsmith"),
    })) });
    try served.tmp.dir.createDirPath(io, "Devs");
    try served.tmp.dir.writeFile(io, .{ .sub_path = "Devs/Devs S01E01.m4v", .data = try testMp4Items(arena, try std.mem.concat(arena, u8, &.{
        try testText(arena, "iTunMOVI", movi),
        try testText(arena, "iTunEXTC", "us-tv|TV-MA|600|"),
    })) });
    try served.tmp.dir.writeFile(io, .{ .sub_path = "Brazil (1985).m4v", .data = try testMp4(arena, null) });
    const fx = try Fixture.open(io);
    defer fx.close();
    _ = try video.addSource(fx.c, served.url, .{});
    const source = (try sources_.sources(freightOf(fx.c), arena))[0];
    const crawled = try video.crawlSourceAfresh(fx.c, io, arena, &served.client, source, 1);
    const c = [_]Crawled{.{ .source = source, .entries = crawled.entries }};
    _ = try run(io, fx.c, arena, &served.client, (try plan(fx.c, arena, &c)).jobs, .{ .workers = 1 });
    const reads_ = @import("ferry").testkit.internals.reads;
    const field = struct {
        fn of(f: *Fixture, a: std.mem.Allocator, key: []const u8, name: []const u8) !?[]const u8 {
            return reads_.fieldValue(f.replica(), a, key, name);
        }
    }.of;
    try std.testing.expectEqualStrings("Ridley Scott", (try field(fx, arena, "t/m/alien/1979", "directors")).?);
    try std.testing.expectEqualStrings("Sigourney Weaver\nTom Skerritt", (try field(fx, arena, "t/m/alien/1979", "cast")).?);
    try std.testing.expectEqualStrings("R", (try field(fx, arena, "t/m/alien/1979", "rating")).?);
    try std.testing.expectEqualStrings("Jerry Goldsmith", (try field(fx, arena, "t/m/alien/1979", "artist")).?);
    try std.testing.expectEqual(null, try field(fx, arena, "t/m/alien/1979", "producers"));
    try std.testing.expectEqualStrings("TV-MA", (try field(fx, arena, "t/s/devs/-", "rating")).?);
    try std.testing.expectEqual(null, try field(fx, arena, "t/s/devs/-", "cast"));
    try std.testing.expectEqualStrings("Ridley Scott", (try field(fx, arena, "t/s/devs/-/e/s01e01", "directors")).?);
    // A file saying none of it: nothing written.
    for ([_][]const u8{ "rating", "cast", "directors", "artist" }) |name| try std.testing.expectEqual(null, try field(fx, arena, "t/m/brazil/1985", name));
}

test "audio and subtitle tracks: a movie's on its title, an episode's on it, a line each" {
    const io = std.testing.io;
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const served = try testkit.Served.start(arena, "");
    defer served.stop();
    // ffmpeg's: two sound tracks, named, and two subtitles, one named.
    const file = @embedFile("testdata/tracks.mp4");
    try served.tmp.dir.writeFile(io, .{ .sub_path = "Alien (1979).m4v", .data = file });
    try served.tmp.dir.createDirPath(io, "Devs");
    try served.tmp.dir.writeFile(io, .{ .sub_path = "Devs/Devs S01E01.m4v", .data = file });
    const fx = try Fixture.open(io);
    defer fx.close();
    _ = try video.addSource(fx.c, served.url, .{});
    const source = (try sources_.sources(freightOf(fx.c), arena))[0];
    const crawled = try video.crawlSourceAfresh(fx.c, io, arena, &served.client, source, 1);
    const c = [_]Crawled{.{ .source = source, .entries = crawled.entries }};
    _ = try run(io, fx.c, arena, &served.client, (try plan(fx.c, arena, &c)).jobs, .{ .workers = 1 });
    const reads_ = @import("ferry").testkit.internals.reads;
    for ([_][]const u8{ "t/m/alien/1979", "t/s/devs/-/e/s01e01" }) |key| {
        try std.testing.expectEqualStrings("en\tSurround 5.1\nfr\tCommentary", (try reads_.fieldValue(fx.replica(), arena, key, "audio")).?);
        try std.testing.expectEqualStrings("en\t\nfr\tForced", (try reads_.fieldValue(fx.replica(), arena, key, "subtitles")).?);
    }
    try std.testing.expectEqual(null, try reads_.fieldValue(fx.replica(), arena, "t/s/devs/-", "audio"));
}

test "a file whose metadata can't be read is marked unread, a sidecar's cover too, and kept so; a season's release is its episode's" {
    const io = std.testing.io;
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const served = try testkit.Served.start(arena, "");
    defer served.stop();
    const dir = served.tmp.dir;
    try dir.writeFile(io, .{ .sub_path = "Brazil (1985).mkv", .data = "not an mp4" });
    try dir.writeFile(io, .{ .sub_path = "Contact (1997).m4v", .data = "not an mp4 either" });
    try dir.createDirPath(io, "Heat (1995)");
    try dir.writeFile(io, .{ .sub_path = "Heat (1995)/Heat (1995).mkv", .data = "not an mp4" });
    try dir.writeFile(io, .{ .sub_path = "Heat (1995)/poster.jpg", .data = @embedFile("testdata/pattern.jpg") });
    try dir.writeFile(io, .{ .sub_path = "Alien (1979).m4v", .data = try testMp4(arena, null) });
    try dir.createDirPath(io, "Devs");
    try dir.writeFile(io, .{ .sub_path = "Devs/Devs S02E01.m4v", .data = try testMp4Items(arena, try testText(arena, "\xa9day", "2022-03-01")) });
    const fx = try Fixture.open(io);
    defer fx.close();
    _ = try video.addSource(fx.c, served.url, .{});
    const source = (try sources_.sources(freightOf(fx.c), arena))[0];
    const crawled = try video.crawlSourceAfresh(fx.c, io, arena, &served.client, source, 1);
    const c = [_]Crawled{.{ .source = source, .entries = crawled.entries }};
    _ = try run(io, fx.c, arena, &served.client, (try plan(fx.c, arena, &c)).jobs, .{ .workers = 1 });
    const reads_ = @import("ferry").testkit.internals.reads;
    const cover = struct {
        fn of(f: *Fixture, a: std.mem.Allocator, key: []const u8, field: []const u8) !Cover {
            return Cover.parse((try reads_.fieldValue(f.replica(), a, key, field)).?).?;
        }
    }.of;
    for ([_][]const u8{ "t/m/brazil/1985", "t/m/contact/1997", "t/m/heat/1995" }) |key| try std.testing.expect(isUnread(try cover(fx, arena, key, "art")));
    try std.testing.expect((try cover(fx, arena, "t/m/heat/1995", "art")).length > 0);
    try std.testing.expect(!isUnread(try cover(fx, arena, "t/m/alien/1979", "art")));
    try std.testing.expect(!isUnread(try cover(fx, arena, "t/s/devs/-", "art:s02")));
    try std.testing.expectEqualStrings("2022-03-01", (try reads_.fieldValue(fx.replica(), arena, "t/s/devs/-", "released:s02")).?);
    // Unchanged, none is read again.
    try std.testing.expectEqual(@as(usize, 0), (try plan(fx.c, arena, &c)).jobs.len);
}

test "a season whose first MP4 has no cover takes another's, and one with none anywhere isn't read again" {
    const io = std.testing.io;
    const gpa = std.testing.allocator;
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const served = try testkit.Served.start(arena, "");
    defer served.stop();
    const dir = served.tmp.dir;
    try dir.createDirPath(io, "Black Sails");
    try dir.createDirPath(io, "Devs");
    try dir.writeFile(io, .{ .sub_path = "Black Sails/Black Sails S01E01.m4v", .data = try testMp4(arena, null) });
    try dir.writeFile(io, .{ .sub_path = "Black Sails/Black Sails S01E02.m4v", .data = try testMp4(arena, "\xff\xd8\xff\xe0JPEG") });
    try dir.writeFile(io, .{ .sub_path = "Devs/Devs S01E01.m4v", .data = try testMp4(arena, null) });
    try dir.writeFile(io, .{ .sub_path = "Devs/Devs S01E02.m4v", .data = try testMp4(arena, null) });
    const fx = try Fixture.open(std.testing.io);
    defer fx.close();
    _ = try video.addSource(fx.c, served.url, .{});
    const source = (try sources_.sources(freightOf(fx.c), arena))[0];
    const crawled = try video.crawlSourceAfresh(fx.c, io, arena, &served.client, source, 1);
    const c = [_]Crawled{.{ .source = source, .entries = crawled.entries }};
    _ = try run(io, fx.c, arena, &served.client, (try plan(fx.c, arena, &c)).jobs, .{ .workers = 1 });
    // Black Sails' cover is episode 2's.
    const black = Cover.parse((try @import("ferry").testkit.internals.reads.fieldValue(fx.replica(), arena, "t/s/black-sails/-", "art:s01")).?).?;
    try std.testing.expectEqualStrings("Black Sails/Black Sails S01E02.m4v", black.path);
    try std.testing.expect(black.length > 0);
    // Devs has none anywhere: recorded as none, its others tried, so the
    // next crawl leaves both alone.
    const devs = Cover.parse((try @import("ferry").testkit.internals.reads.fieldValue(fx.replica(), arena, "t/s/devs/-", "art:s01")).?).?;
    try std.testing.expectEqual(@as(u64, 0), devs.length);
    try std.testing.expect(std.mem.endsWith(u8, devs.stamp, tried));
    const again = try plan(fx.c, arena, &c);
    try std.testing.expectEqual(@as(usize, 0), again.jobs.len);
    try std.testing.expectEqual(@as(usize, 2), again.unchanged);
}

test "a source's texts stop at its budget, its remaining titles described in a later run" {
    const io = std.testing.io;
    const gpa = std.testing.allocator;
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const served = try testkit.Served.start(arena, "");
    defer served.stop();
    const description: [1000]u8 = @splat('a');
    for ([_][]const u8{ "Alien (1979).m4v", "Brazil (1985).m4v", "Contact (1997).m4v" }) |name|
        try served.tmp.dir.writeFile(io, .{ .sub_path = name, .data = try testMp4Described(arena, null, &description) });
    const fx = try Fixture.open(io);
    defer fx.close();
    _ = try video.addSource(fx.c, served.url, .{});
    const source = (try sources_.sources(freightOf(fx.c), arena))[0];
    const crawled = try video.crawlSourceAfresh(fx.c, io, arena, &served.client, source, 1);
    const c = [_]Crawled{.{ .source = source, .entries = crawled.entries }};
    // Two descriptions reach it exactly: the third waits, nothing written.
    const first = try run(io, fx.c, arena, &served.client, (try plan(fx.c, arena, &c)).jobs, .{ .workers = 1, .text_budget = 2 * description.len });
    try std.testing.expectEqual(@as(usize, 2), first.described);
    try std.testing.expectEqual(@as(usize, 1), first.waiting);
    const reads_ = @import("ferry").testkit.internals.reads;
    try std.testing.expectEqual(description.len, (try reads_.fieldValue(fx.replica(), arena, "t/m/brazil/1985", "description")).?.len);
    try std.testing.expectEqual(@as(?[]const u8, null), try reads_.fieldValue(fx.replica(), arena, "t/m/contact/1997", "description"));
    try std.testing.expectEqual(@as(?[]const u8, null), try reads_.fieldValue(fx.replica(), arena, "t/m/contact/1997", "art"));
    // The next run, its budget anew, describes it.
    const next = try plan(fx.c, arena, &c);
    try std.testing.expectEqual(@as(usize, 1), next.jobs.len);
    _ = try run(io, fx.c, arena, &served.client, next.jobs, .{ .workers = 1, .text_budget = 2 * description.len });
    try std.testing.expectEqual(description.len, (try reads_.fieldValue(fx.replica(), arena, "t/m/contact/1997", "description")).?.len);
}

test "an MP4's udta is freed once parsed: what's kept is its texts and its cover's place and shape" {
    const io = std.testing.io;
    const gpa = std.testing.allocator;
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const served = try testkit.Served.start(arena_state.allocator(), "");
    defer served.stop();
    // A real JPEG's header, then 4 MiB besides.
    const pattern = @embedFile("testdata/pattern.jpg");
    const cover = try arena_state.allocator().alloc(u8, pattern.len + (4 << 20));
    @memcpy(cover[0..pattern.len], pattern);
    @memset(cover[pattern.len..], 0);
    try served.tmp.dir.writeFile(io, .{ .sub_path = "Alien (1979).m4v", .data = try testMp4Described(arena_state.allocator(), cover, "A crew") });
    var kept: std.heap.ArenaAllocator = .init(gpa);
    defer kept.deinit();
    const info = try mp4.read(kept.allocator(), &served.client, .any, try std.fmt.allocPrint(arena_state.allocator(), "{s}Alien%20(1979).m4v", .{served.url}));
    try std.testing.expectEqual(@as(u64, cover.len), info.cover.?.length);
    try std.testing.expectEqual(jpeg.Size{ .width = 80, .height = 120 }, info.cover.?.shape.?);
    try std.testing.expectEqualStrings("A crew", info.description.?);
    try std.testing.expect(kept.queryCapacity() < 4 << 10);
}

test "of files alike, a server's describes a title, not a device's own folder's" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const fx = try Fixture.open(std.testing.io);
    defer fx.close();
    const own = "cqdevice://" ++ @as([64]u8, @splat('a')) ++ "/Archive/";
    const drive: sources_.Source = .{ .id = "dddddddddddddddd".*, .url = own, .device = true, .address = "http://mac/Archive/" };
    const nas: sources_.Source = .{ .id = "nnnnnnnnnnnnnnnn".*, .url = "http://nas/tv/" };
    const crawled = [_]Crawled{
        .{ .source = drive, .entries = &.{.{ .url = "http://mac/Archive/Andor%20(2022).mp4", .parent = "http://mac/Archive/", .is_dir = false, .size = 1, .mtime = "t" }} },
        .{ .source = nas, .entries = &.{.{ .url = "http://nas/tv/Andor%20(2022).m4v", .parent = "http://nas/tv/", .is_dir = false, .size = 2, .mtime = "t" }} },
    };
    const p = try plan(fx.c, arena, &crawled);
    try std.testing.expectEqual(@as(usize, 1), p.jobs.len);
    try std.testing.expectEqualStrings(&nas.id, &p.jobs[0].source.id);
}

test "the sweep reads each item no describing read, from an MP4, once" {
    const io = std.testing.io;
    const gpa = std.testing.allocator;
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(io, "Devs");
    try tmp.dir.writeFile(io, .{ .sub_path = "Devs/Devs S01E01.m4v", .data = try testMp4(arena, null) });
    try tmp.dir.writeFile(io, .{ .sub_path = "Devs/Devs S01E02.m4v", .data = try testMp4(arena, null) });
    try tmp.dir.writeFile(io, .{ .sub_path = "Devs/Devs S01E03.mkv", .data = "not an mp4" });
    const root = try std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    var folders: @import("freight").folders.Folders = try .init(io, gpa, &.{.{ .path = root }}, .{});
    defer folders.deinit();
    var server: @import("ferry").net.host.Host = .{ .io = io, .gpa = gpa, .options = .{ .port = 0, .answers = .{ .http = .{ .handler = folders.handler() } } } };
    try server.start();
    defer server.stop();
    const fx = try Fixture.open(io);
    defer fx.close();
    _ = try video.addSource(fx.c, try std.fmt.allocPrint(arena, "http://127.0.0.1:{d}/", .{server.port}), .{});
    var client: std.http.Client = .{ .allocator = gpa, .io = io };
    defer client.deinit();
    _ = try video.crawlSourceAfresh(fx.c, io, arena, &client, (try sources_.sources(freightOf(fx.c), arena))[0], 1);
    // Two MP4s to read; the MKV, nothing could be read of.
    const jobs = try planItems(fx.c, arena);
    try std.testing.expectEqual(@as(usize, 2), jobs.len);
    const stats = try run(io, fx.c, arena, &client, jobs, .{ .workers = 2 });
    try std.testing.expectEqual(@as(usize, 2), stats.described);
    try std.testing.expect(try @import("ferry").testkit.internals.reads.fieldValue(fx.replica(), arena, "t/s/devs/-/e/s01e02", "read") != null);
    // Read, they aren't read again; stopped, none begins.
    try std.testing.expectEqual(@as(usize, 0), (try planItems(fx.c, arena)).len);
    var stop: std.atomic.Value(bool) = .init(true);
    try fx.replica().write(4, "t/s/devs/-/e/s01e02", "read", "");
    const stopped = try run(io, fx.c, arena, &client, try planItems(fx.c, arena), .{ .workers = 2, .stop = &stop });
    try std.testing.expectEqual(@as(usize, 0), stopped.described);
}

test "describing a copy at another device's source on this device's own network is refused, a failed read" {
    const io = std.testing.io;
    const gpa = std.testing.allocator;
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(io, "Devs");
    try tmp.dir.writeFile(io, .{ .sub_path = "Devs/Devs S01E01.m4v", .data = try testMp4(arena, null) });
    const root = try std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    var folders: @import("freight").folders.Folders = try .init(io, gpa, &.{.{ .path = root }}, .{});
    defer folders.deinit();
    var server: @import("ferry").net.host.Host = .{ .io = io, .gpa = gpa, .options = .{ .port = 0, .answers = .{ .http = .{ .handler = folders.handler() } } } };
    try server.start();
    defer server.stop();
    const fx = try Fixture.open(io);
    defer fx.close();
    _ = try video.addSource(fx.c, try std.fmt.allocPrint(arena, "http://127.0.0.1:{d}/", .{server.port}), .{});
    var client: std.http.Client = .{ .allocator = gpa, .io = io };
    defer client.deinit();
    _ = try video.crawlSourceAfresh(fx.c, io, arena, &client, (try sources_.sources(freightOf(fx.c), arena))[0], 1);
    // As if another device had added the source: its copy at 127.0.0.1.
    const jobs = try arena.dupe(Job, try planItems(fx.c, arena));
    try std.testing.expectEqual(@as(usize, 1), jobs.len);
    jobs[0].source.owner = @splat(9);
    const stats = try run(io, fx.c, arena, &client, jobs, .{ .workers = 1 });
    try std.testing.expectEqual(@as(usize, 1), stats.failed);
    // Read as nothing, so it isn't asked again until it changes.
    try std.testing.expect(try @import("ferry").testkit.internals.reads.fieldValue(fx.replica(), arena, "t/s/devs/-/e/s01e01", "read") != null);
    // And Freight's own reading of a range, refused before anything's sent.
    try std.testing.expectError(error.OwnNetwork, reach.getRange(arena, &client, .off_own_network, try std.Uri.parse(try std.fmt.allocPrint(arena, "http://127.0.0.1:{d}/Devs/Devs%20S01E01.m4v", .{server.port})), 0, 8, .{ .partial = 8, .whole = 0 }));
}

/// Crawls `served`'s folder afresh into `fx`'s library, then describes
/// what changed.
fn describeServed(fx: *Fixture, arena: std.mem.Allocator, served: *testkit.Served) !void {
    const io = std.testing.io;
    const source = (try sources_.sources(freightOf(fx.c), arena))[0];
    const crawled = try video.crawlSourceAfresh(fx.c, io, arena, &served.client, source, 1);
    const c = [_]Crawled{.{ .source = source, .entries = crawled.entries }};
    _ = try run(io, fx.c, arena, &served.client, (try plan(fx.c, arena, &c)).jobs, .{ .workers = 1 });
}

/// `key`'s `field` as it's won, null if cleared or never held.
fn fieldOf(fx: *Fixture, arena: std.mem.Allocator, key: []const u8, field: []const u8) !?[]const u8 {
    return @import("ferry").testkit.internals.reads.fieldValue(fx.replica(), arena, key, field);
}

test "describing again clears what a file no longer gives, a credit dropped too, but keeps what it holds unreadable, what an unreadable file said, and a special's name" {
    const io = std.testing.io;
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const served = try testkit.Served.start(arena, "");
    defer served.stop();
    const dir = served.tmp.dir;
    const movi = "<plist><dict><key>directors</key><array><dict><key>name</key><string>Ridley Scott</string></dict></array>" ++
        "<key>cast</key><array><dict><key>name</key><string>Sigourney Weaver</string></dict><dict><key>name</key><string>Tom Skerritt</string></dict></array></dict></plist>";
    const cast_only = "<plist><dict><key>cast</key><array><dict><key>name</key><string>Sigourney Weaver</string></dict></array></dict></plist>";
    try dir.writeFile(io, .{ .sub_path = "Alien (1979).m4v", .data = try testMp4Items(arena, try std.mem.concat(arena, u8, &.{
        try testText(arena, "iTunMOVI", movi),
        try testText(arena, "\xa9gen", "Horror"),
        try testText(arena, "\xa9day", "1979"),
        try testText(arena, "ldes", "In space."),
    })) });
    try dir.writeFile(io, .{ .sub_path = "Brazil (1985).m4v", .data = try testMp4Items(arena, try testText(arena, "\xa9gen", "Satire")) });
    try dir.createDirPath(io, "Devs");
    try dir.writeFile(io, .{ .sub_path = "Devs/Devs S01E01.m4v", .data = try testMp4Items(arena, try std.mem.concat(arena, u8, &.{
        try testText(arena, "\xa9nam", "Episode 1"),
        try testText(arena, "\xa9gen", "Drama"),
        try testText(arena, "\xa9day", "2020-03-05"),
    })) });
    try dir.writeFile(io, .{ .sub_path = "Devs/Devs The Making.m4v", .data = try testMp4(arena, null) });
    const fx = try Fixture.open(io);
    defer fx.close();
    _ = try video.addSource(fx.c, served.url, .{});
    try describeServed(fx, arena, served);
    try std.testing.expectEqualStrings("Ridley Scott", (try fieldOf(fx, arena, "t/m/alien/1979", "directors")).?);
    try std.testing.expectEqualStrings("Episode 1", (try fieldOf(fx, arena, "t/s/devs/-/e/s01e01", "title")).?);
    try std.testing.expectEqualStrings("Satire", (try fieldOf(fx, arena, "t/m/brazil/1985", "genre")).?);
    // A file saying nothing of a field clears none it never held: no op.
    try std.testing.expectEqual(@as(i64, 0), try fx.replica().db.scalar("SELECT count(*) FROM winners WHERE key = 't/m/brazil/1985' AND field = 'cast'"));

    // Retagged: Alien's genre, release, and director gone, a cast member
    // dropped, its description too long to read; Devs' episode its title
    // gone; Brazil no MP4 at all.
    const long: [mp4.max_text + 1]u8 = @splat('a');
    try dir.writeFile(io, .{ .sub_path = "Alien (1979).m4v", .data = try testMp4Items(arena, try std.mem.concat(arena, u8, &.{
        try testText(arena, "iTunMOVI", cast_only),
        try testText(arena, "ldes", &long),
    })) });
    try dir.writeFile(io, .{ .sub_path = "Devs/Devs S01E01.m4v", .data = try testMp4Items(arena, "") });
    try dir.writeFile(io, .{ .sub_path = "Brazil (1985).m4v", .data = "not an mp4 now" });
    try describeServed(fx, arena, served);
    for ([_][]const u8{ "genre", "released", "directors" }) |name| try std.testing.expectEqual(null, try fieldOf(fx, arena, "t/m/alien/1979", name));
    try std.testing.expectEqualStrings("Sigourney Weaver", (try fieldOf(fx, arena, "t/m/alien/1979", "cast")).?);
    try std.testing.expectEqualStrings("In space.", (try fieldOf(fx, arena, "t/m/alien/1979", "description")).?);
    try std.testing.expectEqual(null, try fieldOf(fx, arena, "t/s/devs/-/e/s01e01", "title"));
    try std.testing.expectEqual(null, try fieldOf(fx, arena, "t/s/devs/-", "released:s01"));
    // The series' own, from an episode's file: never cleared by one.
    try std.testing.expectEqualStrings("Drama", (try fieldOf(fx, arena, "t/s/devs/-", "genre")).?);
    // Unreadable now: what it said is kept.
    try std.testing.expect(art.isUnread(Cover.parse((try fieldOf(fx, arena, "t/m/brazil/1985", "art")).?).?));
    try std.testing.expectEqualStrings("Satire", (try fieldOf(fx, arena, "t/m/brazil/1985", "genre")).?);

    // A special's name is its file's, kept though its MP4 names none.
    const special = "t/s/devs/-/e/s00-the-making";
    try std.testing.expectEqualStrings("The Making", (try fieldOf(fx, arena, special, "title")).?);
    try art.describeItem(fx.c, arena, &served.client, null, special);
    try std.testing.expect(try fieldOf(fx, arena, special, "read") != null);
    try std.testing.expectEqualStrings("The Making", (try fieldOf(fx, arena, special, "title")).?);
}

test "a read that fails keeps what an item's file said: the network's, or the file's" {
    const io = std.testing.io;
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const served = try testkit.Served.start(arena, "");
    var stopped = false;
    defer if (!stopped) served.stop();
    var client: std.http.Client = .{ .allocator = std.testing.allocator, .io = io };
    defer client.deinit();
    const dir = served.tmp.dir;
    try dir.createDirPath(io, "Devs");
    try dir.writeFile(io, .{ .sub_path = "Devs/Devs S01E02.m4v", .data = try testMp4Items(arena, try testText(arena, "\xa9nam", "Episode 2")) });
    const fx = try Fixture.open(io);
    defer fx.close();
    _ = try video.addSource(fx.c, served.url, .{});
    const key = "t/s/devs/-/e/s01e02";
    _ = try video.crawlSourceAfresh(fx.c, io, arena, &served.client, (try sources_.sources(freightOf(fx.c), arena))[0], 1);
    try art.describeItem(fx.c, arena, &served.client, null, key);
    try std.testing.expectEqualStrings("Episode 2", (try fieldOf(fx, arena, key, "title")).?);
    // Not an MP4 now, read by the sweep: described, its title kept.
    try dir.writeFile(io, .{ .sub_path = "Devs/Devs S01E02.m4v", .data = "not an mp4 now" });
    _ = try video.crawlSourceAfresh(fx.c, io, arena, &served.client, (try sources_.sources(freightOf(fx.c), arena))[0], 1);
    const jobs = try planItems(fx.c, arena);
    try std.testing.expectEqual(@as(usize, 1), jobs.len);
    _ = try run(io, fx.c, arena, &served.client, jobs, .{ .workers = 1 });
    try std.testing.expectEqual(@as(usize, 0), (try planItems(fx.c, arena)).len);
    try std.testing.expectEqualStrings("Episode 2", (try fieldOf(fx, arena, key, "title")).?);
    // Its server gone: a network failure, nothing written.
    served.stop();
    stopped = true;
    if (art.describeItem(fx.c, arena, &client, null, key)) |_| return error.TestUnexpectedResult else |_| {}
    try std.testing.expectEqualStrings("Episode 2", (try fieldOf(fx, arena, key, "title")).?);
}

test "a field cleared by describing again is cleared on the device that syncs with it" {
    const io = std.testing.io;
    const gpa = std.testing.allocator;
    const api = @import("ferry").api;
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const served = try testkit.Served.start(arena, "");
    defer served.stop();
    try served.tmp.dir.writeFile(io, .{ .sub_path = "Alien (1979).m4v", .data = try testMp4Items(arena, try testText(arena, "\xa9gen", "Horror")) });
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const dir = try std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    const app = try @import("../app/app.zig").ferryApp(arena);
    const advertised = @import("ferry").testkit.serviceType("cq");
    const a = try api.Suite.open(gpa, io, app, try std.fmt.allocPrint(arena, "{s}/a", .{dir}), try std.fmt.allocPrint(arena, "{s}/a-shared", .{dir}), advertised);
    defer a.close();
    const b = try api.Suite.open(gpa, io, app, try std.fmt.allocPrint(arena, "{s}/b", .{dir}), try std.fmt.allocPrint(arena, "{s}/b-shared", .{dir}), advertised);
    defer b.close();
    const id = try a.createLibrary(arena, "");
    const code = (try b.pairOffer(arena, "Hal", "iPhone14,4")).offering;
    _ = try a.pairOwnDevice(arena, try std.fmt.allocPrint(arena, "http://127.0.0.1:{d}/", .{b.pairing.?.host.port}), code);
    try std.testing.expect(try b.pairState(arena) == .paired);
    const at_a = try api.Collection.open(a, id);
    defer at_a.close();
    const at_b = try api.Collection.open(b, id);
    defer at_b.close();
    const port = try a.serve();
    defer a.stopServing();
    const sync_url = try std.fmt.allocPrint(arena, "http://127.0.0.1:{d}/", .{port});
    const genre = struct {
        fn of(c: *api.Collection, ar: std.mem.Allocator) !?[]const u8 {
            for (try c.getFields(ar, "t/m/alien/1979")) |f| if (std.mem.eql(u8, f.name, "genre")) return f.value;
            return null;
        }
    }.of;

    _ = try video.addSource(at_a, served.url, .{});
    const describe = struct {
        fn at(c: *api.Collection, ar: std.mem.Allocator, s: *testkit.Served) !void {
            const source = (try sources_.sources(freightOf(c), ar))[0];
            const crawled = try video.crawlSourceAfresh(c, std.testing.io, ar, &s.client, source, 1);
            const listed = [_]Crawled{.{ .source = source, .entries = crawled.entries }};
            _ = try run(std.testing.io, c, ar, &s.client, (try plan(c, ar, &listed)).jobs, .{ .workers = 1 });
        }
    }.at;
    try describe(at_a, arena, served);
    try std.testing.expectEqual(@as(?api.Error, null), (try at_b.syncWith(arena, sync_url)).failure);
    try std.testing.expectEqualStrings("Horror", (try genre(at_b, arena)).?);

    // Retagged without it: cleared here, then there.
    try served.tmp.dir.writeFile(io, .{ .sub_path = "Alien (1979).m4v", .data = try testMp4Items(arena, "") });
    try describe(at_a, arena, served);
    try std.testing.expectEqual(null, try genre(at_a, arena));
    try std.testing.expectEqual(@as(?api.Error, null), (try at_b.syncWith(arena, sync_url)).failure);
    try std.testing.expectEqual(null, try genre(at_b, arena));
    try std.testing.expectEqualStrings(try at_a.digest(arena), try at_b.digest(arena));
}
