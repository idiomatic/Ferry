//! Each app's Help menu against its guide, checked by `zig build check`:
//! every topic's anchor is a heading's in the guide, by GitHub's anchor
//! rules, and its title that heading's text, so the menu and the guide keep
//! in step.
//!
//!   help-topics ROOT
//!
//! ROOT is the repository's top. Each of `files` (an app's topics, in
//! Swift) gives its guide's path (`path: "…"`, from ROOT) and its topics,
//! one a line: `HelpTopic("Title")` for the guide's top, first, else
//! `HelpTopic("Title", anchor: "anchor")`. It prints each mismatch to
//! stderr, `<file>: <title>: …`, and exits 1 if there are any; else 0.
//!
//! Anchors as GitHub makes them of a heading: its text without markup,
//! lowercased, punctuation dropped but hyphens and underscores, each space
//! a hyphen; a repeated one given `-1`, `-2`, … Headings in fenced code
//! aren't headings.

const std = @import("std");
const Io = std.Io;

/// The apps' topics, from the repository's top.
const files = [_][]const u8{
    "cinematheque/apple/Cinematheque/macOS/HelpTopics.swift",
    "phonotheque/apple/Phonotheque/App/HelpTopics.swift",
};

pub fn main(init: std.process.Init) !u8 {
    const arena = init.arena.allocator();
    const io = init.io;
    const args = try init.minimal.args.toSlice(arena);
    if (args.len != 2) {
        std.debug.print("usage: help-topics ROOT\n", .{});
        return 2;
    }
    var root = try Io.Dir.cwd().openDir(io, args[1], .{});
    defer root.close(io);
    var stderr_buffer: [1024]u8 = undefined;
    var stderr = Io.File.stderr().writer(io, &stderr_buffer);
    const out = &stderr.interface;
    var failed = false;
    for (files) |file| {
        const swift = try root.readFileAlloc(io, file, arena, .limited(1 << 20));
        const topics = parseTopics(arena, swift) catch |err| {
            try out.print("{s}: can't read its topics: {t}\n", .{ file, err });
            failed = true;
            continue;
        };
        const guide = root.readFileAlloc(io, topics.guide, arena, .limited(1 << 22)) catch |err| {
            try out.print("{s}: can't read its guide, {s}: {t}\n", .{ file, topics.guide, err });
            failed = true;
            continue;
        };
        if (try check(arena, file, topics.list, try headings(arena, guide), out)) failed = true;
    }
    try out.flush();
    return @intFromBool(failed);
}

const Topic = struct { title: []const u8, anchor: ?[]const u8 };
const Topics = struct { guide: []const u8, list: []const Topic };

/// The guide's path and the topics `swift` declares.
fn parseTopics(arena: std.mem.Allocator, swift: []const u8) !Topics {
    const guide = blk: {
        const at = std.mem.indexOf(u8, swift, "path: \"") orelse return error.NoGuidePath;
        var s = Scanner{ .text = swift, .at = at + "path: ".len };
        break :blk try s.string();
    };
    var list: std.ArrayList(Topic) = .empty;
    var from: usize = 0;
    while (std.mem.indexOfPos(u8, swift, from, "HelpTopic(\"")) |at| {
        var s = Scanner{ .text = swift, .at = at + "HelpTopic(".len };
        const title = try s.string();
        var anchor: ?[]const u8 = null;
        if (s.take(", anchor: ")) anchor = try s.string();
        if (!s.take(")")) return error.UnexpectedTopicForm;
        try list.append(arena, .{ .title = title, .anchor = anchor });
        from = s.at;
    }
    if (list.items.len == 0) return error.NoTopics;
    return .{ .guide = guide, .list = list.items };
}

const Scanner = struct {
    text: []const u8,
    at: usize,

    /// A string literal without escapes or interpolation.
    fn string(s: *Scanner) ![]const u8 {
        if (!s.take("\"")) return error.ExpectedString;
        const end = std.mem.indexOfScalarPos(u8, s.text, s.at, '"') orelse return error.UnterminatedString;
        const value = s.text[s.at..end];
        if (std.mem.indexOfAny(u8, value, "\\\n") != null) return error.StringWithEscapes;
        s.at = end + 1;
        return value;
    }

    fn take(s: *Scanner, what: []const u8) bool {
        if (!std.mem.startsWith(u8, s.text[s.at..], what)) return false;
        s.at += what.len;
        return true;
    }
};

