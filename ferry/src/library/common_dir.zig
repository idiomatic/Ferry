//! A library's membership kept in common by a suite's apps on one device,
//! through the suite's common directory, so a removal made through one app is
//! every app's at once, without waiting on a sync.
//!
//! Each app drops its membership, whole, as sync frames (see frames.zig) into
//! `<common>/<library ID>/`, one file each time it changes, written aside and
//! renamed into place, its older ones deleted: a library's membership is
//! small, and a whole one can't leave a gap a missed file would. The others
//! take each one's newest in, verified and admitted exactly as from the
//! network, as any process that can write there could plant one: a file is
//! believed of what its sender holds only if its sender is a member's device
//! (`frames.readSync`). Files go after a month, by then synced from peers
//! anyway; one refused is left to expire.
//!
//! A suite's apps on a device write its membership as one device, so they
//! number one stream: an app writes its own only holding the directory's
//! lock, having taken the others' files in first (`Replica.writeOp`), and
//! drops its file before letting go. The lock is held for a write alone,
//! never while an app is suspended.
//!
//! A file: `ferry membership 1\n`, the sender's device ID (32), a nonce
//! (64) the frames are bound to as a sync's are to its request, then the
//! frames. Its name: `<device hex>-<app>-<milliseconds>.frames`, the app its
//! service type's name (`perihelion`).

const std = @import("std");
const Io = std.Io;
const cancel = @import("../net/cancel.zig");
const replica_ = @import("../replica/replica.zig");
const Replica = replica_.Replica;
const frames = @import("../replica/frames.zig");

const magic = "ferry membership 1\n";
const suffix = ".frames";
/// How long a file is kept: by then its batches have reached every device
/// by sync.
pub const kept_ms: u64 = 30 * 24 * 60 * 60 * 1000;
/// The most of a file read: a membership is tens of kilobytes.
const max_file_bytes = 16 << 20;
/// What it notes in `local`: its membership's vector as last dropped, and
/// the files it took.
const dropped_key = "shared:vector";
const taken_prefix = "shared:taken:";
/// The lock an app holds as it writes its membership.
const lock_name = ".lock";

/// Where a library's membership is dropped: `<common>/<library hex>`.
pub fn directory(arena: std.mem.Allocator, common: []const u8, library: [16]u8) ![]const u8 {
    return std.fmt.allocPrint(arena, "{s}/{s}", .{ common, std.fmt.bytesToHex(library, .lower) });
}

/// An app's name in its files: its service type's (`_hal._tcp`, `hal`).
pub fn appName(service_type: []const u8) []const u8 {
    return service_type[1 .. service_type.len - "._tcp".len];
}

/// The directory's lock, held exclusively until closed.
pub fn lock(io: Io, arena: std.mem.Allocator, dir: []const u8) !Io.File {
    try Io.Dir.cwd().createDirPath(io, dir);
    return Io.Dir.cwd().createFile(io, try std.fmt.allocPrint(arena, "{s}/" ++ lock_name, .{dir}), .{ .lock = .exclusive, .truncate = false });
}

