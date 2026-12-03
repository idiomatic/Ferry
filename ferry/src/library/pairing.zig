//! What pairing (net/pair.zig) gives the library: the code a new device
//! shows, and the secrets it receives, which its store takes in
//! (`Store.join`) and paired browsers show a code of (browsers.zig).

const std = @import("std");
const Io = std.Io;

pub const Code = [6]u8;

/// A random code of 6 digits.
pub fn newCode(io: Io) Code {
    var n: u64 = undefined;
    io.random(std.mem.asBytes(&n));
    var code: Code = undefined;
    _ = std.fmt.bufPrint(&code, "{d:0>6}", .{n % 1_000_000}) catch unreachable;
    return code;
}

/// What's sent: the person's seed (its secret; zeros when joining) and the
/// library's creator's ID.
pub const Secrets = struct {
    person: [32]u8,
    creator: [32]u8,

    /// Whether they make the new device a new member's (no secret sent).
    pub fn joining(s: Secrets) bool {
        return std.mem.allEqual(u8, &s.person, 0);
    }
};