const Heading = struct { text: []const u8, anchor: []const u8 };

/// The guide's headings, their text without markup, and their anchors.
fn headings(arena: std.mem.Allocator, markdown: []const u8) ![]const Heading {
    var list: std.ArrayList(Heading) = .empty;
    var counts: std.StringHashMapUnmanaged(usize) = .empty;
    var fence: ?[]const u8 = null;
    var lines = std.mem.splitScalar(u8, markdown, '\n');
    while (lines.next()) |raw| {
        const line = std.mem.trimEnd(u8, raw, "\r");
        const lead = std.mem.trimStart(u8, line, " ");
        if (fence) |f| {
            if (std.mem.startsWith(u8, lead, f)) fence = null;
            continue;
        }
        if (std.mem.startsWith(u8, lead, "```")) fence = "```" else if (std.mem.startsWith(u8, lead, "~~~")) fence = "~~~";
        if (fence != null or line.len - lead.len > 3) continue;
        const hashes = std.mem.indexOfNone(u8, lead, "#") orelse continue;
        if (hashes == 0 or hashes > 6 or lead[hashes] != ' ') continue;
        const text = try plain(arena, std.mem.trim(u8, std.mem.trimEnd(u8, std.mem.trim(u8, lead[hashes..], " "), "#"), " "));
        const base = try slug(arena, text);
        const seen = try counts.getOrPut(arena, base);
        const anchor = if (seen.found_existing) try std.fmt.allocPrint(arena, "{s}-{d}", .{ base, seen.value_ptr.* }) else base;
        seen.value_ptr.* = if (seen.found_existing) seen.value_ptr.* + 1 else 1;
        try list.append(arena, .{ .text = text, .anchor = anchor });
    }
    return list.items;
}

/// A heading's text as shown: links by their text, without emphasis or
/// code marks.
fn plain(arena: std.mem.Allocator, text: []const u8) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    while (i < text.len) : (i += 1) {
        const c = text[i];
        if (c == ']' and i + 1 < text.len and text[i + 1] == '(') {
            i = std.mem.indexOfScalarPos(u8, text, i, ')') orelse text.len;
            continue;
        }
        if (c == '[' or c == '`' or c == '*') continue;
        try out.append(arena, c);
    }
    return out.items;
}

/// Punctuation outside ASCII that GitHub drops from an anchor.
const wide_punctuation = [_][]const u8{ "’", "‘", "“", "”", "…", "–", "—", "›", "‹", "«", "»", "·" };

/// GitHub's anchor for a heading's text.
fn slug(arena: std.mem.Allocator, text: []const u8) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    outer: while (i < text.len) {
        const c = text[i];
        if (c >= 0x80) {
            for (wide_punctuation) |p| if (std.mem.startsWith(u8, text[i..], p)) {
                i += p.len;
                continue :outer;
            };
            try out.append(arena, c);
        } else if (std.ascii.isAlphanumeric(c) or c == '-' or c == '_') {
            try out.append(arena, std.ascii.toLower(c));
        } else if (c == ' ') {
            try out.append(arena, '-');
        }
        i += 1;
    }
    return out.items;
}

/// Writes each of `topics`' mismatches with `guide`'s headings to `out`,
/// saying whether there were any.
fn check(arena: std.mem.Allocator, file: []const u8, topics: []const Topic, guide: []const Heading, out: *Io.Writer) !bool {
    var failed = false;
    var anchors: std.StringHashMapUnmanaged(void) = .empty;
    for (topics, 0..) |topic, i| {
        const anchor = topic.anchor orelse {
            if (i != 0) {
                try out.print("{s}: {s}: only the first topic, the guide's top, has no anchor\n", .{ file, topic.title });
                failed = true;
            }
            continue;
        };
        if (i == 0) {
            try out.print("{s}: {s}: the first topic is the guide's top, with no anchor\n", .{ file, topic.title });
            failed = true;
        }
        if ((try anchors.getOrPut(arena, anchor)).found_existing) {
            try out.print("{s}: {s}: #{s} is another topic's too\n", .{ file, topic.title, anchor });
            failed = true;
        }
        const heading = for (guide) |h| {
            if (std.mem.eql(u8, h.anchor, anchor)) break h;
        } else {
            try out.print("{s}: {s}: no heading in its guide has the anchor #{s}\n", .{ file, topic.title, anchor });
            failed = true;
            continue;
        };
        if (!std.mem.eql(u8, heading.text, topic.title)) {
            try out.print("{s}: {s}: its heading, #{s}, says \"{s}\"\n", .{ file, topic.title, anchor, heading.text });
            failed = true;
        }
    }
    return failed;
}

