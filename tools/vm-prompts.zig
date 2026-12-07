//! Raises, one at a time, each macOS privacy (TCC) prompt agents' VM checks
//! meet, so a person answers them once in a VM saved as the agents' base
//! layer (tools/README.md says how). Run in the guest by `terrarium exec`,
//! it's terrarium-helper's child, so each prompt names terrarium-helper, as
//! agents' own commands do.
//!
//!   vm-prompts [--timeout SECONDS]
//!   vm-prompts --help | --version
//!
//! For each prompt it says on stdout what it's asking for, and, if the
//! answer doesn't come at once (the prompt is up), which button to click in
//! the VM's window, then waits up to SECONDS (default 120) for it, moving on
//! if none comes. Exits 0 when every one is granted (a re-run raises none,
//! answering at once), 1 listing on stderr those that aren't, and 2 on a
//! usage error.

const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;

const version = "0.1.0";
const usage = "usage: vm-prompts [--timeout SECONDS]\n       vm-prompts --help | --version\n";
const help =
    \\Raises each macOS privacy prompt agents' VM checks meet, one at a time,
    \\for a person to answer in the VM's window (tools/README.md).
    \\
    \\
++ usage ++
    \\
    \\  --timeout SECONDS   how long to wait for each answer (default 120)
    \\  --help              this text
    \\  --version           the version
    \\
    \\Exits 0 when every one is granted, 1 listing those that aren't, and 2 on
    \\a usage error.
    \\
;

/// Each prompt raised, in order.
const Prompt = enum {
    desktop,
    documents,
    downloads,
    photos,
    media_library,

    fn name(p: Prompt) []const u8 {
        return switch (p) {
            .desktop => "Desktop",
            .documents => "Documents",
            .downloads => "Downloads",
            .photos => "Photos",
            .media_library => "Media library",
        };
    }

    /// What the prompt says.
    fn says(p: Prompt) []const u8 {
        return switch (p) {
            .desktop => "\"terrarium-helper\" would like to access files in your Desktop folder.",
            .documents => "\"terrarium-helper\" would like to access files in your Documents folder.",
            .downloads => "\"terrarium-helper\" would like to access files in your Downloads folder.",
            .photos => "Allow \"terrarium-helper\" to access your photo library?",
            .media_library => "Allow \"terrarium-helper\" to access your music, video activity, and media library in Apple Music?",
        };
    }

    /// The prompt's button that grants it.
    fn button(p: Prompt) []const u8 {
        return switch (p) {
            .photos => "Allow Full Access",
            else => "Allow",
        };
    }

    /// The folder whose listing raises it, from the home directory; null
    /// for one a framework raises.
    fn folder(p: Prompt) ?[]const u8 {
        return switch (p) {
            .desktop => "Desktop",
            .documents => "Documents",
            .downloads => "Downloads",
            .photos => "Pictures/Photos Library.photoslibrary",
            .media_library => null,
        };
    }
};

const Outcome = enum {
    granted,
    denied,
    /// Nothing there to ask about (no Photos library), so nothing granted:
    /// a layer made so would lack the grant.
    absent,
    /// The access failed other than by a denial.
    failed,
    /// No answer in time: the access is left waiting, as a blocked one
    /// can't be canceled, until it's answered or the process exits.
    unanswered,

    fn says(o: Outcome) []const u8 {
        return switch (o) {
            .granted => "granted",
            .denied => "denied (System Settings > Privacy & Security changes it)",
            .absent => "no library yet: open Photos once in the VM to make one, then run again",
            .failed => "couldn't ask: the access failed other than by a denial",
            .unanswered => "no answer in time; moving on (answering it later still counts: re-run to check)",
        };
    }
};

pub fn main(init: std.process.Init) !u8 {
    const io = init.io;
    const arena = init.arena.allocator();
    var out_buffer: [1024]u8 = undefined;
    var out = Io.File.stdout().writer(io, &out_buffer);
    var err_buffer: [1024]u8 = undefined;
    var err = Io.File.stderr().writer(io, &err_buffer);
    const stdout = &out.interface;
    const stderr = &err.interface;

    const args = try init.minimal.args.toSlice(arena);
    var timeout: u32 = 120;
    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        const arg = args[i];
        if (std.mem.eql(u8, arg, "--help")) {
            try stdout.writeAll(help);
            try stdout.flush();
            return 0;
        } else if (std.mem.eql(u8, arg, "--version")) {
            try stdout.writeAll("vm-prompts " ++ version ++ "\n");
            try stdout.flush();
            return 0;
        } else if (std.mem.eql(u8, arg, "--timeout") and i + 1 < args.len) {
            i += 1;
            timeout = std.fmt.parseInt(u32, args[i], 10) catch 0;
            if (timeout == 0) return usageError(stderr);
        } else return usageError(stderr);
    }
    if (builtin.os.tag != .macos) {
        try stderr.writeAll("vm-prompts: runs only on macOS\n");
        try stderr.flush();
        return 1;
    }
    const home = init.environ_map.get("HOME") orelse {
        try stderr.writeAll("vm-prompts: HOME isn't set\n");
        try stderr.flush();
        return 1;
    };

    var missing: std.ArrayList([]const u8) = .empty;
    for (std.enums.values(Prompt)) |prompt| switch (try raise(io, arena, stdout, home, prompt, timeout)) {
        .granted => {},
        .denied, .absent, .failed, .unanswered => try missing.append(arena, prompt.name()),
    };
    if (missing.items.len == 0) {
        try stdout.writeAll("Every prompt is granted.\n");
        try stdout.flush();
        // Exits at once, rather than return, which would wait on an
        // access still blocked.
        std.process.exit(0);
    }
    try stderr.writeAll("vm-prompts: not granted:");
    for (missing.items, 0..) |n, at| try stderr.print("{s} {s}", .{ if (at == 0) "" else ",", n });
    try stderr.writeAll("\n");
    try stderr.flush();
    std.process.exit(1);
}

