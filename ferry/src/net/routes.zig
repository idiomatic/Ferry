//! Ferry's port: sessions (session.zig) with devices alone, naming no
//! library in the clear: each asks this device's certificate in a library
//! (`certify`) and syncs its membership and the app's collection, asks
//! which libraries it holds of the asker's person, or the app's version;
//! one that stays open (a link's) asks to be told of changes (`watch`).
//! Browsers go to an app's front-end (web.zig), as they can't speak it.

const std = @import("std");
const Io = std.Io;
const Ed25519 = std.crypto.sign.Ed25519;
const sync_ = @import("sync.zig");
const serve_ = @import("serve.zig");
const session = @import("session.zig");
const deadline = @import("deadline.zig");
const libraries = @import("libraries.zig");
const links = @import("links.zig");
const replica_ = @import("../replica/replica.zig");
const Store = @import("../library/store.zig").Store;
const Strings = @import("../app/strings.zig").Strings;

pub const Router = struct {
    /// The suite's strings (its name, the session's domain), and this
    /// device's seeds.
    strings: *const Strings,
    identity: replica_.Identity,
    /// Each library's membership, and the app's collection of it.
    sharing: []const sync_.Sharing,
    /// This device's store, for which of its libraries list an asker's
    /// person; none, none answered.
    store: ?*const Store = null,
    /// What a version's asked answers: the app's bytes, unread.
    version: []const u8 = "",
    /// Sessions staying open, told of changes to what their peers pulled;
    /// none, none told.
    watchers: ?*links.Watchers = null,
    /// This device's links, made again at once as a device proves itself
    /// here (`retryNow`); none, none made.
    links: ?*links.Manager = null,

    pub fn handler(r: *Router) serve_.StreamHandler {
        return .{ .context = r, .function = serveSession };
    }

    /// This device's certificate in `library`, if it serves it.
    fn certify(r: *const Router, library: [16]u8) ?[96]u8 {
        for (r.sharing) |*sharing| if (std.mem.eql(u8, &replica_.libraryId(sharing.creator), &library)) return sync_.certificateOf(sharing) catch null;
        return null;
    }
};

/// The most requests (pulls and pushes) a session takes before its device
/// has proved who it is: a device syncing proves itself by its first, so
/// a stranger's are refused but a few, each its signature's checking and a
/// removal's applying.
pub const unproved_requests = 4;

fn serveSession(context: ?*anyopaque, io: Io, gpa: std.mem.Allocator, reader: *Io.Reader, writer: *Io.Writer, _: Io.net.IpAddress) Io.Cancelable!void {
    const r: *Router = @ptrCast(@alignCast(context.?));
    answer(r, io, gpa, reader, writer) catch |err| if (err == error.Canceled) return error.Canceled;
}

