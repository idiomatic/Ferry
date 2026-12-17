//! Text from others shown safely: what the command line writes
//! ([cli.zig](cli/cli.zig)'s output and logs) and what the server logs
//! ([serve.zig](net/serve.zig)'s paths), by one writer, `Filtered`.

const std = @import("std");
const Io = std.Io;

/// Output with its control characters (but newlines and tabs, unless
/// `one_line`) as `?`, C0, DEL, and C1 (U+0080–U+009F, CSI among them)
/// alike, bidirectional controls, invisible format characters, and line
/// and paragraph separators too (`shownAsUnknown`), and each byte that
/// isn't valid UTF-8 as one `?`: names come from files and other devices,
/// and one with an escape sequence could otherwise act on the terminal. A
/// character split across writes is held until it's whole; one left
/// incomplete as the output's flushed is a `?`.
pub const Filtered = struct {
    inner: *Io.Writer,
    interface: Io.Writer,
    /// Newlines and tabs as `?` too, so what's written stays on one line
    /// (a log's line).
    one_line: bool = false,
    /// A character's bytes so far, and how many it takes.
    pending: [4]u8 = undefined,
    pending_len: u8 = 0,
    needed: u8 = 0,

    pub fn init(inner: *Io.Writer, buffer: []u8) Filtered {
        return .{ .inner = inner, .interface = .{ .vtable = &.{ .drain = drain, .flush = flush }, .buffer = buffer } };
    }

    fn put(f: *Filtered, bytes: []const u8) Io.Writer.Error!void {
        for (bytes) |c| try f.putByte(c);
    }

    fn putByte(f: *Filtered, c: u8) Io.Writer.Error!void {
        if (f.pending_len > 0) {
            if (f.continues(c)) {
                f.pending[f.pending_len] = c;
                f.pending_len += 1;
                if (f.pending_len < f.needed) return;
                const char = f.pending[0..f.pending_len];
                f.pending_len = 0;
                if (shownAsUnknown(char)) return f.inner.writeByte('?');
                return f.inner.writeAll(char);
            }
            // A character cut short: one `?` for it, then this byte anew.
            f.pending_len = 0;
            try f.inner.writeByte('?');
        }
        switch (c) {
            '\n', '\t' => try f.inner.writeByte(if (f.one_line) '?' else c),
            0x00...0x08, 0x0b...0x1f, 0x7f => try f.inner.writeByte('?'),
            0x20...0x7e => try f.inner.writeByte(c),
            0xc2...0xdf, 0xe0...0xef, 0xf0...0xf4 => {
                f.pending[0] = c;
                f.pending_len = 1;
                f.needed = if (c < 0xe0) 2 else if (c < 0xf0) 3 else 4;
            },
            // A continuation byte alone, an overlong lead (C0, C1), or past
            // U+10FFFF.
            else => try f.inner.writeByte('?'),
        }
    }

    /// Whether `c` continues the pending character: a continuation byte,
    /// the second within its lead's range (no overlong form, surrogate,
    /// or code point past U+10FFFF).
    fn continues(f: *const Filtered, c: u8) bool {
        if (c < 0x80 or c > 0xbf) return false;
        if (f.pending_len > 1) return true;
        return switch (f.pending[0]) {
            0xe0 => c >= 0xa0,
            0xed => c < 0xa0,
            0xf0 => c >= 0x90,
            0xf4 => c < 0x90,
            else => true,
        };
    }

    /// A character left incomplete, as one `?`.
    fn finish(f: *Filtered) Io.Writer.Error!void {
        if (f.pending_len == 0) return;
        f.pending_len = 0;
        try f.inner.writeByte('?');
    }

    fn drain(w: *Io.Writer, data: []const []const u8, splat: usize) Io.Writer.Error!usize {
        const f: *Filtered = @alignCast(@fieldParentPtr("interface", w));
        try f.put(w.buffered());
        w.end = 0;
        var n: usize = 0;
        for (data[0 .. data.len - 1]) |d| {
            try f.put(d);
            n += d.len;
        }
        const last = data[data.len - 1];
        for (0..splat) |_| try f.put(last);
        return n + last.len * splat;
    }

    fn flush(w: *Io.Writer) Io.Writer.Error!void {
        const f: *Filtered = @alignCast(@fieldParentPtr("interface", w));
        try f.put(w.buffered());
        w.end = 0;
        try f.finish();
        try f.inner.flush();
    }
};

