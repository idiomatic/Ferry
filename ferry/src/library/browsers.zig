//! Browsers paired as devices, over a front-end's HTTP (an app's own
//! server, never Ferry's port): a browser on another machine asks the
//! front-end to pair, which `begin`s it, giving it a cookie (`setCookie`:
//! `HttpOnly`, `SameSite=Strict`) and a code to show; someone at this device
//! takes the code (`Suite.pairBrowser`), and the browser is then this
//! device's person's, by the hash of its cookie, kept beside the device's
//! seeds, so every front-end on its data directory (an app's, its
//! command-line app's) takes the one pairing. `state` says where a browser
//! stands: paired, waiting, or none.
//!
//! Kept in `<data directory>/browsers`, a line each: the cookie's SHA-256
//! in hex, the person's ID in hex, and when it was paired, in milliseconds,
//! separated by tabs; changed holding the directory's lock (`.lock`), so
//! processes on one data directory pairing or forgetting browsers at once
//! lose none.

const std = @import("std");
const Io = std.Io;
const Sha256 = std.crypto.hash.sha2.Sha256;
const pairing = @import("pairing.zig");

/// The most browsers waiting for their codes to be taken at once.
const max_pending = 16;
/// How long a code waits.
pub const pending_ms = 10 * 60 * 1000;
pub const file_name = "browsers";
/// The lock a process holds as it changes the file.
const lock_name = ".lock";

/// `dir`'s lock, held exclusively until closed.
fn lock(io: Io, arena: std.mem.Allocator, dir: []const u8) !Io.File {
    try Io.Dir.cwd().createDirPath(io, dir);
    return Io.Dir.cwd().createFile(io, try std.fmt.allocPrint(arena, "{s}/" ++ lock_name, .{dir}), .{ .lock = .exclusive, .truncate = false });
}

/// A paired browser: its ID (the start of its cookie's hash, in hex), its
/// person's ID in hex, and when it was paired.
pub const Kept = struct {
    id: []const u8,
    hash: [64]u8,
    person: []const u8,
    paired_ms: i64,
};

/// Where a browser stands, by its cookie.
pub const State = enum { none, waiting, paired };

const Pending = struct { token: [32]u8, code: pairing.Code, until_ms: u64 };

