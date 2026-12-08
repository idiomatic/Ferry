//! An app's README as its storefront repository shows it (each app's
//! storefront/README.md says what that holds): every relative link made
//! absolute, into the monorepo at a ref (images by their raw URLs, so
//! GitHub shows them; the rest by their pages), and a line under the title
//! saying where it's developed.
//!
//!   zig run tools/storefront-readme.zig -- PART README OUT REPOSITORY REF
//!
//! PART is the app's directory in the monorepo (`cinematheque`), where its
//! README sits, so links are read relative to it; REPOSITORY the
//! monorepo's `owner/name`; REF a branch or tag. Exits 0 on success, 1 on
//! a failure (a link climbing past the repository's root), and 2 on a
//! usage error.

const std = @import("std");
const Io = std.Io;

const usage = "usage: storefront-readme PART README OUT REPOSITORY REF\n";

pub fn main(init: std.process.Init) !u8 {
    const io = init.io;
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    var buffer: [256]u8 = undefined;
    var stderr = Io.File.stderr().writer(io, &buffer);
    if (args.len != 6 or !validPart(args[1])) {
        try stderr.interface.writeAll(usage);
        try stderr.interface.flush();
        return 2;
    }
    const text = try Io.Dir.cwd().readFileAlloc(io, args[2], arena, .limited(1 << 20));
    const out = storefront(arena, text, .{ .part = args[1], .repository = args[4], .ref = args[5] }) catch |err| switch (err) {
        error.PastRoot => {
            try stderr.interface.writeAll("readme: a link climbs past the repository's root\n");
            try stderr.interface.flush();
            return 1;
        },
        else => return err,
    };
    try Io.Dir.cwd().writeFile(io, .{ .sub_path = args[3], .data = out });
    return 0;
}

/// A part's directory: one name, at the monorepo's top.
fn validPart(name: []const u8) bool {
    if (name.len == 0 or std.mem.eql(u8, name, ".") or std.mem.eql(u8, name, "..")) return false;
    return std.mem.indexOfAny(u8, name, "/\\") == null;
}

pub const Where = struct {
    /// The app's directory in the monorepo (`cinematheque`), its README's.
    part: []const u8,
    repository: []const u8,
    ref: []const u8,
};

/// The README rewritten: Markdown links' targets (inline, `](path)` or
/// `](<path>)`, and reference definitions, `[x]: path`), and HTML's `src`,
/// `srcset`, and `href`, made absolute, but in fenced code and code spans;
/// a line under the first heading. A path climbing past the repository's
/// root fails (`PastRoot`).
pub fn storefront(arena: std.mem.Allocator, text: []const u8, where: Where) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    var noted = false;
    // The fence a fenced block opened with (```` ``` ```` or `~~~`, as
    // long as it was), while in one.
    var fence: ?[]const u8 = null;
    var lines = std.mem.splitScalar(u8, text, '\n');
    var first = true;
    while (lines.next()) |line| {
        if (!first) try out.append(arena, '\n');
        first = false;
        const indented = std.mem.trimStart(u8, line, " ");
        const opener = fenceOf(indented);
        if (line.len - indented.len <= 3) {
            if (fence) |f| {
                if (opener != null and opener.?[0] == f[0] and opener.?.len >= f.len and std.mem.trim(u8, indented[opener.?.len..], " \t").len == 0) fence = null;
                try out.appendSlice(arena, line);
                continue;
            }
            if (opener) |o| {
                fence = o;
                try out.appendSlice(arena, line);
                continue;
            }
        } else if (fence != null) {
            try out.appendSlice(arena, line);
            continue;
        }
        if (!noted and std.mem.startsWith(u8, line, "# ")) {
            try out.appendSlice(arena, line);
            try out.print(arena, "\n\n<sub>Developed in [{s}](https://github.com/{s}/tree/{s}/{s}), beside Ferry, which it's built on; this repository holds its releases.</sub>", .{ where.repository, where.repository, where.ref, where.part });
            noted = true;
            continue;
        }
        if (try definition(arena, line, where)) |rewritten| {
            try out.appendSlice(arena, rewritten);
            continue;
        }
        try inline_(arena, &out, line, where);
    }
    return out.items;
}

