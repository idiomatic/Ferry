//! LAN discovery through the system's DNS-SD service: Bonjour on macOS
//! (in libSystem), and Avahi's compatibility library (`libdns_sd`) on Linux.

const std = @import("std");
const Io = std.Io;
const strings_ = @import("../app/strings.zig");

/// The service types a device advertises and browses for: devices syncing
/// (`service`), and a new device's offer to pair (`pair`), each looked for
/// apart.
pub const Types = struct {
    service: [:0]const u8,
    pair: [:0]const u8,
};

/// What `Types` an app's suite takes: `given` (a test's), else its
/// environment's (`<prefix>DNSSD` and `<prefix>DNSSD_PAIR`, a mock
/// library's, so devices on it and a person's own never see each other or
/// each other's offers), else the app's own (`strings`' service type,
/// `pair`); each pair `ServiceType` unless both are well formed (`service.valid`)
/// and differ, and the environment's unless both are given.
pub fn typesOf(arena: std.mem.Allocator, strings: *const strings_.Strings, pair: []const u8, given: ?Given) !Types {
    const env_service = std.c.getenv(try strings_.environment(arena, strings, "DNSSD"));
    const env_pair = std.c.getenv(try strings_.environment(arena, strings, "DNSSD_PAIR"));
    return chosen(arena, given, if (env_service) |e| std.mem.span(e) else null, if (env_pair) |e| std.mem.span(e) else null, .{ .service = strings.app.service_type, .pair = pair });
}

/// Service types as given, not yet checked.
pub const Given = struct { service: []const u8, pair: []const u8 };

fn chosen(arena: std.mem.Allocator, given: ?Given, env_service: ?[]const u8, env_pair: ?[]const u8, own: Given) !Types {
    const t: Given = if (given) |g| g else if (env_service != null or env_pair != null) .{
        .service = env_service orelse return error.ServiceType,
        .pair = env_pair orelse return error.ServiceType,
    } else own;
    const service = @import("../app/service.zig");
    if (!service.valid(t.service) or !service.valid(t.pair) or std.mem.eql(u8, t.service, t.pair)) return error.ServiceType;
    return .{ .service = try arena.dupeSentinel(u8, t.service, 0), .pair = try arena.dupeSentinel(u8, t.pair, 0) };
}

test "the service types a suite takes: given, else its environment's, else the app's, each well formed" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    const own: Given = .{ .service = "_hal._tcp", .pair = "_halpair._tcp" };
    const mock: Given = .{ .service = "_halmock._tcp", .pair = "_halmock-pair._tcp" };
    var t = try chosen(a, null, null, null, own);
    try std.testing.expectEqualStrings("_hal._tcp", t.service);
    try std.testing.expectEqualStrings("_halpair._tcp", t.pair);
    t = try chosen(a, null, "_halmock._tcp", "_halmock-pair._tcp", own);
    try std.testing.expectEqualStrings("_halmock-pair._tcp", t.pair);
    t = try chosen(a, mock, "_other._tcp", "_other-pair._tcp", own);
    try std.testing.expectEqualStrings("_halmock._tcp", t.service);
    // One alone, ill formed, too long, or the two alike: refused.
    try std.testing.expectError(error.ServiceType, chosen(a, null, "_halmock._tcp", null, own));
    try std.testing.expectError(error.ServiceType, chosen(a, null, null, "_halmock-pair._tcp", own));
    try std.testing.expectError(error.ServiceType, chosen(a, null, "_halmock._tcp", "_Halpair._tcp", own));
    try std.testing.expectError(error.ServiceType, chosen(a, null, "_hal-mock-library._tcp", "_halpair._tcp", own));
    try std.testing.expectError(error.ServiceType, chosen(a, .{ .service = "_hal._tcp", .pair = "_hal._tcp" }, null, null, own));
    try std.testing.expectError(error.ServiceType, chosen(a, null, null, null, .{ .service = "_hal._tcp", .pair = "_hal-pair._udp" }));
}

