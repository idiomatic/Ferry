//! Every part's build at once, each run as its own (`zig build` in its
//! directory, its cache its own), depending on none, so each stays a
//! package of its own: a part is a directory holding a build.zig, at the
//! top or one below.
//!
//!   zig build                    every part's build
//!   zig build test               every part's tests, and this file's and tools/'s
//!                                (release-check.sh's by tools/release-check-test.zig)
//!   zig build test-<part>        one part's (`test-cinematheque`)
//!   zig build check              formatting (this file's and tools/'s too), Ferry and Freight
//!                                naming no app, each part's imports going down its layers
//!                                (tools/layers.zig), each app's Help menu against its guide
//!                                (tools/help-topics.zig), tools/vm-prompts.zig compiled for
//!                                macOS on aarch64 and x86_64, and every part's own check
//!                                (its code compiled for every target, emitting nothing)
//!   zig build release            every part's build, ReleaseSafe, as releases are
//!   zig build vm-prompts         tools/vm-prompts.zig for a macOS VM (aarch64), into
//!                                zig-out/bin/vm-prompts (tools/README.md)
//!
//! `-Doptimize` passes on to each. With `-Dapple` (on a Mac), `test` also
//! runs each part's Swift packages' tests (`<part>/apple/Package.swift`, or
//! one directory down, `<part>/apple/FerryKit/Package.swift`)
//! and builds each Xcode project (`<part>/apple/*.xcodeproj`, its scheme
//! its name) in Debug for every platform its `SUPPORTED_PLATFORMS` names
//! (from `project.xcproj`, else `project.pbxproj`), each with
//! derived data of its own here, the Mac's app unregistered from Launch
//! Services after, as a stale registration confuses Bonjour.

const std = @import("std");
const Io = std.Io;

/// Where only Ferry's and Freight's code goes, naming no app.
const neutral = [_][]const u8{ "ferry", "freight" };
/// Names that mustn't appear there.
const apps = "cinematheque|phonotheque";

