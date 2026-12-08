//! An `Io` whose connecting is Ferry's own, the rest its base's, working
//! around a panic in Zig 0.17.1's standard library.
//!
//! The panic: `std.Io.Threaded`'s `netConnectIpPosix` connects a blocking
//! socket through `posixConnect`. `HostName.connect` (which `std.http.Client`
//! connects by, so every crawl, download, race, and pairing, and Ferry's
//! sessions) races a host's addresses through `connectMany`, then cancels
//! the attempts that lost, by signal. A signal interrupting `connect(2)`
//! (`EINTR`) while the attempt isn't itself the one canceled makes
//! `posixConnect` call `connect` again on the same socket, whose connection
//! went on meanwhile: `EISCONN` (or `EALREADY`). `posixConnect` takes
//! `EISCONN` for a programmer's error (`errnoBug`), which in Debug builds
//! panics, "programmer bug caused syscall error: ISCONN", stopping the app;
//! Release builds fail the attempt alone (`Unexpected`). So an app's
//! Debug builds compiled Ferry ReleaseSafe, five to seven times slower.
//!
//! The fix, here: `netConnectIpPosix`, `openSocketPosix`, and
//! `posixConnect`, each in place of `Threaded`'s of the same name, its `Io`
//! table's `netConnectIp` this `netConnectIpPosix`. A socket connects
//! without blocking, and Ferry waits for it through `Io` (looking every
//! `step_ms`, sleeping cancelably between), then reads `SO_ERROR`, so
//! `connect` is called once, and an attempt canceled stops at once. `std`'s own fix would be the same after `EINTR`
//! (wait for writability, read `SO_ERROR`); once a Zig release makes it,
//! this goes, and `of` with it. `Suite.open` takes its `Io` so (`of`); an
//! app connecting with its own `Io` (copy racing, say)
//! takes it so too.
//!
//! Likewise a socket's reads and writes (its table's `operate`, for
//! `net_read` and `net_write`, the rest the base's): `Threaded` takes
//! `EINVAL`, `EBADF`, and `ENOTSOCK` from `recvmsg` and `sendmsg` for
//! programmer's errors, but iOS gives them for the sockets it takes back
//! from a suspended app (or one gone to the background), mid-request, so a
//! Debug build aborted where a connection was only lost. Here they're
//! `SocketUnconnected`, as a connection closed under it is. A read or write
//! that would block waits through `Io` (`whenReady`), as a call of Ferry's own
//! blocking in the system isn't one `Threaded` knows to interrupt: canceled,
//! it would wait on, and with it every deadline around it (deadline.zig).

const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const posix = std.posix;
const net = Io.net;

/// `base` with Ferry's connecting; `base` itself if it has it already. The
/// table it keeps (`table`) is its first base's, one a process; a base of
/// another table (another implementation's) is left as it is, as the rest
/// of the table kept is the first's.
pub fn of(base: Io) Io {
    if (builtin.os.tag == .windows) return base;
    if (base.vtable.netConnectIp == &netConnectIpPosix) return base;
    const kept = table(base.vtable);
    if (original.? != base.vtable) return base;
    return .{ .userdata = base.userdata, .vtable = kept };
}

var original: ?*const Io.VTable = null;
var fixed: Io.VTable = undefined;
var made = std.atomic.Value(bool).init(false);
var making: std.atomic.Mutex = .unlocked;

fn table(base: *const Io.VTable) *const Io.VTable {
    if (made.load(.acquire)) return &fixed;
    while (!making.tryLock()) std.atomic.spinLoopHint();
    defer making.unlock();
    if (!made.load(.acquire)) {
        original = base;
        fixed = base.*;
        fixed.netConnectIp = &netConnectIpPosix;
        fixed.operate = &operate;
        made.store(true, .release);
    }
    return &fixed;
}

/// In place of `Threaded`'s `operate`: a socket's reads and writes Ferry's
/// own (`netRead`, `netWrite`), the rest the base's.
fn operate(userdata: ?*anyopaque, operation: Io.Operation) Io.Cancelable!Io.Operation.Result {
    const io: Io = .{ .userdata = userdata, .vtable = original.? };
    switch (operation) {
        .net_read => |o| return .{ .net_read = netRead(io, o) catch |err| switch (err) {
            error.Canceled => |e| return e,
            else => |e| e,
        } },
        .net_write => |o| return .{ .net_write = netWrite(io, o) catch |err| switch (err) {
            error.Canceled => |e| return e,
            else => |e| e,
        } },
        else => return original.?.operate(userdata, operation),
    }
}

