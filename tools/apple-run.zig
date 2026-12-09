//! An app's Apple app built (Debug) and run from the command line, as its
//! `zig build run-mac` and `zig build run-sim` run it (each app's build.zig builds
//! this from ../tools and runs it):
//!
//!   apple-run [--env NAME=VALUE]... mac PROJECT SCHEME DERIVED [ARG...]
//!   apple-run [--env NAME=VALUE]... sim PROJECT SCHEME BUNDLE DERIVED SIMULATOR [ARG...]
//!
//! `mac`: the scheme built for this Mac (its architecture) into DERIVED, and
//! its executable run in the foreground, its output here, Ctrl-C quitting
//! it. `sim`: the simulator named SIMULATOR (exactly, as `xcrun simctl list
//! devices available` names it) found, the scheme built for it, it booted
//! and shown (by Simulator, or Xcode 27's DeviceHub, which took its place),
//! the app (BUNDLE) installed and launched, any copy running ended first,
//! its console here until it quits. ARGs go to the app; the app's
//! environment is this one's (`SIMCTL_CHILD_`-prefixed for a simulator),
//! each `--env` added, so a build sets a variable without fixing the rest
//! as they were when it was configured, as Zig's run steps' own do.
//! While the app runs, a crash opens no dialog (CrashReporter's
//! `DialogType` none), the setting put back as it ends, as Ctrl-C reaches
//! the app, not this.
//!
//! Exits with the app's status; 1 if building or launching it fails; 2 on
//! a usage error.

const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;

const usage =
    \\usage: apple-run [--env NAME=VALUE]... mac PROJECT SCHEME DERIVED [ARG...]
    \\       apple-run [--env NAME=VALUE]... sim PROJECT SCHEME BUNDLE DERIVED SIMULATOR [ARG...]
    \\
;

const Command = enum { mac, sim };

pub fn main(init: std.process.Init) !u8 {
    const io = init.io;
    const arena = init.arena.allocator();
    const all = try init.minimal.args.toSlice(arena);
    const env = init.environ_map;
    var args = all[1..];
    while (args.len >= 2 and std.mem.eql(u8, args[0], "--env")) : (args = args[2..]) {
        const eq = std.mem.indexOfScalar(u8, args[1], '=') orelse 0;
        if (eq == 0) return usageError(io);
        try env.put(args[1][0..eq], args[1][eq + 1 ..]);
    }
    const command = if (args.len > 0) std.meta.stringToEnum(Command, args[0]) else null;
    const needed: usize = if (command) |c| switch (c) {
        .mac => 4,
        .sim => 6,
    } else 0;
    if (command == null or args.len < needed) return usageError(io);
    return switch (command.?) {
        .mac => mac(io, arena, env, args[1], args[2], args[3], args[4..]),
        .sim => sim(io, arena, env, args[1], args[2], args[3], args[4], args[5], args[6..]),
    };
}

fn usageError(io: Io) !u8 {
    try Io.File.stderr().writeStreamingAll(io, usage);
    return 2;
}

fn mac(io: Io, arena: std.mem.Allocator, env: *const std.process.Environ.Map, project: []const u8, scheme: []const u8, derived: []const u8, app_args: []const []const u8) !u8 {
    const arch = switch (builtin.cpu.arch) {
        .aarch64 => "arm64",
        .x86_64 => "x86_64",
        else => @compileError("no Mac on this architecture"),
    };
    // This Mac's architecture named, as "My Mac" matches both.
    if (!try build(io, project, scheme, try std.fmt.allocPrint(arena, "platform=macOS,arch={s}", .{arch}), derived)) return 1;
    var argv: std.ArrayList([]const u8) = .empty;
    try argv.append(arena, try std.fmt.allocPrint(arena, "{s}/Build/Products/Debug/{s}.app/Contents/MacOS/{s}", .{ derived, scheme, scheme }));
    try argv.appendSlice(arena, app_args);
    return runApp(io, arena, env, argv.items);
}