pub fn build(b: *std.Build) void {
    const optimize = b.option(std.builtin.OptimizeMode, "optimize", "Passed on to every part's build");
    const apple = b.option(bool, "apple", "Also test Swift packages and build Xcode projects (on a Mac)") orelse false;
    const parts = partsOf(b) catch |err| std.debug.panic("finding the parts: {t}", .{err});

    const test_step = b.step("test", "Run every part's tests, and this file's and tools/'s (the layers check's, the Help topics check's, the storefronts' README maker's, release-check.sh's)");
    const own = b.addTest(.{ .root_module = b.createModule(.{ .root_source_file = b.path("build.zig"), .target = b.graph.host }) });
    test_step.dependOn(&b.addRunArtifact(own).step);
    const layers_module = b.createModule(.{ .root_source_file = b.path("tools/layers.zig"), .target = b.graph.host });
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = layers_module })).step);
    const readme_module = b.createModule(.{ .root_source_file = b.path("tools/storefront-readme.zig"), .target = b.graph.host });
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = readme_module })).step);
    const help_module = b.createModule(.{ .root_source_file = b.path("tools/help-topics.zig"), .target = b.graph.host });
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = help_module })).step);
    // release-check.sh run on trees of its own; the script an input, so a
    // change to it runs the test again.
    const release_check = b.addRunArtifact(b.addExecutable(.{ .name = "release-check-test", .root_module = b.createModule(.{
        .root_source_file = b.path("tools/release-check-test.zig"),
        .target = b.graph.host,
    }) }));
    release_check.setName("test tools/release-check.sh");
    release_check.addFileArg(b.path("tools/release-check.sh"));
    _ = release_check.addOutputDirectoryArg("scratch");
    release_check.expectExitCode(0);
    test_step.dependOn(&release_check.step);
    const release = b.step("release", "Build every part ReleaseSafe, as releases are");
    for (parts) |part| {
        release.dependOn(&build_in(b, part, &.{"--release=safe"}, null).step);
        b.getInstallStep().dependOn(&build_in(b, part, &.{}, optimize).step);
        const tests = build_in(b, part, &.{"test"}, optimize);
        test_step.dependOn(&tests.step);
        const name = std.mem.replaceOwned(u8, b.allocator, part, "/", "-") catch @panic("OOM");
        b.step(b.fmt("test-{s}", .{name}), b.fmt("Run {s}'s tests", .{part})).dependOn(&tests.step);
    }

    const check = b.step("check", "Check formatting, that Ferry and Freight name no app, each part's layers, each app's Help topics against its guide, and every part's own check");
    for (parts) |part| check.dependOn(&build_in(b, part, &.{"check"}, optimize).step);
    var excluded: std.ArrayList(std.Build.LazyPath) = .empty;
    for (parts) |part| excluded.append(b.allocator, b.path(b.fmt("{s}/zig-out", .{part}))) catch @panic("OOM");
    const tops = topsOf(b, parts);
    var paths: std.ArrayList(std.Build.LazyPath) = .empty;
    paths.append(b.allocator, b.path("build.zig")) catch @panic("OOM");
    paths.append(b.allocator, b.path("tools")) catch @panic("OOM");
    for (tops) |top| paths.append(b.allocator, b.path(top)) catch @panic("OOM");
    check.dependOn(&b.addFmt(.{ .paths = paths.items, .exclude_paths = excluded.items, .check = true }).step);
    // grep finding none exits 1, the check's success; a match 0, and its
    // own failure 2, each the check's failure.
    const boundary = b.addSystemCommand(&.{ "sh", "-c", "grep -rniE '" ++ apps ++ "' \"$@\" --include='*.zig' --include='*.zon' --include='*.h' --include='*.modulemap' --include='*.swift'; [ $? -eq 1 ]", "boundary" });
    for (neutral) |dir| boundary.addDirectoryArg(b.path(dir));
    check.dependOn(&boundary.step);
    const layers = b.addRunArtifact(b.addExecutable(.{ .name = "layers", .root_module = layers_module }));
    layers.addDirectoryArg(b.path("."));
    layers.has_side_effects = true;
    layers.expectExitCode(0);
    check.dependOn(&layers.step);
    const help = b.addRunArtifact(b.addExecutable(.{ .name = "help-topics", .root_module = help_module }));
    help.addDirectoryArg(b.path("."));
    help.has_side_effects = true;
    help.expectExitCode(0);
    check.dependOn(&help.step);

    // The VM prompts' tool, for a macOS guest: a Mac's VMs are aarch64, so
    // it's built for that alone, and checked for x86_64 too.
    const vm_prompts = b.step("vm-prompts", "Build tools/vm-prompts.zig for a macOS VM (aarch64), into zig-out/bin");
    vm_prompts.dependOn(&b.addInstallArtifact(vmPrompts(b, .aarch64, optimize orelse .ReleaseSafe), .{}).step);
    for ([_]std.Target.Cpu.Arch{ .aarch64, .x86_64 }) |arch| {
        check.dependOn(&vmPrompts(b, arch, optimize orelse .Debug).step);
        // tools/apple-run.zig, which the apps' `run-mac` and `run-sim` build and run.
        check.dependOn(&b.addExecutable(.{ .name = "apple-run", .root_module = b.createModule(.{
            .root_source_file = b.path("tools/apple-run.zig"),
            .target = b.resolveTargetQuery(.{ .cpu_arch = arch, .os_tag = .macos }),
            .optimize = optimize orelse .Debug,
        }) }).step);
    }

    if (apple) appleSteps(b, topsOf(b, parts), test_step) catch |err| std.debug.panic("finding the Apple builds: {t}", .{err});
}

/// tools/vm-prompts.zig for macOS on `arch`; compiling it emits nothing
/// unless installed.
fn vmPrompts(b: *std.Build, arch: std.Target.Cpu.Arch, optimize: std.builtin.OptimizeMode) *std.Build.Step.Compile {
    return b.addExecutable(.{ .name = "vm-prompts", .root_module = b.createModule(.{
        .root_source_file = b.path("tools/vm-prompts.zig"),
        .target = b.resolveTargetQuery(.{ .cpu_arch = arch, .os_tag = .macos }),
        .optimize = optimize,
        .link_libc = true,
    }) });
}