/// `Threaded`'s `netReadPosix`, but for the errors iOS gives a socket it
/// took back (see the top).
fn netRead(io: Io, o: Io.Operation.NetRead) (Io.Operation.NetRead.Error || Io.Cancelable)!net.Stream.ReadResult {
    var iovecs: [max_iovecs]posix.iovec = undefined;
    var n: usize = 0;
    for (o.data) |buf| {
        if (n == iovecs.len) break;
        if (buf.len == 0) continue;
        iovecs[n] = .{ .base = buf.ptr, .len = buf.len };
        n += 1;
    }
    if (n == 0) return .{ .data_len = 0 };
    var msg: posix.msghdr = .{
        .name = null,
        .namelen = 0,
        .iov = &iovecs,
        .iovlen = @intCast(n),
        .control = if (o.control.len == 0) null else o.control.ptr,
        .controllen = @intCast(o.control.len),
        .flags = 0,
    };
    while (true) {
        const rc = posix.system.recvmsg(o.socket_handle, &msg, posix.MSG.DONTWAIT);
        switch (posix.errno(rc)) {
            .SUCCESS => return .{
                .data_len = @intCast(rc),
                .control_len = @intCast(msg.controllen),
                .control_truncated = (msg.flags & posix.MSG.CTRUNC) != 0,
            },
            .INTR => {
                try io.checkCancel();
                continue;
            },
            .AGAIN => {
                try whenReady(io, o.socket_handle, .in);
                continue;
            },
            // Taken back by the system, or closed under it: gone.
            .INVAL, .BADF, .NOTSOCK, .NOTCONN, .PIPE => return error.SocketUnconnected,
            .NOBUFS, .NOMEM => return error.SystemResources,
            .CONNRESET => return error.ConnectionResetByPeer,
            .TIMEDOUT => return error.ConnectionTimedOut,
            .NETDOWN => return error.NetworkDown,
            else => return error.Unexpected,
        }
    }
}

/// `Threaded`'s `netWritePosix`, but for the errors iOS gives a socket it
/// took back (see the top): a pattern repeated (`splat`) as many times as
/// vectors are left, the writer writing the rest after.
fn netWrite(io: Io, o: Io.Operation.NetWrite) (Io.Operation.NetWrite.Error || Io.Cancelable)!usize {
    var iovecs: [max_iovecs]posix.iovec_const = undefined;
    var n: usize = 0;
    const add = struct {
        fn add(v: []posix.iovec_const, at: *usize, bytes: []const u8) void {
            // The system checks a vector's address before its length, so
            // empty ones go.
            if (bytes.len == 0 or at.* == v.len) return;
            v[at.*] = .{ .base = bytes.ptr, .len = bytes.len };
            at.* += 1;
        }
    }.add;
    add(&iovecs, &n, o.header);
    if (o.data.len > 0) {
        for (o.data[0 .. o.data.len - 1]) |bytes| add(&iovecs, &n, bytes);
        for (0..@min(o.splat, iovecs.len)) |_| add(&iovecs, &n, o.data[o.data.len - 1]);
    }
    if (n == 0) return 0;
    const msg: posix.msghdr_const = .{
        .name = null,
        .namelen = 0,
        .iov = &iovecs,
        .iovlen = @intCast(n),
        .control = if (o.control.len == 0) null else o.control.ptr,
        .controllen = @intCast(o.control.len),
        .flags = 0,
    };
    while (true) {
        const rc, const e = sendNow(o.socket_handle, &msg);
        switch (e) {
            .SUCCESS => return @intCast(rc),
            .INTR => {
                try io.checkCancel();
                continue;
            },
            .AGAIN => {
                try whenReady(io, o.socket_handle, .out);
                continue;
            },
            // Taken back by the system, or closed under it: gone.
            .INVAL, .BADF, .NOTSOCK, .NOTCONN, .PIPE => return error.SocketUnconnected,
            .CONNRESET => return error.ConnectionResetByPeer,
            .NOBUFS, .NOMEM => return error.SystemResources,
            .HOSTUNREACH => return error.HostUnreachable,
            .NETUNREACH => return error.NetworkUnreachable,
            .TIMEDOUT => return error.ConnectionTimedOut,
            .NETDOWN => return error.NetworkDown,
            else => return error.Unexpected,
        }
    }
}

