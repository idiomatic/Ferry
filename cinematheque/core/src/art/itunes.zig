//! iTunes' freeform items video reads (`----:com.apple.iTunes:…`), as
//! iTunes, Subler, and the TV app write them: `iTunMOVI`, a property list
//! of a title's credits (`directors`, `cast`, `producers`,
//! `screenwriters`, each an array of dictionaries with a `name`); and
//! `iTunEXTC`, its content rating (`mpaa|PG-13|300|`). Both from sources'
//! files, untrusted: no general XML reader, only the tags a property list
//! uses, each name bounded, and nothing kept that isn't valid UTF-8.

const std = @import("std");
const fuzz = @import("../fuzz.zig");

/// The most names kept of a role: a cast past it is cut there.
pub const max_names = 32;

/// The most of a name kept (its UTF-8): a longer one is no one's.
pub const max_name = 256;

/// The most of a rating kept ("PG-13", "TV-MA", "12A").
pub const max_rating = 32;

pub const Role = enum { directors, cast, producers, screenwriters };

/// A title's credits, each role's names in the file's order, as they're
/// stored: one a line.
pub const Credits = struct {
    names: std.EnumArray(Role, []const u8) = .initFill(""),
};

/// `plist`'s credits, their names in `arena`. A list that isn't a
/// property list, or is malformed past some names, gives what came before.
pub fn credits(arena: std.mem.Allocator, plist: []const u8) !Credits {
    var lists: std.EnumArray(Role, std.ArrayList(u8)) = .initFill(.empty);
    var counts: std.EnumArray(Role, usize) = .initFill(0);
    var tags: Tags = .{ .in = plist };
    // Containers open (`dict`, `array`): a role's key is the top
    // dictionary's (1), a name's key its people's dictionaries' (3).
    var depth: usize = 0;
    var role: ?Role = null;
    var name_next = false;
    while (tags.next()) |t| switch (t.kind) {
        .open => if (container(t.name)) {
            depth +|= 1;
        } else if (eql(t.name, "key")) {
            const key = tags.textOf("key") orelse return finish(arena, &lists);
            name_next = depth == 3 and eql(key, "name");
            if (depth == 1) role = std.meta.stringToEnum(Role, key);
        } else if (eql(t.name, "string")) {
            const value = tags.textOf("string") orelse return finish(arena, &lists);
            if (depth == 3 and name_next) if (role) |r| if (counts.get(r) < max_names) {
                var buf: [max_name]u8 = undefined;
                if (decode(value, &buf)) |name| {
                    const list = lists.getPtr(r);
                    if (list.items.len > 0) try list.append(arena, '\n');
                    try list.appendSlice(arena, name);
                    counts.getPtr(r).* += 1;
                }
            };
            name_next = false;
        },
        .close => if (container(t.name)) {
            depth -|= 1;
        },
        .empty => {},
    };
    return finish(arena, &lists);
}

fn finish(arena: std.mem.Allocator, lists: *std.EnumArray(Role, std.ArrayList(u8))) !Credits {
    var out: Credits = .{};
    var it = lists.iterator();
    while (it.next()) |e| out.names.set(e.key, try e.value.toOwnedSlice(arena));
    return out;
}

fn container(name: []const u8) bool {
    return eql(name, "dict") or eql(name, "array");
}

fn eql(a: []const u8, b: []const u8) bool {
    return std.mem.eql(u8, a, b);
}

