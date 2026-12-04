//! What this device keeps downloaded, as Freight's fetcher fetches it: books
//! wanted by hand, each in the variant it played when wanted (this device's
//! own local values, `want:<book>` its encoding), with its transcript, kept
//! until unwanted; the files of books no longer wanted done with, deleted.

const std = @import("std");
const ferry = @import("ferry");
const freight = @import("freight");
const download = freight.download;
const Collection = ferry.api.Collection;
const views = @import("views.zig");
const keys = @import("keys.zig");
const app = @import("../app/app.zig");
const fkeep = freight.keep;

/// Books wanted by hand, each in an encoding (`want:<book>`).
pub const wants: fkeep.Wants = .{ .prefix = "want:" };

/// The variant a book plays: the smallest lossy (views sort by size), else
/// the smallest.
pub fn ranked(b: views.Book) ?views.Variant {
    for (b.variants) |v| if (!lossless(v.encoding)) return v;
    return if (b.variants.len > 0) b.variants[0] else null;
}

fn lossless(encoding: []const u8) bool {
    for ([_][]const u8{ "pcm", "alac", "flac" }) |l| if (std.mem.eql(u8, encoding, l)) return true;
    return false;
}

/// The variant a book plays here: the one wanted kept, if it has it still,
/// else the ranked.
pub fn variantOf(b: views.Book, wanted_encoding: ?[]const u8) ?views.Variant {
    if (wanted_encoding) |e| for (b.variants) |v| if (std.mem.eql(u8, v.encoding, e)) return v;
    return ranked(b);
}

/// Whether a track is one to play and fetch: not a second recording's at
/// one key (Freight's `~2`).
pub fn playable(t: views.TrackView) bool {
    return std.mem.indexOfScalar(u8, t.key, '~') == null;
}

/// Wants `book_key` kept, in the variant it plays now.
pub fn want(db: *Collection, arena: std.mem.Allocator, book_key: []const u8) !void {
    const b = try views.book(db, arena, book_key) orelse return error.NoSuchKey;
    const v = variantOf(b, try wants.of(db, arena, book_key)) orelse return error.NoSuchKey;
    try wants.set(db, arena, book_key, v.encoding);
}

/// Stops wanting `book_key` kept; reconciling deletes its tracks.
pub fn unwant(db: *Collection, arena: std.mem.Allocator, book_key: []const u8) !void {
    try wants.unset(db, arena, book_key);
}

/// Wants `book_key` kept in `encoding`, one of its variants (empty: the
/// one it plays now); `NoSuchKey` if it has no such book or variant.
pub fn wantIn(db: *Collection, arena: std.mem.Allocator, book_key: []const u8, encoding: []const u8) !void {
    if (encoding.len == 0) return want(db, arena, book_key);
    const b = try views.book(db, arena, book_key) orelse return error.NoSuchKey;
    for (b.variants) |v| if (std.mem.eql(u8, v.encoding, encoding)) return wants.set(db, arena, book_key, encoding);
    return error.NoSuchKey;
}

/// Stops keeping `book_key` at once: deletes its files this device's
/// downloads hold, and forgets wanting it, saying how many files it
/// deleted; with no downloads folder, forgets wanting it alone.
pub fn remove(io: std.Io, arena: std.mem.Allocator, db: *Collection, book_key: []const u8) !usize {
    if (try download.settings(app.freight(db), arena) == null) {
        try unwant(db, arena, book_key);
        return 0;
    }
    const Scope = struct {
        book: []const u8,
        fn covers(context: *const anyopaque, item: []const u8) bool {
            const sc: *const @This() = @ptrCast(@alignCast(context));
            return std.mem.eql(u8, sc.book, item);
        }
    };
    const scope: Scope = .{ .book = book_key };
    var b: Books = .{ .db = db };
    return fkeep.remove(io, arena, app.freight(db), null, b.items(), .{ .context = &scope, .covers = Scope.covers });
}

/// Tracks, by key, with a copy in one of this device's own folders on its
/// own disks (Freight's `OnDisk`), not under one of its unavailable
/// directories: here already, nothing to download, as Freight's planner
/// leaves them out; a NAS's share mounted here isn't, as a download keeps
/// it for when the share isn't.
pub const OnDisk = std.StringHashMapUnmanaged(void);

pub fn onDisk(db: *Collection, arena: std.mem.Allocator) !OnDisk {
    const o = try fkeep.OnDisk.load(app.freight(db), arena);
    return o.keys(db, arena, "a/");
}

