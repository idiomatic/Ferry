//! A server: connections limited, in all and by address, each answered by
//! HTTP (a request's head within a deadline, its answer as long as it
//! makes headway, `/version` answered, and the rest the handler's, else
//! 404) or given whole to a stream's handler (as Ferry's sessions are,
//! session.zig). (Folders served are Freight's.)

const std = @import("std");
const builtin = @import("builtin");
const priority = @import("priority.zig");
const Io = std.Io;
const cancel = @import("cancel.zig");
const http = std.http;
const deadline = @import("deadline.zig");

/// Answers requests, such as a new device's `POST /pair`.
pub const Handler = struct {
    context: ?*anyopaque,
    /// Returns false to let the server answer instead. `peer` is the
    /// address the request came from.
    function: *const fn (context: ?*anyopaque, io: Io, gpa: std.mem.Allocator, request: *http.Server.Request, peer: Io.net.IpAddress) anyerror!bool,
};

/// Answers a connection whole: its bytes, both ways, are the handler's.
pub const StreamHandler = struct {
    context: ?*anyopaque,
    function: *const fn (context: ?*anyopaque, io: Io, gpa: std.mem.Allocator, reader: *Io.Reader, writer: *Io.Writer, peer: Io.net.IpAddress) Io.Cancelable!void,
};

/// How a server answers its connections.
pub const Answers = union(enum) {
    /// By HTTP: each request the handler's, else 404; `/version`, the
    /// app's build (JSON), before the handler, if given.
    http: struct {
        handler: ?Handler = null,
        version: ?[]const u8 = null,
    },
    /// Each connection given whole to a handler.
    stream: StreamHandler,
};

pub const Options = struct {
    host: []const u8 = "127.0.0.1",
    port: u16,
    /// If `port` is taken, listen on any free port instead (reported to
    /// `on_listen`).
    fallback: bool = false,
    answers: Answers = .{ .http = .{} },
    /// Called once the server listens, with the port it got.
    on_listen: ?*const fn (context: ?*anyopaque, port: u16) void = null,
    on_listen_context: ?*anyopaque = null,
    /// Set (then `wake`) to stop: the server checks it whenever `accept`
    /// returns. Canceling alone can miss a thread blocked in `accept`.
    stop: ?*const std.atomic.Value(bool) = null,
};

const Context = struct {
    io: Io,
    gpa: std.mem.Allocator,
    answers: Answers,
    connections: *Connections,
};

/// How many connections are open at once, at most; the rest are refused
/// (closed unanswered), so hosts opening connections and saying nothing, for
/// which Zig 0.17's `Io` has no read timeout, can't take every task and file
/// descriptor. Media transfers, long as they run, hold one each.
const max_connections = 256;

/// How many of them one address may hold, so one host can't take them all;
/// an app streaming, and a device syncing, hold a few.
const max_per_host = 32;

/// How long a request's head may take to arrive, so a connection that says
/// nothing (or a byte at a time) doesn't hold its place for good. Its
/// answer goes on as long as it makes headway (`answer_ms`).
pub const head_ms = 30 * 1000;

