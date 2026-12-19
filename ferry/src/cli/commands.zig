//! Ferry's commands, every app's: this person, the library (made, joined,
//! shown, left), its members, this person's devices, pairing, and syncing,
//! with their usage and their errors' words. They name no app or content
//! type; an app registers them beside its own (cli.zig's `App`).

const std = @import("std");
const Io = std.Io;
const api = @import("../api/api.zig");
const cli = @import("cli.zig");
const Context = cli.Context;
const Command = cli.Command;
const Noun = cli.Noun;

pub const person: Noun = .{ .name = "person", .kind = .noun, .run = personRun, .usage =
    \\  person show                  print this person's ID
    \\  person set --name NAME       name this person, as everyone in the
    \\                               library sees them
    \\  person pair                  on a new device, show a code (and the port
    \\                               it listens on), and wait for a member's
    \\                               device to add this one, as another of theirs
    \\                               (person pair CODE) or a new person's (member
    \\                               pair CODE); library join does the same
    \\  person pair CODE [URL]       pair the new device showing CODE (found
    \\                               nearby, or at URL), sending it this person's
    \\                               seed and the library; found nearby, it's
    \\                               named as it advertised itself, else (at URL)
    \\                               unnamed until it names itself
    \\
};

pub const library: Noun = .{ .name = "library", .kind = .noun, .run = libraryRun, .usage =
    \\  library show                 print the library's ID, creator, member
    \\                               count, and digest
    \\  library create [NAME]        create a library, with this person
    \\  library join                 on a new device, as person pair
    \\  library leave                remove this device from the library and
    \\                               sync, so another device hears of it, then
    \\                               forget the library and this device's
    \\                               identity, to pair again as a new device
    \\
};

pub const member: Noun = .{ .name = "member", .kind = .noun, .run = memberRun, .usage =
    \\  member list                  list members
    \\  member pair CODE [URL]       admit the person of the new device showing
    \\                               CODE (found nearby, or at URL), sending it
    \\                               the library; its device is named as person
    \\                               pair names one
    \\  member remove PERSON         remove a member
    \\
};

pub const device: Noun = .{ .name = "device", .kind = .noun, .run = deviceRun, .usage =
    \\  device list                  list this person's devices, by name; then
    \\                               devices found nearby, and addresses added
    \\  device add URL               add the address of a device that can't be
    \\                               found nearby, such as one off the network,
    \\                               on this device only
    \\  device forget URL            forget an address added
    \\  device remove DEVICE         remove one of this person's other devices:
    \\                               what it writes from now on is refused, and
    \\                               it's told so when it next syncs
    \\  device set [DEVICE] --name NAME
    \\                               name this device, or another of this
    \\                               person's, as everyone in the library sees it
    \\
};

pub const sync: Noun = .{ .name = "sync", .kind = .action, .run = syncRun, .usage =
    \\  sync [URL]                   sync with a device (pulling, then pushing),
    \\                               or with every device found or added
    \\
};

/// Ferry's commands, in the order usage lists them: an app puts its own
/// among them (`sync` among the actions).
pub const nouns = [_]Noun{ person, library, member, device };