pub const Browsers = struct {
    gpa: std.mem.Allocator,
    /// Where paired browsers are kept: the suite's identity's directory.
    dir: []const u8,
    /// Its cookie's name: `ferry-<suite>`.
    cookie: []const u8,
    mutex: Io.Mutex = .init,
    pending: [max_pending]Pending = undefined,
    count: usize = 0,

    /// Pairs the browser showing `code`, as `person`'s.
    pub fn approve(b: *Browsers, io: Io, code: []const u8, person: [32]u8, now_ms: u64) !void {
        const token = blk: {
            b.mutex.lockUncancelable(io);
            defer b.mutex.unlock(io);
            for (b.pending[0..b.count], 0..) |p, i| {
                if (p.until_ms < now_ms or !std.mem.eql(u8, &p.code, std.mem.trim(u8, code, " \n"))) continue;
                b.pending[i] = b.pending[b.count - 1];
                b.count -= 1;
                break :blk p.token;
            }
            return error.WrongCode;
        };
        var arena_state = std.heap.ArenaAllocator.init(b.gpa);
        defer arena_state.deinit();
        try add(io, arena_state.allocator(), b.dir, hashOf(token), person, now_ms);
    }

    /// The person of the paired browser whose `Cookie` header this is.
    pub fn personOf(b: *Browsers, io: Io, arena: std.mem.Allocator, cookie: ?[]const u8) !?[]const u8 {
        const token = tokenOf(cookie orelse return null, b.cookie) orelse return null;
        const hash = hashOf(token);
        for (try list(io, arena, b.dir)) |k| if (std.mem.eql(u8, &k.hash, &hash)) return k.person;
        return null;
    }

    /// Where the browser whose `Cookie` header this is stands.
    pub fn state(b: *Browsers, io: Io, arena: std.mem.Allocator, cookie: ?[]const u8, now_ms: u64) !State {
        const token = tokenOf(cookie orelse return .none, b.cookie) orelse return .none;
        if (try b.personOf(io, arena, cookie) != null) return .paired;
        b.mutex.lockUncancelable(io);
        defer b.mutex.unlock(io);
        for (b.pending[0..b.count]) |p| if (std.mem.eql(u8, &p.token, &token) and p.until_ms >= now_ms) return .waiting;
        return .none;
    }

    /// A new browser waiting, replacing the oldest if they're many: the code
    /// to show it, and its `Set-Cookie` header's value.
    pub fn begin(b: *Browsers, io: Io, arena: std.mem.Allocator, now_ms: u64) !struct { code: pairing.Code, set_cookie: []const u8 } {
        var token: [32]u8 = undefined;
        io.random(&token);
        b.mutex.lockUncancelable(io);
        defer b.mutex.unlock(io);
        const code = pairing.newCode(io);
        const p: Pending = .{ .token = token, .code = code, .until_ms = now_ms + pending_ms };
        if (b.count < max_pending) {
            b.pending[b.count] = p;
            b.count += 1;
        } else {
            var oldest: usize = 0;
            for (b.pending, 0..) |q, i| if (q.until_ms < b.pending[oldest].until_ms) {
                oldest = i;
            };
            b.pending[oldest] = p;
        }
        const set_cookie = try std.fmt.allocPrint(arena, "{s}={s}; Path=/; HttpOnly; SameSite=Strict; Max-Age=31536000", .{ b.cookie, std.fmt.bytesToHex(token, .lower) });
        return .{ .code = code, .set_cookie = set_cookie };
    }
};

/// The token a `Cookie` header's cookie named `name` holds.
fn tokenOf(all: []const u8, name: []const u8) ?[32]u8 {
    var it = std.mem.splitScalar(u8, all, ';');
    while (it.next()) |raw| {
        const c = std.mem.trim(u8, raw, " ");
        if (c.len != name.len + 1 + 64 or !std.mem.startsWith(u8, c, name) or c[name.len] != '=') continue;
        var token: [32]u8 = undefined;
        _ = std.fmt.hexToBytes(&token, c[name.len + 1 ..]) catch return null;
        return token;
    }
    return null;
}

fn hashOf(token: [32]u8) [64]u8 {
    var digest: [32]u8 = undefined;
    Sha256.hash(&token, &digest, .{});
    return std.fmt.bytesToHex(digest, .lower);
}

/// The paired browsers kept in `dir`.
pub fn list(io: Io, arena: std.mem.Allocator, dir: []const u8) ![]const Kept {
    const text = Io.Dir.cwd().readFileAlloc(io, try std.fmt.allocPrint(arena, "{s}/" ++ file_name, .{dir}), arena, .limited(1 << 20)) catch |err| switch (err) {
        error.FileNotFound => return &.{},
        else => |e| return e,
    };
    var out: std.ArrayList(Kept) = .empty;
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |line| {
        var fields = std.mem.splitScalar(u8, line, '\t');
        const hash = fields.next() orelse continue;
        const person = fields.next() orelse continue;
        const ms = std.fmt.parseInt(i64, fields.next() orelse continue, 10) catch continue;
        if (hash.len != 64 or person.len != 64) continue;
        try out.append(arena, .{ .id = hash[0..16], .hash = hash[0..64].*, .person = person, .paired_ms = ms });
    }
    return out.items;
}

fn add(io: Io, arena: std.mem.Allocator, dir: []const u8, hash: [64]u8, person: [32]u8, now_ms: u64) !void {
    const held = try lock(io, arena, dir);
    defer held.close(io);
    var kept: std.ArrayList(Kept) = .empty;
    try kept.appendSlice(arena, try list(io, arena, dir));
    try kept.append(arena, .{ .id = "", .hash = hash, .person = try arena.dupe(u8, &std.fmt.bytesToHex(person, .lower)), .paired_ms = @intCast(now_ms) });
    try write(io, arena, dir, kept.items);
}