/// `sendmsg` without waiting: `EAGAIN` if it would. Darwin sends only as
/// its socket says (`O_NONBLOCK`), taking no flag for it (XNU's `sosend`
/// reads `MSG_DONTWAIT` for nothing), so its socket's set so for the call
/// alone, as `Threaded` takes it blocking; a read meanwhile doesn't wait
/// either way (`netRead`). A socket that can't be set so (one gone) is
/// left for `sendmsg` to say why.
fn sendNow(socket: posix.socket_t, msg: *const posix.msghdr_const) struct { isize, posix.E } {
    const flags = posix.MSG.NOSIGNAL | posix.MSG.DONTWAIT;
    const darwin = builtin.os.tag.isDarwin();
    if (darwin) setBlocking(socket, false) catch {};
    const rc = posix.system.sendmsg(socket, msg, flags);
    // Read before anything else can change it.
    const e = posix.errno(rc);
    if (darwin) setBlocking(socket, true) catch {};
    return .{ rc, e };
}

/// As many vectors as `Threaded` gives a read or write.
const max_iovecs = 8;

/// Which way a socket is waited on: to read, or to write.
const Direction = enum { in, out };

/// Returns once `socket` can be read or written (or has failed, for the
/// call that follows to say), waiting through `io` so canceling stops it at
/// once and an idle wait costs nothing: a batch's poll, `Threaded`'s own,
/// for an operation on it that does nothing once it's ready (reading or
/// writing no bytes), so no error of `Threaded`'s reading (see the top)
/// meets it. Within `rest_ms` at a time, then again: with no time limit,
/// `Threaded` runs a lone operation at once, without polling.
fn whenReady(io: Io, socket: posix.socket_t, direction: Direction) Io.Cancelable!void {
    var storage: [1]Io.Operation.Storage = undefined;
    var batch: Io.Batch = .init(&storage);
    defer batch.cancel(io);
    const file: Io.File = .{ .handle = socket, .flags = .{ .nonblocking = false } };
    _ = batch.add(switch (direction) {
        .in => .{ .file_read_streaming = .{ .file = file, .data = &.{} } },
        .out => .{ .file_write_streaming = .{ .file = file, .data = &.{""} } },
    });
    while (true) {
        batch.awaitConcurrent(io, .{ .duration = .{ .raw = .fromMilliseconds(rest_ms), .clock = .awake } }) catch |err| switch (err) {
            error.Timeout => continue,
            error.Canceled => |e| return e,
            // No poll to be had: the call blocks, as `Threaded`'s would.
            error.ConcurrencyUnavailable => return,
        };
        return;
    }
}

/// How long `whenReady` waits at a time: an hour, so an idle socket wakes
/// nothing.
const rest_ms = 60 * 60 * 1000;

/// How often a connection under way is looked at, waiting through `Io`.
const step_ms = 10;

/// In place of `std.Io.Threaded`'s `netConnectIpPosix`, alike but for
/// connecting (`posixConnect`): a socket opened, connected, and its own
/// address read.
fn netConnectIpPosix(userdata: ?*anyopaque, address: *const net.IpAddress, options: net.IpAddress.ConnectOptions) net.IpAddress.ConnectError!net.Socket {
    // But a stream with no time limit, as Ferry's are, as its base does.
    if (options.mode != .stream or options.timeout != .none or (options.protocol != null and options.protocol.? != .tcp))
        return original.?.netConnectIp(userdata, address, options);
    const io: Io = .{ .userdata = userdata, .vtable = original.? };
    var storage: PosixAddress = undefined;
    const family, var addr_len = addressToPosix(address, &storage);
    const socket_fd = try openSocketPosix(family);
    errdefer _ = posix.system.close(socket_fd);
    try posixConnect(io, socket_fd, &storage.any, addr_len);
    addr_len = @sizeOf(PosixAddress);
    if (posix.errno(posix.system.getsockname(socket_fd, &storage.any, &addr_len)) != .SUCCESS) return error.Unexpected;
    return .{ .handle = socket_fd, .address = addressFromPosix(&storage) };
}