/// Whether a whole character, valid UTF-8 of more than a byte, is shown as
/// `?`: C1's controls (U+0080–U+009F); the bidirectional marks,
/// embeddings, overrides, and isolates (U+061C, U+200E, U+200F,
/// U+202A–U+202E, U+2066–U+2069), which could reorder what's on its line;
/// the invisible format characters (U+200B–U+200D, U+2060, U+FEFF), which
/// could make two names look alike; and the line and paragraph separators
/// (U+2028, U+2029), which could split it.
fn shownAsUnknown(char: []const u8) bool {
    return switch (char.len) {
        // U+0080–U+009F, and U+061C.
        2 => (char[0] == 0xc2 and char[1] < 0xa0) or (char[0] == 0xd8 and char[1] == 0x9c),
        3 => switch (char[0]) {
            0xe2 => switch (char[1]) {
                // U+200B–U+200F, U+2028–U+202E.
                0x80 => (char[2] >= 0x8b and char[2] <= 0x8f) or (char[2] >= 0xa8 and char[2] <= 0xae),
                // U+2060, U+2066–U+2069.
                0x81 => char[2] == 0xa0 or (char[2] >= 0xa6 and char[2] <= 0xa9),
                else => false,
            },
            // U+FEFF.
            0xef => char[1] == 0xbb and char[2] == 0xbf,
            else => false,
        },
        else => false,
    };
}

/// `text` as one value on a line of output (a name, a field's, a path),
/// for `{f}`: its newlines as `\n` and tabs as `\t`, so it can't forge a
/// line or a column of what's written; the rest is `Filtered`'s, where
/// it's written.
pub fn value(text: []const u8) std.fmt.Alt([]const u8, writeValue) {
    return .{ .data = text };
}

/// A list held an item a line (names), for `{f}`: on one line, its items
/// joined by `, `, each a `value`, empty lines skipped.
pub fn names(text: []const u8) std.fmt.Alt([]const u8, writeNames) {
    return .{ .data = text };
}

fn writeValue(text: []const u8, w: *Io.Writer) Io.Writer.Error!void {
    var rest = text;
    while (std.mem.findAny(u8, rest, "\n\t")) |i| {
        try w.writeAll(rest[0..i]);
        try w.writeAll(if (rest[i] == '\n') "\\n" else "\\t");
        rest = rest[i + 1 ..];
    }
    try w.writeAll(rest);
}

fn writeNames(text: []const u8, w: *Io.Writer) Io.Writer.Error!void {
    var items = std.mem.tokenizeScalar(u8, text, '\n');
    var first = true;
    while (items.next()) |item| : (first = false) {
        if (!first) try w.writeAll(", ");
        try writeValue(item, w);
    }
}

/// At most `max` bytes of `text`, shown as `Filtered` shows a line (one
/// line, its newlines and tabs as `?` too), then `…` if it went on, in
/// `buffer` (`max` and 3 bytes at least, as `?` takes no more than what it
/// stands for).
pub fn line(buffer: []u8, text: []const u8, max: usize) []const u8 {
    std.debug.assert(buffer.len >= max + "…".len);
    var out: Io.Writer = .fixed(buffer);
    var filtered_buffer: [64]u8 = undefined;
    var f: Filtered = .init(&out, &filtered_buffer);
    f.one_line = true;
    f.interface.writeAll(text[0..@min(text.len, max)]) catch {};
    // A character cut at `max` is one `?` as it's flushed.
    f.interface.flush() catch {};
    if (text.len > max) out.writeAll("…") catch {};
    return out.buffered();
}

test "control characters are shown as ?" {
    var out: Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    var buffer: [4]u8 = undefined;
    var f: Filtered = .init(&out.writer, &buffer);
    try f.interface.print("Alien\x1b[2J (1979)\t1080p\n", .{});
    try f.interface.flush();
    try std.testing.expectEqualStrings("Alien?[2J (1979)\t1080p\n", out.written());
}

