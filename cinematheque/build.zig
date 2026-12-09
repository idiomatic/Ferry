//! Cinematheque, one package: its core, a Zig library with a C interface
//! (core/), and its command-line app (cli/), on Ferry and Freight.
//!
//!   zig build          the core's library and the command-line app
//!   zig build core     the core's library alone (libcinematheque.a, its
//!                      header and module map, and the stamp beside it), as
//!                      the Apple apps' build phase builds it for each platform
//!   zig build cli      the command-line app alone
//!   zig build run      the command-line app, run (`-- ARGS`)
//!   zig build run-mac  the Mac app, built (Debug) and run here (`-- ARGS`;
//!                      `-Ddata=DIR`, its data directory)
//!   zig build run-sim  the Apple app built for a simulator and run there
//!                      (`-Dsim=NAME`, default "Mockup Apple TV 4K"; `-- ARGS`;
//!                      `-Ddata=DIR`)
//!   zig build test     the core's, its C interface's, and the app's tests
//!                      (`-Dtest-filter=TEXT`, those named with it; with
//!                      `--fuzz`, to fuzz one target)
//!   zig build gen      test.sh's test source's generator
//!   zig build xcode    the Apple apps' core, as their build phase asks:
//!                      the core's library for each architecture of a
//!                      platform, linked with its stamp into one object
//!                      exporting only the C interfaces, so the compiler
//!                      runtime Zig bundles stays private and can't clash
//!                      with Xcode's, the architectures combined
//!                      (`lib/libcinematheque.a`)

const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    // Ferry and Freight, which Cinematheque builds on.
    const ferry = b.dependency("ferry", .{ .target = target, .optimize = optimize });
    const freight = b.dependency("freight", .{ .target = target, .optimize = optimize });

    // Its version, as the Apple apps' build phase gives it (their
    // MARKETING_VERSION, which `check` holds to this), else build.zig.zon's,
    // as released; and what the checkout is, stamped by Ferry's tool.
    const version = b.addWriteFiles().add("version", b.option([]const u8, "version", "The version to stamp the build with") orelse released);
    const stamp = stampFor(b, ferry, version, target, optimize);

    const core = coreModule(b, ferry, freight, target, optimize);
    b.modules.put(b.graph.arena, "core", core) catch @panic("OOM");
    core.addObject(stamp);
    link(core, target);

    // The core's static library with a C interface (core/include/
    // cinematheque.h), for apps in other languages; they link SQLite
    // themselves, and the stamp object installed beside it (`lib/stamp.o`),
    // an object of its own so a commit, which changes it, recompiles
    // nothing else.
    const capi = coreLibrary(b, ferry, freight, target, optimize);
    const core_step = b.step("core", "Build the core's library, its header and module map, and the stamp beside it");
    core_step.dependOn(&b.addInstallArtifact(capi, .{}).step);
    core_step.dependOn(&b.addInstallFile(stamp.getEmittedBin(), "lib/stamp.o").step);
    core_step.dependOn(&b.addInstallFile(b.path("core/include/cinematheque.h"), "include/cinematheque.h").step);
    // Its Swift module (`import CCinematheque`), for the Apple apps.
    core_step.dependOn(&b.addInstallFile(b.path("core/include/module.modulemap"), "include/module.modulemap").step);
    b.getInstallStep().dependOn(core_step);

    // The command-line app, on the core.
    const cli = cliModule(b, core, target, optimize);
    const exe = b.addExecutable(.{ .name = "cinematheque", .root_module = cli });
    const cli_step = b.step("cli", "Build the command-line app");
    cli_step.dependOn(&b.addInstallArtifact(exe, .{}).step);
    b.getInstallStep().dependOn(cli_step);
    const run = b.addRunArtifact(exe);
    run.addPassthruArgs();
    b.step("run", "Run the command-line app").dependOn(&run.step);

    const test_step = b.step("test", "Run the core's, its C interface's, and the command-line app's unit tests");
    // Only the tests named with this, as to fuzz one target (SECURITY.md).
    const filters: []const []const u8 = if (b.option([]const u8, "test-filter", "Run only the tests whose names hold this")) |f| b.dupeStrings(&.{f}) else &.{};
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = core, .filters = filters })).step);
    // The C interface's, on a module of their own that links what an app
    // would, as the library links nothing.
    const capi_tested = capiModule(b, capi, target, optimize);
    capi_tested.addObject(stamp);
    link(capi_tested, target);
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = capi_tested, .filters = filters })).step);
    // The app's own, from main.zig's (the web client's, say).
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = cli, .filters = filters })).step);

    // test.sh's test source's generator.
    const gen = b.addExecutable(.{ .name = "gen", .root_module = genModule(b, target, optimize) });
    b.step("gen", "Build test.sh's test source's generator").dependOn(&b.addInstallArtifact(gen, .{}).step);

    xcode(b, version, optimize);
    appleRun(b);
    checkStep(b, optimize);
}