/// A fence opening a line (three or more backticks or tildes), or null.
fn fenceOf(line: []const u8) ?[]const u8 {
    if (line.len < 3 or (line[0] != '`' and line[0] != '~')) return null;
    var n: usize = 0;
    while (n < line.len and line[n] == line[0]) n += 1;
    return if (n >= 3) line[0..n] else null;
}

/// A reference definition's line (`[x]: path "title"`, up to three spaces
/// in) with its target made absolute, or null for any other line.
fn definition(arena: std.mem.Allocator, line: []const u8, where: Where) !?[]const u8 {
    const indent = line.len - std.mem.trimStart(u8, line, " ").len;
    if (indent > 3 or indent >= line.len or line[indent] != '[') return null;
    const close = std.mem.indexOfPos(u8, line, indent, "]:") orelse return null;
    if (close == indent + 1) return null;
    var at = close + 2;
    while (at < line.len and (line[at] == ' ' or line[at] == '\t')) at += 1;
    if (at == line.len) return null;
    const bracketed = line[at] == '<';
    const start = if (bracketed) at + 1 else at;
    const end = if (bracketed)
        std.mem.indexOfScalarPos(u8, line, start, '>') orelse return null
    else
        std.mem.indexOfAnyPos(u8, line, start, " \t") orelse line.len;
    return try std.mem.concat(arena, u8, &.{ line[0..start], try absolute(arena, line[start..end], where), line[end..] });
}

/// A line's links and attributes made absolute, its code spans as they are.
fn inline_(arena: std.mem.Allocator, out: *std.ArrayList(u8), line: []const u8, where: Where) !void {
    var i: usize = 0;
    while (i < line.len) {
        if (line[i] == '`') {
            var n: usize = 0;
            while (i + n < line.len and line[i + n] == '`') n += 1;
            // A span closes at the same run of backticks; one unclosed is
            // backticks as they are.
            const close = closing(line, i + n, n) orelse i + n;
            try out.appendSlice(arena, line[i..close]);
            i = close;
            continue;
        }
        if (std.mem.startsWith(u8, line[i..], "](<")) {
            const start = i + 3;
            if (std.mem.indexOfScalarPos(u8, line, start, '>')) |end| {
                try out.appendSlice(arena, "](<");
                try out.appendSlice(arena, try absolute(arena, line[start..end], where));
                i = end;
                continue;
            }
        }
        if (std.mem.startsWith(u8, line[i..], "](")) {
            const start = i + 2;
            const end = std.mem.indexOfAnyPos(u8, line, start, ") ") orelse line.len;
            try out.appendSlice(arena, "](");
            try out.appendSlice(arena, try absolute(arena, line[start..end], where));
            i = end;
            continue;
        }
        if (attribute(line[i..])) |name| {
            const start = i + name.len;
            const end = std.mem.indexOfScalarPos(u8, line, start, '"') orelse line.len;
            try out.appendSlice(arena, name);
            try out.appendSlice(arena, try absolute(arena, line[start..end], where));
            i = end;
            continue;
        }
        try out.append(arena, line[i]);
        i += 1;
    }
}

/// Just past the run of exactly `n` backticks from `from` that closes a
/// code span, or null.
fn closing(line: []const u8, from: usize, n: usize) ?usize {
    var i = from;
    while (std.mem.indexOfScalarPos(u8, line, i, '`')) |at| {
        var m: usize = 0;
        while (at + m < line.len and line[at + m] == '`') m += 1;
        if (m == n) return at + m;
        i = at + m;
    }
    return null;
}

fn attribute(rest: []const u8) ?[]const u8 {
    for ([_][]const u8{ " src=\"", " srcset=\"", " href=\"" }) |name| {
        if (std.mem.startsWith(u8, rest, name)) return name;
    }
    return null;
}