const c = struct {
    const DNSServiceRef = ?*opaque {};
    const Flags = u32;
    const Error = i32;
    const flags_add: Flags = 0x2;
    const flags_more_coming: Flags = 0x1;
    const protocol_ipv4: u32 = 0x1;
    const protocol_ipv6: u32 = 0x2;

    const RegisterReply = *const fn (DNSServiceRef, Flags, Error, [*:0]const u8, [*:0]const u8, [*:0]const u8, ?*anyopaque) callconv(.c) void;
    const BrowseReply = *const fn (DNSServiceRef, Flags, u32, Error, [*:0]const u8, [*:0]const u8, [*:0]const u8, ?*anyopaque) callconv(.c) void;
    const ResolveReply = *const fn (DNSServiceRef, Flags, u32, Error, [*:0]const u8, [*:0]const u8, u16, u16, [*]const u8, ?*anyopaque) callconv(.c) void;
    const AddrInfoReply = *const fn (DNSServiceRef, Flags, u32, Error, [*:0]const u8, ?*const anyopaque, u32, ?*anyopaque) callconv(.c) void;

    extern "c" fn DNSServiceRegister(ref: *DNSServiceRef, flags: Flags, interface: u32, name: ?[*:0]const u8, regtype: [*:0]const u8, domain: ?[*:0]const u8, host: ?[*:0]const u8, port_be: u16, txt_len: u16, txt: ?*const anyopaque, callback: ?RegisterReply, context: ?*anyopaque) Error;
    extern "c" fn DNSServiceBrowse(ref: *DNSServiceRef, flags: Flags, interface: u32, regtype: [*:0]const u8, domain: ?[*:0]const u8, callback: BrowseReply, context: ?*anyopaque) Error;
    extern "c" fn DNSServiceResolve(ref: *DNSServiceRef, flags: Flags, interface: u32, name: [*:0]const u8, regtype: [*:0]const u8, domain: [*:0]const u8, callback: ResolveReply, context: ?*anyopaque) Error;
    extern "c" fn DNSServiceGetAddrInfo(ref: *DNSServiceRef, flags: Flags, interface: u32, protocol: u32, hostname: [*:0]const u8, callback: AddrInfoReply, context: ?*anyopaque) Error;
    extern "c" fn DNSServiceProcessResult(ref: DNSServiceRef) Error;
    extern "c" fn DNSServiceRefSockFD(ref: DNSServiceRef) i32;
    extern "c" fn DNSServiceRefDeallocate(ref: DNSServiceRef) void;
};

/// A registration, kept as long as the service runs.
pub const Advertisement = struct {
    ref: c.DNSServiceRef,

    pub fn deinit(a: Advertisement) void {
        c.DNSServiceRefDeallocate(a.ref);
    }
};

/// Builds a TXT record of `key=value` strings, each length-prefixed.
pub fn txtRecord(arena: std.mem.Allocator, pairs: []const [2][]const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    for (pairs) |pair| {
        // A value too long for its string (a name any member can set) is
        // cut, not refused, at a character's start, so a device is still
        // advertised.
        if (pair[0].len + 1 > 255) return error.TxtTooLong;
        var value = pair[1][0..@min(pair[1].len, 255 - pair[0].len - 1)];
        while (value.len < pair[1].len and value.len > 0 and pair[1][value.len] & 0xc0 == 0x80) value = value[0 .. value.len - 1];
        try out.append(arena, @intCast(pair[0].len + 1 + value.len));
        try out.print(arena, "{s}={s}", .{ pair[0], value });
    }
    return out.items;
}

pub fn advertise(service_type: [:0]const u8, name: [:0]const u8, port: u16, txt: []const u8) !Advertisement {
    var ref: c.DNSServiceRef = null;
    const code = c.DNSServiceRegister(&ref, 0, 0, name.ptr, service_type.ptr, null, null, std.mem.nativeToBig(u16, port), @intCast(txt.len), txt.ptr, null, null);
    if (code != 0) {
        // DNS-SD's own code says why (-65570, policy: Local Network
        // privacy, or a type the app doesn't declare).
        std.log.warn("DNS-SD refused to advertise {s} as {s}: {d}", .{ service_type, name, code });
        return error.DnsSd;
    }
    return .{ .ref = ref };
}