fn sim(io: Io, arena: std.mem.Allocator, env: *const std.process.Environ.Map, project: []const u8, scheme: []const u8, bundle: []const u8, derived: []const u8, name: []const u8, app_args: []const []const u8) !u8 {
    const udid = try simulator(io, arena, name) orelse return 1;
    if (!try build(io, project, scheme, try std.fmt.allocPrint(arena, "id={s}", .{udid}), derived)) return 1;
    const app = try simulatorApp(io, arena, derived, scheme) orelse {
        try fail(io, "built, but no {s}.app is in {s}/Build/Products", .{ scheme, derived });
        return 1;
    };
    // Booting one already booted fails, harmlessly.
    _ = try quietly(io, arena, &.{ "xcrun", "simctl", "boot", udid });
    try show(io, arena, udid);
    if (!try succeeds(io, &.{ "xcrun", "simctl", "install", udid, app })) return 1;
    var argv: std.ArrayList([]const u8) = .empty;
    try argv.appendSlice(arena, &.{ "xcrun", "simctl", "launch", "--console-pty", "--terminate-running-process", udid, bundle });
    try argv.appendSlice(arena, app_args);
    return runApp(io, arena, env, argv.items);
}

/// `xcodebuild` building SCHEME for DESTINATION into DERIVED, its output
/// here; whether it succeeded.
fn build(io: Io, project: []const u8, scheme: []const u8, destination: []const u8, derived: []const u8) !bool {
    return succeeds(io, &.{ "xcodebuild", "-quiet", "-project", project, "-scheme", scheme, "-configuration", "Debug", "-destination", destination, "-derivedDataPath", derived, "build" });
}

/// The available simulator named NAME's UDID, from `simctl`'s JSON; none
/// so named said, with the names there are.
fn simulator(io: Io, arena: std.mem.Allocator, name: []const u8) !?[]const u8 {
    const listed = try std.process.run(arena, io, .{ .argv = &.{ "xcrun", "simctl", "list", "devices", "available", "-j" } });
    if (!listed.term.success()) {
        try fail(io, "couldn't list the simulators: {s}", .{std.mem.trim(u8, listed.stderr, " \n")});
        return null;
    }
    const Device = struct { name: []const u8, udid: []const u8 };
    const List = struct { devices: std.json.ArrayHashMap([]const Device) };
    const list = try std.json.parseFromSliceLeaky(List, arena, listed.stdout, .{ .ignore_unknown_fields = true });
    var names: std.ArrayList([]const u8) = .empty;
    for (list.devices.map.values()) |devices| for (devices) |d| {
        if (std.mem.eql(u8, d.name, name)) return d.udid;
        try names.append(arena, d.name);
    };
    std.mem.sort([]const u8, names.items, {}, lessThan);
    try fail(io, "no simulator named \"{s}\"; name one with -Dsim=NAME:", .{name});
    var previous: []const u8 = "";
    for (names.items) |n| {
        if (std.mem.eql(u8, n, previous)) continue;
        try printTo(io, Io.File.stderr(), "  {s}\n", .{n});
        previous = n;
    }
    return null;
}

fn lessThan(_: void, a: []const u8, b: []const u8) bool {
    return std.mem.lessThan(u8, a, b);
}

/// SCHEME.app as built for a simulator in DERIVED (`Debug-iphonesimulator`,
/// `Debug-appletvsimulator`).
fn simulatorApp(io: Io, arena: std.mem.Allocator, derived: []const u8, scheme: []const u8) !?[]const u8 {
    const products = try std.fmt.allocPrint(arena, "{s}/Build/Products", .{derived});
    var dir = Io.Dir.cwd().openDir(io, products, .{ .iterate = true }) catch return null;
    defer dir.close(io);
    var entries = dir.iterate();
    while (try entries.next(io)) |entry| {
        if (entry.kind != .directory or !std.mem.endsWith(u8, entry.name, "simulator")) continue;
        const app = try std.fmt.allocPrint(arena, "{s}/{s}/{s}.app", .{ products, entry.name, scheme });
        if (exists(io, app)) return app;
    }
    return null;
}