const testing = std.testing;

test "anchors are GitHub's" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    try testing.expectEqualStrings("naming-your-files-and-folders", try slug(arena, "Naming Your Files and Folders"));
    try testing.expectEqualStrings("whats-new-in-01", try slug(arena, "What’s New in 0.1?"));
    try testing.expectEqualStrings("a--b", try slug(arena, "A – B"));
    try testing.expectEqualStrings("cli_readmemd", try slug(arena, "cli_README.md"));
    const found = try headings(arena,
        \\# Hal Help
        \\## Getting Started
        \\```
        \\## Not a heading
        \\```
        \\### Using [`hal`](cli/README.md) *at once* ##
        \\## Getting Started
        \\    ## indented code
        \\#hashtag
    );
    try testing.expectEqual(4, found.len);
    try testing.expectEqualStrings("hal-help", found[0].anchor);
    try testing.expectEqualStrings("Using hal at once", found[2].text);
    try testing.expectEqualStrings("using-hal-at-once", found[2].anchor);
    try testing.expectEqualStrings("getting-started-1", found[3].anchor);
}

const swift_topics =
    \\        HelpGuide(path: "hal/docs/guide.md", revision: "")
    \\    static let hal: [HelpTopic] = [
    \\        HelpTopic("Hal Help"),
    \\        HelpTopic("Getting Started", anchor: "getting-started"),
    \\        HelpTopic("Pod Bay Doors", anchor: "pod-bay-doors"),
    \\    ]
;

fn run(arena: std.mem.Allocator, swift: []const u8, guide: []const u8) !struct { bool, []const u8 } {
    const topics = try parseTopics(arena, swift);
    var said: Io.Writer.Allocating = .init(arena);
    const failed = try check(arena, "HelpTopics.swift", topics.list, try headings(arena, guide), &said.writer);
    return .{ failed, said.written() };
}

test "topics read from Swift" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const topics = try parseTopics(arena_state.allocator(), swift_topics);
    try testing.expectEqualStrings("hal/docs/guide.md", topics.guide);
    try testing.expectEqual(3, topics.list.len);
    try testing.expectEqual(null, topics.list[0].anchor);
    try testing.expectEqualStrings("pod-bay-doors", topics.list[2].anchor.?);
    try testing.expectError(error.UnexpectedTopicForm, parseTopics(arena_state.allocator(), "path: \"g\" HelpTopic(\"A\", anchor: \"a\", x)"));
    try testing.expectError(error.NoTopics, parseTopics(arena_state.allocator(), "path: \"g\""));
}

test "topics matching their guide pass" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const failed, const said = try run(arena_state.allocator(), swift_topics, "# Hal\n## Getting Started\n## Pod Bay Doors\n");
    try testing.expectEqualStrings("", said);
    try testing.expect(!failed);
}

test "a broken anchor fails" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const failed, const said = try run(arena_state.allocator(), swift_topics, "# Hal\n## Getting Started\n## The Pod Bay Doors\n");
    try testing.expect(failed);
    try testing.expectEqualStrings("HelpTopics.swift: Pod Bay Doors: no heading in its guide has the anchor #pod-bay-doors\n", said);
}

test "a heading renamed fails" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const failed, const said = try run(arena_state.allocator(), swift_topics, "# Hal\n## Getting started\n## Pod Bay Doors\n");
    try testing.expect(failed);
    try testing.expectEqualStrings("HelpTopics.swift: Getting Started: its heading, #getting-started, says \"Getting started\"\n", said);
}