const Connections = struct {
    open: std.atomic.Value(usize) = .init(0),
    max: usize = max_connections,
    per_host: usize = max_per_host,
    /// Connections per address, counted in a slot by its hash: addresses
    /// that share one share its limit, which only errs toward refusing.
    hosts: [1024]std.atomic.Value(u16) = @splat(.init(0)),
    /// The slots' hash's seed, random each time the device serves, so no
    /// one can choose addresses (as from an IPv6 subnet) that share a slot
    /// with another device's and fill it.
    seed: u64 = 0,
    /// The connections' streams, open now, so stopping shuts them down
    /// (`shutAll`) before awaiting their tasks: a read blocked in one then
    /// returns, as a cancelation alone doesn't interrupt it on tvOS.
    streams: [max_connections]?Io.net.Stream = @splat(null),
    guard: Io.Mutex = .init,
    stopped: bool = false,

    /// Tracks an admitted connection's stream, by its index; null once
    /// stopped.
    fn track(c: *Connections, io: Io, stream: Io.net.Stream) ?usize {
        c.guard.lockUncancelable(io);
        defer c.guard.unlock(io);
        if (c.stopped) return null;
        for (&c.streams, 0..) |*s, i| if (s.* == null) {
            s.* = stream;
            return i;
        };
        return null;
    }

    /// Untracks a stream before it's closed, so its descriptor, reused,
    /// isn't shut.
    fn untrack(c: *Connections, io: Io, index: usize) void {
        c.guard.lockUncancelable(io);
        defer c.guard.unlock(io);
        c.streams[index] = null;
    }

    /// Shuts every stream down, tracking none after.
    fn shutAll(c: *Connections, io: Io) void {
        const was = io.swapCancelProtection(.blocked);
        defer _ = io.swapCancelProtection(was);
        c.guard.lockUncancelable(io);
        defer c.guard.unlock(io);
        c.stopped = true;
        for (c.streams) |s| if (s) |stream| @import("connecting.zig").shutDown(io, stream);
    }

    /// Counts a connection from `slot` in, unless there are too many, in
    /// all or from its address. Only the accepting task admits, so a count
    /// of others closing meanwhile only errs toward room.
    fn admit(c: *Connections, host: usize) bool {
        if (c.open.load(.acquire) >= c.max or c.hosts[host].load(.acquire) >= c.per_host) return false;
        _ = c.open.fetchAdd(1, .acq_rel);
        _ = c.hosts[host].fetchAdd(1, .acq_rel);
        return true;
    }

    fn release(c: *Connections, host: usize) void {
        _ = c.open.fetchSub(1, .acq_rel);
        _ = c.hosts[host].fetchSub(1, .acq_rel);
    }

    /// An address's slot, by its host alone (not its port).
    fn slotOf(c: *const Connections, address: Io.net.IpAddress) usize {
        const hash = switch (address) {
            .ip4 => |a| std.hash.Wyhash.hash(c.seed, &a.bytes),
            .ip6 => |a| std.hash.Wyhash.hash(c.seed, &a.bytes),
        };
        return @intCast(hash % 1024);
    }
};

test "connections beyond the limit, or one address's, are refused until others close" {
    var c: Connections = .{ .max = 3, .per_host = 2 };
    try std.testing.expect(c.admit(1));
    try std.testing.expect(c.admit(1));
    try std.testing.expect(!c.admit(1));
    try std.testing.expect(c.admit(2));
    try std.testing.expect(!c.admit(3));
    c.release(1);
    try std.testing.expect(c.admit(3));
    try std.testing.expect(!c.admit(2));
}

extern "c" fn socket(domain: c_uint, sock_type: c_uint, protocol: c_uint) c_int;

/// Listens on `address` with `SO_REUSEADDR` alone, so a restarted server
/// can take its port back at once, but no other process can share it. (Zig's
/// `reuse_address` also sets `SO_REUSEPORT`, which lets two servers take the
/// same port and split its connections.) An IPv6 address takes IPv4 too
/// (`IPV6_V6ONLY` off), its clients' addresses mapped into IPv6's, so `::`
/// answers `localhost` however a browser looks it up (`::1` first, say).
fn listen(address: Io.net.IpAddress) !Io.net.Server {
    const b = try bound(address);
    errdefer _ = std.c.close(b.fd);
    return listening(b);
}

/// A socket bound to an address, not yet listening, and its address, its
/// port the one bound.
const Bound = struct { fd: c_int, address: Io.net.IpAddress };