/// In place of `std.Io.Threaded`'s `openSocketPosix`, for a TCP stream: its
/// flags set apart, as Darwin's `socket` takes none.
fn openSocketPosix(family: posix.sa_family_t) net.IpAddress.ConnectError!posix.socket_t {
    const rc = posix.system.socket(family, posix.SOCK.STREAM, posix.IPPROTO.TCP);
    const socket_fd: posix.socket_t = switch (posix.errno(rc)) {
        .SUCCESS => @intCast(rc),
        .AFNOSUPPORT => return error.AddressFamilyUnsupported,
        .MFILE => return error.ProcessFdQuotaExceeded,
        .NFILE => return error.SystemFdQuotaExceeded,
        .NOBUFS, .NOMEM => return error.SystemResources,
        .PROTONOSUPPORT => return error.ProtocolUnsupportedByAddressFamily,
        else => return error.Unexpected,
    };
    errdefer _ = posix.system.close(socket_fd);
    if (posix.errno(posix.system.fcntl(socket_fd, posix.F.SETFD, @as(usize, posix.FD_CLOEXEC))) != .SUCCESS) return error.Unexpected;
    return socket_fd;
}

/// In place of `std.Io.Threaded`'s `posixConnect`, the function that panics
/// (see above): `connect` called once, on a socket not blocking, its
/// connection waited for through `io` (looked at every `step_ms`, sleeping
/// cancelably between) and its outcome read (`SO_ERROR`); then blocking
/// again, as `Threaded` reads and writes it.
fn posixConnect(io: Io, socket_fd: posix.socket_t, addr: *const posix.sockaddr, addr_len: posix.socklen_t) net.IpAddress.ConnectError!void {
    try setBlocking(socket_fd, false);
    switch (posix.errno(posix.system.connect(socket_fd, addr, addr_len))) {
        .SUCCESS => {},
        // Under way: waited for. (Interrupted, it goes on as well.)
        .INPROGRESS, .INTR, .AGAIN => {
            while (true) {
                var fds = [_]posix.pollfd{.{ .fd = socket_fd, .events = posix.POLL.OUT, .revents = 0 }};
                const ready = posix.poll(&fds, 0) catch return error.Unexpected;
                if (ready > 0) break;
                try io.sleep(.fromMilliseconds(step_ms), .awake);
            }
            var err: i32 = 0;
            var err_len: posix.socklen_t = @sizeOf(i32);
            if (posix.errno(posix.system.getsockopt(socket_fd, posix.SOL.SOCKET, posix.SO.ERROR, @ptrCast(&err), &err_len)) != .SUCCESS) return error.Unexpected;
            if (err != 0) return failed(@fromBackingInt(@intCast(err)));
        },
        else => |e| return failed(e),
    }
    try setBlocking(socket_fd, true);
}

fn setBlocking(fd: posix.socket_t, blocking: bool) error{Unexpected}!void {
    const status = posix.system.fcntl(fd, posix.F.GETFL, @as(usize, 0));
    if (posix.errno(status) != .SUCCESS) return error.Unexpected;
    const nonblock: usize = @as(u32, @bitCast(posix.O{ .NONBLOCK = true }));
    const flags: usize = @intCast(status);
    if (posix.errno(posix.system.fcntl(fd, posix.F.SETFL, if (blocking) flags & ~nonblock else flags | nonblock)) != .SUCCESS) return error.Unexpected;
}

fn failed(e: posix.E) net.IpAddress.ConnectError {
    return switch (e) {
        .ADDRNOTAVAIL => error.AddressUnavailable,
        .AFNOSUPPORT => error.AddressFamilyUnsupported,
        .CONNREFUSED => error.ConnectionRefused,
        .CONNRESET => error.ConnectionResetByPeer,
        .HOSTUNREACH => error.HostUnreachable,
        .NETUNREACH => error.NetworkUnreachable,
        .TIMEDOUT => error.Timeout,
        .ACCES, .PERM => error.AccessDenied,
        .NETDOWN => error.NetworkDown,
        .NOBUFS, .NOMEM => error.SystemResources,
        else => error.Unexpected,
    };
}

const PosixAddress = extern union {
    any: posix.sockaddr,
    in: posix.sockaddr.in,
    in6: posix.sockaddr.in6,
};