/// What Ferry's errors mean, as a person would put it, naming what to do
/// where there's something to do; null for one not Ferry's.
pub fn explain(err: anyerror) ?[]const u8 {
    return switch (err) {
        error.NoLibrary => "this device has no library: create one (library create), or join one (library join)",
        error.LibraryExists => "this device already has a library (library leave forgets it)",
        error.NoIdentity => "this data directory holds a library but not this device's identity (its seeds), so it can't be opened as this device: move the directory aside, then pair again as a new device",
        error.NoHome => "HOME isn't set, so give a data directory with --data",
        error.BadKey => "that isn't an ID (64 hex digits)",
        error.WrongCode => "that isn't the code the new device shows, or it's another app's device, or one not yet updated",
        error.BadSignature => "that's another app's device, or one not yet updated",
        error.Closed, error.TooManyWrongCodes => "pairing stopped after too many wrong codes: offer again, for a new code",
        error.NoneOffering => "no new device nearby is offering a code: give its URL after the code",
        error.SeveralOffering => "several new devices nearby are offering codes, as listed above: give the one's URL after the code, its port the one the new device shows",
        error.NotAMember => "that device's library doesn't have this person as a member",
        error.WrongLibrary => "that device is in another library",
        error.Removed => "this device was removed from the library: library leave, then join again as a new device",
        error.ThisDevice => "that's this device",
        error.SyncFailed => "a device couldn't be synced, as said above",
        error.NoOneReached => "none of the library's other devices could be reached, so they wouldn't hear this one left: try again while one is on (nothing's been forgotten)",
        error.NotYourDevice => "that isn't one of this person's devices (device list shows them)",
        error.Unreachable => "it couldn't be reached: nothing answered there in time, or no device by that name was found",
        error.Protocol => "what answered there speaks another protocol: if it's a device, update whichever is older; else that address isn't a device's",
        error.UnknownLibrary => "that device isn't in this library",
        error.Busy => "another long operation is using the library: try again once it's done",
        error.AddressInUse => "that port is taken: choose another with --port",
        error.ConnectionRefused => "nothing answered there (is it running?)",
        error.ConnectionTimedOut, error.Timeout => "it didn't answer in time",
        error.UnknownHostName, error.NameServerFailure, error.TemporaryNameServerFailure => "no device or server by that name was found",
        error.NetworkUnreachable => "it can't be reached from this network",
        error.HostUnreachable => "it can't be reached (on macOS, Terminal may need Local Network access, in System Settings > Privacy & Security)",
        error.AccessDenied => "permission denied",
        error.NotFound => "the server has nothing at that address",
        error.Stale => "its clock and this one's are more than ten minutes apart",
        error.WrongRecipient => "another device answered at its address",
        error.Refused => "that device refused (is it up to date? devices sync only with others as new)",
        else => null,
    };
}

fn personRun(c: *Context, cmd: Command) !void {
    if (cmd.is("show", 0, &.{})) {
        try c.out.print("{s}\n", .{try c.person()});
    } else if (cmd.is("pair", 0, &.{})) {
        try offerPairing(c);
    } else if (cmd.is("pair", 1, &.{}) or cmd.is("pair", 2, &.{})) {
        _ = try pairWith(c, cmd, .own);
    } else if (cmd.is("set", 0, &.{"--name"}) and cmd.args.get("--name") != null) {
        // The name everyone in the library sees this person by.
        const name = cmd.args.get("--name").?;
        try (try c.suite()).namePerson(try c.person(), name);
        try c.out.print("named this person {f}\n", .{cli.value(name)});
    } else return error.Usage;
}

fn libraryRun(c: *Context, cmd: Command) !void {
    if (cmd.is("show", 0, &.{})) {
        const db = try c.db();
        const status = try db.status(c.arena);
        try c.out.print("library  {s}\ncreator  {s}\nmembers  {d}\ndigest   {s}\n", .{
            status.library,
            status.creator,
            (try (try c.suite()).members(c.arena, status.library)).len,
            try db.digest(c.arena),
        });
        for (c.app.library_lines) |f| try f(c);
    } else if (cmd.is("create", 0, &.{}) or cmd.is("create", 1, &.{})) {
        const name = if (cmd.rest.len == 1) cmd.rest[0] else "";
        const id = (try c.suite()).createLibrary(c.arena, name) catch |err| return if (err == error.TooMany) error.LibraryExists else err;
        try c.out.print("created library {s}\n", .{id});
    } else if (cmd.is("join", 0, &.{})) {
        try offerPairing(c);
    } else if (cmd.is("leave", 0, &.{})) {
        // As the apps' Leave This Library does: this device removed and
        // synced, so another device takes the removal, then the library
        // and this device's identity forgotten, to pair again as a new
        // device; with no one else in it, or once removed, only forgotten.
        c.closeCollection();
        try (try c.suite()).forgetIdentity();
        try c.out.print("left the library; this device will pair again as a new one\n", .{});
    } else return error.Usage;
}