/// The simulator shown: by Simulator (Xcode 26 and before), that device
/// brought forward, else by DeviceHub, which took its place in Xcode 27,
/// by their paths in the Xcode chosen, as Launch Services may know neither
/// by name; with neither, said, the app running unseen.
fn show(io: Io, arena: std.mem.Allocator, udid: []const u8) !void {
    const selected = try std.process.run(arena, io, .{ .argv = &.{ "xcode-select", "-p" } });
    const developer = std.mem.trim(u8, selected.stdout, " \n");
    const simulator_app = try std.fmt.allocPrint(arena, "{s}/Applications/Simulator.app", .{developer});
    const device_hub = try std.fmt.allocPrint(arena, "{s}/../Applications/DeviceHub.app", .{developer});
    if (exists(io, simulator_app)) {
        _ = try succeeds(io, &.{ "open", simulator_app, "--args", "-CurrentDeviceUDID", udid });
    } else if (exists(io, device_hub)) {
        _ = try succeeds(io, &.{ "open", device_hub });
    } else {
        try printTo(io, Io.File.stderr(), "note: neither Simulator nor DeviceHub is in {s}, so the app runs unseen\n", .{developer});
    }
}

/// ARGV run in the foreground, a crash opening no dialog while it runs,
/// the setting put back after; Ctrl-C reaching it alone, so the setting's
/// put back as it quits. Its exit status, else 1.
fn runApp(io: Io, arena: std.mem.Allocator, env: *const std.process.Environ.Map, argv: []const []const u8) !u8 {
    const key = &.{ "com.apple.CrashReporter", "DialogType" };
    const read = try std.process.run(arena, io, .{ .argv = &.{ "defaults", "read", key[0], key[1] } });
    const old: ?[]const u8 = if (read.term.success()) std.mem.trim(u8, read.stdout, " \n") else null;
    _ = try quietly(io, arena, &.{ "defaults", "write", key[0], key[1], "none" });
    defer if (old) |value| {
        _ = quietly(io, arena, &.{ "defaults", "write", key[0], key[1], value }) catch {};
    } else {
        _ = quietly(io, arena, &.{ "defaults", "delete", key[0], key[1] }) catch {};
    };

    // Ctrl-C and Ctrl-\ for the app alone (the terminal sends them to both),
    // as a shell's `system` does.
    const ignore: std.posix.Sigaction = .{ .handler = .{ .handler = std.posix.SIG.IGN }, .mask = std.posix.sigemptyset(), .flags = 0 };
    var int: std.posix.Sigaction = undefined;
    var quit: std.posix.Sigaction = undefined;
    std.posix.sigaction(.INT, &ignore, &int);
    std.posix.sigaction(.QUIT, &ignore, &quit);
    defer std.posix.sigaction(.INT, &int, null);
    defer std.posix.sigaction(.QUIT, &quit, null);

    var child = std.process.spawn(io, .{ .argv = argv, .environ_map = env }) catch |err| {
        try fail(io, "couldn't start {s}: {t}", .{ argv[0], err });
        return 1;
    };
    return switch (try child.wait(io)) {
        .exited => |code| code,
        else => 1,
    };
}

/// ARGV run, its output here; whether it succeeded.
fn succeeds(io: Io, argv: []const []const u8) !bool {
    var child = std.process.spawn(io, .{ .argv = argv }) catch |err| {
        try fail(io, "couldn't start {s}: {t}", .{ argv[0], err });
        return false;
    };
    return (try child.wait(io)).success();
}

/// ARGV run, its output kept from here; whether it succeeded.
fn quietly(io: Io, arena: std.mem.Allocator, argv: []const []const u8) !bool {
    const result = try std.process.run(arena, io, .{ .argv = argv });
    return result.term.success();
}

fn exists(io: Io, path: []const u8) bool {
    Io.Dir.cwd().access(io, path, .{}) catch return false;
    return true;
}

fn fail(io: Io, comptime format: []const u8, args: anytype) !void {
    try printTo(io, Io.File.stderr(), "error: " ++ format ++ "\n", args);
}

fn printTo(io: Io, file: Io.File, comptime format: []const u8, args: anytype) !void {
    var buffer: [1024]u8 = undefined;
    var writer = file.writerStreaming(io, &buffer);
    try writer.interface.print(format, args);
    try writer.interface.flush();
}