/// A stream socket bound to `address`, as `listen` says.
fn bound(address: Io.net.IpAddress) !Bound {
    const c = std.c;
    const six = address == .ip6;
    const fd = socket(if (six) c.AF.INET6 else c.AF.INET, c.SOCK.STREAM, 0);
    if (fd < 0) return error.SystemResources;
    errdefer _ = c.close(fd);
    _ = c.fcntl(fd, c.F.SETFD, @as(c_int, c.FD_CLOEXEC));
    const one: c_int = 1;
    if (c.setsockopt(fd, c.SOL.SOCKET, c.SO.REUSEADDR, &one, @sizeOf(c_int)) != 0) return error.Unexpected;
    if (six) {
        const zero: c_int = 0;
        if (c.setsockopt(fd, c.IPPROTO.IPV6, c.IPV6.V6ONLY, &zero, @sizeOf(c_int)) != 0) return error.Unexpected;
    }
    var four: c.sockaddr.in = undefined;
    var sixes: c.sockaddr.in6 = undefined;
    const addr: *c.sockaddr, var len: c.socklen_t = switch (address) {
        .ip4 => |a| blk: {
            four = .{ .port = std.mem.nativeToBig(u16, a.port), .addr = @bitCast(a.bytes) };
            break :blk .{ @ptrCast(&four), @sizeOf(c.sockaddr.in) };
        },
        .ip6 => |a| blk: {
            sixes = .{ .port = std.mem.nativeToBig(u16, a.port), .flowinfo = 0, .addr = a.bytes, .scope_id = 0 };
            break :blk .{ @ptrCast(&sixes), @sizeOf(c.sockaddr.in6) };
        },
    };
    if (c.bind(fd, addr, len) != 0) return switch (c.errno(@as(c_int, -1))) {
        .ADDRINUSE => error.AddressInUse,
        .ACCES => error.AccessDenied,
        else => error.Unexpected,
    };
    if (c.getsockname(fd, addr, &len) != 0) return error.Unexpected;
    return .{ .fd = fd, .address = if (six)
        .{ .ip6 = .{ .bytes = sixes.addr, .port = std.mem.bigToNative(u16, sixes.port) } }
    else
        .{ .ip4 = .{ .bytes = @bitCast(four.addr), .port = std.mem.bigToNative(u16, four.port) } } };
}

/// `b` listening. Its port is in use if another socket took it between
/// binding and listening: `SO_REUSEADDR` lets two bind one port on Linux
/// while neither listens, as two servers started at once do, and the
/// second to listen is refused.
fn listening(b: Bound) !Io.net.Server {
    if (std.c.listen(b.fd, 128) != 0) return switch (std.c.errno(@as(c_int, -1))) {
        .ADDRINUSE => error.AddressInUse,
        else => error.Unexpected,
    };
    return .{ .socket = .{ .handle = b.fd, .address = b.address }, .options = {} };
}

/// Listens on `address`, or on any free port if its port's in use, refused
/// at binding (macOS, or Linux while another listens there) or at listening
/// (Linux, another having listened since binding).
fn listenOrAnyPort(address: Io.net.IpAddress) !Io.net.Server {
    const b = bound(address) catch |err| switch (err) {
        error.AddressInUse => return listen(atPort(address, 0)),
        else => return err,
    };
    return listeningOrAnyPort(b);
}

/// `b` listening, else, if its port's in use, a socket listening on any
/// free port, `b` closed.
fn listeningOrAnyPort(b: Bound) !Io.net.Server {
    return listening(b) catch |err| {
        _ = std.c.close(b.fd);
        return switch (err) {
            error.AddressInUse => listen(atPort(b.address, 0)),
            else => err,
        };
    };
}

/// `address` at another port.
fn atPort(address: Io.net.IpAddress, port: u16) Io.net.IpAddress {
    var out = address;
    out.setPort(port);
    return out;
}

test "a port in use is refused, and a free one found" {
    var first = try listen(.{ .ip4 = .{ .bytes = .{ 127, 0, 0, 1 }, .port = 0 } });
    defer _ = std.c.close(first.socket.handle);
    const port = first.socket.address.getPort();
    try std.testing.expect(port != 0);
    try std.testing.expectError(error.AddressInUse, listen(.{ .ip4 = .{ .bytes = .{ 127, 0, 0, 1 }, .port = port } }));
}

test "a port taken between binding and listening is in use" {
    const first = try bound(.{ .ip4 = .{ .bytes = .{ 127, 0, 0, 1 }, .port = 0 } });
    defer _ = std.c.close(first.fd);
    // Linux binds a second while neither listens; macOS refuses it here.
    const second = bound(first.address) catch |err| return std.testing.expectEqual(error.AddressInUse, err);
    defer _ = std.c.close(second.fd);
    _ = try listening(first);
    try std.testing.expectError(error.AddressInUse, listening(second));
}