pub const Service = struct {
    name: []const u8,
    host: []const u8,
    port: u16,
    txt: []const u8,

    /// It, its strings in `arena`.
    pub fn copy(s: Service, arena: std.mem.Allocator) !Service {
        var out = s;
        out.name = try arena.dupe(u8, s.name);
        out.host = try arena.dupe(u8, s.host);
        out.txt = try arena.dupe(u8, s.txt);
        return out;
    }

    /// The value of `key` in the TXT record.
    pub fn get(s: Service, key: []const u8) ?[]const u8 {
        var i: usize = 0;
        while (i < s.txt.len) {
            // As `usize`, so an entry of 255 bytes, as anyone may advertise,
            // doesn't overflow `1 + n`.
            const n: usize = s.txt[i];
            if (i + 1 + n > s.txt.len) return null;
            const entry = s.txt[i + 1 ..][0..n];
            if (entry.len > key.len and std.mem.startsWith(u8, entry, key) and entry[key.len] == '=') return entry[key.len + 1 ..];
            i += 1 + n;
        }
        return null;
    }

    /// The device's name to show: as it advertised itself, unless that's
    /// empty or generic, as tvOS and iOS tell apps only "Apple TV" or
    /// "iPhone" without an entitlement Apple grants; then its host's, as a
    /// person wrote it, near enough (`Not-Your-AppleTV.local.` to "Not
    /// Your AppleTV"), unless that's generic too; else null.
    pub fn shownName(s: Service, arena: std.mem.Allocator) !?[]const u8 {
        if (s.get("name")) |n| if (n.len > 0 and !generic(n)) return n;
        var label = std.mem.trimEnd(u8, s.host, ".");
        // As DNS-SD names a host, or a network's DHCP.
        for ([_][]const u8{ ".local", ".localdomain" }) |domain| {
            if (std.ascii.endsWithIgnoreCase(label, domain)) label = label[0 .. label.len - domain.len];
        }
        const name = try arena.dupe(u8, label);
        std.mem.replaceScalar(u8, name, '-', ' ');
        return if (name.len == 0 or generic(name)) null else name;
    }

    /// What kind of device it is, as one offering to be added says, unless
    /// its name (`shown`, from `shownName`) says so already, as a simulator's
    /// is its model's ("iPhone 13 mini").
    pub fn shownModel(s: Service, shown: ?[]const u8) ?[]const u8 {
        const model = s.get("model") orelse return null;
        if (model.len == 0) return null;
        if (shown) |n| if (std.ascii.eqlIgnoreCase(n, model)) return null;
        return model;
    }

    /// The names devices give apps in place of their own, and the host's a
    /// device may know itself by (`localhost`).
    fn generic(name: []const u8) bool {
        for ([_][]const u8{ "Apple TV", "iPhone", "iPad", "localhost" }) |g| if (std.mem.eql(u8, name, g)) return true;
        return false;
    }
};

test "a device is shown by its host's name when it advertises a generic one" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const txt = try txtRecord(arena, &.{.{ "name", "iPhone" }});
    try std.testing.expectEqualStrings("lint", (try (Service{ .name = "", .host = "lint.local.", .port = 1, .txt = txt }).shownName(arena)).?);
    try std.testing.expectEqualStrings("Not Your AppleTV", (try (Service{ .name = "", .host = "Not-Your-AppleTV.local", .port = 1, .txt = txt }).shownName(arena)).?);
    // As a network's DHCP names a host.
    try std.testing.expectEqualStrings("notyourappletv", (try (Service{ .name = "", .host = "notyourappletv.localdomain", .port = 1, .txt = txt }).shownName(arena)).?);
    try std.testing.expectEqual(null, try (Service{ .name = "", .host = "iPhone.local.", .port = 1, .txt = txt }).shownName(arena));
    try std.testing.expectEqual(null, try (Service{ .name = "", .host = "localhost", .port = 1, .txt = txt }).shownName(arena));
    const named = try txtRecord(arena, &.{.{ "name", "Den" }});
    try std.testing.expectEqualStrings("Den", (try (Service{ .name = "", .host = "lint.local.", .port = 1, .txt = named }).shownName(arena)).?);
    // Its model, unless its name says so already.
    const modeled = try txtRecord(arena, &.{ .{ "name", "iPhone 13 mini" }, .{ "model", "iPhone 13 mini" } });
    try std.testing.expectEqual(null, (Service{ .name = "", .host = "", .port = 1, .txt = modeled }).shownModel("iPhone 13 mini"));
    try std.testing.expectEqualStrings("iPhone 13 mini", (Service{ .name = "", .host = "", .port = 1, .txt = modeled }).shownModel("lint").?);
}

