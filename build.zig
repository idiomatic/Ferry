const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const options = versionOptions(b);
    // The modules apps build on, linking nothing, as an app links SQLite and
    // DNS-SD itself (a static library for iOS can't find the system's).
    const ferry = core(b, options, target, optimize);
    b.modules.put(b.graph.arena, "ferry", ferry) catch @panic("OOM");
    const freight = freightModule(b, ferry, target, optimize);
    b.modules.put(b.graph.arena, "ferry_freight", freight) catch @panic("OOM");

    const capi = library(b, ferry, b.path("ferry/api/capi.zig"), b.path("include/ferry.h"), target, optimize);
    b.installArtifact(capi);
    b.installFile("include/ferry.h", "include/ferry.h");
    b.installFile("include/module.modulemap", "include/module.modulemap");
    const freight_capi = freightLibrary(b, ferry, freight, b.path("freight/capi.zig"), b.path("include/ferry_freight.h"), target, optimize);
    b.installArtifact(freight_capi);
    b.installFile("include/ferry_freight.h", "include/ferry_freight.h");
    // The C interfaces as modules too, for an app exporting them from a
    // library of its own beside its own interface, on one copy of Ferry
    // (its handles then passing between them).
    b.modules.put(b.graph.arena, "ferry_c", capi.root_module) catch @panic("OOM");
    b.modules.put(b.graph.arena, "ferry_freight_c", freight_capi.root_module) catch @panic("OOM");

    // Ferry's own tests, on modules of their own that link what it needs.
    const linked = core(b, options, target, optimize);
    link(linked, target);
    const capi_linked = library(b, linked, b.path("ferry/api/capi.zig"), b.path("include/ferry.h"), target, optimize);
    // The header, for the C interface's tests to check against.
    capi_linked.root_module.addAnonymousImport("ferry.h text", .{ .root_source_file = b.path("include/ferry.h") });
    const tests = b.addTest(.{ .root_module = linked });
    const capi_tests = b.addTest(.{ .root_module = capi_linked.root_module });
    const freight_linked = freightModule(b, linked, target, optimize);
    const freight_tests = b.addTest(.{ .root_module = freight_linked });
    const freight_capi_linked = freightLibrary(b, linked, freight_linked, b.path("freight/capi.zig"), b.path("include/ferry_freight.h"), target, optimize);
    freight_capi_linked.root_module.addAnonymousImport("ferry_freight.h text", .{ .root_source_file = b.path("include/ferry_freight.h") });
    const freight_capi_tests = b.addTest(.{ .root_module = freight_capi_linked.root_module });
    // Its failures say why through libferry's `ferry_error`.
    freight_capi_tests.root_module.linkLibrary(capi_linked);
    const test_step = b.step("test", "Run Ferry's, its C interface's, and Freight's unit tests");
    test_step.dependOn(&b.addRunArtifact(tests).step);
    test_step.dependOn(&b.addRunArtifact(capi_tests).step);
    test_step.dependOn(&b.addRunArtifact(freight_tests).step);
    test_step.dependOn(&b.addRunArtifact(freight_capi_tests).step);
}

/// The static library `libferry_freight.a`, Freight's C interface
/// (include/ferry_freight.h), beside `libferry.a`.
fn freightLibrary(
    b: *std.Build,
    ferry: *std.Build.Module,
    freight: *std.Build.Module,
    capi: std.Build.LazyPath,
    header: std.Build.LazyPath,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
) *std.Build.Step.Compile {
    const translate = b.addTranslateC(.{
        .root_source_file = header,
        .target = b.graph.host,
        .optimize = optimize,
    });
    translate.addIncludePath(header.dirname());
    const lib = b.addLibrary(.{
        .name = "ferry_freight",
        .linkage = .static,
        .root_module = b.createModule(.{
            .root_source_file = capi,
            .target = target,
            .optimize = optimize,
            .link_libc = true,
            .imports = &.{
                .{ .name = "ferry", .module = ferry },
                .{ .name = "ferry_freight", .module = freight },
                .{ .name = "ferry_freight.h", .module = translate.createModule() },
            },
        }),
    });
    lib.bundle_compiler_rt = true;
    return lib;
}

/// Freight, module `ferry_freight`, beside Ferry and on it.
fn freightModule(b: *std.Build, ferry: *std.Build.Module, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    return b.createModule(.{
        .root_source_file = b.path("freight/root.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .imports = &.{.{ .name = "ferry", .module = ferry }},
    });
}

/// What Ferry links, for Ferry's own tests: SQLite, and on Linux, Avahi's
/// compatibility library for DNS-SD.
fn link(m: *std.Build.Module, target: std.Build.ResolvedTarget) void {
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
        .root_source_file = b.path("ferry/root.zig"),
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
    return library(b, dependency.module("ferry"), dependency.path("ferry/api/capi.zig"), dependency.path("include/ferry.h"), target, optimize);
}

/// For an app's build.zig: `libferry_freight.a`, beside `addLibrary`'s.
pub fn addFreightLibrary(
    b: *std.Build,
    dependency: *std.Build.Dependency,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
) *std.Build.Step.Compile {
    return freightLibrary(b, dependency.module("ferry"), dependency.module("ferry_freight"), dependency.path("freight/capi.zig"), dependency.path("include/ferry_freight.h"), target, optimize);
}

/// The stamp object an app's build links for `ferry.build.of`, exporting
/// its version (`version_file`'s text, as its builder gives it) and what
/// `checkout` is (`git describe --tags`, `-dirty` if a tracked file but
/// CHANGELOG.md differs) as C strings (`ferry_stamp_version`,
/// `ferry_stamp_revision`), from the Zig source Ferry's stamp.zig prints, a
/// tool run on every build, as Zig caches configuring, so Git run as a build
/// configures would stamp a checkout as it once was. An object apart, for
/// `target`, so a commit, which changes it, recompiles it alone, not all
/// that reads it. `ferry` is the app's dependency on Ferry.
pub fn stamp(b: *std.Build, ferry: *std.Build.Dependency, version_file: std.Build.LazyPath, checkout: []const u8, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Step.Compile {
    const exe = b.addExecutable(.{ .name = "stamp", .root_module = b.createModule(.{
        .root_source_file = ferry.path("stamp.zig"),
        .target = b.graph.host,
    }) });
    const run = b.addRunArtifact(exe);
    run.addFileArg(version_file);
    run.addArg(checkout);
    run.has_side_effects = true;
    return b.addObject(.{ .name = "stamp", .root_module = b.createModule(.{
        .root_source_file = run.captureStdOut(.{ .basename = "stamp.zig" }),
        .target = target,
        .optimize = optimize,
    }) });
}