fn memberRun(c: *Context, cmd: Command) !void {
    if (cmd.is("list", 0, &.{})) {
        for (try (try c.suite()).members(c.arena, try c.library())) |m| {
            try c.out.print("{s}  {f}{s}\n", .{ m.id, cli.value(m.name orelse "(unnamed)"), if (m.you) "  you" else "" });
        }
    } else if (cmd.is("pair", 1, &.{}) or cmd.is("pair", 2, &.{})) {
        const joining = try pairWith(c, cmd, .new_person);
        try c.out.print("added {s}\n", .{joining});
    } else if (cmd.is("remove", 1, &.{})) {
        try (try c.suite()).removeMember(try c.library(), try checkKey(cmd.rest[0]));
        try c.out.print("removed {s}\n", .{cmd.rest[0]});
    } else return error.Usage;
}

/// This person's devices, by name; removing one cuts it off, and runs the
/// app's hooks (Freight's forgetting its downloads).
fn deviceRun(c: *Context, cmd: Command) !void {
    if (cmd.is("list", 0, &.{})) {
        for (try (try c.suite()).devices(c.arena, try c.library())) |d|
            try c.out.print("{s}  {f}{s}\n", .{ d.id, cli.value(d.name orelse "(unnamed)"), if (d.you) "  this device" else "" });
        try listNearby(c);
    } else if (cmd.is("add", 1, &.{})) {
        try c.out.print("added {f}\n", .{cli.value(try (try c.db()).addDeviceAddress(c.arena, cmd.rest[0]))});
    } else if (cmd.is("forget", 1, &.{})) {
        try c.out.print("forgot {f}\n", .{cli.value(try (try c.db()).forgetDeviceAddress(c.arena, cmd.rest[0]))});
    } else if (cmd.is("remove", 1, &.{})) {
        const key = try checkKey(cmd.rest[0]);
        try (try c.suite()).removeDevice(try c.library(), key);
        // What else goes with it, as no one would serve it again.
        for (c.app.device_removed) |f| try f(c, key);
        try c.out.print("removed {s}\n", .{cmd.rest[0]});
    } else if ((cmd.is("set", 0, &.{"--name"}) or cmd.is("set", 1, &.{"--name"})) and cmd.args.get("--name") != null) {
        // The name everyone in the library sees one of this person's
        // devices by: this one, unless another is given.
        const which = if (cmd.rest.len == 1) try checkKey(cmd.rest[0]) else try c.device();
        const mine = for (try (try c.suite()).devices(c.arena, try c.library())) |d| {
            if (std.mem.eql(u8, d.id, which)) break true;
        } else false;
        if (!mine) return error.NotYourDevice;
        const name = cmd.args.get("--name").?;
        try (try c.suite()).nameDevice(which, name);
        try c.out.print("named {s} {f}\n", .{ which, cli.value(name) });
    } else return error.Usage;
}

/// `sync [URL]`: syncs with a device, or with every device found or
/// added; failing (`SyncFailed`) if that device failed, or every device.
fn syncRun(c: *Context, cmd: Command) !void {
    if (cmd.rest.len > 1) return error.Usage;
    try cmd.args.only(&.{});
    const db = try c.db();
    // One device's result, held here so the slice of it outlives the `if`.
    var one: [1]api.Synced = undefined;
    const results = if (cmd.rest.len == 1) blk: {
        one[0] = try db.syncWith(c.arena, cmd.rest[0]);
        break :blk one[0..];
    } else try db.sync(c.arena);
    const failed = try printSynced(c, results);
    if (results.len > 0 and failed == results.len) return error.SyncFailed;
}

/// Syncs with every device of this library found or added, saying how
/// each went (as a refresh does first), a failure on stderr; it goes on
/// though any failed.
pub fn syncEvery(c: *Context) !void {
    _ = try printSynced(c, try (try c.db()).sync(c.arena));
}