test "a TXT record's entry of 255 bytes, the most there is, is read past" {
    var txt: [1 + 255 + 1 + "name=Den".len]u8 = undefined;
    txt[0] = 255;
    @memset(txt[1..256], 'x');
    txt[256] = "name=Den".len;
    @memcpy(txt[257..], "name=Den");
    try std.testing.expectEqualStrings("Den", (Service{ .name = "", .host = "", .port = 1, .txt = &txt }).get("name").?);
}

const Found = struct { name: [:0]const u8, regtype: [:0]const u8, domain: [:0]const u8, interface: u32, known: bool };

/// Devices resolved before others: those whose instance names (the app's
/// instance prefix and the device ID's first 8 hex digits, as
/// `Store.serviceName` makes them, DNS-SD's " (2)" perhaps after) carry one
/// of `ids`, as this device's libraries certify them, so a host
/// advertising by the hundred can't crowd them out of resolving's time.
pub const Known = struct {
    prefix: []const u8 = "",
    ids: []const [8]u8 = &.{},

    /// No device known: every instance alike, as offers to pair are.
    pub const none: Known = .{};

    /// Those of `devices`, named under `prefix`.
    pub fn of(arena: std.mem.Allocator, prefix: []const u8, devices: []const [32]u8) !Known {
        const ids = try arena.alloc([8]u8, devices.len);
        for (devices, ids) |d, *id| id.* = std.fmt.bytesToHex(d, .lower)[0..8].*;
        return .{ .prefix = prefix, .ids = ids };
    }

    /// Whether `name` is a known device's instance.
    pub fn names(k: Known, name: []const u8) bool {
        if (k.ids.len == 0 or !std.mem.startsWith(u8, name, k.prefix) or name.len < k.prefix.len + 8) return false;
        const id = name[k.prefix.len..][0..8];
        for (k.ids) |known| if (std.mem.eql(u8, &known, id)) return true;
        return false;
    }
};

test "a known device's instance is told by its ID's start" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    var hal: [32]u8 = @splat(0);
    hal[0..4].* = .{ 0x6c, 0x30, 0xb4, 0x41 };
    const known = try Known.of(arena_state.allocator(), "hal-", &.{hal});
    try std.testing.expect(known.names("hal-6c30b441"));
    try std.testing.expect(known.names("hal-6c30b441 (2)"));
    try std.testing.expect(!known.names("hal-41651ef5"));
    try std.testing.expect(!known.names("skynet-6c30b441"));
    try std.testing.expect(!Known.none.names("hal-6c30b441"));
}

const State = struct {
    arena: std.mem.Allocator,
    known: Known = .none,
    found: std.ArrayList(Found) = .empty,
    /// How many of `found` are known devices', kept past `max_found`.
    known_found: usize = 0,
    err: ?anyerror = null,
    /// What's browsed, which a failure is noted for.
    service_type: []const u8 = "",
    /// Whether DNS-SD's said an error yet, which is noted once.
    said: bool = false,
};

/// DNS-SD's last code for each service type browsed (a hash of the type
/// and the code, a slot each), so a failure is logged as it changes, not
/// each time devices are looked for (every few seconds, as links look and
/// Settings lists them).
var noted: [16]std.atomic.Value(u64) = @splat(.init(0));

