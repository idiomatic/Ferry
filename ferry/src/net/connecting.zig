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
        made.store(true, .release);
    }
    return &fixed;
}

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
    var closed = try (try net.IpAddress.parse("127.0.0.1", 0)).listen(io, .{});
    const gone = closed.socket.address.getPort();
    closed.deinit(io);
    try std.testing.expectError(error.ConnectionRefused, (try net.IpAddress.parse("127.0.0.1", gone)).connect(io, .{ .mode = .stream }));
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