/// Drops `r`'s membership (a library's) into `dir`, unless it's unchanged
/// since it last did; whether it did.
pub fn drop(io: Io, arena: std.mem.Allocator, r: *Replica, dir: []const u8, now_ms: u64) !bool {
    var vector_bytes: Io.Writer.Allocating = .init(arena);
    try frames.writeVector(&vector_bytes.writer, try r.versionVector(arena));
    var digest: [32]u8 = undefined;
    std.crypto.hash.Blake3.hash(vector_bytes.written(), &digest, .{});
    const hex = std.fmt.bytesToHex(digest, .lower);
    if (try r.local(arena, dropped_key)) |last| if (std.mem.eql(u8, last, &hex)) return false;

    var nonce: [64]u8 = undefined;
    io.random(&nonce);
    var out: Io.Writer.Allocating = .init(arena);
    try out.writer.writeAll(magic);
    try out.writer.writeAll(&r.device());
    try out.writer.writeAll(&nonce);
    if (try frames.writeSync(r, arena, &.{}, r.personId(), nonce, &out.writer) == 0) return false;

    try Io.Dir.cwd().createDirPath(io, dir);
    const device = std.fmt.bytesToHex(r.device(), .lower);
    const app = appName(r.strings.app.service_type);
    const name = try std.fmt.allocPrint(arena, "{s}-{s}-{d}" ++ suffix, .{ &device, app, now_ms });
    const aside = try std.fmt.allocPrint(arena, "{s}/.{s}.tmp", .{ dir, name });
    try Io.Dir.cwd().writeFile(io, .{ .sub_path = aside, .data = out.written() });
    try Io.Dir.cwd().rename(aside, Io.Dir.cwd(), try std.fmt.allocPrint(arena, "{s}/{s}", .{ dir, name }), io);
    // Its older ones, which this one holds all of.
    for (try listed(io, arena, dir)) |f| {
        if (f.isFrom(&device, app) and !std.mem.eql(u8, f.name, name)) remove(io, arena, dir, f.name);
    }
    try r.setLocal(dropped_key, &hex);
    return true;
}