fn addressToPosix(address: *const net.IpAddress, storage: *PosixAddress) struct { posix.sa_family_t, posix.socklen_t } {
    switch (address.*) {
        .ip4 => |a| {
            storage.* = .{ .in = .{ .port = std.mem.nativeToBig(u16, a.port), .addr = @bitCast(a.bytes) } };
            return .{ posix.AF.INET, @sizeOf(posix.sockaddr.in) };
        },
        .ip6 => |a| {
            storage.* = .{ .in6 = .{ .port = std.mem.nativeToBig(u16, a.port), .flowinfo = a.flow, .addr = a.bytes, .scope_id = a.interface.index } };
            return .{ posix.AF.INET6, @sizeOf(posix.sockaddr.in6) };
        },
    }
}

fn addressFromPosix(storage: *const PosixAddress) net.IpAddress {
    return switch (storage.any.family) {
        posix.AF.INET => .{ .ip4 = .{ .bytes = @bitCast(storage.in.addr), .port = std.mem.bigToNative(u16, storage.in.port) } },
        else => .{ .ip6 = .{ .bytes = storage.in6.addr, .port = std.mem.bigToNative(u16, storage.in6.port), .flow = storage.in6.flowinfo, .interface = .{ .index = storage.in6.scope_id } } },
    };
}

test "connecting through Ferry's: a listener's port answers, a closed one refuses, and canceling stops at once" {
    const io = of(std.testing.io);
    var server = try (try net.IpAddress.parse("127.0.0.1", 0)).listen(io, .{});
    defer server.deinit(io);
    const port = server.socket.address.getPort();
    const stream = try (try net.IpAddress.parse("127.0.0.1", port)).connect(io, .{ .mode = .stream });
    stream.close(io);
    // A port nothing listens on, nor can: a socket's own, bound (without
    // `SO_REUSEADDR`, so no other socket binds it, nor connects from it)
    // and connected to `server`, so a connection to it finds no listener
    // and is refused, on Linux and Darwin alike. (A listener's port once it
    // closes is free for another to take; Darwin drops a connection to a
    // socket bound but not listening, so it'd time out, not be refused.)
    const holder = try heldPort(server.socket.address);
    defer _ = posix.system.close(holder.fd);
    try std.testing.expectError(error.ConnectionRefused, (try net.IpAddress.parse("127.0.0.1", holder.port)).connect(io, .{ .mode = .stream }));
    // An address nothing answers (TEST-NET-1), canceled: stops at once.
    const Attempt = struct {
        fn run(i: Io) !void {
            const s = try (try net.IpAddress.parse("192.0.2.1", 9)).connect(i, .{ .mode = .stream });
            s.close(i);
        }
    };
    var attempt = try io.concurrent(Attempt.run, .{io});
    try io.sleep(.fromMilliseconds(50), .awake);
    const started = Io.Timestamp.now(io, .awake);
    _ = attempt.cancel(io) catch {};
    try std.testing.expect(started.durationTo(Io.Timestamp.now(io, .awake)).toMilliseconds() < 1000);
    // Taken twice, it's taken once.
    try std.testing.expectEqual(io.vtable, of(io).vtable);
    // Another implementation's left as it is.
    // A table of its own (`var`, so it isn't the same constant).
    var other_table = std.testing.io.vtable.*;
    _ = &other_table;
    const other: Io = .{ .userdata = null, .vtable = &other_table };
    try std.testing.expectEqual(other.vtable, of(other).vtable);
}

/// For the test above: a socket bound to a loopback port of its own (`bind`
/// choosing it) and connected to `to`, holding the port; the caller closes
/// `fd`.
fn heldPort(to: net.IpAddress) !struct { fd: posix.socket_t, port: u16 } {
    const rc = posix.system.socket(posix.AF.INET, posix.SOCK.STREAM, posix.IPPROTO.TCP);
    try std.testing.expectEqual(posix.E.SUCCESS, posix.errno(rc));
    const fd: posix.socket_t = @intCast(rc);
    errdefer _ = posix.system.close(fd);
    var storage: PosixAddress = undefined;
    _, var len = addressToPosix(&(try net.IpAddress.parse("127.0.0.1", 0)), &storage);
    try std.testing.expectEqual(posix.E.SUCCESS, posix.errno(posix.system.bind(fd, &storage.any, len)));
    _, len = addressToPosix(&to, &storage);
    try std.testing.expectEqual(posix.E.SUCCESS, posix.errno(posix.system.connect(fd, &storage.any, len)));
    len = @sizeOf(PosixAddress);
    try std.testing.expectEqual(posix.E.SUCCESS, posix.errno(posix.system.getsockname(fd, &storage.any, &len)));
    return .{ .fd = fd, .port = addressFromPosix(&storage).getPort() };
}