/// The `check` step: Version.xcconfig's MARKETING_VERSION, Xcode's copy of
/// the version, held to build.zig.zon's; and for every target Ferry's
/// `check` names, the core, its C interface, and the command-line app
/// compiled, with their tests, and test.sh's generator, emitting nothing,
/// so linking nothing (no SQLite, DNS-SD, or stamp).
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
        const core = coreModule(b, ferry, freight, target, optimize);
        step.dependOn(&b.addTest(.{ .root_module = core }).step);
        step.dependOn(&b.addTest(.{ .root_module = capiModule(b, coreLibrary(b, ferry, freight, target, optimize), target, optimize) }).step);
        const cli = cliModule(b, core, target, optimize);
        step.dependOn(&b.addTest(.{ .root_module = cli }).step);
        step.dependOn(&b.addExecutable(.{ .name = "cinematheque", .root_module = cli }).step);
        step.dependOn(&b.addExecutable(.{ .name = "gen", .root_module = genModule(b, target, optimize) }).step);
    }
}

/// Cinematheque's version, build.zig.zon's (semantic, as Zig requires) as
/// released: its patch dropped when zero (0.1.0 is 0.1), as tags
/// (`cinematheque-v0.1`), Version.xcconfig, and the apps give it.
const released = release(@import("build.zig.zon").version);

fn release(comptime semantic: []const u8) []const u8 {
    const v = std.SemanticVersion.parse(semantic) catch @compileError("build.zig.zon's version isn't semantic: " ++ semantic);
    return if (v.patch == 0 and v.pre == null and v.build == null)
        std.fmt.comptimePrint("{d}.{d}", .{ v.major, v.minor })
    else
        semantic;
}

comptime {
    for ([_][2][]const u8{
        .{ "0.1.0", "0.1" },
        .{ "1.2.3", "1.2.3" },
        .{ "0.2.0-beta.1", "0.2.0-beta.1" },
    }) |case| if (!std.mem.eql(u8, release(case[0]), case[1])) @compileError("release(" ++ case[0] ++ ") isn't " ++ case[1]);
}

/// The core, module `core`, linking nothing.
fn coreModule(b: *std.Build, ferry: *std.Build.Dependency, freight: *std.Build.Dependency, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    return b.createModule(.{
        .root_source_file = b.path("core/src/root.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .imports = &.{
            .{ .name = "ferry", .module = ferry.module("ferry") },
            .{ .name = "freight", .module = freight.module("freight") },
        },
    });
}

/// What the core links, beside its stamp: SQLite, and on Linux, Avahi's
/// compatibility library for DNS-SD.
fn link(m: *std.Build.Module, target: std.Build.ResolvedTarget) void {
    m.linkSystemLibrary("sqlite3", .{});
    if (target.result.os.tag == .linux) m.linkSystemLibrary("dns_sd", .{});
}