/// Whether every track of `v` to play is on this device's own disks, so
/// the book has nothing to download.
pub fn whollyOnDisk(v: views.Variant, on_disk: *const OnDisk) bool {
    if (on_disk.count() == 0) return false;
    var any = false;
    for (v.tracks) |t| if (playable(t)) {
        if (!on_disk.contains(t.key)) return false;
        any = true;
    };
    return any;
}

/// Books, as Freight plans them: a book's files in an encoding (empty: the
/// one it plays) are its variant's tracks to play, then its transcript
/// (`/t`), if a source holds one, so it reads where the book plays.
const Books = struct {
    db: *Collection,

    fn items(b: *Books) fkeep.Items {
        return .{ .context = b, .wants = wants, .files = files, .item_of = keys.bookOf };
    }

    fn files(context: *anyopaque, arena: std.mem.Allocator, book: []const u8, encoding: []const u8) anyerror![]const []const u8 {
        const self: *Books = @ptrCast(@alignCast(context));
        const b = try views.book(self.db, arena, book) orelse return error.NotFound;
        const v = variantOf(b, if (encoding.len > 0) encoding else null) orelse return error.NotFound;
        var out: std.ArrayList([]const u8) = .empty;
        for (v.tracks) |t| if (playable(t)) try out.append(arena, t.key);
        if (b.transcript) try out.append(arena, try transcriptKey(arena, book));
        return out.items;
    }
};

/// Freight's planner over books, read once.
pub fn planner(db: *Collection, arena: std.mem.Allocator) !fkeep.Planner {
    const b = try arena.create(Books);
    b.* = .{ .db = db };
    return fkeep.Planner.init(app.freight(db), arena, b.items());
}

/// What a wanted book's download comes to, in variant `v`, and what of it
/// is here: its files' bytes (its tracks to play and its transcript), but
/// those in this device's own folders on its own disks. A file with no
/// copy to fetch from and none here still counts, not here: at its
/// copies' size, or, with none known, its share of what the variant's
/// bytes leave, so a book missing a track never reads as all here.
pub fn sizeOf(p: *fkeep.Planner, arena: std.mem.Allocator, b: views.Book, v: views.Variant) !fkeep.Size {
    var keys_: std.ArrayList([]const u8) = .empty;
    for (v.tracks) |t| if (playable(t)) try keys_.append(arena, t.key);
    const tracks = keys_.items.len;
    if (b.transcript) try keys_.append(arena, try transcriptKey(arena, b.key));
    var out: fkeep.Size = .{};
    // The variant's tracks' sizes known, wherever they are, and how many
    // of those not here have none.
    var known: u64 = 0;
    var unknown: usize = 0;
    for (keys_.items, 0..) |k, i| {
        const copies = try p.resolver.copiesAt(p.freight.collection, arena, k);
        var largest: u64 = 0;
        for (copies) |c| largest = @max(largest, c.size);
        // Sized alone, not failed: a reconcile counts what's missing.
        const files = (try p.resolve(arena, &.{k})).files;
        const track = i < tracks;
        if (files.len > 0) {
            const s = p.size(files);
            out.size +|= s.size;
            out.needed +|= s.needed;
            if (track) known +|= s.size;
        } else if (p.on_disk.holds(copies)) {
            if (track) known +|= largest;
        } else if (largest > 0) {
            out.size +|= largest;
            out.needed +|= largest;
            if (track) known +|= largest;
        } else if (track) unknown += 1;
    }
    if (unknown > 0) {
        const rest = v.bytes -| known;
        out.size +|= rest;
        out.needed +|= rest;
    }
    return out;
}

/// What to keep and what's done with, as of what's wanted now: each wanted
/// book's tracks and transcript but those on this device's own disks
/// already, as copying one beside itself gains nothing; done with, every
/// download not kept (a book unwanted, or here already). A wanted book's
/// file held by this device's downloads' shared record alone (none of its
/// own, as a build before wrote only those), its sources having lost it,
/// is kept as it is, not missing: it may be the only copy.
pub fn plan(db: *Collection, arena: std.mem.Allocator) !download.Plan {
    var p = try planner(db, arena);
    try p.keepWanted(arena);
    var kept: std.StringHashMapUnmanaged(void) = .empty;
    for (p.kept.items) |f| try kept.put(arena, f.key, {});
    var done: std.ArrayList(download.Held) = .empty;
    if (try download.settings(app.freight(db), arena)) |s| for (try download.held(db, arena, s.source)) |h| {
        if (kept.contains(h.key)) continue;
        if (p.missing.remove(h.key)) {
            try p.kept.append(arena, .{ .key = h.key, .path = h.path, .size = h.size, .urls = &.{} });
            continue;
        }
        try done.append(arena, h);
    };
    return p.plan(done.items);
}