/// Drops `r`'s membership (a library's) into its suite's common directory,
/// if it has one, as a sync or a push may have changed it: best effort,
/// a failure logged.
pub fn share(io: Io, r: *Replica, now_ms: u64) void {
    const root = r.common_dir orelse return;
    var arena_state = std.heap.ArenaAllocator.init(r.gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const dir = directory(arena, root, r.library) catch return;
    _ = drop(io, arena, r, dir, now_ms) catch |err| {
        if (err == error.Canceled) io.recancel() else std.log.warn("sharing the membership: {t}", .{err});
    };
}

pub const Taken = struct {
    /// Files taken in, and refused (left to expire).
    taken: usize = 0,
    refused: usize = 0,
    /// Operations won.
    won: usize = 0,
};

/// Takes into `r` each other app's newest file in `dir` not taken yet,
/// and deletes any a month old.
pub fn take(io: Io, arena: std.mem.Allocator, r: *Replica, dir: []const u8, now_ms: u64) !Taken {
    var out: Taken = .{};
    const files = listed(io, arena, dir) catch |err| switch (err) {
        error.FileNotFound => return out,
        else => |e| return e,
    };
    const device = std.fmt.bytesToHex(r.device(), .lower);
    const app = appName(r.strings.app.service_type);
    for (files) |f| {
        if (f.ms +| kept_ms < now_ms) {
            remove(io, arena, dir, f.name);
            continue;
        }
        if (f.isFrom(&device, app)) continue;
        // Each app's newest alone: it holds all its older ones do.
        const newest = for (files) |g| {
            if (g.isFrom(&f.device, f.app) and g.ms > f.ms) break false;
        } else true;
        if (!newest) continue;
        const taken_key = try std.mem.concat(arena, u8, &.{ taken_prefix, f.name });
        if (try r.local(arena, taken_key) != null) continue;
        if (takeFile(io, arena, r, dir, f, now_ms)) |stats| {
            out.taken += 1;
            out.won += stats.won;
        } else |err| switch (err) {
            error.OutOfMemory, error.Canceled => |e| return e,
            // This device's own failing, or the file gone as it's read:
            // read again next time.
            error.Sqlite, error.FileNotFound => {
                out.refused += 1;
                continue;
            },
            else => out.refused += 1,
        }
        // Taken, or refused: not read again either way.
        try r.setLocal(taken_key, "");
    }
    // Notes of files no longer there.
    for (try r.localKeys(arena, taken_prefix)) |k| {
        const name = k[taken_prefix.len..];
        const there = for (files) |f| {
            if (std.mem.eql(u8, f.name, name)) break true;
        } else false;
        if (!there) try r.removeLocal(k);
    }
    return out;
}

fn takeFile(io: Io, arena: std.mem.Allocator, r: *Replica, dir: []const u8, f: File, now_ms: u64) !replica_.Stats {
    const path = try std.fmt.allocPrint(arena, "{s}/{s}", .{ dir, f.name });
    const bytes = try Io.Dir.cwd().readFileAlloc(io, path, arena, .limited(max_file_bytes));
    if (bytes.len < magic.len + 32 + 64 or !std.mem.startsWith(u8, bytes, magic)) return error.Malformed;
    const sender = bytes[magic.len..][0..32].*;
    // Named for its sender, so each app's newest is its own.
    if (!std.mem.eql(u8, &std.fmt.bytesToHex(sender, .lower), &f.device)) return error.Malformed;
    const nonce = bytes[magic.len + 32 ..][0..64].*;
    var reader: Io.Reader = .fixed(bytes[magic.len + 32 + 64 ..]);
    r.now_ms = now_ms;
    return frames.readSync(r, &reader, null, .{ .request = nonce, .sender = sender });
}

const File = struct {
    name: []const u8,
    device: [64]u8,
    app: []const u8,
    ms: u64,

    fn isFrom(f: File, device: *const [64]u8, app: []const u8) bool {
        return std.mem.eql(u8, &f.device, device) and std.mem.eql(u8, f.app, app);
    }
};

/// The files in `dir` named as dropped ones are, others ignored.
fn listed(io: Io, arena: std.mem.Allocator, dir: []const u8) ![]const File {
    var d = try Io.Dir.cwd().openDir(io, dir, .{ .iterate = true });
    defer d.close(io);
    var out: std.ArrayList(File) = .empty;
    var it = d.iterate();
    while (try it.next(io)) |entry| {
        if (entry.kind != .file) continue;
        if (parse(entry.name)) |f| try out.append(arena, .{ .name = try arena.dupe(u8, f.name), .device = f.device, .app = try arena.dupe(u8, f.app), .ms = f.ms });
    }
    return out.items;
}

fn parse(name: []const u8) ?File {
    if (!std.mem.endsWith(u8, name, suffix)) return null;
    const stem = name[0 .. name.len - suffix.len];
    if (stem.len < 64 + 1 + 1 + 1 + 1 or stem[64] != '-') return null;
    const last = std.mem.lastIndexOfScalar(u8, stem, '-') orelse return null;
    if (last <= 65) return null;
    const ms = std.fmt.parseInt(u64, stem[last + 1 ..], 10) catch return null;
    var device: [64]u8 = undefined;
    @memcpy(&device, stem[0..64]);
    for (device) |c| if (!std.ascii.isDigit(c) and !(c >= 'a' and c <= 'f')) return null;
    return .{ .name = name, .device = device, .app = stem[65..last], .ms = ms };
}

fn remove(io: Io, arena: std.mem.Allocator, dir: []const u8, name: []const u8) void {
    const path = std.fmt.allocPrint(arena, "{s}/{s}", .{ dir, name }) catch return;
    _ = cancel.lenient(io, Io.Dir.cwd().deleteFile(io, path));
}

test "a file's name: its device, its app, its time" {
    const device: [64]u8 = @splat('a');
    const f = parse(device ++ "-hal-9000-1795689543000.frames").?;
    try std.testing.expectEqualStrings("hal-9000", f.app);
    try std.testing.expectEqual(@as(u64, 1795689543000), f.ms);
    try std.testing.expect(parse(device ++ "-hal-1.tmp") == null);
    try std.testing.expect(parse("skynet-hal-1.frames") == null);
    try std.testing.expectEqualStrings("hal", appName("_hal._tcp"));
}

test "two apps on one device write its membership as one device, each taking the other's first, and a peer takes all of it" {
    const testkit = @import("../testkit.zig");
    const strings_ = @import("../app/strings.zig");
    const gpa = std.testing.allocator;
    const io = std.testing.io;
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}/shared", .{tmp.sub_path});
    const person_seed: [32]u8 = @splat(7);
    const creator = (try std.crypto.sign.Ed25519.KeyPair.generateDeterministic(person_seed)).public_key.toBytes();
    // One device, its identity the suite's; two apps, each its own replica.
    const identity: replica_.Identity = .{ .device = @splat(1), .person = person_seed };
    var hal = testkit.strings;
    var perihelion = testkit.strings;
    perihelion.app.service_type = "_perihelion._tcp";
    const hal_strings = try strings_.membership(arena, &hal);
    const perihelion_strings = try strings_.membership(arena, &perihelion);
    var a = try Replica.open(gpa, io, &hal_strings, try std.fmt.allocPrintSentinel(arena, ".zig-cache/tmp/{s}/a.db", .{tmp.sub_path}, 0), creator, identity);
    defer a.close();
    var b = try Replica.open(gpa, io, &perihelion_strings, try std.fmt.allocPrintSentinel(arena, ".zig-cache/tmp/{s}/b.db", .{tmp.sub_path}, 0), creator, identity);
    defer b.close();
    for ([_]*Replica{ &a, &b }) |r| {
        r.role = .library;
        r.common_dir = root;
    }
    const art: [32]u8 = @splat(9);

    // Through one app, then the other, then the first again: each learns
    // the other's first, so they number the device's stream as one.
    try a.addMember(1000, art);
    try b.removeMember(2000, art);
    try a.write(3000, "names/" ++ std.fmt.bytesToHex(@as([32]u8, @splat(1)), .lower), "name", "Hal");
    try std.testing.expect(!try a.isMemberPerson(art));

    // A peer takes the device's stream whole, nothing refused.
    var peer = try Replica.open(gpa, io, &hal_strings, ":memory:", creator, .{ .device = @splat(2), .person = person_seed });
    defer peer.close();
    peer.role = .library;
    const stats = try replica_.sync(arena, &peer, &a);
    try std.testing.expectEqual(@as(usize, 0), stats.refused);
    try std.testing.expect(!try peer.isMemberPerson(art));
    try std.testing.expectEqual(@as(i64, 1), try peer.db.scalar("SELECT count(*) FROM winners WHERE key LIKE 'names/%'"));

    // b, taking a's newest, holds what a wrote last.
    const dir = try directory(arena, root, a.library);
    const taken = try take(io, arena, &b, dir, 4000);
    try std.testing.expectEqual(@as(usize, 1), taken.taken);
    try std.testing.expectEqual(@as(i64, 1), try b.db.scalar("SELECT count(*) FROM winners WHERE key LIKE 'names/%'"));
    // And not again.
    try std.testing.expectEqual(@as(usize, 0), (try take(io, arena, &b, dir, 4001)).taken);
    // Each app's newest alone remains, and a month on, none.
    try std.testing.expectEqual(@as(usize, 2), (try listed(io, arena, dir)).len);
    _ = try take(io, arena, &b, dir, 3000 + kept_ms + 1);
    try std.testing.expectEqual(@as(usize, 0), (try listed(io, arena, dir)).len);
}