/// The command-line app's module, on `core`.
fn cliModule(b: *std.Build, core: *std.Build.Module, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    return b.createModule(.{
        .root_source_file = b.path("cli/src/main.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "core", .module = core }},
    });
}

/// The C interface's module for its tests, importing what `capi`'s does,
/// linking nothing.
fn capiModule(b: *std.Build, capi: *std.Build.Step.Compile, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    const m = b.createModule(.{
        .root_source_file = b.path("core/src/capi.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    for (capi.root_module.import_table.keys(), capi.root_module.import_table.values()) |name, module| m.addImport(name, module);
    return m;
}

/// test.sh's test source's generator's module.
fn genModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    return b.createModule(.{
        .root_source_file = b.path("cli/test/gen.zig"),
        .target = target,
        .optimize = optimize,
    });
}

/// The stamp object for `target`: the version, and what the checkout is
/// by Cinematheque's own tags.
fn stampFor(b: *std.Build, ferry: *std.Build.Dependency, version: std.Build.LazyPath, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Step.Compile {
    return @import("ferry").stamp(b, ferry, version, b.root.joinString(b.allocator, ".") catch @panic("OOM"), tag_prefix, target, optimize);
}

/// A release's tag before its version (`cinematheque-v0.1`).
const tag_prefix = "cinematheque-v";

/// `libcinematheque.a` for `target`, exporting Cinematheque's C interface
/// and Ferry's and Freight's beside it, on one copy of each.
fn coreLibrary(b: *std.Build, ferry: *std.Build.Dependency, freight: *std.Build.Dependency, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Step.Compile {
    const capi = b.addLibrary(.{
        .name = "cinematheque",
        .linkage = .static,
        .root_module = b.createModule(.{
            .root_source_file = b.path("core/src/capi.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
        }),
    });
    // The header's own types, translated, so none is copied by hand.
    capi.root_module.addImport("cinematheque.h", b.addTranslateC(.{
        .root_source_file = b.path("core/include/cinematheque.h"),
        .target = target,
        .optimize = optimize,
    }).createModule());
    capi.root_module.addImport("ferry", ferry.module("ferry"));
    capi.root_module.addImport("freight", freight.module("freight"));
    // Ferry's and Freight's C interfaces, exported beside Cinematheque's.
    capi.root_module.addImport("ferry_c", ferry.module("ferry_c"));
    capi.root_module.addImport("freight_c", freight.module("freight_c"));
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
    const step = b.step("xcode", "Build the Apple apps' core, as their build phase asks (-Dplatform, -Darchs, the deployment targets)");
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
        const ld = b.addSystemCommand(&.{ "xcrun", "ld", "-r", "-arch", name, "-platform_version", platform.linker(), deployment, deployment, "-exported_symbol", "_cq_*", "-exported_symbol", "_ferry_*", "-exported_symbol", "_freight_*", "-all_load" });
        ld.addArtifactArg(coreLibrary(b, ferry, freight, target, optimize));
        ld.addFileArg(stampFor(b, ferry, version, target, optimize).getEmittedBin());
        ld.addArg("-o");
        const object = ld.addOutputFileArg("core.o");
        const libtool = b.addSystemCommand(&.{ "xcrun", "libtool", "-static", "-o" });
        const archive = libtool.addOutputFileArg("libcore.a");
        libtool.addFileArg(object);
        lipo.addFileArg(archive);
    }
    lipo.addArg("-output");
    const combined = lipo.addOutputFileArg("libcinematheque.a");
    step.dependOn(&b.addInstallFile(combined, "lib/libcinematheque.a").step);
}

/// `run-mac` and `run-sim`: the Apple apps built (Debug, into `zig-out/xcode`) and run from
/// the command line, by the monorepo's tools/apple-run.zig, built here:
/// on this Mac, in the foreground, its output in the terminal; or in the
/// simulator `-Dsim` names ("Mockup Apple TV 4K" unless named), booted and
/// shown, its console attached. `-- ARGS` go to the app; `-Ddata=DIR` (from
/// here) is its `CINEMATHEQUE_DATA`.
fn appleRun(b: *std.Build) void {
    const tool = b.addExecutable(.{ .name = "apple-run", .root_module = b.createModule(.{
        .root_source_file = b.path("../tools/apple-run.zig"),
        .target = b.graph.host,
    }) });
    const simulator = b.option([]const u8, "sim", "The simulator `run-sim` runs it in (default \"Mockup Apple TV 4K\")") orelse "Mockup Apple TV 4K";
    const data = if (b.option([]const u8, "data", "The app's data directory, for `run-mac` and `run-sim`")) |d|
        std.fs.path.resolveAlloc(b.allocator, &.{ b.root.joinString(b.allocator, ".") catch @panic("OOM"), d }) catch @panic("OOM")
    else
        null;

    // Its data directory by apple-run's `--env`, as a run step's own
    // variable fixes the rest of its environment as it was configured.
    const mac = b.addRunArtifact(tool);
    if (data) |d| mac.addArgs(&.{ "--env", b.fmt("CINEMATHEQUE_DATA={s}", .{d}) });
    mac.addArgs(&.{ "mac", "apple/Cinematheque.xcodeproj", "Cinematheque", "zig-out/xcode/mac" });
    b.step("run-mac", "Build the Mac app and run it here (`-- ARGS`, -Ddata=DIR)").dependOn(&appleRunStep(b, mac, "run Cinematheque's Mac app").step);

    const in_sim = b.addRunArtifact(tool);
    if (data) |d| in_sim.addArgs(&.{ "--env", b.fmt("SIMCTL_CHILD_CINEMATHEQUE_DATA={s}", .{d}) });
    in_sim.addArgs(&.{ "sim", "apple/Cinematheque.xcodeproj", "Cinematheque", "com.rbrian.cinematheque", "zig-out/xcode/sim", simulator });
    b.step("run-sim", "Build the app for a simulator and run it there (-Dsim=NAME, `-- ARGS`, -Ddata=DIR)").dependOn(&appleRunStep(b, in_sim, b.fmt("run Cinematheque in {s}", .{simulator})).step);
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