test "C1 controls and bytes that aren't UTF-8 are shown as ?, characters split across writes kept" {
    var out: Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    var buffer: [3]u8 = undefined;
    var f: Filtered = .init(&out.writer, &buffer);
    // CSI as C1 (U+009B), a lone 0x9b, an overlong '/', a surrogate, a
    // character cut short by a space, then é, ü, and 🎬 kept whole across
    // the 3-byte buffer's drains.
    try f.interface.writeAll("a\xc2\x9b2Jb\x9bc\xc0\xafd\xed\xa0\x80e\xe2\x82 f\xc3\xa9\xc3\xbc\xf0\x9f\x8e\xac");
    // One left incomplete as the output's flushed.
    try f.interface.writeAll("\xe2");
    try f.interface.flush();
    try std.testing.expectEqualStrings("a?2Jb?c??d???e? f\xc3\xa9\xc3\xbc\xf0\x9f\x8e\xac?", out.written());
}

test "bidirectional controls and line and paragraph separators are shown as ?, their neighbors kept" {
    var out: Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    var buffer: [2]u8 = undefined;
    var f: Filtered = .init(&out.writer, &buffer);
    // U+202E (right-to-left override), U+2066 and U+2069 (an isolate),
    // U+2028 and U+2029; then U+2027, U+202F, U+2065, and U+206A, kept.
    try f.interface.writeAll("a\u{202e}b\u{2066}c\u{2069}d\u{2028}e\u{2029}f\u{202a}\u{202c}g");
    try f.interface.writeAll("\u{2027}\u{202f}\u{2065}\u{206a}");
    try f.interface.flush();
    try std.testing.expectEqualStrings("a?b?c?d?e?f??g\u{2027}\u{202f}\u{2065}\u{206a}", out.written());
}

test "bidirectional marks and invisible format characters are shown as ?, their neighbors kept" {
    var out: Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    var buffer: [2]u8 = undefined;
    var f: Filtered = .init(&out.writer, &buffer);
    // U+200E and U+200F (left-to-right and right-to-left marks), U+061C
    // (the Arabic letter mark), U+200B–U+200D (zero-width space,
    // non-joiner, joiner), U+2060 (word joiner), and U+FEFF; then their
    // neighbors U+061B, U+061D, U+200A, U+2010, U+205F, U+2061, U+FEFE,
    // and U+FF00, kept.
    try f.interface.writeAll("a\u{200e}b\u{200f}c\u{061c}d\u{200b}\u{200c}\u{200d}e\u{2060}f\u{feff}g");
    try f.interface.writeAll("\u{061b}\u{061d}\u{200a}\u{2010}\u{205f}\u{2061}\u{fefe}\u{ff00}");
    try f.interface.flush();
    try std.testing.expectEqualStrings("a?b?c?d???e?f?g\u{061b}\u{061d}\u{200a}\u{2010}\u{205f}\u{2061}\u{fefe}\u{ff00}", out.written());
}

test "a line is shown on one line, cut at its limit" {
    var buffer: [16 + 3]u8 = undefined;
    try std.testing.expectEqualStrings("/a?[2J?b?c", line(&buffer, "/a\x1b[2J\nb\tc", 16));
    try std.testing.expectEqualStrings("/media/\xc3\xa9", line(&buffer, "/media/\xc3\xa9", 16));
    // Cut at 16 bytes, through é's second byte: é kept, then `…`.
    try std.testing.expectEqualStrings("/aaaaaaaaaaaaa\xc3\xa9…", line(&buffer, "/aaaaaaaaaaaaa\xc3\xa9zzzz", 16));
    // Cut within é: it's one `?`.
    try std.testing.expectEqualStrings("/aaaaaaaaaaaaaa?…", line(&buffer, "/aaaaaaaaaaaaaa\xc3\xa9zzzz", 16));
}

test "a value stays on its line and in its column; a list's items are joined" {
    var out: Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    var buffer: [8]u8 = undefined;
    var f: Filtered = .init(&out.writer, &buffer);
    try f.interface.print("description: {f}\ncast: {f}\n", .{
        value("One.\nTwo:\tthree\x1b[2J\u{202e}\xff"),
        names("Sigourney Weaver\n\nTom\tSkerritt\n"),
    });
    try f.interface.flush();
    try std.testing.expectEqualStrings("description: One.\\nTwo:\\tthree?[2J??\ncast: Sigourney Weaver, Tom\\tSkerritt\n", out.written());
}

// Fuzz target: text from others, as `std.testing.fuzz` varies it, written
// through `Filtered` in pieces (and by `line`), against an oracle of what
// may be shown, by code point.