/// How each sync went, a line per device on stdout, each failure in words
/// on stderr (`Context.warn`); how many failed.
fn printSynced(c: *Context, results: []const api.Synced) !usize {
    if (results.len == 0) try c.out.print("no devices of this library found or added\n", .{});
    var failed: usize = 0;
    for (results) |s| {
        if (s.failure) |err| {
            c.warn(s.url, err);
            failed += 1;
            continue;
        }
        const n = s.counts;
        try c.out.print("{f}: {d} operations ({d} new, {d} lost, {d} known, {d} rejected, {d} refused) in {d} batches, {d:.1} KB; {d} pushed; {d} ms\n", .{
            cli.value(s.url),                       n.received, n.won, n.lost, n.known, n.rejected, n.refused, n.batches,
            @as(f64, @floatFromInt(n.bytes)) / 1e3, s.sent,     s.ms,
        });
    }
    return failed;
}

/// Devices found nearby (listening for 2 seconds), and addresses added.
fn listNearby(c: *Context) !void {
    for (try (try c.suite()).nearby(c.arena)) |n| {
        if (n.added) {
            try c.out.print("{f}  added\n", .{cli.value(n.url)});
        } else if (n.relation == .offering) {
            try c.out.print("{f}  offering to pair  {f}\n", .{ cli.value(n.url), cli.value(n.device orelse "?") });
        } else try c.out.print("{f}  nearby  {f}\n", .{ cli.value(n.url), cli.value(n.device orelse "?") });
    }
}

/// A person's or device's ID, given in hex, else `error.BadKey`.
pub fn checkKey(text: []const u8) ![]const u8 {
    _ = try keyOf(text);
    return text;
}

pub fn keyOf(text: []const u8) ![32]u8 {
    var key: [32]u8 = undefined;
    if (text.len != 64) return error.BadKey;
    _ = std.fmt.hexToBytes(&key, text) catch return error.BadKey;
    return key;
}

/// Whom a new device pairs as: another of this person's devices, or a new
/// person's, added as a member.
const Pairing = enum { own, new_person };

/// Pairs the new device showing the code `cmd.rest[0]` (found nearby, or
/// at `cmd.rest[1]`), as `kind` makes it, and names it as it advertised
/// itself; returns its person's ID.
fn pairWith(c: *Context, cmd: Command, kind: Pairing) ![]const u8 {
    const suite = try c.suite();
    const new: Offering = if (cmd.rest.len == 2) .{ .url = cmd.rest[1], .name = null } else try offering(c);
    const paired = switch (kind) {
        .own => try suite.pairOwnDevice(c.arena, new.url, cmd.rest[0]),
        .new_person => try suite.pairNewPerson(c.arena, try c.library(), new.url, cmd.rest[0]),
    };
    if (new.name) |name| if (name.len > 0) try suite.nameDevice(paired.device, name);
    try c.out.print("paired {f}\n", .{cli.value(new.url)});
    return paired.person;
}

const Offering = struct { url: []const u8, name: ?[]const u8 };

/// The one new device nearby offering to pair; with several, each listed
/// on stderr (its URL and name), for `pair CODE URL`. None is tried, as
/// each try would give a stranger's offer a guess at the code.
fn offering(c: *Context) !Offering {
    const found = try (try c.suite()).nearby(c.arena);
    return onlyOffer(found) catch |err| {
        if (err == error.SeveralOffering) {
            c.out.flush() catch {};
            try listOffers(c.err, found);
        }
        return err;
    };
}

/// The one offer among `found`, else `error.NoneOffering` or
/// `error.SeveralOffering`.
fn onlyOffer(found: []const api.Nearby) !Offering {
    var one: ?Offering = null;
    for (found) |n| {
        if (n.relation != .offering) continue;
        if (one != null) return error.SeveralOffering;
        one = .{ .url = n.url, .name = n.device };
    }
    return one orelse error.NoneOffering;
}