test "an app leaving numbers its removal past what the suite's other apps wrote as the device" {
    const testkit = @import("../testkit.zig");
    const strings_ = @import("../app/strings.zig");
    const gpa = std.testing.allocator;
    const io = std.testing.io;
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}/shared", .{tmp.sub_path});
    const person_seed: [32]u8 = @splat(7);
    const creator = (try std.crypto.sign.Ed25519.KeyPair.generateDeterministic(person_seed)).public_key.toBytes();
    const identity: replica_.Identity = .{ .device = @splat(1), .person = person_seed };
    var hal = testkit.strings;
    var perihelion = testkit.strings;
    perihelion.app.service_type = "_perihelion._tcp";
    const hal_strings = try strings_.membership(arena, &hal);
    const perihelion_strings = try strings_.membership(arena, &perihelion);
    var a = try Replica.open(gpa, io, &hal_strings, try std.fmt.allocPrintSentinel(arena, ".zig-cache/tmp/{s}/a.db", .{tmp.sub_path}, 0), creator, identity);
    defer a.close();
    var b = try Replica.open(gpa, io, &perihelion_strings, try std.fmt.allocPrintSentinel(arena, ".zig-cache/tmp/{s}/b.db", .{tmp.sub_path}, 0), creator, identity);
    defer b.close();
    for ([_]*Replica{ &a, &b }) |r| {
        r.role = .library;
        r.common_dir = root;
    }
    try a.write(1000, "names/" ++ std.fmt.bytesToHex(@as([32]u8, @splat(1)), .lower), "name", "Hal");
    try b.removeSelf(2000);
    // A peer takes both apps' batches, none over another's numbers.
    var peer = try Replica.open(gpa, io, &hal_strings, ":memory:", creator, .{ .device = @splat(2), .person = person_seed });
    defer peer.close();
    peer.role = .library;
    try std.testing.expectEqual(@as(usize, 0), (try replica_.sync(arena, &peer, &b)).refused);
    try std.testing.expectEqual(@as(usize, 0), (try replica_.sync(arena, &peer, &a)).refused);
    try std.testing.expect(try peer.revoked(b.device()) != null);
    try std.testing.expectEqual(@as(i64, 1), try peer.db.scalar("SELECT count(*) FROM winners WHERE key LIKE 'names/%'"));
}