fn usageError(stderr: *Io.Writer) !u8 {
    try stderr.writeAll(usage);
    try stderr.flush();
    return 2;
}

/// How long an answer may take before the prompt is taken to be up, so
/// asking a person to click is worth saying: a grant already made answers
/// at once.
const quick_ms = 3000;

/// Raises `prompt`, waiting up to `timeout` seconds for its answer, saying
/// on `stdout` what it's asking and what came of it.
fn raise(io: Io, arena: std.mem.Allocator, stdout: *Io.Writer, home: []const u8, prompt: Prompt, timeout: u32) !Outcome {
    const Event = union(enum) {
        access: Outcome,
        waited: Io.Cancelable!void,
    };
    // Room for every task's result, so none blocks putting it when nothing
    // awaits it any more; and the select outlives this call, as an access
    // unanswered is left running.
    const select = try arena.create(Io.Select(Event));
    select.* = .init(io, try arena.alloc(Event, 3));
    try stdout.print("{s}: asking...\n", .{prompt.name()});
    try stdout.flush();
    try select.concurrent(.access, access, .{ io, home, prompt });
    try select.concurrent(.waited, wait, .{ io, Io.Duration.fromMilliseconds(quick_ms) });
    var asked = false;
    while (true) {
        const outcome: Outcome = switch (try select.await()) {
            .access => |outcome| outcome,
            .waited => if (asked) .unanswered else {
                asked = true;
                try stdout.print("Raising the {s} prompt: in the VM's window, click {s} on\n  {s}\n", .{ prompt.name(), prompt.button(), prompt.says() });
                try stdout.flush();
                try select.concurrent(.waited, wait, .{ io, Io.Duration.fromSeconds(timeout) });
                continue;
            },
        };
        try stdout.print("{s}: {s}\n", .{ prompt.name(), outcome.says() });
        try stdout.flush();
        if (outcome != .unanswered) select.cancelDiscard();
        return outcome;
    }
}

fn wait(io: Io, duration: Io.Duration) Io.Cancelable!void {
    return io.sleep(duration, .awake);
}

/// The access that raises `prompt`, blocking until it's answered.
fn access(io: Io, home: []const u8, prompt: Prompt) Outcome {
    const sub = prompt.folder() orelse return mediaLibrary();
    var path_buffer: [std.fs.max_path_bytes]u8 = undefined;
    const path = std.fmt.bufPrint(&path_buffer, "{s}/{s}", .{ home, sub }) catch return .failed;
    // Listing a folder is what TCC asks about (opening it may not be).
    var dir = Io.Dir.openDirAbsolute(io, path, .{ .iterate = true }) catch |err| return switch (err) {
        error.PermissionDenied => .denied,
        error.FileNotFound => .absent,
        else => .failed,
    };
    defer dir.close(io);
    var entries = dir.iterate();
    _ = entries.next(io) catch |err| return switch (err) {
        error.PermissionDenied => .denied,
        else => .failed,
    };
    return .granted;
}

/// Opening the iTunesLibrary framework's library (`+[ITLibrary
/// libraryWithAPIVersion:error:]`), what raises the media library's
/// prompt, by the Objective-C runtime loaded at run time, as no SDK is
/// linked: nil is a denial.
fn mediaLibrary() Outcome {
    const now: std.c.RTLD = .{ .NOW = true };
    _ = std.c.dlopen("/System/Library/Frameworks/Foundation.framework/Foundation", now) orelse return .failed;
    _ = std.c.dlopen("/System/Library/Frameworks/iTunesLibrary.framework/iTunesLibrary", now) orelse return .failed;
    const objc = std.c.dlopen("/usr/lib/libobjc.A.dylib", now) orelse return .failed;
    const Id = ?*anyopaque;
    const getClass = symbol(*const fn ([*:0]const u8) callconv(.c) Id, objc, "objc_getClass") orelse return .failed;
    const selector = symbol(*const fn ([*:0]const u8) callconv(.c) Id, objc, "sel_registerName") orelse return .failed;
    const send = std.c.dlsym(objc, "objc_msgSend") orelse return .failed;
    const poolPush = symbol(*const fn () callconv(.c) Id, objc, "objc_autoreleasePoolPush") orelse return .failed;
    const poolPop = symbol(*const fn (Id) callconv(.c) void, objc, "objc_autoreleasePoolPop") orelse return .failed;
    const pool = poolPush();
    defer poolPop(pool);
    const stringWith: *const fn (Id, Id, [*:0]const u8) callconv(.c) Id = @ptrCast(@alignCast(send));
    const libraryWith: *const fn (Id, Id, Id, ?*Id) callconv(.c) Id = @ptrCast(@alignCast(send));
    const string = getClass("NSString") orelse return .failed;
    const library = getClass("ITLibrary") orelse return .failed;
    const api = stringWith(string, selector("stringWithUTF8String:"), "1.0") orelse return .failed;
    var err: Id = null;
    return if (libraryWith(library, selector("libraryWithAPIVersion:error:"), api, &err) != null) .granted else .denied;
}

/// `name`'s address in `library`, as a `T`.
fn symbol(comptime T: type, library: *anyopaque, name: [*:0]const u8) ?T {
    return @ptrCast(@alignCast(std.c.dlsym(library, name) orelse return null));
}