/// A link's target as the storefront needs it: an anchor, or a URL with a
/// scheme, as it is; a path, the monorepo's file at `where`, its spaces
/// encoded.
fn absolute(arena: std.mem.Allocator, target: []const u8, where: Where) ![]const u8 {
    if (target.len == 0 or target[0] == '#' or target[0] == '/') return target;
    if (std.mem.indexOf(u8, target, "://") != null or std.mem.startsWith(u8, target, "mailto:")) return target;
    const hash = std.mem.indexOfScalar(u8, target, '#') orelse target.len;
    const resolved = try resolve(arena, where.part, target[0..hash]);
    const path = try std.mem.replaceOwned(u8, arena, resolved, " ", "%20");
    return if (image(path))
        std.fmt.allocPrint(arena, "https://raw.githubusercontent.com/{s}/{s}/{s}{s}", .{ where.repository, where.ref, path, target[hash..] })
    else
        std.fmt.allocPrint(arena, "https://github.com/{s}/blob/{s}/{s}{s}", .{ where.repository, where.ref, path, target[hash..] });
}

/// The part's directory joined with a relative path, `.` and `..`
/// resolved as a browser resolves them (WHATWG URL's path parsing: `\`
/// a separator too, and `%2e` a dot, so `%2e%2e/` climbs as `../` does);
/// a `..` past the repository's root, `PastRoot`.
fn resolve(arena: std.mem.Allocator, part: []const u8, relative: []const u8) ![]const u8 {
    var segments: std.ArrayList([]const u8) = .empty;
    try segments.append(arena, part);
    var rest = std.mem.splitAny(u8, relative, "/\\");
    while (rest.next()) |s| {
        if (s.len == 0 or dots(s) == 1) continue;
        if (dots(s) == 2) {
            _ = segments.pop() orelse return error.PastRoot;
            continue;
        }
        try segments.append(arena, s);
    }
    return std.mem.join(arena, "/", segments.items);
}

/// How many dots a path segment is, as a URL's path reads it (`.` or
/// `%2e`; `..`, `.%2e`, `%2e.`, or `%2e%2e`, either case), else 0.
fn dots(segment: []const u8) u2 {
    var n: u2 = 0;
    var i: usize = 0;
    while (i < segment.len) {
        if (n == 2) return 0;
        if (segment[i] == '.') {
            i += 1;
        } else if (segment.len - i >= 3 and std.ascii.eqlIgnoreCase(segment[i .. i + 3], "%2e")) {
            i += 3;
        } else return 0;
        n += 1;
    }
    return n;
}

fn image(path: []const u8) bool {
    for ([_][]const u8{ ".png", ".jpg", ".jpeg", ".gif", ".webp", ".svg" }) |ext| {
        if (std.ascii.endsWithIgnoreCase(path, ext)) return true;
    }
    return false;
}

