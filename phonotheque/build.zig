//! Phonotheque, one package: its core, a Zig library (core/), and its
//! command-line app (cli/), on Ferry and Freight.
//!
//!   zig build          the command-line app
//!   zig build run      the command-line app, run (`-- ARGS`)
//!   zig build run-mac  the Mac app, built (Debug) and run here (`-- ARGS`;
//!                      `-Ddata=DIR`, its data directory)
//!   zig build run-sim  the Apple app built for a simulator and run there
//!                      (`-Dsim=NAME`, default "Mockup iPhone 17"; `-- ARGS`;
//!                      `-Ddata=DIR`)
//!   zig build test     the core's, its C interface's, and the app's tests
//!                      (`-Dtest-filter=TEXT`, those named with it; with
//!                      `--fuzz`, to fuzz one target)
//!   zig build core     the core's library (libphonotheque.a), its header
//!                      and module map
//!   zig build xcode    the Apple app's core, as its build phase asks: the
//!                      core's library for each architecture of a platform,
//!                      one object exporting only the C interfaces (so the
//!                      compiler runtime Zig bundles stays private), the
//!                      architectures combined (`lib/libphonotheque.a`)

const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const ferry = b.dependency("ferry", .{ .target = target, .optimize = optimize });
    const freight = b.dependency("freight", .{ .target = target, .optimize = optimize });

    // Its version, as the Apple app's build phase gives it (its
    // MARKETING_VERSION), else build.zig.zon's as released.
    const version = b.addWriteFiles().add("version", b.option([]const u8, "version", "The version to stamp the build with") orelse released);
    const stamp = @import("ferry").stamp(b, ferry, version, b.root.joinString(b.allocator, ".") catch @panic("OOM"), "phonotheque-v", target, optimize);

    const core = b.addModule("core", .{
        .root_source_file = b.path("core/src/root.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    core.addObject(stamp);
    core.addImport("ferry", ferry.module("ferry"));
    core.addImport("freight", freight.module("freight"));
    core.linkSystemLibrary("sqlite3", .{});
    // On Linux, Avahi's compatibility library provides DNS-SD.
    if (target.result.os.tag == .linux) core.linkSystemLibrary("dns_sd", .{});

    // The core's static library with its C interface, Ferry's and
    // Freight's exported beside it, for the Apple app; it links SQLite
    // itself. Installed with its header and module map.
    const capi = coreLibrary(b, ferry, freight, version, target, optimize);
    const core_step = b.step("core", "Build the core's library, its header, and its module map");
    core_step.dependOn(&b.addInstallArtifact(capi, .{}).step);
    core_step.dependOn(&b.addInstallFile(b.path("core/include/phonotheque.h"), "include/phonotheque.h").step);
    core_step.dependOn(&b.addInstallFile(b.path("core/include/module.modulemap"), "include/module.modulemap").step);

    const cli = b.createModule(.{
        .root_source_file = b.path("cli/src/main.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "core", .module = core }},
    });
    const exe = b.addExecutable(.{ .name = "phonotheque", .root_module = cli });
    b.installArtifact(exe);
    const run = b.addRunArtifact(exe);
    run.addPassthruArgs();
    b.step("run", "Run the command-line app").dependOn(&run.step);

    const test_step = b.step("test", "Run the core's, its C interface's, and the command-line app's tests");
    // Only the tests named with this, as to fuzz one target (SECURITY.md).
    const filters: []const []const u8 = if (b.option([]const u8, "test-filter", "Run only the tests whose names hold this")) |f| b.dupeStrings(&.{f}) else &.{};
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = core, .filters = filters })).step);
    // The C interface's, on a module of their own that links what an app
    // would (its stamp, SQLite), as Cinematheque's.
    const capi_tested = b.createModule(.{
        .root_source_file = b.path("core/src/capi.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    for (capi.root_module.import_table.keys(), capi.root_module.import_table.values()) |name, module| capi_tested.addImport(name, module);
    capi_tested.addObject(stamp);
    capi_tested.linkSystemLibrary("sqlite3", .{});
    if (target.result.os.tag == .linux) capi_tested.linkSystemLibrary("dns_sd", .{});
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = capi_tested, .filters = filters })).step);
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = cli, .filters = filters })).step);

    xcode(b, version, optimize);
    appleRun(b);
    checkStep(b, optimize);
}