/// Notes `code` (0 for success) for `what`; whether it's a failure not
/// noted last time, to be logged. With every slot another type's, each
/// failure is.
fn news(what: []const u8, code: i32) bool {
    const key = @as(u64, @as(u32, @truncate(std.hash.Wyhash.hash(0, what))) | 1) << 32;
    const now = key | @as(u32, @bitCast(code));
    for (&noted) |*slot| {
        var old = slot.load(.monotonic);
        while (old == 0 or old & 0xffff_ffff_0000_0000 == key) {
            if (old == now or (old == 0 and code == 0)) return false;
            old = slot.cmpxchgWeak(old, now, .monotonic, .monotonic) orelse return code != 0;
        }
    }
    return code != 0;
}

test "a failure is news as it changes" {
    try std.testing.expect(!news("_hal._tcp", 0));
    try std.testing.expect(news("_hal._tcp", -65555));
    try std.testing.expect(!news("_hal._tcp", -65555));
    try std.testing.expect(news("_hal9000._tcp", -65555));
    try std.testing.expect(news("_hal._tcp", -65570));
    try std.testing.expect(!news("_hal._tcp", 0));
    try std.testing.expect(news("_hal._tcp", -65570));
}

/// One service's resolution, which its callback's context names, so a
/// service that calls back twice (or more) can't be mistaken for another.
const Resolving = struct {
    state: *State,
    name: []const u8,
    service: ?Service = null,
    err: ?anyerror = null,

    fn finished(r: *Resolving) bool {
        r.err = r.state.err;
        return r.service != null;
    }
};

fn onBrowse(_: c.DNSServiceRef, flags: c.Flags, interface: u32, err: c.Error, name: [*:0]const u8, regtype: [*:0]const u8, domain: [*:0]const u8, context: ?*anyopaque) callconv(.c) void {
    const state: *State = @ptrCast(@alignCast(context.?));
    // As a type an app didn't declare is refused (-65570, policy), with
    // nothing found: said, so it's told from none there.
    if (err != 0 and !state.said) {
        state.said = true;
        if (news(state.service_type, err)) std.log.warn("looking for {s}: DNS-SD error {d}", .{ regtype, err });
    }
    if (err != 0 or flags & c.flags_add == 0) return;
    // A service appears once per interface; keep the first. And keep no
    // more than a network has, so advertisements made up by the hundred
    // can't stall a sync resolving them, but known devices' apart.
    for (state.found.items) |f| if (std.mem.eql(u8, f.name, std.mem.span(name))) return;
    const known = state.known.names(std.mem.span(name));
    if (known and state.known_found == max_services) return;
    if (!known and state.found.items.len - state.known_found == max_found) return;
    const f: Found = .{
        .name = state.arena.dupeSentinel(u8, std.mem.span(name), 0) catch |e| return fail(state, e),
        .regtype = state.arena.dupeSentinel(u8, std.mem.span(regtype), 0) catch |e| return fail(state, e),
        .domain = state.arena.dupeSentinel(u8, std.mem.span(domain), 0) catch |e| return fail(state, e),
        .interface = interface,
        .known = known,
    };
    state.found.append(state.arena, f) catch |e| return fail(state, e);
    if (known) state.known_found += 1;
}

fn onResolve(_: c.DNSServiceRef, _: c.Flags, _: u32, err: c.Error, _: [*:0]const u8, host: [*:0]const u8, port_be: u16, txt_len: u16, txt: [*]const u8, context: ?*anyopaque) callconv(.c) void {
    const resolving: *Resolving = @ptrCast(@alignCast(context.?));
    const state = resolving.state;
    // The first answer stands.
    if (err != 0 or resolving.service != null) return;
    resolving.service = .{
        .name = resolving.name,
        .host = state.arena.dupe(u8, std.mem.trimEnd(u8, std.mem.span(host), ".")) catch |e| return fail(state, e),
        .port = std.mem.bigToNative(u16, port_be),
        .txt = state.arena.dupe(u8, txt[0..txt_len]) catch |e| return fail(state, e),
    };
}

fn fail(state: *State, err: anyerror) void {
    state.err = err;
}