/// A book's transcript's key: `<book>/t`.
pub fn transcriptKey(arena: std.mem.Allocator, book_key: []const u8) ![]const u8 {
    return std.mem.concat(arena, u8, &.{ book_key, "/", keys.transcript_part });
}

pub const State = enum(c_uint) { none = 0, wanted = 1, held = 2 };

/// What this device keeps of `b`: nothing, wanted, or all its variant's
/// tracks here. Wanted, but wholly on this device's own disks, nothing,
/// as nothing comes (wanted before its folder was served here).
pub fn stateOf(b: views.Book, wanted_encoding: ?[]const u8, here: *const fkeep.Here, on_disk: *const OnDisk) State {
    const e = wanted_encoding orelse return .none;
    const v = variantOf(b, e) orelse return .wanted;
    if (whollyOnDisk(v, on_disk)) return .none;
    for (v.tracks) |t| if (playable(t) and !here.contains(t.key) and !on_disk.contains(t.key)) return .wanted;
    return .held;
}

/// A file URL for `path` in `dir`, percent-encoded as a URL's path is.
pub fn fileUrl(arena: std.mem.Allocator, dir: []const u8, path: []const u8) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    try out.appendSlice(arena, "file://");
    for ([_][]const u8{ dir, "/", path }) |part| for (part) |ch| {
        if (std.ascii.isAlphanumeric(ch) or std.mem.indexOfScalar(u8, "/-._~", ch) != null) {
            try out.append(arena, ch);
        } else try out.print(arena, "%{X:0>2}", .{ch});
    };
    return out.items;
}

test "a book in this device's own folder on its own disks isn't planned; one on a share mounted here is" {
    var threaded: std.Io.Threaded = .init(std.testing.allocator, .{});
    defer threaded.deinit();
    const io = threaded.io();
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const suite = try ferry.api.Suite.open(std.testing.allocator, io, app.ferry_app, try std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}", .{tmp.sub_path}), null, null);
    defer suite.close();
    const db = try Collection.open(suite, try suite.createLibrary(arena, "Home"));
    defer db.close();
    const sources = freight.sources;
    // This device's own folder, served at /Books/, holding a book's two
    // tracks.
    _ = try sources.addSource(app.freight(db), arena, try freight.url.deviceSource(arena, app.device_scheme, try suite.store.device(), "/Books/"), &.{});
    const source = (try sources.sources(app.freight(db), arena))[0];
    const variant = "a/andy-weir/the-martian/aac-64";
    try db.writeAll(&.{
        .{ .key = "a/andy-weir/the-martian", .field = "name", .value = "The Martian" },
        .{ .key = variant ++ "/1", .field = "duration", .value = "1000" },
        .{ .key = variant ++ "/2", .field = "duration", .value = "1000" },
    });
    _ = try sources.fileCopies(db, arena, source, .{
        .files = &.{ .{ .path = "Martian/01.m4a", .size = 5, .mtime = "1" }, .{ .path = "Martian/02.m4a", .size = 5, .mtime = "1" } },
        .dirs = &.{"Martian"},
    }, &.{ .{ .path = "Martian/01.m4a", .key = variant ++ "/1" }, .{ .path = "Martian/02.m4a", .key = variant ++ "/2" } });
    try want(db, arena, "a/andy-weir/the-martian");

    const b = (try views.book(db, arena, "a/andy-weir/the-martian")).?;
    var on_disk = try onDisk(db, arena);
    try std.testing.expect(whollyOnDisk(b.variants[0], &on_disk));
    try std.testing.expectEqual(@as(usize, 0), (try plan(db, arena)).files.len);
    const none: fkeep.Here = .empty;
    try std.testing.expectEqual(State.none, stateOf(b, "aac-64", &none, &on_disk));

    // On a network volume (a NAS's share mounted here): planned, as a
    // download keeps it for when the share isn't.
    try db.setLocal(sources.network_key, "Books\n");
    on_disk = try onDisk(db, arena);
    try std.testing.expect(!whollyOnDisk(b.variants[0], &on_disk));
    try std.testing.expectEqual(@as(usize, 2), (try plan(db, arena)).files.len);
    try std.testing.expectEqual(State.wanted, stateOf(b, "aac-64", &none, &on_disk));
}

test "a downloaded track's file URL, percent-encoded" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    try std.testing.expectEqualStrings(
        "file:///Users/hal/Music/Phonotheque/Downloads/M4B/Andy%20Weir/01%20Chapter%201.m4b",
        try fileUrl(arena_state.allocator(), "/Users/hal/Music/Phonotheque/Downloads", "M4B/Andy Weir/01 Chapter 1.m4b"),
    );
}

