const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const options = versionOptions(b);
    // The modules apps build on, linking nothing, as an app links SQLite and
    // DNS-SD itself (a static library for iOS can't find the system's).
    const ferry = core(b, options, target, optimize);
    b.modules.put(b.graph.arena, "ferry", ferry) catch @panic("OOM");

    const capi = library(b, ferry, b.path("src/api/capi.zig"), b.path("include/ferry.h"), target, optimize);
    b.installArtifact(capi);
    b.installFile("include/ferry.h", "include/ferry.h");
    b.installFile("include/module.modulemap", "include/module.modulemap");
    // The C interface as a module too, for an app exporting it from a
    // library of its own beside its own interface, on one copy of Ferry
    // (its handles then passing between them).
    b.modules.put(b.graph.arena, "ferry_c", capi.root_module) catch @panic("OOM");

    // Ferry's own tests, on modules of their own that link what it needs.
    const linked = core(b, options, target, optimize);
    link(linked, target);
    const capi_linked = library(b, linked, b.path("src/api/capi.zig"), b.path("include/ferry.h"), target, optimize);
    // The header, for the C interface's tests to check against.
    capi_linked.root_module.addAnonymousImport("ferry.h text", .{ .root_source_file = b.path("include/ferry.h") });
    // Only the tests whose names hold one of these (`-Dtest-filter=fuzz:`,
    // the fuzz targets, as `--fuzz` runs them).
    const filters = b.option([]const []const u8, "test-filter", "Run only the tests whose names hold this") orelse &.{};
    const tests = b.addTest(.{ .root_module = linked, .filters = filters });
    const capi_tests = b.addTest(.{ .root_module = capi_linked.root_module, .filters = filters });
    const test_step = b.step("test", "Run Ferry's and its C interface's unit tests");
    test_step.dependOn(&b.addRunArtifact(tests).step);
    test_step.dependOn(&b.addRunArtifact(capi_tests).step);

    // Every target's compile, emitting nothing, so linking nothing.
    const check = b.step("check", "Compile Ferry and its C interface, with their tests, for every target it supports, emitting nothing");
    for (checked) |query| {
        const t = b.resolveTargetQuery(query);
        check.dependOn(&b.addTest(.{ .root_module = core(b, options, t, optimize) }).step);
        const c = library(b, core(b, options, t, optimize), b.path("src/api/capi.zig"), b.path("include/ferry.h"), t, optimize);
        c.root_module.addAnonymousImport("ferry.h text", .{ .root_source_file = b.path("include/ferry.h") });
        check.dependOn(&b.addTest(.{ .root_module = c.root_module }).step);
    }
}

/// The targets a part's `check` compiles for, every one Ferry and the apps
/// on it build for: macOS's and Linux's (glibc and musl) on aarch64 and
/// x86_64, and iOS's, tvOS's, and their simulators' on aarch64 (x86_64's
/// simulators differing from x86_64 macOS in nothing the code names).
pub const checked = [_]std.Target.Query{
    .{ .cpu_arch = .aarch64, .os_tag = .macos },
    .{ .cpu_arch = .x86_64, .os_tag = .macos },
    .{ .cpu_arch = .aarch64, .os_tag = .linux, .abi = .gnu },
    .{ .cpu_arch = .x86_64, .os_tag = .linux, .abi = .gnu },
    .{ .cpu_arch = .aarch64, .os_tag = .linux, .abi = .musl },
    .{ .cpu_arch = .x86_64, .os_tag = .linux, .abi = .musl },
    .{ .cpu_arch = .aarch64, .os_tag = .ios },
    .{ .cpu_arch = .aarch64, .os_tag = .ios, .abi = .simulator },
    .{ .cpu_arch = .aarch64, .os_tag = .tvos },
    .{ .cpu_arch = .aarch64, .os_tag = .tvos, .abi = .simulator },
};

