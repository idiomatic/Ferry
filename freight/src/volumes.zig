//! The computer's volumes: whether they've changed (a drive plugged in or
//! unplugged, a share mounted), for a server whose media holds them to
//! look again at once rather than at its next crawl; and a volume's free
//! space, which downloads keep a floor of.

const std = @import("std");
const Io = std.Io;
const cancel = @import("ferry").net.cancel;
const builtin = @import("builtin");

/// A digest of the mount table: changes as a volume mounts or unmounts.
/// One small read, however many volumes (`/proc/self/mountinfo` on Linux,
/// `getfsstat` on macOS); 0 where it can't be told.
pub fn signature(io: Io, gpa: std.mem.Allocator) u64 {
    switch (builtin.os.tag) {
        .linux => {
            const text = cancel.lenient(io, Io.Dir.cwd().readFileAlloc(io, "/proc/self/mountinfo", gpa, .limited(4 << 20))) orelse return 0;
            defer gpa.free(text);
            return std.hash.Wyhash.hash(0, text);
        },
        .macos => {
            const count = getfsstat(null, 0, mnt_nowait);
            if (count <= 0) return 0;
            // Room for a few more, as one may mount between the calls.
            const all = gpa.alloc(Statfs, @intCast(count + 4)) catch return 0;
            defer gpa.free(all);
            const got = getfsstat(all.ptr, @intCast(all.len * @sizeOf(Statfs)), mnt_nowait);
            if (got <= 0) return 0;
            var h = std.hash.Wyhash.init(0);
            for (all[0..@intCast(got)]) |*v| {
                h.update(std.mem.sliceTo(&v.f_mntonname, 0));
                h.update(std.mem.sliceTo(&v.f_mntfromname, 0));
            }
            return h.final();
        },
        else => return 0,
    }
}

/// An app's own reading of the free bytes on the volume holding a path
/// (negative, unknown), where the system's own is better than `statfs`'s
/// (iOS's, counting what it would purge for an app's important use): called
/// from whatever thread reconciles or reports.
pub const Reader = *const fn ([*:0]const u8) callconv(.c) i64;
var reader: std.atomic.Value(?Reader) = .init(null);

/// Reads free space by `read` from now on (null: the system's again).
pub fn readFreeBy(read: ?Reader) void {
    reader.store(read, .release);
}

/// Free bytes for this person on the volume holding `dir`: by the app's
/// reader, if it gave one (`readFreeBy`); else if the platform tells (macOS
/// and Linux); else, or the call failing, null.
pub fn freeBytes(arena: std.mem.Allocator, dir: []const u8) ?u64 {
    const path = arena.dupeSentinel(u8, dir, 0) catch return null;
    if (reader.load(.acquire)) |read| {
        const free = read(path.ptr);
        return if (free < 0) null else @intCast(free);
    }
    switch (builtin.os.tag) {
        .macos => {
            var st: Statfs = undefined;
            if (statfs(path.ptr, &st) != 0) return null;
            return st.f_bavail *| st.f_bsize;
        },
        .linux => {
            var st: Statvfs = undefined;
            if (statvfs(path.ptr, &st) != 0) return null;
            // Blocks are counted in the fragment size.
            return @as(u64, st.f_bavail) *| @as(u64, st.f_frsize);
        },
        else => return null,
    }
}

/// Whether `dir` is on a network volume (a NAS's share mounted here), as
/// macOS says (its volume not `MNT_LOCAL`); elsewhere, where only servers'
/// sources are, or the call failing, false.
pub fn onNetwork(arena: std.mem.Allocator, dir: []const u8) bool {
    if (builtin.os.tag != .macos) return false;
    const path = arena.dupeSentinel(u8, dir, 0) catch return false;
    var st: Statfs = undefined;
    if (statfs(path.ptr, &st) != 0) return false;
    return st.f_flags & mnt_local == 0;
}
/// macOS's flag for a volume on a local disk.
const mnt_local = 0x0000_1000;

/// Linux's `struct statvfs` on 64-bit glibc and musl, padded past its end.
const Statvfs = extern struct {
    f_bsize: c_ulong,
    f_frsize: c_ulong,
    f_blocks: c_ulong,
    f_bfree: c_ulong,
    f_bavail: c_ulong,
    f_rest: [16]c_ulong,
};
extern "c" fn statvfs(path: [*:0]const u8, buf: *Statvfs) c_int;

/// macOS's `struct statfs` (64-bit inodes).
pub const Statfs = extern struct {
    f_bsize: u32,
    f_iosize: i32,
    f_blocks: u64,
    f_bfree: u64,
    f_bavail: u64,
    f_files: u64,
    f_ffree: u64,
    f_fsid: [2]i32,
    f_owner: u32,
    f_type: u32,
    f_flags: u32,
    f_fssubtype: u32,
    f_fstypename: [16]u8,
    f_mntonname: [1024]u8,
    f_mntfromname: [1024]u8,
    f_flags_ext: u32,
    f_reserved: [7]u32,
};
pub const statfs = @extern(*const fn ([*:0]const u8, *Statfs) callconv(.c) c_int, .{
    .name = if (builtin.cpu.arch == .x86_64) "statfs$INODE64" else "statfs",
});
const getfsstat = @extern(*const fn (?[*]Statfs, c_int, c_int) callconv(.c) c_int, .{
    .name = if (builtin.cpu.arch == .x86_64) "getfsstat$INODE64" else "getfsstat",
});
/// Without asking each file system afresh, which a hung share would hold.
const mnt_nowait = 2;

test "a folder on this computer's own disk isn't on the network" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    try std.testing.expect(!onNetwork(arena_state.allocator(), "."));
}

test "the mount table has a signature, the same while nothing mounts" {
    if (builtin.os.tag != .linux and builtin.os.tag != .macos) return error.SkipZigTest;
    const io = std.testing.io;
    const a = signature(io, std.testing.allocator);
    try std.testing.expect(a != 0);
    try std.testing.expectEqual(a, signature(io, std.testing.allocator));
}

test "an app's reader of free space stands for the system's, unknown as negative" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const Fake = struct {
        fn some(_: [*:0]const u8) callconv(.c) i64 {
            return 1234;
        }
        fn unknown(_: [*:0]const u8) callconv(.c) i64 {
            return -1;
        }
    };
    defer readFreeBy(null);
    readFreeBy(Fake.some);
    try std.testing.expectEqual(@as(?u64, 1234), freeBytes(arena, "."));
    readFreeBy(Fake.unknown);
    try std.testing.expectEqual(@as(?u64, null), freeBytes(arena, "."));
}