test "a wanted book's transcript is downloaded with it" {
    var threaded: std.Io.Threaded = .init(std.testing.allocator, .{});
    defer threaded.deinit();
    const io = threaded.io();
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const suite = try ferry.api.Suite.open(std.testing.allocator, io, app.ferry_app, try std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}", .{tmp.sub_path}), null, null);
    defer suite.close();
    const db = try Collection.open(suite, try suite.createLibrary(arena, "Home"));
    defer db.close();
    const sources = freight.sources;
    // A NAS holding a book's track; then its transcript too.
    _ = try sources.addSource(app.freight(db), arena, "http://hal9000/Audiobooks/", &.{});
    const source = (try sources.sources(app.freight(db), arena))[0];
    const book = "a/andy-weir/the-martian";
    try db.writeAll(&.{
        .{ .key = book, .field = "name", .value = "The Martian" },
        .{ .key = book ++ "/aac-64/1", .field = "duration", .value = "1000" },
    });
    const track: sources.File = .{ .path = "Martian/01.m4a", .size = 5, .mtime = "1" };
    _ = try sources.fileCopies(db, arena, source, .{ .files = &.{track}, .dirs = &.{"Martian"} }, &.{.{ .path = track.path, .key = book ++ "/aac-64/1" }});
    try want(db, arena, book);
    try std.testing.expect(!(try views.book(db, arena, book)).?.transcript);
    try std.testing.expectEqual(@as(usize, 1), (try plan(db, arena)).files.len);

    const transcript: sources.File = .{ .path = "andy-weir/the-martian.vtt.gz", .size = 3, .mtime = "1" };
    _ = try sources.fileCopies(db, arena, source, .{ .files = &.{ track, transcript }, .dirs = &.{ "Martian", "andy-weir" } }, &.{
        .{ .path = track.path, .key = book ++ "/aac-64/1" },
        .{ .path = transcript.path, .key = book ++ "/t" },
    });
    const b = (try views.book(db, arena, book)).?;
    try std.testing.expect(b.transcript);
    // Not taken for a variant named `t`.
    try std.testing.expectEqual(@as(usize, 1), b.variants.len);
    const keep = (try plan(db, arena)).files;
    try std.testing.expectEqual(@as(usize, 2), keep.len);
    try std.testing.expectEqualStrings(book ++ "/t", keep[1].key);
}

test "a wanted book's size counts a track with no copy to fetch, as not here" {
    var threaded: std.Io.Threaded = .init(std.testing.allocator, .{});
    defer threaded.deinit();
    const io = threaded.io();
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const suite = try ferry.api.Suite.open(std.testing.allocator, io, app.ferry_app, try std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}", .{tmp.sub_path}), null, null);
    defer suite.close();
    const db = try Collection.open(suite, try suite.createLibrary(arena, "Home"));
    defer db.close();
    const sources = freight.sources;
    _ = try sources.addSource(app.freight(db), arena, "http://hal9000/Audiobooks/", &.{});
    const source = (try sources.sources(app.freight(db), arena))[0];
    const book = "a/andy-weir/the-martian";
    const variant = book ++ "/aac-64";
    try db.writeAll(&.{
        .{ .key = book, .field = "name", .value = "The Martian" },
        .{ .key = variant, .field = "bytes", .value = "20" },
        .{ .key = variant ++ "/1", .field = "duration", .value = "1000" },
        .{ .key = variant ++ "/2", .field = "duration", .value = "1000" },
    });
    // The second track's only copy is on a path unfit to fetch to.
    const first: sources.File = .{ .path = "Martian/01.m4a", .size = 5, .mtime = "1" };
    var second: sources.File = .{ .path = ".hidden/02.m4a", .size = 7, .mtime = "1" };
    _ = try sources.fileCopies(db, arena, source, .{ .files = &.{ first, second }, .dirs = &.{ "Martian", ".hidden" } }, &.{
        .{ .path = first.path, .key = variant ++ "/1" },
        .{ .path = second.path, .key = variant ++ "/2" },
    });
    try want(db, arena, book);
    const b = (try views.book(db, arena, book)).?;
    var p = try planner(db, arena);
    try std.testing.expectEqual(fkeep.Size{ .size = 12, .needed = 12 }, try sizeOf(&p, arena, b, b.variants[0]));
    // Sized, not failed.
    try std.testing.expectEqual(@as(usize, 0), p.missing.count());
    // Its size unknown: what the variant's bytes leave.
    second.size = 0;
    _ = try sources.fileCopies(db, arena, source, .{ .files = &.{ first, second }, .dirs = &.{ "Martian", ".hidden" } }, &.{
        .{ .path = first.path, .key = variant ++ "/1" },
        .{ .path = second.path, .key = variant ++ "/2" },
    });
    p = try planner(db, arena);
    try std.testing.expectEqual(fkeep.Size{ .size = 20, .needed = 20 }, try sizeOf(&p, arena, b, b.variants[0]));
}