/// A property list's tags, in order: an element's name, each opening,
/// closing, or empty (`<array/>`); declarations, comments, and processing
/// instructions passed by.
const Tags = struct {
    in: []const u8,
    at: usize = 0,

    const Tag = struct { kind: enum { open, close, empty }, name: []const u8 };

    fn next(t: *Tags) ?Tag {
        while (true) {
            const lt = std.mem.indexOfScalarPos(u8, t.in, t.at, '<') orelse return null;
            if (std.mem.startsWith(u8, t.in[lt..], "<!--")) {
                t.at = (std.mem.indexOfPos(u8, t.in, lt + 4, "-->") orelse return null) + 3;
                continue;
            }
            const gt = std.mem.indexOfScalarPos(u8, t.in, lt, '>') orelse return null;
            t.at = gt + 1;
            var inner = t.in[lt + 1 .. gt];
            if (inner.len == 0 or inner[0] == '?' or inner[0] == '!') continue;
            var tag: Tag = .{ .kind = .open, .name = undefined };
            if (inner[0] == '/') {
                tag.kind = .close;
                inner = inner[1..];
            } else if (inner[inner.len - 1] == '/') {
                tag.kind = .empty;
                inner = inner[0 .. inner.len - 1];
            }
            tag.name = inner[0 .. std.mem.indexOfAny(u8, inner, " \t\r\n") orelse inner.len];
            return tag;
        }
    }

    /// The text up to the element's closing tag, just opened as `name`;
    /// null if it holds a tag or is never closed.
    fn textOf(t: *Tags, name: []const u8) ?[]const u8 {
        const lt = std.mem.indexOfScalarPos(u8, t.in, t.at, '<') orelse return null;
        const text = t.in[t.at..lt];
        const close = t.next() orelse return null;
        if (close.kind != .close or !eql(close.name, name)) return null;
        return text;
    }
};

/// A name's text, its entities decoded and its runs of white space one
/// space, trimmed, into `buf`; null if it's empty, too long, not UTF-8,
/// holds another control character, or an entity it can't decode.
fn decode(text: []const u8, buf: *[max_name]u8) ?[]const u8 {
    var n: usize = 0;
    var space = false;
    var i: usize = 0;
    while (i < text.len) {
        var c: [4]u8 = undefined;
        var len: usize = 1;
        if (text[i] == '&') {
            const semi = std.mem.indexOfScalarPos(u8, text, i, ';') orelse return null;
            const entity = text[i + 1 .. semi];
            i = semi + 1;
            const point: u21 = if (std.mem.startsWith(u8, entity, "#x"))
                std.fmt.parseInt(u21, entity[2..], 16) catch return null
            else if (std.mem.startsWith(u8, entity, "#"))
                std.fmt.parseInt(u21, entity[1..], 10) catch return null
            else for ([_]struct { []const u8, u21 }{ .{ "amp", '&' }, .{ "lt", '<' }, .{ "gt", '>' }, .{ "quot", '"' }, .{ "apos", '\'' } }) |e| {
                if (eql(entity, e[0])) break e[1];
            } else return null;
            len = std.unicode.utf8Encode(point, &c) catch return null;
        } else {
            c[0] = text[i];
            i += 1;
        }
        if (len == 1 and std.ascii.isWhitespace(c[0])) {
            space = n > 0;
            continue;
        }
        if (len == 1 and std.ascii.isControl(c[0])) return null;
        if (space) {
            if (n == buf.len) return null;
            buf[n] = ' ';
            n += 1;
            space = false;
        }
        if (buf.len - n < len) return null;
        @memcpy(buf[n..][0..len], c[0..len]);
        n += len;
    }
    const name = buf[0..n];
    return if (n > 0 and std.unicode.utf8ValidateSlice(name)) name else null;
}

/// `iTunEXTC`'s rating ("mpaa|PG-13|300|" is "PG-13"): its second field,
/// trimmed; null if there's none, or it's longer than `max_rating`, not
/// UTF-8, or holds a control character.
pub fn rating(extc: []const u8) ?[]const u8 {
    var fields = std.mem.splitScalar(u8, extc, '|');
    _ = fields.next();
    const r = std.mem.trim(u8, fields.next() orelse return null, " ");
    if (r.len == 0 or r.len > max_rating or !std.unicode.utf8ValidateSlice(r)) return null;
    for (r) |c| if (std.ascii.isControl(c)) return null;
    return r;
}

const sample =
    \\<?xml version="1.0" encoding="UTF-8"?>
    \\<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
    \\<plist version="1.0">
    \\<dict>
    \\  <key>cast</key>
    \\  <array>
    \\    <dict>
    \\      <key>adamId</key>
    \\      <integer>1</integer>
    \\      <key>name</key>
    \\      <string>Sigourney Weaver</string>
    \\    </dict>
    \\    <dict>
    \\      <key>name</key>
    \\      <string>Tom  Skerritt</string>
    \\    </dict>
    \\  </array>
    \\  <key>directors</key>
    \\  <array>
    \\    <dict><key>name</key><string>Ridley Scott</string></dict>
    \\  </array>
    \\  <!-- <key>producers</key> -->
    \\  <key>studio</key>
    \\  <string>Brandywine &amp; Co</string>
    \\  <key>screenwriters</key>
    \\  <array>
    \\    <dict><key>name</key><string>Dan O&apos;Bannon</string></dict>
    \\    <dict><key>name</key><string>Ren&#xe9; &#233;</string></dict>
    \\  </array>
    \\  <key>producers</key>
    \\  <array/>
    \\</dict>
    \\</plist>