/// Whether code point `cp` may be shown as itself (on one line, if
/// `one_line`), as `Filtered`'s documentation lists what may not.
fn showable(cp: u21, one_line: bool) bool {
    return switch (cp) {
        '\n', '\t' => !one_line,
        0x00...0x08, 0x0b...0x1f, 0x7f...0x9f => false,
        0x061c, 0x200b...0x200f, 0x2028...0x202e, 0x2060, 0x2066...0x2069, 0xfeff => false,
        else => true,
    };
}

/// Whether every code point of `text`, valid UTF-8, is showable.
fn allShowable(text: []const u8, one_line: bool) bool {
    if (!std.unicode.utf8ValidateSlice(text)) return false;
    var it = std.unicode.Utf8View.initUnchecked(text).iterator();
    while (it.nextCodepoint()) |cp| if (!showable(cp, one_line)) return false;
    return true;
}

/// `text` written through `Filtered` with a `buffer_len`-byte buffer, in
/// pieces whose lengths `cuts` gives (the rest in one).
fn filtered(text: []const u8, one_line: bool, buffer_len: usize, cuts: []const u8) ![]u8 {
    var out: Io.Writer.Allocating = .init(std.testing.allocator);
    errdefer out.deinit();
    var buffer: [64]u8 = undefined;
    var f: Filtered = .init(&out.writer, buffer[0..buffer_len]);
    f.one_line = one_line;
    var rest = text;
    for (cuts) |cut| {
        const n = @min(cut, rest.len);
        try f.interface.writeAll(rest[0..n]);
        rest = rest[n..];
    }
    try f.interface.writeAll(rest);
    try f.interface.flush();
    return out.toOwnedSlice();
}

fn fuzzShown(_: void, smith: *std.testing.Smith) !void {
    var text_buf: [1024]u8 = undefined;
    const text = text_buf[0..smith.slice(&text_buf)];
    var control_buf: [64]u8 = undefined;
    const control = control_buf[0..smith.slice(&control_buf)];
    const first: u8 = if (control.len > 0) control[0] else 0;
    const one_line = first & 1 == 1;
    const buffer_len = (first >> 1) % 64 + 1;
    const cuts = if (control.len > 1) control[1..] else &.{};

    const whole = try filtered(text, one_line, 64, &.{});
    defer std.testing.allocator.free(whole);
    // What's shown is valid UTF-8, every character of it showable, and
    // the same however it's written.
    try std.testing.expect(allShowable(whole, one_line));
    const pieces = try filtered(text, one_line, buffer_len, cuts);
    defer std.testing.allocator.free(pieces);
    try std.testing.expectEqualStrings(whole, pieces);
    // Text that's all showable is shown as it is.
    if (allShowable(text, one_line)) try std.testing.expectEqualStrings(text, whole);

    // A line: one line, within its limit and `…`, showable.
    const max = control.len % 32;
    var line_buf: [32 + "…".len]u8 = undefined;
    const shown_line = line(line_buf[0 .. max + "…".len], text, max);
    try std.testing.expect(shown_line.len <= max + "…".len);
    try std.testing.expect(allShowable(shown_line, true));
    if (text.len <= max and allShowable(text, true)) try std.testing.expectEqualStrings(text, shown_line);

    // A value, or a list of names, through `Filtered`: on one line,
    // showable; a value without newlines or tabs as it's shown alone.
    for ([_]bool{ false, true }) |as_names| {
        var out: Io.Writer.Allocating = .init(std.testing.allocator);
        defer out.deinit();
        var buffer: [64]u8 = undefined;
        var f: Filtered = .init(&out.writer, buffer[0..buffer_len]);
        if (as_names) try f.interface.print("{f}", .{names(text)}) else try f.interface.print("{f}", .{value(text)});
        try f.interface.flush();
        try std.testing.expect(allShowable(out.written(), true));
        if (!as_names and std.mem.findAny(u8, text, "\n\t") == null) try std.testing.expectEqualStrings(whole, out.written());
    }
}

test "fuzz: text from others, shown" {
    try std.testing.fuzz({}, fuzzShown, .{ .corpus = @import("testkit.zig").seeds(&.{
        &.{ "Alien\x1b[2J (1979)\t1080p\n", "\x07\x01\x02" },
        &.{ "a\xc2\x9b2Jb\x9bc\xc0\xafd\xed\xa0\x80e\xe2\x82 f\xc3\xa9\xf0\x9f\x8e\xac\xe2", "\x00\x03\x01\x05" },
        &.{ "a\u{202e}b\u{2066}c\u{feff}d\u{061c}e\u{2028}", "\x0b\x02" },
    }) });
}