test "a wanted book's sizes by what's held here; a track held here alone, or by its shared record alone, kept; removing deletes its downloads and want" {
    var threaded: std.Io.Threaded = .init(std.testing.allocator, .{});
    defer threaded.deinit();
    const io = threaded.io();
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    const suite = try ferry.api.Suite.open(std.testing.allocator, io, app.ferry_app, try std.fmt.allocPrint(arena, "{s}/data", .{root}), null, null);
    defer suite.close();
    const db = try Collection.open(suite, try suite.createLibrary(arena, "Home"));
    defer db.close();
    const sources = freight.sources;
    const f = app.freight(db);
    _ = try sources.addSource(f, arena, "http://hal9000/Audiobooks/", &.{});
    const nas = (try sources.sources(f, arena))[0];
    const book = "a/andy-weir/the-martian";
    const variant = book ++ "/aac-64";
    try db.writeAll(&.{
        .{ .key = book, .field = "name", .value = "The Martian" },
        .{ .key = variant ++ "/1", .field = "duration", .value = "1000" },
        .{ .key = variant ++ "/2", .field = "duration", .value = "1000" },
    });
    const first: sources.File = .{ .path = "Martian/01.m4a", .size = 5, .mtime = "1" };
    const second: sources.File = .{ .path = "Martian/02.m4a", .size = 7, .mtime = "1" };
    _ = try sources.fileCopies(db, arena, nas, .{ .files = &.{ first, second }, .dirs = &.{"Martian"} }, &.{
        .{ .path = first.path, .key = variant ++ "/1" },
        .{ .path = second.path, .key = variant ++ "/2" },
    });
    const downloads = try std.fmt.allocPrint(arena, "{s}/downloads", .{root});
    try std.Io.Dir.cwd().createDirPath(io, downloads);
    try download.configure(f, arena, downloads, "http://hal.local:8008/downloads/");
    const own = (try download.settings(f, arena)).?.source;
    try want(db, arena, book);
    const b = (try views.book(db, arena, book)).?;
    var p = try planner(db, arena);
    try std.testing.expectEqual(fkeep.Size{ .size = 12, .needed = 12 }, try sizeOf(&p, arena, b, b.variants[0]));

    // The first downloaded (its file, and this device's records of it,
    // shared and its own): held, not needed.
    var dir = try std.Io.Dir.cwd().openDir(io, downloads, .{});
    defer dir.close(io);
    try dir.createDirPath(io, "Martian");
    try dir.writeFile(io, .{ .sub_path = first.path, .data = "01234" });
    try dir.writeFile(io, .{ .sub_path = second.path, .data = "0123456" });
    const at_own = try std.mem.concat(arena, u8, &.{ sources.copy_field, &own.id });
    try db.setField(variant ++ "/1", at_own, "Martian/01.m4a\t5\t1");
    try db.setLocal(download.file_prefix ++ variant ++ "/1", "Martian/01.m4a\t5");
    p = try planner(db, arena);
    try std.testing.expectEqual(fkeep.Size{ .size = 12, .needed = 7 }, try sizeOf(&p, arena, b, b.variants[0]));

    // The NAS loses both: the first, held here alone, kept as it is; the
    // second, held by its shared record alone (none of this device's own),
    // kept too, not missing, not done with.
    try db.setField(variant ++ "/2", at_own, "Martian/02.m4a\t7\t1");
    _ = try sources.fileCopies(db, arena, nas, .{ .files = &.{}, .dirs = &.{} }, &.{});
    const planned = try plan(db, arena);
    try std.testing.expectEqual(@as(usize, 2), planned.files.len);
    try std.testing.expectEqual(@as(usize, 0), planned.missing);
    try std.testing.expectEqual(@as(usize, 0), planned.done.len);

    // Removed: its downloads deleted, and no longer wanted.
    try std.testing.expectEqual(@as(usize, 2), try remove(io, arena, db, book));
    try std.testing.expectEqual(@as(?[]const u8, null), try wants.of(db, arena, book));
    try std.testing.expectEqual(@as(usize, 0), (try download.localFiles(db, arena)).len);
    try std.testing.expectError(error.FileNotFound, dir.access(io, first.path, .{}));
    try std.testing.expectError(error.FileNotFound, dir.access(io, second.path, .{}));
}