;

test "a property list's credits, its names in order, decoded" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const c = try credits(arena_state.allocator(), sample);
    try std.testing.expectEqualStrings("Sigourney Weaver\nTom Skerritt", c.names.get(.cast));
    try std.testing.expectEqualStrings("Ridley Scott", c.names.get(.directors));
    try std.testing.expectEqualStrings("Dan O'Bannon\nRené é", c.names.get(.screenwriters));
    try std.testing.expectEqualStrings("", c.names.get(.producers));
}

test "credits: a name past its bounds, or broken, is passed over; a cast cut at max_names" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const ar = arena_state.allocator();
    var plist: std.ArrayList(u8) = .empty;
    try plist.appendSlice(ar, "<dict><key>cast</key><array>");
    for (0..max_names + 5) |i| try plist.print(ar, "<dict><key>name</key><string>N{d}</string></dict>", .{i});
    try plist.appendSlice(ar, "</array><key>directors</key><array>");
    for ([_][]const u8{ "&bogus;", "a\x01b", "\xff", "   ", "&#0;", "&#x110000;" }) |bad| try plist.print(ar, "<dict><key>name</key><string>{s}</string></dict>", .{bad});
    try plist.print(ar, "<dict><key>name</key><string>{s}</string></dict>", .{@as([max_name + 1]u8, @splat('x'))});
    try plist.appendSlice(ar, "<dict><key>name</key><string>Kept</string></dict></array></dict>");
    const c = try credits(ar, plist.items);
    try std.testing.expectEqual(max_names, std.mem.count(u8, c.names.get(.cast), "\n") + 1);
    try std.testing.expect(std.mem.endsWith(u8, c.names.get(.cast), "\nN31"));
    try std.testing.expectEqualStrings("Kept", c.names.get(.directors));
    // Cut short: what came before is kept.
    const cut = try credits(ar, "<dict><key>cast</key><array><dict><key>name</key><string>A</string></dict><dict><key>name</key><string>B");
    try std.testing.expectEqualStrings("A", cut.names.get(.cast));
    try std.testing.expectEqualStrings("", (try credits(ar, "not a plist")).names.get(.cast));
}

test "a content rating, its system's name passed by" {
    try std.testing.expectEqualStrings("PG-13", rating("mpaa|PG-13|300|").?);
    try std.testing.expectEqualStrings("TV-MA", rating("us-tv|TV-MA|600|").?);
    try std.testing.expectEqualStrings("12A", rating("uk-movie| 12A |200|").?);
    try std.testing.expectEqual(null, rating("PG-13"));
    try std.testing.expectEqual(null, rating("mpaa||0|"));
    try std.testing.expectEqual(null, rating("mpaa|P\x07G|0|"));
}

test "fuzz: any iTunes freeform item (a source's iTunMOVI or iTunEXTC) gives bounded names and a rating, or none" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    try std.testing.fuzz({}, fuzzItem, .{ .corpus = try fuzz.seeds(arena_state.allocator(), &.{ sample, "mpaa|PG-13|300|", "<dict><key>cast</key><array><dict><key>name</key><string>A &amp; B</string></dict></array></dict>" }) });
}

fn fuzzItem(_: void, smith: *std.testing.Smith) !void {
    var buf: [16 << 10]u8 = undefined;
    const input = fuzz.bytes(smith, &buf);
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const c = try credits(arena_state.allocator(), input);
    for (c.names.values) |names| {
        if (names.len == 0) continue;
        try std.testing.expect(std.unicode.utf8ValidateSlice(names));
        var count: usize = 0;
        var each = std.mem.splitScalar(u8, names, '\n');
        while (each.next()) |name| : (count += 1) try std.testing.expect(name.len > 0 and name.len <= max_name);
        try std.testing.expect(count <= max_names);
    }
    if (rating(input)) |r| try std.testing.expect(r.len > 0 and r.len <= max_rating and fuzz.within(r, input));
}