test "serving with a fallback while a socket holds the port, bound but not listening" {
    const loopback: Io.net.IpAddress = .{ .ip4 = .{ .bytes = .{ 127, 0, 0, 1 }, .port = 0 } };
    const holder = try bound(loopback);
    defer _ = std.c.close(holder.fd);
    const held = holder.address.getPort();
    var server = try listenOrAnyPort(holder.address);
    defer _ = std.c.close(server.socket.handle);
    const port = server.socket.address.getPort();
    try std.testing.expect(port != 0);
    switch (builtin.os.tag) {
        // Linux binds a second while neither listens, and the first to
        // listen takes the port: the server, the holder not listening.
        .linux => try std.testing.expectEqual(held, port),
        // macOS refuses binding it: the fallback's free port.
        else => try std.testing.expect(port != held),
    }
}

test "serving with a fallback when refused at listening takes a free port" {
    const holder = try bound(.{ .ip4 = .{ .bytes = .{ 127, 0, 0, 1 }, .port = 0 } });
    defer _ = std.c.close(holder.fd);
    // Linux binds a second while neither listens; macOS refuses it here,
    // its fallback tested above.
    const second = bound(holder.address) catch |err| return std.testing.expectEqual(error.AddressInUse, err);
    _ = try listening(holder);
    var server = try listeningOrAnyPort(second);
    defer _ = std.c.close(server.socket.handle);
    const port = server.socket.address.getPort();
    try std.testing.expect(port != 0 and port != holder.address.getPort());
}

test "listening on :: answers IPv4 and IPv6 alike" {
    const io = std.testing.io;
    var server = try listen(try Io.net.IpAddress.parse("::", 0));
    defer _ = std.c.close(server.socket.handle);
    const port = server.socket.address.getPort();
    for ([_]Io.net.IpAddress{ .{ .ip4 = .loopback(port) }, try Io.net.IpAddress.parse("::1", port) }) |to| {
        const stream = try to.connect(io, .{ .mode = .stream });
        stream.close(io);
    }
}

/// Serves until canceled (through `io`).
pub fn serve(io: Io, gpa: std.mem.Allocator, options: Options) !void {
    var connections: Connections = .{};
    io.random(std.mem.asBytes(&connections.seed));
    const ctx: Context = .{
        .io = io,
        .gpa = gpa,
        .answers = options.answers,
        .connections = &connections,
    };

    const address = try Io.net.IpAddress.parse(options.host, options.port);
    var listener = if (options.fallback) try listenOrAnyPort(address) else try listen(address);
    defer listener.deinit(io);
    if (options.on_listen) |f| f(options.on_listen_context, listener.socket.address.getPort());
    var group: Io.Group = .init;
    defer group.cancel(io);
    // Before canceling them, so connections' blocked reads return.
    defer connections.shutAll(io);
    while (true) {
        // A connection that fails to arrive (out of file descriptors, say)
        // is no reason to stop serving: wait a moment, and carry on.
        const stream = listener.accept(io) catch |err| {
            if (err == error.Canceled) return err;
            // Stopping, its listener closing: nothing to say.
            if (options.stop) |stop| if (stop.load(.acquire)) return;
            std.log.err("accept: {t}", .{err});
            io.sleep(.fromMilliseconds(200), .awake) catch return error.Canceled;
            continue;
        };
        if (options.stop) |stop| if (stop.load(.acquire)) {
            stream.close(io);
            return;
        };
        const slot = connections.slotOf(stream.socket.address);
        if (!connections.admit(slot)) {
            stream.close(io);
            continue;
        }
        group.concurrent(io, handle, .{ &ctx, stream, slot }) catch |err| {
            std.log.err("connection: {t}", .{err});
            connections.release(slot);
            stream.close(io);
        };
    }
}

/// Wakes a server listening on `port` (on this host) from `accept`, so it
/// sees its `stop`, by connecting to it.
pub fn wake(io: Io, port: u16) void {
    const address: Io.net.IpAddress = .{ .ip4 = .loopback(port) };
    // On loopback, to a socket listening or not, connecting doesn't wait,
    // so it needs no timeout (which Zig 0.17's Io doesn't implement).
    const stream = cancel.lenient(io, address.connect(io, .{ .mode = .stream })) orelse return;
    stream.close(io);
}