/// Each top-level part's Swift package tested and Xcode projects built, for
/// `test`.
fn appleSteps(b: *std.Build, tops: []const []const u8, test_step: *std.Build.Step) !void {
    const io = b.graph.io;
    var root = try b.root.root_dir.handle.openDir(io, if (b.root.sub_path.len > 0) b.root.sub_path else ".", .{});
    defer root.close(io);
    for (tops) |top| {
        const dir_path = b.fmt("{s}/apple", .{top});
        var dir = root.openDir(io, dir_path, .{ .iterate = true }) catch continue;
        defer dir.close(io);
        if (has(io, dir, "Package.swift")) swiftTest(b, dir_path, test_step);
        var entries = dir.iterate();
        while (try entries.next(io)) |entry| {
            // A package a directory of its own (`apple/FerryKit`), as SwiftPM
            // names a package by its directory.
            if (entry.kind == .directory and !std.mem.endsWith(u8, entry.name, ".xcodeproj")) {
                var sub = dir.openDir(io, entry.name, .{}) catch continue;
                defer sub.close(io);
                if (has(io, sub, "Package.swift")) swiftTest(b, b.fmt("{s}/{s}", .{ dir_path, entry.name }), test_step);
                continue;
            }
            if (!std.mem.endsWith(u8, entry.name, ".xcodeproj")) continue;
            const scheme = entry.name[0 .. entry.name.len - ".xcodeproj".len];
            const project = b.fmt("{s}/{s}", .{ dir_path, entry.name });
            // Its platforms from the project's JSON form (`project.xcproj`),
            // else Xcode's own (`project.pbxproj`); a project with neither
            // (none Xcode opens) is skipped.
            const text = root.readFileAlloc(io, b.fmt("{s}/project.xcproj", .{project}), b.allocator, .limited(1 << 22)) catch |err| switch (err) {
                error.FileNotFound => root.readFileAlloc(io, b.fmt("{s}/project.pbxproj", .{project}), b.allocator, .limited(1 << 24)) catch |e| switch (e) {
                    error.FileNotFound => continue,
                    else => return e,
                },
                else => return err,
            };
            for (platforms) |platform| {
                if (!supports(text, platform.sdk)) continue;
                const derived = b.fmt(".zig-cache/xcode/{s}-{s}", .{ scheme, platform.name });
                const xcode = b.addSystemCommand(&.{ "xcodebuild", "-quiet", "-project", project, "-scheme", scheme, "-configuration", "Debug", "-destination", b.fmt("generic/platform={s}", .{platform.name}), "-derivedDataPath", derived, "build", "CODE_SIGNING_ALLOWED=NO" });
                xcode.setCwd(b.path("."));
                xcode.setName(b.fmt("xcodebuild {s} for {s}", .{ scheme, platform.name }));
                xcode.has_side_effects = true;
                xcode.expectExitCode(0);
                if (std.mem.eql(u8, platform.name, "macOS")) {
                    // Best effort: one not registered (unregistered last time) fails.
                    const unregister = b.addSystemCommand(&.{ "sh", "-c", "\"$0\" -u \"$1\" || true", lsregister, b.fmt("{s}/Build/Products/Debug/{s}.app", .{ derived, scheme }) });
                    unregister.setCwd(b.path("."));
                    unregister.setName(b.fmt("unregister {s}'s Mac app", .{scheme}));
                    unregister.has_side_effects = true;
                    unregister.step.dependOn(&xcode.step);
                    test_step.dependOn(&unregister.step);
                } else test_step.dependOn(&xcode.step);
            }
        }
    }
}

/// `swift test` in the package at `dir_path`, for `test`.
fn swiftTest(b: *std.Build, dir_path: []const u8, test_step: *std.Build.Step) void {
    const swift = b.addSystemCommand(&.{ "swift", "test" });
    swift.setCwd(b.path(dir_path));
    swift.setName(b.fmt("swift test in {s}", .{dir_path}));
    swift.has_side_effects = true;
    swift.expectExitCode(0);
    test_step.dependOn(&swift.step);
}

/// The platforms an Xcode project's `SUPPORTED_PLATFORMS` may name, by
/// their devices' SDK, and as `-destination` names them.
const platforms = [_]struct { sdk: []const u8, name: []const u8 }{
    .{ .sdk = "macosx", .name = "macOS" },
    .{ .sdk = "appletvos", .name = "tvOS" },
    .{ .sdk = "iphoneos", .name = "iOS" },
};

/// Whether any `SUPPORTED_PLATFORMS` in a project's text, in its JSON form
/// (`"SUPPORTED_PLATFORMS": "macosx iphoneos"`) or Xcode's own
/// (`SUPPORTED_PLATFORMS = "macosx iphoneos";`, or a word unquoted), names
/// `sdk`.
fn supports(text: []const u8, sdk: []const u8) bool {
    const key = "SUPPORTED_PLATFORMS";
    var at: usize = 0;
    while (std.mem.indexOfPos(u8, text, at, key)) |found| {
        at = found + key.len;
        var rest = std.mem.trimStart(u8, text[at..], "\" \t");
        if (rest.len == 0 or (rest[0] != ':' and rest[0] != '=')) continue;
        rest = std.mem.trimStart(u8, rest[1..], " \t");
        const value = if (std.mem.startsWith(u8, rest, "\""))
            rest[1 .. 1 + (std.mem.indexOfScalar(u8, rest[1..], '"') orelse continue)]
        else
            rest[0 .. std.mem.indexOfAny(u8, rest, ";,\n") orelse rest.len];
        var names = std.mem.tokenizeAny(u8, value, " \t");
        while (names.next()) |name| if (std.mem.eql(u8, name, sdk)) return true;
    }
    return false;
}

