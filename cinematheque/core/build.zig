const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const core = b.addModule("core", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    // Ferry, its core and Freight, which Cinematheque builds on.
    const ferry = b.dependency("ferry", .{ .target = target, .optimize = optimize });
    // Its version as whoever builds it gives it (the Apple app's build
    // phase, its MARKETING_VERSION), and what the checkout is, stamped by
    // Ferry's tool.
    const given = b.option([]const u8, "version", "The version to stamp the build with") orelse "unknown";
    const stamp = @import("ferry").stamp(b, ferry, b.addWriteFiles().add("version", given), b.root.joinString(b.allocator, "..") catch @panic("OOM"), target, optimize);
    core.addObject(stamp);
    core.addImport("ferry", ferry.module("ferry"));
    core.addImport("ferry_freight", ferry.module("ferry_freight"));
    core.linkSystemLibrary("sqlite3", .{});
    // On Linux, Avahi's compatibility library provides DNS-SD.
    if (target.result.os.tag == .linux) core.linkSystemLibrary("dns_sd", .{});

    // A static library with a C interface (include/cinematheque.h), for
    // apps in other languages; they link SQLite themselves, and the stamp
    // object installed beside it (`lib/stamp.o`).
    const capi = b.addLibrary(.{
        .name = "cinematheque",
        .linkage = .static,
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/capi.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
        }),
    });
    // The stamp beside it, not in it, an object of its own an app links
    // with it, so a commit, which changes it, recompiles nothing else.
    b.getInstallStep().dependOn(&b.addInstallFile(stamp.getEmittedBin(), "lib/stamp.o").step);
    // The header's own types, translated, so none is copied by hand.
    capi.root_module.addImport("cinematheque.h", b.addTranslateC(.{
        .root_source_file = b.path("include/cinematheque.h"),
        .target = target,
        .optimize = optimize,
    }).createModule());
    capi.root_module.addImport("ferry", ferry.module("ferry"));
    capi.root_module.addImport("ferry_freight", ferry.module("ferry_freight"));
    // Ferry's C interfaces, exported beside Cinematheque's.
    capi.root_module.addImport("ferry_c", ferry.module("ferry_c"));
    capi.root_module.addImport("ferry_freight_c", ferry.module("ferry_freight_c"));
    capi.bundle_compiler_rt = true;
    b.installArtifact(capi);
    b.installFile("include/cinematheque.h", "include/cinematheque.h");
    // Its Swift module (`import CCinematheque`), for Apple players.
    b.installFile("include/module.modulemap", "include/module.modulemap");

    const tests = b.addTest(.{ .root_module = core });
    const test_step = b.step("test", "Run the core's and its C interface's unit tests");
    test_step.dependOn(&b.addRunArtifact(tests).step);
    // The C interface's, on a module of their own that links what an app
    // would, as the library links nothing.
    const capi_tested = b.createModule(.{
        .root_source_file = b.path("src/capi.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    for (capi.root_module.import_table.keys(), capi.root_module.import_table.values()) |name, module| capi_tested.addImport(name, module);
    capi_tested.addObject(stamp);
    capi_tested.linkSystemLibrary("sqlite3", .{});
    if (target.result.os.tag == .linux) capi_tested.linkSystemLibrary("dns_sd", .{});
    const capi_tests = b.addTest(.{ .root_module = capi_tested });
    test_step.dependOn(&b.addRunArtifact(capi_tests).step);
}