fn handle(ctx: *const Context, stream: Io.net.Stream, slot: usize) Io.Cancelable!void {
    priority.background();
    const io = ctx.io;
    defer ctx.connections.release(slot);
    defer stream.close(io);
    const tracked = ctx.connections.track(io, stream) orelse return;
    defer ctx.connections.untrack(io, tracked);
    var in_buf: [16 * 1024]u8 = undefined;
    var out_buf: [64 * 1024]u8 = undefined;
    var reader = stream.reader(io, &in_buf);
    var writer = stream.writer(io, &out_buf);
    const web = switch (ctx.answers) {
        .stream => |h| return h.function(h.context, io, ctx.gpa, &reader.interface, &writer.interface, stream.socket.address),
        .http => |web| web,
    };
    // What the connection moves, counted, so an answer (its body read, its
    // response written) stops once it makes no headway.
    var beat: std.atomic.Value(u64) = .init(0);
    var counted_in_buf: [16 * 1024]u8 = undefined;
    var counted_out_buf: [64 * 1024]u8 = undefined;
    var counted_in: Io.Reader.Hashed(Beat) = .init(&reader.interface, .{ .beat = &beat }, &counted_in_buf);
    var counted_out: Paced = .init(&writer.interface, &beat, &counted_out_buf);
    var server = http.Server.init(&counted_in.reader, &counted_out.writer);
    while (true) {
        // A secure connection, as a browser trying HTTPS first opens
        // (Safari, for an address typed): its first byte, a TLS handshake
        // record's, is no request's, so it's closed at once and the browser
        // falls back to plain HTTP, rather than waiting out `head_ms` for a
        // request that never comes (twice, a minute, in Safari).
        var request = deadline.within(io, head_ms, receiveHead, .{ &counted_in.reader, &server }) catch |err| switch (err) {
            error.Canceled => return error.Canceled,
            else => return,
        } orelse return;
        beat.store(0, .release);
        const answered = deadline.paced(io, answer_ms, &beat, respondPaced, .{ ctx, web.handler, web.version, &request, stream.socket.address, &beat }) catch |err| {
            if (err == error.Canceled) return error.Canceled;
            // Closed unanswered, as the answer may be begun: said here, as
            // the client hears only that it closed. Its path alone, as a
            // query may hold a token (`?ferry=`). A client gone first is
            // routine (a player abandons ranges as it seeks and buffers),
            // so unsaid.
            if (!(err == error.WriteFailed and clientLeft(writer.err orelse writer.write_file_err)))
                std.log.warn("answering {s}: {t}", .{ pathOf(request.head.target), err });
            return;
        };
        // Not kept: refused or not found (one probing for paths, say), or
        // as the client or the answer said.
        if (answered == .close or !request.head.keep_alive or server.reader.state != .ready) return;
    }
}

/// Whether a write failed as the client closed its end: reset, or the
/// connection gone (a broken pipe, as `Io` names it).
fn clientLeft(err: ?anyerror) bool {
    return switch (err orelse return false) {
        error.ConnectionResetByPeer, error.SocketUnconnected, error.BrokenPipe => true,
        else => false,
    };
}

test "a client closing is told from a write failing" {
    try std.testing.expect(clientLeft(error.ConnectionResetByPeer));
    try std.testing.expect(clientLeft(error.SocketUnconnected));
    try std.testing.expect(!clientLeft(error.SystemResources));
    try std.testing.expect(!clientLeft(null));
}

/// How long an answer may go without headway, a mebibyte read or written:
/// as a session's message, a request head's time and a minute.
const answer_ms = head_ms + 60 * 1000;

/// A request's target without its query.
fn pathOf(target: []const u8) []const u8 {
    return target[0 .. std.mem.indexOfScalar(u8, target, '?') orelse target.len];
}

test "a request's target is logged without its query" {
    try std.testing.expectEqualStrings("/media/a.smp", pathOf("/media/a.smp?ferry=c2VjcmV0"));
    try std.testing.expectEqualStrings("/", pathOf("/"));
}