fn answer(r: *Router, io: Io, gpa: std.mem.Allocator, reader: *Io.Reader, writer: *Io.Writer) !void {
    const device = try Ed25519.KeyPair.generateDeterministic(r.identity.device);
    var s = try deadline.within(io, session.hello_ms, session.accept, .{ io, r.strings, reader, writer, device });
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    // The replicas its requests open, each once a session.
    var opened: sync_.Opened = .{ .gpa = gpa };
    defer opened.deinit();
    // Requests before its device proved who it is.
    var unproved: usize = 0;
    // One ask of the libraries in common a session, as each opens every
    // library's replica, so a device can't make this one do so without end.
    var asked = false;
    // Each library's certificate made once a session (three signatures'
    // work), as a link asks it again each sync; one of a library this device
    // isn't in, refused, and no more asked than it's in, so a device can't
    // make it sign without end.
    var certified: std.ArrayList(Certified) = .empty;
    var refused: usize = 0;
    defer certified.deinit(gpa);
    // A device has a request head's time to prove who it is, all told, not
    // each message's, so pings before it can't hold a connection open.
    const began = Io.Timestamp.now(io, .awake).toMilliseconds();
    // Told of changes to what its peer pulled, once it has, in a session
    // that asked (a link's): a sync's reads no message unasked.
    var linking = false;
    var watcher: links.Watchers.Watcher = .{ .session = &s };
    // Whether this session's device has proved itself yet, to retry links
    // once it has.
    var was_proved = false;
    defer if (r.watchers) |ws| ws.forget(io, &watcher);
    // Its own task telling the peer of changes, once it's watching.
    var telling: ?Io.Future(Io.Cancelable!void) = null;
    defer if (telling) |*t| {
        watcher.end(io);
        t.cancel(io) catch {};
    };
    while (true) {
        _ = arena_state.reset(.retain_capacity);
        const arena = arena_state.allocator();
        // Each message within the time a request's head has, so no device
        // holds a connection saying nothing; once one proves who it is, the
        // time between a link's pings.
        const wait: i64 = if (s.is_proved) links.idle_ms else serve_.head_ms - (Io.Timestamp.now(io, .awake).toMilliseconds() - began);
        if (wait <= 0) return;
        if (s.is_proved and !was_proved) {
            was_proved = true;
            if (r.links) |l| l.retryNow();
        }
        const m = s.receiveWithin(io, arena, wait) catch |err| switch (err) {
            error.EndOfStream => return,
            else => return err,
        };
        switch (m.kind) {
            .pull, .push => {
                if (!s.is_proved) {
                    if (unproved == unproved_requests) return;
                    unproved += 1;
                }
                if (m.body.len < 16) {
                    try s.refuse(arena, .malformed, "");
                    continue;
                }
                const sharing = replicaOf(r, m.body[0..16].*) orelse {
                    try s.refuse(arena, .unknown_replica, "");
                    continue;
                };
                if (m.kind == .pull) {
                    const peer = try sync_.answerPull(sharing, &opened, io, arena, &s, m.body[16..]) orelse continue;
                    if (if (linking) r.watchers else null) |ws| {
                        try ws.watch(io, &watcher, sharing.id(), peer);
                        if (telling == null) telling = try io.concurrent(links.Watchers.tell, .{ ws, io, &watcher });
                    }
                    continue;
                }
                if (m.body.len < 20) {
                    try s.refuse(arena, .malformed, "");
                    continue;
                }
                const len = std.mem.readInt(u32, m.body[16..20], .little);
                if (m.body.len < 20 + @as(usize, len)) {
                    try s.refuse(arena, .malformed, "");
                    continue;
                }
                try sync_.answerPush(sharing, &opened, io, arena, &s, m.body[20..][0..len], m.body[20 + len ..]);
            },
            .libraries => {
                if (asked) {
                    try s.refuse(arena, .malformed, "");
                    continue;
                }
                asked = true;
                const store = r.store orelse {
                    try s.refuse(arena, .malformed, "");
                    continue;
                };
                const answered = libraries.answerFor(store, io, arena, m.body) catch |err| {
                    try s.refuse(arena, .of(err), "");
                    continue;
                };
                try s.send(arena, .held, &.{answered});
            },
            .version => try s.send(arena, .versioned, &.{r.version}),
            .certify => {
                // This device's certificate in a library it serves, as a
                // session carries every one two share.
                if (m.body.len != 16) {
                    try s.refuse(arena, .malformed, "");
                    continue;
                }
                const id = m.body[0..16].*;
                const known = for (certified.items) |x| {
                    if (std.mem.eql(u8, &x.library, &id)) break x.certificate;
                } else null;
                if (known) |c| {
                    try s.send(arena, .certified, &.{&c});
                    continue;
                }
                if (certified.items.len + refused >= libraryCount(r)) {
                    try s.refuse(arena, .malformed, "");
                    continue;
                }
                const certificate = Router.certify(r, id) orelse {
                    refused += 1;
                    try s.refuse(arena, .unknown_replica, "");
                    continue;
                };
                try certified.append(gpa, .{ .library = id, .certificate = certificate });
                try s.send(arena, .certified, &.{&certificate});
            },
            .ping => try s.send(arena, .pong, &.{}),
            .watch => linking = true,
            else => try s.refuse(arena, .malformed, ""),
        }
    }
}

const Certified = struct { library: [16]u8, certificate: [96]u8 };

/// How many libraries this device serves (each a membership and a
/// collection among `sharing`).
fn libraryCount(r: *const Router) usize {
    var n: usize = 0;
    for (r.sharing, 0..) |a, i| {
        const seen = for (r.sharing[0..i]) |b| {
            if (std.mem.eql(u8, &a.creator, &b.creator)) break true;
        } else false;
        if (!seen) n += 1;
    }
    return n;
}

/// The replica a session syncs by `id`, a library's membership or the
/// app's collection of it, as each request proves its device in that
/// replica's library.
fn replicaOf(r: *Router, id: [16]u8) ?*const sync_.Sharing {
    for (r.sharing) |*sharing| if (std.mem.eql(u8, &sharing.id(), &id)) return sharing;
    return null;
}