/// Dispatches results for `ref` for `ms` milliseconds, or until `finished`.
fn pump(io: Io, ref: c.DNSServiceRef, ms: i64, context: anytype, comptime finished: fn (@TypeOf(context)) bool) !void {
    const deadline = Io.Timestamp.now(io, .awake).nanoseconds + @as(i96, ms) * std.time.ns_per_ms;
    while (true) {
        if (finished(context)) return;
        const left = @divTrunc(deadline - Io.Timestamp.now(io, .awake).nanoseconds, std.time.ns_per_ms);
        if (left <= 0) return;
        // Whether a result is waiting, without waiting (Io has no wait on a
        // foreign socket); between looks, Io waits, so it can be canceled.
        var fds = [_]std.posix.pollfd{.{ .fd = c.DNSServiceRefSockFD(ref), .events = std.posix.POLL.IN, .revents = 0 }};
        if (try std.posix.poll(&fds, 0) > 0) {
            if (c.DNSServiceProcessResult(ref) != 0) return error.DnsSd;
        } else {
            try io.sleep(.fromMilliseconds(@intCast(@min(left, 10))), .awake);
        }
        if (context.err) |e| return e;
    }
}

const Browsing = struct {
    state: *const State,
    err: ?anyerror = null,

    /// Browsing ends by its time, not by an answer.
    fn finished(b: *Browsing) bool {
        b.err = b.state.err;
        return false;
    }
};

const Lookup = struct {
    io: Io,
    out: []Io.net.IpAddress,
    port: u16,
    len: usize = 0,
    /// More answers are on their way (DNS-SD's MoreComing).
    more: bool = false,
    /// When the first address came.
    first: ?Io.Timestamp = null,
    err: ?anyerror = null,

    /// How long, after the first address, to wait for others (RFC 8305's
    /// resolution delay): an answer flagged MoreComing may have none
    /// after it, as for an IPv6 address a `.local` device hasn't, which
    /// held a lookup its whole time.
    const grace_ms = 50;

    fn finished(l: *Lookup) bool {
        if (l.len == 0) return false;
        if (!l.more) return true;
        if (l.first == null) l.first = Io.Timestamp.now(l.io, .awake);
        return l.first.?.durationTo(Io.Timestamp.now(l.io, .awake)).toMilliseconds() >= grace_ms;
    }
};

fn onAddrInfo(_: c.DNSServiceRef, flags: c.Flags, interface: u32, err: c.Error, _: [*:0]const u8, address: ?*const anyopaque, _: u32, context: ?*anyopaque) callconv(.c) void {
    const l: *Lookup = @ptrCast(@alignCast(context.?));
    l.more = flags & c.flags_more_coming != 0;
    if (err != 0 or flags & c.flags_add == 0 or l.len == l.out.len) return;
    // A sockaddr, as BSD lays it out: its length, its family, then the
    // family's fields (port and address in network order).
    const bytes: [*]const u8 = @ptrCast(address orelse return);
    switch (bytes[1]) {
        std.posix.AF.INET => l.out[l.len] = .{ .ip4 = .{ .bytes = bytes[4..8].*, .port = l.port } },
        std.posix.AF.INET6 => l.out[l.len] = .{
            .ip6 = .{
                .bytes = bytes[8..24].*,
                .port = l.port,
                // Link-local addresses need the interface they're on.
                .interface = .{ .index = interface },
            },
        },
        else => return,
    }
    l.len += 1;
}

/// The addresses of `host` (a `.local` name, or one in the DNS), through
/// DNS-SD, waiting through `Io` for at most `ms`, so a lookup can be
/// canceled, as the system's resolver (getaddrinfo) can't be: a name that
/// doesn't resolve, as a device's that's gone, would hold it some 20
/// seconds. Apple platforms only, where DNS-SD looks up names.
pub fn lookup(io: Io, host: [:0]const u8, port: u16, ms: i64, out: []Io.net.IpAddress) ![]Io.net.IpAddress {
    var l: Lookup = .{ .io = io, .out = out, .port = port };
    var ref: c.DNSServiceRef = null;
    if (c.DNSServiceGetAddrInfo(&ref, 0, 0, c.protocol_ipv4 | c.protocol_ipv6, host.ptr, onAddrInfo, &l) != 0) return error.DnsSd;
    defer c.DNSServiceRefDeallocate(ref);
    try pump(io, ref, ms, &l, Lookup.finished);
    if (l.len == 0) return error.UnknownHostName;
    return out[0..l.len];
}