/// Counts what passes, each mebibyte a beat (as `Io.Reader.Hashed`'s hasher,
/// and `Paced`'s).
const Beat = struct {
    beat: *std.atomic.Value(u64),
    since: usize = 0,

    pub fn update(b: *Beat, bytes: []const u8) void {
        b.count(bytes.len);
    }

    fn count(b: *Beat, n: usize) void {
        b.since += n;
        if (b.since < 1 << 20) return;
        b.since %= 1 << 20;
        _ = b.beat.fetchAdd(1, .acq_rel);
    }
};

/// A writer passing what's written on to `out`, its beat counting it.
const Paced = struct {
    out: *Io.Writer,
    beat: Beat,
    writer: Io.Writer,

    fn init(out: *Io.Writer, beat: *std.atomic.Value(u64), buffer: []u8) Paced {
        return .{ .out = out, .beat = .{ .beat = beat }, .writer = .{ .buffer = buffer, .vtable = &.{ .drain = drain, .sendFile = sendFile, .flush = flush } } };
    }

    fn drain(w: *Io.Writer, data: []const []const u8, splat: usize) Io.Writer.Error!usize {
        const p: *Paced = @alignCast(@fieldParentPtr("writer", w));
        const n = try p.out.writeSplatHeader(w.buffered(), data, splat);
        p.beat.count(n);
        if (n < w.end) {
            const rest = w.buffer[n..w.end];
            @memmove(w.buffer[0..rest.len], rest);
            w.end = rest.len;
            return 0;
        }
        const taken = n - w.end;
        w.end = 0;
        return taken;
    }

    fn sendFile(w: *Io.Writer, file_reader: *Io.File.Reader, limit: Io.Limit) Io.Writer.FileError!usize {
        const p: *Paced = @alignCast(@fieldParentPtr("writer", w));
        try p.out.writeAll(w.buffered());
        p.beat.count(w.end);
        w.end = 0;
        const n = try p.out.sendFile(file_reader, limit);
        p.beat.count(n);
        return n;
    }

    fn flush(w: *Io.Writer) Io.Writer.Error!void {
        const p: *Paced = @alignCast(@fieldParentPtr("writer", w));
        try w.defaultFlush();
        try p.out.flush();
    }
};

/// Whether a connection is kept for another request, as its answer says.
const Kept = enum { keep, close };

/// A TLS record's type, for a handshake: how a secure connection begins.
const tls_handshake = 0x16;

/// The next request's head, or null for a secure connection; its first
/// byte and the rest within one deadline.
fn receiveHead(in: *Io.Reader, server: *http.Server) (Io.Reader.Error || http.Server.ReceiveHeadError)!?http.Server.Request {
    if (try in.peekByte() == tls_handshake) return null;
    return try server.receiveHead();
}

/// `respond`, its beat `finished` as it ends, for `deadline.paced`.
fn respondPaced(ctx: *const Context, handler: ?Handler, version: ?[]const u8, request: *http.Server.Request, peer: Io.net.IpAddress, beat: *std.atomic.Value(u64)) !Kept {
    defer beat.store(deadline.finished, .release);
    return respond(ctx, handler, version, request, peer);
}

fn respond(ctx: *const Context, handler: ?Handler, version: ?[]const u8, request: *http.Server.Request, peer: Io.net.IpAddress) !Kept {
    // What this build is, before the handler can answer.
    if (version) |text| if (std.mem.eql(u8, request.head.target, "/version") and (request.head.method == .GET or request.head.method == .HEAD)) {
        try request.respond(text, .{ .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }} });
        return .keep;
    };
    if (handler) |h| if (try h.function(h.context, ctx.io, ctx.gpa, request, peer)) return .keep;
    try request.respond("not found\n", .{ .status = .not_found, .keep_alive = false });
    return .close;
}

/// Handlers tried in turn, the first to answer answering: an app's own
/// and Freight's folders, say, on one port.
pub const Chain = struct {
    handlers: []const Handler,

    pub fn handler(chain: *const Chain) Handler {
        return .{ .context = @constCast(chain), .function = answer };
    }

    fn answer(context: ?*anyopaque, io: Io, gpa: std.mem.Allocator, request: *http.Server.Request, peer: Io.net.IpAddress) anyerror!bool {
        const chain: *const Chain = @ptrCast(@alignCast(context.?));
        for (chain.handlers) |h| if (try h.function(h.context, io, gpa, request, peer)) return true;
        return false;
    }
};