/// Forgets the paired browser `id`; `NoSuchKey` if there's none.
pub fn forget(io: Io, arena: std.mem.Allocator, dir: []const u8, id: []const u8) !void {
    const held = try lock(io, arena, dir);
    defer held.close(io);
    var kept: std.ArrayList(Kept) = .empty;
    var found = false;
    for (try list(io, arena, dir)) |k| {
        if (std.mem.eql(u8, k.id, id)) found = true else try kept.append(arena, k);
    }
    if (!found) return error.NoSuchKey;
    try write(io, arena, dir, kept.items);
}

/// Written aside and renamed into place, its owner's alone, holding the
/// directory's lock.
fn write(io: Io, arena: std.mem.Allocator, dir: []const u8, kept: []const Kept) !void {
    var out: Io.Writer.Allocating = .init(arena);
    for (kept) |k| try out.writer.print("{s}\t{s}\t{d}\n", .{ &k.hash, k.person, k.paired_ms });
    try Io.Dir.cwd().createDirPath(io, dir);
    const aside = try std.fmt.allocPrint(arena, "{s}/." ++ file_name ++ ".tmp", .{dir});
    const permissions: Io.File.Permissions = if (@hasDecl(Io.File.Permissions, "fromMode")) .fromMode(0o600) else .default_file;
    try Io.Dir.cwd().writeFile(io, .{ .sub_path = aside, .data = out.written(), .flags = .{ .permissions = permissions } });
    try Io.Dir.cwd().rename(aside, Io.Dir.cwd(), try std.fmt.allocPrint(arena, "{s}/" ++ file_name, .{dir}), io);
}

test "paired browsers kept, listed, and forgotten" {
    const io = std.testing.io;
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const dir = try std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    try std.testing.expectEqual(@as(usize, 0), (try list(io, arena, dir)).len);
    try add(io, arena, dir, hashOf(@splat(1)), @splat(7), 1000);
    try add(io, arena, dir, hashOf(@splat(2)), @splat(7), 2000);
    const kept = try list(io, arena, dir);
    try std.testing.expectEqual(@as(usize, 2), kept.len);
    try forget(io, arena, dir, kept[0].id);
    try std.testing.expectEqual(@as(usize, 1), (try list(io, arena, dir)).len);
    try std.testing.expectError(error.NoSuchKey, forget(io, arena, dir, "skynet"));
}

test "two processes pairing browsers at once lose none" {
    const io = std.testing.io;
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const dir = try std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    const Writer = struct {
        fn run(dir_: []const u8, first: u8) !void {
            var state = std.heap.ArenaAllocator.init(std.heap.page_allocator);
            defer state.deinit();
            for (first..first + 25) |i| try add(std.testing.io, state.allocator(), dir_, hashOf(@splat(@intCast(i))), @splat(7), 1000);
        }
    };
    var one = try io.concurrent(Writer.run, .{ dir, 0 });
    var other = try io.concurrent(Writer.run, .{ dir, 100 });
    try one.await(io);
    try other.await(io);
    try std.testing.expectEqual(@as(usize, 50), (try list(io, arena, dir)).len);
}

// Fuzz target: a browser's `Cookie` header, as `std.testing.fuzz` varies it.

fn fuzzCookie(_: void, smith: *std.testing.Smith) !void {
    var buf: [4096]u8 = undefined;
    const cookie = buf[0..smith.slice(&buf)];
    _ = tokenOf(cookie, "ferry-hal");
}

test "fuzz: a browser's cookie" {
    try std.testing.fuzz({}, fuzzCookie, .{ .corpus = @import("../testkit.zig").seeds(&.{
        &.{"theme=dark; ferry-hal=" ++ @as([64]u8, @splat('a'))},
        &.{"ferry-hal=" ++ @as([64]u8, @splat('z')) ++ ";;"},
    }) });
}