/// What Ferry links, for Ferry's own tests and a dependent's: SQLite, and on
/// Linux, Avahi's compatibility library for DNS-SD.
pub fn link(m: *std.Build.Module, target: std.Build.ResolvedTarget) void {
    m.linkSystemLibrary("sqlite3", .{});
    if (target.result.os.tag == .linux) m.linkSystemLibrary("dns_sd", .{});
}

/// The version to stamp Ferry with, as whoever builds it gives it (an
/// app's build phase, its MARKETING_VERSION), as Ferry knows nothing of
/// theirs.
fn versionOptions(b: *std.Build) *std.Build.Step.Options {
    const options = b.addOptions();
    options.addOption([]const u8, "version", b.option([]const u8, "version", "The version to stamp the build with") orelse "unknown");
    return options;
}

/// Ferry, module `ferry`, stamped with `options`' version.
fn core(b: *std.Build, options: *std.Build.Step.Options, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    const ferry = b.createModule(.{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    ferry.addOptions("build_options", options);
    return ferry;
}

/// The static library `libferry.a`, the C interface (include/ferry.h), one
/// for every app, each giving its own as it opens (`FerryApp`).
fn library(
    b: *std.Build,
    ferry: *std.Build.Module,
    capi: std.Build.LazyPath,
    header: std.Build.LazyPath,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
) *std.Build.Step.Compile {
    // The header translated, so the C interface takes its types from it and a
    // mismatch fails to compile; for the build's own machine, as the types are
    // the same on every 64-bit target Ferry builds for.
    const translated = b.addTranslateC(.{
        .root_source_file = header,
        .target = b.graph.host,
        .optimize = optimize,
    }).createModule();
    const lib = b.addLibrary(.{
        .name = "ferry",
        .linkage = .static,
        .root_module = b.createModule(.{
            .root_source_file = capi,
            .target = target,
            .optimize = optimize,
            .link_libc = true,
            .imports = &.{
                .{ .name = "ferry", .module = ferry },
                .{ .name = "ferry.h", .module = translated },
            },
        }),
    });
    lib.bundle_compiler_rt = true;
    return lib;
}

/// For an app's build.zig, reached as `@import("ferry")`: `libferry.a`, given
/// the dependency `b.dependency("ferry", .{ .target, .optimize })`.
pub fn addLibrary(
    b: *std.Build,
    dependency: *std.Build.Dependency,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
) *std.Build.Step.Compile {
    return library(b, dependency.module("ferry"), dependency.path("src/api/capi.zig"), dependency.path("include/ferry.h"), target, optimize);
}

/// The stamp object an app's build links for `ferry.build.of`, exporting
/// its version (`version_file`'s text, as its builder gives it) and what
/// `checkout` is (`git describe --tags` of its newest tag beginning
/// `tag_prefix`, as `hal-v`, `-dirty` if a tracked file but a
/// CHANGELOG.md differs) as C strings (`ferry_stamp_version`,
/// `ferry_stamp_revision`), from the Zig source Ferry's tools/stamp.zig prints, a
/// tool run on every build, as Zig caches configuring, so Git run as a build
/// configures would stamp a checkout as it once was. An object apart, for
/// `target`, so a commit, which changes it, recompiles it alone, not all
/// that reads it. `ferry` is the app's dependency on Ferry.
pub fn stamp(b: *std.Build, ferry: *std.Build.Dependency, version_file: std.Build.LazyPath, checkout: []const u8, tag_prefix: []const u8, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Step.Compile {
    const exe = b.addExecutable(.{ .name = "stamp", .root_module = b.createModule(.{
        .root_source_file = ferry.path("tools/stamp.zig"),
        .target = b.graph.host,
    }) });
    const run = b.addRunArtifact(exe);
    run.addFileArg(version_file);
    run.addArg(checkout);
    run.addArg(tag_prefix);
    run.has_side_effects = true;
    return b.addObject(.{ .name = "stamp", .root_module = b.createModule(.{
        .root_source_file = run.captureStdOut(.{ .basename = "stamp.zig" }),
        .target = target,
        .optimize = optimize,
    }) });
}