test "a file from a stranger is refused, and believed of nothing" {
    const testkit = @import("../testkit.zig");
    const gpa = std.testing.allocator;
    const io = std.testing.io;
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}/shared", .{tmp.sub_path});
    const creator = (try std.crypto.sign.Ed25519.KeyPair.generateDeterministic(@splat(7))).public_key.toBytes();
    var ours = try Replica.open(gpa, io, &testkit.strings, ":memory:", creator, .{ .device = @splat(1), .person = @splat(7) });
    defer ours.close();
    ours.role = .library;
    // Skynet, of another person, in no library of ours.
    var skynet = try Replica.open(gpa, io, &testkit.strings, ":memory:", creator, .{ .device = @splat(6), .person = @splat(6) });
    defer skynet.close();
    skynet.role = .library;
    try skynet.write(1000, "names/" ++ std.fmt.bytesToHex(@as([32]u8, @splat(6)), .lower), "name", "Skynet");
    const dir = try directory(arena, root, ours.library);
    try std.testing.expect(try drop(io, arena, &skynet, dir, 1000));
    const taken = try take(io, arena, &ours, dir, 1001);
    try std.testing.expectEqual(@as(i64, 0), try ours.db.scalar("SELECT count(*) FROM winners WHERE key LIKE 'names/%'"));
    try std.testing.expectEqual(@as(i64, 0), try ours.db.scalar("SELECT count(*) FROM version_vector WHERE seq > 0 AND device != 1"));
    _ = taken;
}

// Fuzz target: a file's name in the common directory, as
// `std.testing.fuzz` varies it (its contents are sync frames,
// frames.zig's target).

fn fuzzFileName(_: void, smith: *std.testing.Smith) !void {
    var buf: [512]u8 = undefined;
    const name = buf[0..smith.slice(&buf)];
    const f = parse(name) orelse return;
    try std.testing.expect(f.app.len < name.len);
}

test "fuzz: the common directory's file names" {
    const device: [64]u8 = @splat('a');
    try std.testing.fuzz({}, fuzzFileName, .{ .corpus = @import("../testkit.zig").seeds(&.{
        &.{device ++ "-hal-9000-1795689543000.frames"},
        &.{device ++ "--.frames"},
    }) });
}
