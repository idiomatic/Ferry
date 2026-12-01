const std = @import("std");
const ferry_build = @import("ferry");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const ferry_dep = b.dependency("ferry", .{ .target = target, .optimize = optimize });
    const ferry = ferry_dep.module("ferry");
    // The module apps build on, linking nothing, as an app links SQLite and
    // DNS-SD itself (a static library for iOS can't find the system's).
    const freight = module(b, ferry, target, optimize);
    b.modules.put(b.graph.arena, "freight", freight) catch @panic("OOM");

    const ferry_include = ferry_dep.path("include");
    const capi = library(b, ferry, ferry_include, freight, b.path("src/capi.zig"), b.path("include/freight.h"), target, optimize);
    b.installArtifact(capi);
    b.installFile("include/freight.h", "include/freight.h");
    b.installFile("include/module.modulemap", "include/module.modulemap");
    // The C interface as a module too, for an app exporting it from a
    // library of its own beside Ferry's, on one copy of each.
    b.modules.put(b.graph.arena, "freight_c", capi.root_module) catch @panic("OOM");

    // Freight's own tests, linking what Ferry needs.
    const linked = module(b, ferry, target, optimize);
    ferry_build.link(linked, target);
    // Only the tests whose names hold one of these (`-Dtest-filter=fuzz:`,
    // the fuzz targets, as `--fuzz` runs them).
    const filters = b.option([]const []const u8, "test-filter", "Run only the tests whose names hold this") orelse &.{};
    const tests = b.addTest(.{ .root_module = linked, .filters = filters });
    const capi_linked = library(b, ferry, ferry_include, linked, b.path("src/capi.zig"), b.path("include/freight.h"), target, optimize);
    // The header, for the C interface's tests to check against.
    capi_linked.root_module.addAnonymousImport("freight.h text", .{ .root_source_file = b.path("include/freight.h") });
    const capi_tests = b.addTest(.{ .root_module = capi_linked.root_module, .filters = filters });
    // Its failures say why through libferry's `ferry_error`.
    capi_tests.root_module.linkLibrary(ferry_build.addLibrary(b, ferry_dep, target, optimize));
    ferry_build.link(capi_tests.root_module, target);
    const test_step = b.step("test", "Run Freight's and its C interface's unit tests");
    test_step.dependOn(&b.addRunArtifact(tests).step);
    test_step.dependOn(&b.addRunArtifact(capi_tests).step);

    // Every target's compile, as Ferry's `check`, emitting nothing.
    const check = b.step("check", "Compile Freight and its C interface, with their tests, for every target Ferry's `check` names, emitting nothing");
    for (ferry_build.checked) |query| {
        const t = b.resolveTargetQuery(query);
        const dep = b.dependency("ferry", .{ .target = t, .optimize = optimize });
        const f = dep.module("ferry");
        const m = module(b, f, t, optimize);
        check.dependOn(&b.addTest(.{ .root_module = m }).step);
        const c = library(b, f, dep.path("include"), m, b.path("src/capi.zig"), b.path("include/freight.h"), t, optimize);
        c.root_module.addAnonymousImport("freight.h text", .{ .root_source_file = b.path("include/freight.h") });
        check.dependOn(&b.addTest(.{ .root_module = c.root_module }).step);
    }
}

/// Freight, module `freight`, on Ferry.
fn module(b: *std.Build, ferry: *std.Build.Module, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    return b.createModule(.{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .imports = &.{.{ .name = "ferry", .module = ferry }},
    });
}

/// The static library `libfreight.a`, Freight's C interface
/// (include/freight.h), beside Ferry's `libferry.a`, which frees its
/// results and tells its errors.
fn library(
    b: *std.Build,
    ferry: *std.Build.Module,
    ferry_include: std.Build.LazyPath,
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
    // Its header includes Ferry's.
    translate.addIncludePath(ferry_include);
    const lib = b.addLibrary(.{
        .name = "freight",
        .linkage = .static,
        .root_module = b.createModule(.{
            .root_source_file = capi,
            .target = target,
            .optimize = optimize,
            .link_libc = true,
            .imports = &.{
                .{ .name = "ferry", .module = ferry },
                .{ .name = "freight", .module = freight },
                .{ .name = "freight.h", .module = translate.createModule() },
            },
        }),
    });
    lib.bundle_compiler_rt = true;
    return lib;
}

/// For an app's build.zig, reached as `@import("freight")`:
/// `libfreight.a`, given the dependency
/// `b.dependency("freight", .{ .target, .optimize })`, beside Ferry's
/// `addLibrary`.
pub fn addLibrary(
    b: *std.Build,
    dependency: *std.Build.Dependency,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
) *std.Build.Step.Compile {
    const ferry = dependency.builder.dependency("ferry", .{ .target = target, .optimize = optimize });
    return library(b, ferry.module("ferry"), ferry.path("include"), dependency.module("freight"), dependency.path("src/capi.zig"), dependency.path("include/freight.h"), target, optimize);
}
