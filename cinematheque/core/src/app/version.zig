//! What this build is, as Ferry tells an app's (`ferry.build`): which app
//! (the command-line app, or the Apple app for macOS, tvOS, or iOS), its
//! version and revision as its build stamped them (in the stamp object it
//! links, so a commit recompiles that alone), how it was optimized, and by
//! which Zig; and that as JSON, as a session's version answers.

const std = @import("std");
const builtin = @import("builtin");
const build = @import("ferry").build;

pub fn info() build.Info {
    return build.of(app);
}

/// `info` as JSON, as a session's version answers another device, in
/// `arena`.
pub fn answer(arena: std.mem.Allocator) error{OutOfMemory}![:0]const u8 {
    return build.answer(arena, info());
}

/// Which app this is, as `info` names it.
pub const name = app;

/// Which app this is: as the build's root names it (the command-line
/// app's `app_name`), else the Apple app, by the platform it's built for.
const app: []const u8 = if (@hasDecl(@import("root"), "app_name")) @import("root").app_name else switch (builtin.os.tag) {
    .macos => "macOS app",
    .tvos => "tvOS app",
    .ios => "iOS app",
    else => @tagName(builtin.os.tag) ++ " app",
};