/// The most services kept, the most of them one host may advertise (so one
/// advertising by the dozen can't crowd out the rest), the most found to
/// keep them from, and the longest all of them take to resolve.
const max_services = 64;
const max_per_host = 8;
const max_found = 4 * max_services;
const resolving_ms = 4000;

/// Browses for devices advertising `service_type` for `ms` milliseconds,
/// then resolves each, `known` devices first, within `resolving_ms` in all.
pub fn browse(io: Io, arena: std.mem.Allocator, service_type: [:0]const u8, ms: i64, known: Known) ![]Service {
    var state: State = .{ .arena = arena, .known = known, .service_type = service_type };
    var ref: c.DNSServiceRef = null;
    const started = c.DNSServiceBrowse(&ref, 0, 0, service_type.ptr, null, onBrowse, &state);
    if (started != 0) {
        if (news(service_type, started)) std.log.warn("looking for {s}: DNS-SD error {d}", .{ service_type, started });
        return error.DnsSd;
    }
    defer c.DNSServiceRefDeallocate(ref);
    var browsing: Browsing = .{ .state = &state };
    try pump(io, ref, ms, &browsing, Browsing.finished);
    if (!state.said) _ = news(service_type, 0);
    var services: std.ArrayList(Service) = .empty;
    const start = Io.Timestamp.now(io, .awake);
    for (try knownFirst(arena, state.found.items)) |f| {
        if (services.items.len == max_services) break;
        const left = resolving_ms - start.durationTo(Io.Timestamp.now(io, .awake)).toMilliseconds();
        if (left <= 0) break;
        var resolving: Resolving = .{ .state = &state, .name = f.name };
        var resolve_ref: c.DNSServiceRef = null;
        const code = c.DNSServiceResolve(&resolve_ref, 0, f.interface, f.name.ptr, f.regtype.ptr, f.domain.ptr, onResolve, &resolving);
        if (code != 0) {
            if (news(f.name, code)) std.log.warn("resolving {s}: DNS-SD error {d}", .{ f.name, code });
            return error.DnsSd;
        }
        defer c.DNSServiceRefDeallocate(resolve_ref);
        try pump(io, resolve_ref, @min(2000, left), &resolving, Resolving.finished);
        if (resolving.service) |s| if (!roomFor(services.items, s.host)) continue;
        // A service that didn't resolve keeps the list aligned with an empty host.
        try services.append(arena, resolving.service orelse .{ .name = f.name, .host = "", .port = 0, .txt = "" });
    }
    return services.items;
}

/// `found`, known devices' first, each in the order found.
fn knownFirst(arena: std.mem.Allocator, found: []const Found) ![]const Found {
    const out = try arena.alloc(Found, found.len);
    var n: usize = 0;
    for (found) |f| if (f.known) {
        out[n] = f;
        n += 1;
    };
    for (found) |f| if (!f.known) {
        out[n] = f;
        n += 1;
    };
    return out;
}

test "known devices are resolved first, however many others came before" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var state: State = .{ .arena = arena, .known = .{ .prefix = "hal-", .ids = &.{"6c30b441".*} } };
    // A host advertising by the hundred, then the library's own device.
    for (0..max_found + 10) |i| {
        const name = try std.fmt.allocPrintSentinel(arena, "skynet-{d}", .{i}, 0);
        onBrowse(null, c.flags_add, 1, 0, name, "_sample._tcp.", "local.", &state);
    }
    onBrowse(null, c.flags_add, 1, 0, "hal-6c30b441", "_sample._tcp.", "local.", &state);
    try std.testing.expectEqual(max_found + 1, state.found.items.len);
    const ordered = try knownFirst(arena, state.found.items);
    try std.testing.expectEqualStrings("hal-6c30b441", ordered[0].name);
    try std.testing.expectEqualStrings("skynet-0", ordered[1].name);
}