/// Each offer among `found`, a line each: its URL and its name.
fn listOffers(w: *std.Io.Writer, found: []const api.Nearby) !void {
    for (found) |n| if (n.relation == .offering)
        try w.print("offering to pair: {f}  {f}\n", .{ cli.value(n.url), cli.value(n.device orelse "?") });
}

/// Offers this device to be added to a library, through Ferry's suite: as
/// another of a member's devices, or a new member's, as the member's device
/// decides; waits until it's paired, or closed by too many wrong codes.
pub fn offerPairing(c: *Context) !void {
    const suite = try c.suite();
    const offered = suite.pairOffer(c.arena, try hostName(c), @import("../library/model.zig").this(c.io, c.arena) orelse "") catch |err| return if (err == error.PersonExists) error.LibraryExists else err;
    defer suite.pairStop();
    try c.out.print("on a member's device, add this one with the code {s}: as theirs (person pair), or as a new person's (member pair)\n", .{offered.offering});
    // For a device that can't find this one nearby, as `pair CODE URL`.
    try c.out.print("listening for it on port {d}, at /pair\n", .{suite.pairPort().?});
    try c.out.flush();
    while (true) {
        try c.io.sleep(.fromSeconds(1), .awake);
        switch (try suite.pairState(c.arena)) {
            .offering, .idle => {},
            .paired => {
                const status = (try suite.libraries(c.arena))[0];
                try c.out.print("paired: this device acts as person {s}, in the library {s}\n", .{ try c.person(), status.id });
                return;
            },
            .closed => return error.TooManyWrongCodes,
        }
    }
}

/// The name this device goes by on the network: the computer's, as the
/// system gives it (not `$HOST`, which shells don't export and launchd
/// doesn't set), its first label alone, as mDNS answers to it with
/// `.local` (a DHCP server can make it `firefly.localdomain`, a name other
/// computers can't look up, and that changes as networks do); else its
/// instance name.
pub fn hostName(c: *Context) ![]const u8 {
    var buffer: [std.posix.HOST_NAME_MAX + 1]u8 = undefined;
    if (std.c.gethostname(&buffer, buffer.len) == 0) {
        const name = std.mem.sliceTo(&buffer, 0);
        const label = name[0 .. std.mem.indexOfScalar(u8, name, '.') orelse name.len];
        if (label.len > 0) return c.arena.dupe(u8, label);
    }
    return (try (try c.suite()).status(c.arena)).instance;
}

test "with two offers nearby, neither taken, each named with its URL" {
    const found = [_]api.Nearby{
        .{ .url = "http://10.0.0.2:50001", .device = "hal", .model = null, .host = null, .person = null, .person_id = null, .relation = .offering, .added = false },
        .{ .url = "http://10.0.0.3:50002", .device = "skynet", .model = null, .host = null, .person = null, .person_id = null, .relation = .offering, .added = false },
        .{ .url = "http://10.0.0.4:50003", .device = "art", .model = null, .host = null, .person = null, .person_id = null, .relation = .ours, .added = false },
    };
    try std.testing.expectError(error.SeveralOffering, onlyOffer(&found));
    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    try listOffers(&out.writer, &found);
    try std.testing.expectEqualStrings(
        \\offering to pair: http://10.0.0.2:50001  hal
        \\offering to pair: http://10.0.0.3:50002  skynet
        \\
    , out.written());
    // One offer is taken; none is said as such.
    try std.testing.expectEqualStrings("http://10.0.0.3:50002", (try onlyOffer(found[1..])).url);
    try std.testing.expectError(error.NoneOffering, onlyOffer(found[2..]));
}

test "IDs given in hex" {
    try std.testing.expectError(error.BadKey, checkKey("abc"));
    const z: [64]u8 = @splat('z');
    try std.testing.expectError(error.BadKey, checkKey(&z));
    const zero: [64]u8 = @splat('0');
    _ = try checkKey(&zero);
}
