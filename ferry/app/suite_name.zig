//! A suite: the apps that share each device's identity and libraries, each
//! keeping its own collection of them, named by its embedder.

const std = @import("std");

/// Whether `name` can name a suite: reverse DNS, two or more labels of
/// lowercase letters, digits, and inner hyphens, each 1 to 63 long, at most
/// 253 in all. It's the Keychain access group on Apple platforms (after the
/// team's ID) and the identity directory's name elsewhere, so it's
/// lowercase, with nothing a path would read as more.
pub fn valid(name: []const u8) bool {
    if (name.len == 0 or name.len > 253) return false;
    var labels: usize = 0;
    var it = std.mem.splitScalar(u8, name, '.');
    while (it.next()) |label| : (labels += 1) {
        if (label.len == 0 or label.len > 63) return false;
        if (label[0] == '-' or label[label.len - 1] == '-') return false;
        for (label) |c| if (!std.ascii.isLower(c) and !std.ascii.isDigit(c) and c != '-') return false;
    }
    return labels >= 2;
}

test "suites in reverse DNS" {
    for ([_][]const u8{ "org.example.media", "com.example.hal", "a.b", "com.x-y.z9" }) |n| {
        try std.testing.expect(valid(n));
    }
}

test "suites it refuses" {
    for ([_][]const u8{ "", "ferry", "com..ferry", ".com.ferry", "com.ferry.", "Com.ferry", "com.-x", "com.x-", "com/ferry.x", "com.ferry x" }) |n| {
        try std.testing.expect(!valid(n));
    }
}