/// Whether `kept` has room for another service of `host`: fewer than
/// `max_per_host` of its own.
fn roomFor(kept: []const Service, host: []const u8) bool {
    var n: usize = 0;
    for (kept) |k| if (std.ascii.eqlIgnoreCase(k.host, host)) {
        n += 1;
    };
    return n < max_per_host;
}

test "one host's services are kept to a few" {
    var kept: [max_per_host]Service = @splat(.{ .name = "", .host = "skynet.local", .port = 1, .txt = "" });
    try std.testing.expect(!roomFor(&kept, "skynet.local"));
    try std.testing.expect(!roomFor(&kept, "SKYNET.local"));
    try std.testing.expect(roomFor(&kept, "hal.local"));
    try std.testing.expect(roomFor(kept[1..], "skynet.local"));
}

/// Resolves one service, `name` of `service_type` in `local.`, within `ms`
/// milliseconds; null if it isn't found.
pub fn resolve(io: Io, arena: std.mem.Allocator, name: [:0]const u8, service_type: [:0]const u8, ms: i64) !?Service {
    var state: State = .{ .arena = arena };
    var resolving: Resolving = .{ .state = &state, .name = name };
    var ref: c.DNSServiceRef = null;
    const started = c.DNSServiceResolve(&ref, 0, 0, name.ptr, service_type.ptr, "local.", onResolve, &resolving);
    if (started != 0) {
        std.log.warn("resolving {s}: DNS-SD error {d}", .{ name, started });
        return error.DnsSd;
    }
    defer c.DNSServiceRefDeallocate(ref);
    try pump(io, ref, ms, &resolving, Resolving.finished);
    return resolving.service;
}

test "TXT records round-trip" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const txt = try txtRecord(arena_state.allocator(), &.{ .{ "library", "abc" }, .{ "path", "/sync" } });
    const s: Service = .{ .name = "x", .host = "h", .port = 1, .txt = txt };
    try std.testing.expectEqualStrings("abc", s.get("library").?);
    try std.testing.expectEqualStrings("/sync", s.get("path").?);
    try std.testing.expect(s.get("lib") == null);
}

test "a TXT value too long is cut at a character, not refused" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    // 'é' is two bytes; an odd fit would cut one in half.
    const long = try std.mem.concat(arena, u8, &@as([200][]const u8, @splat("é")));
    const txt = try txtRecord(arena, &.{ .{ "name", long }, .{ "path", "/sync" } });
    const n: usize = txt[0];
    try std.testing.expect(n <= 255);
    try std.testing.expect(std.unicode.utf8ValidateSlice(txt[1 + 5 .. 1 + n]));
    try std.testing.expectEqualStrings("path=/sync", txt[1 + n + 1 ..]);
}

// Fuzz target: what DNS-SD tells of another device (its instance's name,
// host, and TXT record), as `std.testing.fuzz` varies it.

fn fuzzService(_: void, smith: *std.testing.Smith) !void {
    var bufs: [3][512]u8 = undefined;
    var parts: [3][]const u8 = undefined;
    for (&bufs, &parts) |*b, *p| p.* = b[0..smith.slice(b)];
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const s: Service = .{ .name = parts[0], .host = parts[1], .port = 8008, .txt = parts[2] };
    if (s.get("name")) |v| try std.testing.expect(v.len < s.txt.len);
    _ = s.shownModel(try s.shownName(arena_state.allocator()));
    const known: Known = .{ .prefix = "hal-", .ids = &.{"6c30b441".*} };
    _ = known.names(s.name);
}

test "fuzz: devices DNS-SD tells of" {
    try std.testing.fuzz({}, fuzzService, .{ .corpus = @import("../testkit.zig").seeds(&.{
        &.{ "hal-6c30b441 (2)", "Not-Your-AppleTV.local.", "\x0bname=iPhone\x0bmodel=Mac16" },
        &.{ "hal-", "localhost", "\xffname=" },
        &.{ "", ".local", "\x05name=" },
    }) });
}