test "links into the monorepo, images raw" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const where: Where = .{ .part = "cinematheque", .repository = "idiomatic/Ferry", .ref = "cinematheque-v0.2" };
    const out = try storefront(arena,
        \\# Cinematheque
        \\
        \\See [the guide](docs/guide.md#sources), [Ferry](../ferry/README.md), [Status](#status), and [releases](https://github.com/idiomatic/Cinematheque/releases).
        \\<img src="docs/screenshots/loop.webp" alt="x"><source srcset="docs/a.png">
        \\
    , where);
    try std.testing.expectEqualStrings(
        \\# Cinematheque
        \\
        \\<sub>Developed in [idiomatic/Ferry](https://github.com/idiomatic/Ferry/tree/cinematheque-v0.2/cinematheque), beside Ferry, which it's built on; this repository holds its releases.</sub>
        \\
        \\See [the guide](https://github.com/idiomatic/Ferry/blob/cinematheque-v0.2/cinematheque/docs/guide.md#sources), [Ferry](https://github.com/idiomatic/Ferry/blob/cinematheque-v0.2/ferry/README.md), [Status](#status), and [releases](https://github.com/idiomatic/Cinematheque/releases).
        \\<img src="https://raw.githubusercontent.com/idiomatic/Ferry/cinematheque-v0.2/cinematheque/docs/screenshots/loop.webp" alt="x"><source srcset="https://raw.githubusercontent.com/idiomatic/Ferry/cinematheque-v0.2/cinematheque/docs/a.png">
        \\
    , out);
}

test "reference definitions and bracketed paths, but not code" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const where: Where = .{ .part = "cinematheque", .repository = "idiomatic/Ferry", .ref = "main" };
    const out = try storefront(arena,
        \\See [the guide][guide], [notes](<docs/My Notes.md>), and `[x](docs/a.md)` or `` `[y](b.md)` ``.
        \\
        \\[guide]: docs/guide.md "The guide"
        \\  [logo]: <docs/logo one.png>
        \\[ferry]: https://github.com/idiomatic/Ferry
        \\
        \\````sh
        \\cat [z](docs/z.md)
        \\```
        \\[c](docs/c.md)
        \\````
        \\[d](docs/d.md)
    , where);
    try std.testing.expectEqualStrings(
        \\See [the guide][guide], [notes](<https://github.com/idiomatic/Ferry/blob/main/cinematheque/docs/My%20Notes.md>), and `[x](docs/a.md)` or `` `[y](b.md)` ``.
        \\
        \\[guide]: https://github.com/idiomatic/Ferry/blob/main/cinematheque/docs/guide.md "The guide"
        \\  [logo]: <https://raw.githubusercontent.com/idiomatic/Ferry/main/cinematheque/docs/logo%20one.png>
        \\[ferry]: https://github.com/idiomatic/Ferry
        \\
        \\````sh
        \\cat [z](docs/z.md)
        \\```
        \\[c](docs/c.md)
        \\````
        \\[d](https://github.com/idiomatic/Ferry/blob/main/cinematheque/docs/d.md)
    , out);
}

test "a path past the repository's root fails" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const where: Where = .{ .part = "cinematheque", .repository = "idiomatic/Ferry", .ref = "main" };
    try std.testing.expectEqualStrings("[up](https://github.com/idiomatic/Ferry/blob/main/AGENTS.md)", try storefront(arena, "[up](../AGENTS.md)", where));
    try std.testing.expectError(error.PastRoot, storefront(arena, "[up](../../AGENTS.md)", where));
    try std.testing.expectError(error.PastRoot, storefront(arena, "[up]: ../../../x.md", where));
    // Encoded dots and backslashes, as a browser resolves them.
    try std.testing.expectError(error.PastRoot, storefront(arena, "[up](%2e%2e/%2e%2e/x.md)", where));
    try std.testing.expectError(error.PastRoot, storefront(arena, "[up](.%2E/%2E./x.md)", where));
    try std.testing.expectError(error.PastRoot, storefront(arena, "[up](..\\..\\x.md)", where));
    try std.testing.expectError(error.PastRoot, storefront(arena, "[up](%2e/../%2e/../x.md)", where));
    try std.testing.expectEqualStrings("[up](https://github.com/idiomatic/Ferry/blob/main/ferry/x.md)", try storefront(arena, "[up](%2E%2e/ferry/%2e/x.md)", where));
    // Three dots, or a dot beside other text, is a name.
    try std.testing.expectEqualStrings("[n](https://github.com/idiomatic/Ferry/blob/main/cinematheque/.../%2e%2e%2e/.x/x%2e.md)", try storefront(arena, "[n](.../%2e%2e%2e/.x/x%2e.md)", where));
}

test "any part's README, and only a part's name" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const where: Where = .{ .part = "phonotheque", .repository = "idiomatic/Ferry", .ref = "main" };
    try std.testing.expectEqualStrings(
        \\# Phonotheque
        \\
        \\<sub>Developed in [idiomatic/Ferry](https://github.com/idiomatic/Ferry/tree/main/phonotheque), beside Ferry, which it's built on; this repository holds its releases.</sub>
        \\
        \\[AGENTS.md](https://github.com/idiomatic/Ferry/blob/main/phonotheque/AGENTS.md), [LICENSE](https://github.com/idiomatic/Ferry/blob/main/LICENSE)
    , try storefront(arena,
        \\# Phonotheque
        \\
        \\[AGENTS.md](AGENTS.md), [LICENSE](../LICENSE)
    , where));
    try std.testing.expect(validPart("phonotheque"));
    for ([_][]const u8{ "", ".", "..", "a/b", "/x", "a\\b" }) |bad| try std.testing.expect(!validPart(bad));
}
