//! What tests share: Ferry's collection of a new library, opened as
//! Cinematheque opens one (its app, video's content type and the files
//! package's), in a test's own directory. Only tests import it.

const std = @import("std");
const api = @import("ferry").api;
const Replica = @import("ferry").testkit.internals.replica.Replica;

pub const Fixture = struct {
    tmp: std.testing.TmpDir,
    suite: *api.Suite,
    c: *api.Collection,

    pub fn open(io: std.Io) !*Fixture {
        const gpa = std.testing.allocator;
        const f = try gpa.create(Fixture);
        errdefer gpa.destroy(f);
        f.tmp = std.testing.tmpDir(.{});
        errdefer f.tmp.cleanup();
        var buf: [256]u8 = undefined;
        const dir = try std.fmt.bufPrint(&buf, ".zig-cache/tmp/{s}", .{f.tmp.sub_path});
        var shared_buf: [256]u8 = undefined;
        const shared = try std.fmt.bufPrint(&shared_buf, "{s}/shared", .{dir});
        var arena: std.heap.ArenaAllocator = .init(gpa);
        defer arena.deinit();
        f.suite = try api.Suite.open(gpa, io, try @import("app/app.zig").ferryApp(arena.allocator()), dir, shared, "_cinemock._tcp");
        errdefer f.suite.close();
        f.c = try api.Collection.open(f.suite, try f.suite.createLibrary(arena.allocator(), ""));
        return f;
    }

    /// Its collection's replica, for writes a test makes as another
    /// device's sync would bring them, at clocks of its choosing.
    pub fn replica(f: *Fixture) *Replica {
        return &f.c.replica;
    }

    pub fn close(f: *Fixture) void {
        f.c.close();
        f.suite.close();
        f.tmp.cleanup();
        std.testing.allocator.destroy(f);
    }
};