/// The `check` step: Version.xcconfig's MARKETING_VERSION, Xcode's copy of
/// the version, held to build.zig.zon's; and for every target Ferry's
/// `check` names, the core, its C interface, and the command-line app
/// compiled, with their tests, emitting nothing, so linking nothing (no
/// SQLite, DNS-SD, or stamp), as Cinematheque's.
fn checkStep(b: *std.Build, optimize: std.builtin.OptimizeMode) void {
    const step = b.step("check", "Check apple/Version.xcconfig against build.zig.zon, and compile everything for every target Ferry's `check` names, emitting nothing");
    const xcconfig = b.addSystemCommand(&.{
        "sh",       "-c",
        \\v=$(sed -n 's/^[[:space:]]*MARKETING_VERSION[[:space:]]*=[[:space:]]*\([^[:space:]]*\).*/\1/p' "$1")
        \\[ "$v" = "$2" ] || { echo "apple/Version.xcconfig's MARKETING_VERSION is '$v', not build.zig.zon's version as released, $2" >&2; exit 1; }
        ,
        "xcconfig",
    });
    xcconfig.addFileArg(b.path("apple/Version.xcconfig"));
    xcconfig.addArg(released);
    xcconfig.setName("check apple/Version.xcconfig's version");
    xcconfig.expectExitCode(0);
    step.dependOn(&xcconfig.step);
    for (@import("ferry").checked) |query| {
        const target = b.resolveTargetQuery(query);
        const ferry = b.dependency("ferry", .{ .target = target, .optimize = optimize });
        const freight = b.dependency("freight", .{ .target = target, .optimize = optimize });
        const core = b.createModule(.{
            .root_source_file = b.path("core/src/root.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
            .imports = &.{
                .{ .name = "ferry", .module = ferry.module("ferry") },
                .{ .name = "freight", .module = freight.module("freight") },
            },
        });
        step.dependOn(&b.addTest(.{ .root_module = core }).step);
        const capi = b.createModule(.{
            .root_source_file = b.path("core/src/capi.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
            .imports = &.{
                .{ .name = "ferry", .module = ferry.module("ferry") },
                .{ .name = "freight", .module = freight.module("freight") },
                .{ .name = "ferry_c", .module = ferry.module("ferry_c") },
                .{ .name = "freight_c", .module = freight.module("freight_c") },
            },
        });
        capi.addImport("phonotheque.h", b.addTranslateC(.{
            .root_source_file = b.path("core/include/phonotheque.h"),
            .target = b.resolveTargetQuery(headerTarget(query)),
            .optimize = optimize,
        }).createModule());
        step.dependOn(&b.addTest(.{ .root_module = capi }).step);
        const cli = b.createModule(.{
            .root_source_file = b.path("cli/src/main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "core", .module = core }},
        });
        step.dependOn(&b.addTest(.{ .root_module = cli }).step);
        step.dependOn(&b.addExecutable(.{ .name = "phonotheque", .root_module = cli }).step);
    }
}

/// The target `check` translates the header for, given the one it compiles
/// for: iOS's and tvOS's (and their simulators') as macOS's on the same
/// architecture, whose libc headers Zig ships, as it doesn't theirs: off a
/// Mac, with no SDK to find, Zig's translate-c reads the host's own
/// (`/usr/include`, glibc's) instead, failing on x86_64 Linux. The header's
/// types (`int64_t`, `size_t`, `bool`) are Darwin's alike on all of them.
fn headerTarget(query: std.Target.Query) std.Target.Query {
    return switch (query.os_tag.?) {
        .ios, .tvos => .{ .cpu_arch = query.cpu_arch, .os_tag = .macos },
        else => query,
    };
}

/// `libphonotheque.a` for `target`: Phonotheque's C interface, Ferry's and
/// Freight's beside it on one copy of each, and its stamp; it links SQLite
/// itself.
fn coreLibrary(b: *std.Build, ferry: *std.Build.Dependency, freight: *std.Build.Dependency, version: std.Build.LazyPath, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Step.Compile {
    const capi = b.addLibrary(.{
        .name = "phonotheque",
        .linkage = .static,
        .root_module = b.createModule(.{
            .root_source_file = b.path("core/src/capi.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
        }),
    });
    capi.root_module.addImport("phonotheque.h", b.addTranslateC(.{
        .root_source_file = b.path("core/include/phonotheque.h"),
        .target = target,
        .optimize = optimize,
    }).createModule());
    capi.root_module.addImport("ferry", ferry.module("ferry"));
    capi.root_module.addImport("freight", freight.module("freight"));
    capi.root_module.addImport("ferry_c", ferry.module("ferry_c"));
    capi.root_module.addImport("freight_c", freight.module("freight_c"));
    capi.root_module.addObject(@import("ferry").stamp(b, ferry, version, b.root.joinString(b.allocator, ".") catch @panic("OOM"), "phonotheque-v", target, optimize));
    capi.bundle_compiler_rt = true;
    return capi;
}

/// An Apple platform as Xcode names it (`PLATFORM_NAME`).
const Platform = enum {
    macosx,
    appletvos,
    appletvsimulator,
    iphoneos,
    iphonesimulator,

    /// Zig's OS, and its ABI's suffix.
    fn os(p: Platform) []const u8 {
        return switch (p) {
            .macosx => "macos",
            .appletvos, .appletvsimulator => "tvos",
            .iphoneos, .iphonesimulator => "ios",
        };
    }

    fn simulator(p: Platform) bool {
        return switch (p) {
            .appletvsimulator, .iphonesimulator => true,
            .macosx, .appletvos, .iphoneos => false,
        };
    }

    /// As `ld -platform_version` names it.
    fn linker(p: Platform) []const u8 {
        return switch (p) {
            .macosx => "macos",
            .appletvos => "tvos",
            .appletvsimulator => "tvos-simulator",
            .iphoneos => "ios",
            .iphonesimulator => "ios-simulator",
        };
    }
};

/// An architecture as Xcode names it (`ARCHS`).
const Arch = enum {
    arm64,
    x86_64,

    fn zig(a: Arch) []const u8 {
        return switch (a) {
            .arm64 => "aarch64",
            .x86_64 => "x86_64",
        };
    }
};

/// The `xcode` step, from the options Xcode's build phase gives: its
/// platform, architectures, and deployment targets (and `--sysroot`, the
/// SDK), each architecture's library built at once.
fn xcode(b: *std.Build, version: std.Build.LazyPath, optimize: std.builtin.OptimizeMode) void {
    const step = b.step("xcode", "Build the Apple app's core, as their build phase asks (-Dplatform, -Darchs, the deployment targets)");
    const given_platform = b.option(Platform, "platform", "Xcode's PLATFORM_NAME, for `xcode`");
    const archs = b.option([]const u8, "archs", "Xcode's ARCHS, for `xcode`") orelse "arm64";
    // Each platform's, as Xcode gives only the one it's building for.
    const macos = b.option([]const u8, "macos", "MACOSX_DEPLOYMENT_TARGET, for `xcode`");
    const tvos = b.option([]const u8, "tvos", "TVOS_DEPLOYMENT_TARGET, for `xcode`");
    const ios = b.option([]const u8, "ios", "IPHONEOS_DEPLOYMENT_TARGET, for `xcode`");
    const platform = given_platform orelse {
        step.dependOn(&b.addFail("xcode: -Dplatform is Xcode's to give").step);
        return;
    };
    const deployment = switch (platform) {
        .macosx => macos,
        .appletvos, .appletvsimulator => tvos,
        .iphoneos, .iphonesimulator => ios,
    } orelse {
        step.dependOn(&b.addFail("xcode: the platform's deployment target is Xcode's to give").step);
        return;
    };

    if (std.mem.trim(u8, archs, " ").len == 0) {
        step.dependOn(&b.addFail("xcode: -Darchs names no architecture").step);
        return;
    }
    const lipo = b.addSystemCommand(&.{ "xcrun", "lipo", "-create" });
    var names = std.mem.tokenizeScalar(u8, archs, ' ');
    while (names.next()) |name| {
        const arch = std.meta.stringToEnum(Arch, name) orelse {
            step.dependOn(&b.addFail(b.fmt("xcode: no core for the architecture {s}", .{name})).step);
            return;
        };
        const query = std.Target.Query.parse(.{ .arch_os_abi = b.fmt("{s}-{s}.{s}{s}", .{ arch.zig(), platform.os(), deployment, if (platform.simulator()) "-simulator" else "" }) }) catch {
            step.dependOn(&b.addFail(b.fmt("xcode: no target for {t} {s} {s}", .{ platform, name, deployment })).step);
            return;
        };
        const target = b.resolveTargetQuery(query);
        const ferry = b.dependency("ferry", .{ .target = target, .optimize = optimize });
        const freight = b.dependency("freight", .{ .target = target, .optimize = optimize });
        // Linked with its stamp into one object exporting only the C
        // interfaces, then archived.
        const ld = b.addSystemCommand(&.{ "xcrun", "ld", "-r", "-arch", name, "-platform_version", platform.linker(), deployment, deployment, "-exported_symbol", "_pq_*", "-exported_symbol", "_ferry_*", "-exported_symbol", "_freight_*", "-all_load" });
        ld.addArtifactArg(coreLibrary(b, ferry, freight, version, target, optimize));
        ld.addArg("-o");
        const object = ld.addOutputFileArg("core.o");
        const libtool = b.addSystemCommand(&.{ "xcrun", "libtool", "-static", "-o" });
        const archive = libtool.addOutputFileArg("libcore.a");
        libtool.addFileArg(object);
        lipo.addFileArg(archive);
    }
    lipo.addArg("-output");
    const combined = lipo.addOutputFileArg("libphonotheque.a");
    step.dependOn(&b.addInstallFile(combined, "lib/libphonotheque.a").step);
}

/// Phonotheque's version, build.zig.zon's (semantic, as Zig requires) as
/// released: its patch dropped when zero (0.1.0 is 0.1), as tags
/// (`phonotheque-v0.1`), Version.xcconfig, and the app give it.
const released = release(@import("build.zig.zon").version);

fn release(comptime semantic: []const u8) []const u8 {
    const v = std.SemanticVersion.parse(semantic) catch @compileError("build.zig.zon's version isn't semantic: " ++ semantic);
    return if (v.patch == 0 and v.pre == null and v.build == null)
        std.fmt.comptimePrint("{d}.{d}", .{ v.major, v.minor })
    else
        semantic;
}

/// `run-mac` and `run-sim`: the Apple app built (Debug, into `zig-out/xcode`) and run from
/// the command line, by the monorepo's tools/apple-run.zig, built here:
/// on this Mac, in the foreground, its output in the terminal; or in the
/// simulator `-Dsim` names ("Mockup iPhone 17" unless named), booted and
/// shown, its console attached. `-- ARGS` go to the app; `-Ddata=DIR` (from
/// here) is its `PHONOTHEQUE_DATA`.
fn appleRun(b: *std.Build) void {
    const tool = b.addExecutable(.{ .name = "apple-run", .root_module = b.createModule(.{
        .root_source_file = b.path("../tools/apple-run.zig"),
        .target = b.graph.host,
    }) });
    const simulator = b.option([]const u8, "sim", "The simulator `run-sim` runs it in (default \"Mockup iPhone 17\")") orelse "Mockup iPhone 17";
    const data = if (b.option([]const u8, "data", "The app's data directory, for `run-mac` and `run-sim`")) |d|
        std.fs.path.resolveAlloc(b.allocator, &.{ b.root.joinString(b.allocator, ".") catch @panic("OOM"), d }) catch @panic("OOM")
    else
        null;

    // Its data directory by apple-run's `--env`, as a run step's own
    // variable fixes the rest of its environment as it was configured.
    const mac = b.addRunArtifact(tool);
    if (data) |d| mac.addArgs(&.{ "--env", b.fmt("PHONOTHEQUE_DATA={s}", .{d}) });
    mac.addArgs(&.{ "mac", "apple/Phonotheque.xcodeproj", "Phonotheque", "zig-out/xcode/mac" });
    b.step("run-mac", "Build the Mac app and run it here (`-- ARGS`, -Ddata=DIR)").dependOn(&appleRunStep(b, mac, "run Phonotheque's Mac app").step);

    const in_sim = b.addRunArtifact(tool);
    if (data) |d| in_sim.addArgs(&.{ "--env", b.fmt("SIMCTL_CHILD_PHONOTHEQUE_DATA={s}", .{d}) });
    in_sim.addArgs(&.{ "sim", "apple/Phonotheque.xcodeproj", "Phonotheque", "com.rbrian.phonotheque", "zig-out/xcode/sim", simulator });
    b.step("run-sim", "Build the app for a simulator and run it there (-Dsim=NAME, `-- ARGS`, -Ddata=DIR)").dependOn(&appleRunStep(b, in_sim, b.fmt("run Phonotheque in {s}", .{simulator})).step);
}

/// A run of apple-run: from here, its output the terminal's, the app's
/// arguments after `--`, run every time.
fn appleRunStep(b: *std.Build, run: *std.Build.Step.Run, name: []const u8) *std.Build.Step.Run {
    run.addPassthruArgs();
    run.setCwd(b.path("."));
    run.setName(name);
    run.stdio = .inherit;
    run.has_side_effects = true;
    return run;
}