test "a read or write waiting on a socket stops at once when canceled, and an idle one waits" {
    const io = of(std.testing.io);
    var server = try (try net.IpAddress.parse("127.0.0.1", 0)).listen(io, .{});
    defer server.deinit(io);
    const stream = try (try net.IpAddress.parse("127.0.0.1", server.socket.address.getPort())).connect(io, .{ .mode = .stream });
    defer stream.close(io);
    const peer = try server.accept(io);
    defer peer.close(io);
    const Blocked = struct {
        fn read(i: Io, s: net.Stream) !void {
            var buf: [16]u8 = undefined;
            var reader = s.reader(i, &buf);
            _ = reader.interface.takeByte() catch |err| return if (err == error.ReadFailed) reader.err.? else err;
        }
        // More than any socket's buffers hold, to a peer that never reads.
        fn write(i: Io, s: net.Stream) !void {
            var buf: [64 * 1024]u8 = undefined;
            var writer = s.writer(i, &buf);
            const chunk: [64 * 1024]u8 = @splat(7);
            for (0..1024) |_| writer.interface.writeAll(&chunk) catch return writer.err.?;
            writer.interface.flush() catch return writer.err.?;
        }
    };
    inline for (.{ Blocked.read, Blocked.write }) |f| {
        var task = try io.concurrent(f, .{ io, stream });
        try io.sleep(.fromMilliseconds(100), .awake);
        const started = Io.Timestamp.now(io, .awake);
        try std.testing.expectError(error.Canceled, task.cancel(io));
        try std.testing.expect(started.durationTo(Io.Timestamp.now(io, .awake)).toMilliseconds() < 1000);
    }
    // Something sent comes, after waiting.
    var reading = try io.concurrent(Blocked.read, .{ io, stream });
    try io.sleep(.fromMilliseconds(50), .awake);
    var writer = peer.writer(io, &.{});
    try writer.interface.writeAll("x");
    try reading.await(io);
}

/// Shuts `stream` down both ways, best effort, waking a read blocked on it:
/// by the system's call itself, as Zig 0.17.1's `Threaded`
/// (`netShutdownPosix`) takes `EINVAL`, which Darwin gives for a socket its
/// peer already closed or reset (or iOS took back), for a bug, aborting a
/// Debug build where the caller would let any failure go.
pub fn shutDown(io: std.Io, stream: std.Io.net.Stream) void {
    if (@import("builtin").os.tag == .windows) {
        stream.shutdown(io, .both) catch {};
        return;
    }
    _ = std.posix.system.shutdown(stream.socket.handle, std.posix.SHUT.RDWR);
}

test "a socket gone under a read or write is unconnected, not a bug (as iOS takes one back)" {
    const io = of(std.testing.io);
    var server = try (try net.IpAddress.parse("127.0.0.1", 0)).listen(io, .{});
    defer server.deinit(io);
    const stream = try (try net.IpAddress.parse("127.0.0.1", server.socket.address.getPort())).connect(io, .{ .mode = .stream });
    // A socket that isn't one any more, as a write after the system took it
    // back meets (`EBADF` here; iOS's `EINVAL`, mapped alike).
    const fd = stream.socket.handle;
    _ = posix.system.close(fd);
    const written = io.vtable.operate(io.userdata, .{ .net_write = .{ .socket_handle = fd, .data = &.{"GET / HTTP/1.1\r\n\r\n"} } });
    try std.testing.expectError(error.SocketUnconnected, (try written).net_write);
    var buf: [16]u8 = undefined;
    var bufs = [_][]u8{&buf};
    const read = io.vtable.operate(io.userdata, .{ .net_read = .{ .socket_handle = fd, .data = &bufs } });
    try std.testing.expectError(error.SocketUnconnected, (try read).net_read);
}