test supports {
    const json = "\"SDKROOT\": \"iphoneos\",\n\"SUPPORTED_PLATFORMS\": \"macosx appletvsimulator\",";
    try std.testing.expect(supports(json, "macosx"));
    try std.testing.expect(!supports(json, "appletvos"));
    try std.testing.expect(!supports(json, "iphoneos"));
    const pbx = "SDKROOT = iphoneos;\nSUPPORTED_PLATFORMS = \"iphoneos iphonesimulator\";\nSUPPORTED_PLATFORMS = appletvos;";
    try std.testing.expect(supports(pbx, "iphoneos"));
    try std.testing.expect(supports(pbx, "appletvos"));
    try std.testing.expect(!supports(pbx, "macosx"));
}

const lsregister = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister";

/// `zig build` with `args` in `part`, every time, as its own build knows
/// what's changed.
fn build_in(b: *std.Build, part: []const u8, args: []const []const u8, optimize: ?std.builtin.OptimizeMode) *std.Build.Step.Run {
    const name = b.fmt("zig build {s} in {s}", .{ if (args.len > 0) args[0] else "install", part });
    const run = b.addSystemCommand(&.{ "sh", "-c", report, name, b.graph.zig_exe, "build" });
    run.addArgs(args);
    if (optimize) |o| run.addArg(b.fmt("-Doptimize={t}", .{o}));
    run.setCwd(b.path(part));
    run.setName(name);
    run.has_side_effects = true;
    // Its output captured, shown if it fails, so the parts' builds run at
    // once (a step inheriting the terminal runs alone).
    run.expectExitCode(0);
    return run;
}

/// Runs its arguments, their standard output shown as their errors are
/// (the build runner shows only a step's errors), then, if they fail, says
/// how, as their last line: the status they exited with (past 128, a
/// signal's). So a part whose build fails other than by a test, which names
/// itself (killed, or its cache failing), still says why. Its `$0` names
/// the step.
const report =
    \\"$@" >&2; s=$?; [ "$s" -eq 0 ] || echo "$0: exited with status $s" >&2; exit "$s"
;

/// The directories holding a build.zig, at the top (not hidden) or one
/// below, in order.
fn partsOf(b: *std.Build) ![]const []const u8 {
    const io = b.graph.io;
    var parts: std.ArrayList([]const u8) = .empty;
    var root = try b.root.root_dir.handle.openDir(io, if (b.root.sub_path.len > 0) b.root.sub_path else ".", .{ .iterate = true });
    defer root.close(io);
    var tops = root.iterate();
    while (try tops.next(io)) |top| {
        if (top.kind != .directory or top.name[0] == '.') continue;
        if (has(io, root, b.fmt("{s}/build.zig", .{top.name}))) {
            try parts.append(b.allocator, b.dupe(top.name));
            continue;
        }
        var dir = try root.openDir(io, top.name, .{ .iterate = true });
        defer dir.close(io);
        var subs = dir.iterate();
        while (try subs.next(io)) |sub| {
            if (sub.kind != .directory or sub.name[0] == '.') continue;
            const part = b.fmt("{s}/{s}", .{ top.name, sub.name });
            if (has(io, root, b.fmt("{s}/build.zig", .{part}))) try parts.append(b.allocator, part);
        }
    }
    std.mem.sort([]const u8, parts.items, {}, less);
    // A directory's listing isn't a file the cache can track, so configuring
    // runs again each time, finding a part added or gone.
    b.graph.poisonCache();
    return parts.items;
}

/// The top-level directories the parts are in, once each.
fn topsOf(b: *std.Build, parts: []const []const u8) []const []const u8 {
    var tops: std.ArrayList([]const u8) = .empty;
    for (parts) |part| {
        const top = part[0 .. std.mem.indexOfScalar(u8, part, '/') orelse part.len];
        if (tops.items.len == 0 or !std.mem.eql(u8, tops.items[tops.items.len - 1], top)) tops.append(b.allocator, top) catch @panic("OOM");
    }
    return tops.items;
}

fn has(io: Io, dir: Io.Dir, path: []const u8) bool {
    dir.access(io, path, .{}) catch return false;
    return true;
}

fn less(_: void, a: []const u8, c: []const u8) bool {
    return std.mem.lessThan(u8, a, c);
}
