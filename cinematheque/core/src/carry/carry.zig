//! What a person keeps, carried from one library to another: written out
//! (`exportTo`) as JSON, and read into another library (`importFrom`), as
//! when a library is begun again (its devices' identities made anew), the
//! titles found again by crawling, under the same keys.
//!
//! Carried: this person's private fields on every title (progress and
//! watched marks, but each device's own last position, as devices begin
//! again); this person's lists (each one's name, mode, and entries, the
//! first list's to the new library's first); and the library's sources on
//! servers, with their settings (devices' own folders and downloads, which
//! only their devices file, they add again themselves). Values as base64,
//! being the app's own bytes.

const std = @import("std");
const ferry = @import("ferry");
const freight = @import("freight");
const video = @import("../video/video.zig");
/// Freight over a collection, as Cinematheque gives it.
const freightOf = @import("../app/app.zig").freight;

const api = ferry.api;
const Collection = api.Collection;
const b64 = std.base64.standard;

/// The export's own version, refused if another.
pub const version = 1;

pub const Field = struct { name: []const u8, value: []const u8 };
pub const Keyed = struct { key: []const u8, fields: []const Field };
pub const Entry = struct { key: []const u8, value: []const u8 };
pub const List = struct { first: bool, name: []const u8, shared: bool, entries: []const Entry };
pub const Source = struct { url: []const u8, settings: []const Field };

pub const Export = struct {
    cinematheque_export: u32 = version,
    private: []const Keyed,
    lists: []const List,
    sources: []const Source,
};

/// What `collection` holds of this person's, as an export.
pub fn collect(c: *Collection, arena: std.mem.Allocator) !Export {
    var private: std.ArrayList(Keyed) = .empty;
    for (video.prefixes) |prefix| for (try c.scanAllPrivate(arena, prefix, &.{})) |e| {
        var fields: std.ArrayList(Field) = .empty;
        for (e.fields) |f| {
            // Each device's own last place: its device begins again.
            if (std.mem.startsWith(u8, f.name, "progress:")) continue;
            try fields.append(arena, .{ .name = f.name, .value = try encode(arena, f.value) });
        }
        if (fields.items.len > 0) try private.append(arena, .{ .key = e.key, .fields = fields.items });
    };
    var lists: std.ArrayList(List) = .empty;
    for (try c.lists(arena)) |l| {
        if (!l.mine) continue;
        const entries = try arena.alloc(Entry, l.entries.len);
        for (l.entries, entries) |e, *o| o.* = .{ .key = e.key, .value = try encode(arena, e.value) };
        try lists.append(arena, .{ .first = std.mem.eql(u8, l.id, api.first_list_id), .name = l.name, .shared = l.mode == .shared, .entries = entries });
    }
    var sources: std.ArrayList(Source) = .empty;
    for (try freight.api.sources(freightOf(c), arena)) |s| {
        if (s.origin != .server) continue;
        const settings = try arena.alloc(Field, s.settings.len);
        for (s.settings, settings) |f, *o| o.* = .{ .name = f.name, .value = f.value };
        try sources.append(arena, .{ .url = s.url, .settings = settings });
    }
    return .{ .private = private.items, .lists = lists.items, .sources = sources.items };
}

/// Writes `collection`'s export to `writer`, as JSON.
pub fn exportTo(c: *Collection, arena: std.mem.Allocator, writer: *std.Io.Writer) !void {
    try std.json.Stringify.value(try collect(c, arena), .{ .whitespace = .indent_1 }, writer);
    try writer.writeByte('\n');
}

/// What importing did.
pub const Imported = struct { keys: usize = 0, lists: usize = 0, entries: usize = 0, sources: usize = 0 };

/// Reads an export (`text`, JSON) into `collection`: its private fields
/// written (as now, so they win), its lists made or found by name (the first
/// list's into the first list), their entries set and modes, and sources
/// not there yet added.
pub fn importFrom(c: *Collection, arena: std.mem.Allocator, text: []const u8) !Imported {
    const e = try read(arena, text);
    var out: Imported = .{};
    var writes: std.ArrayList(api.Write) = .empty;
    for (e.private) |k| {
        for (k.fields) |f| try writes.append(arena, .{ .key = k.key, .field = f.name, .value = f.value });
        out.keys += 1;
    }
    var rest = writes.items;
    while (rest.len > 0) {
        const n = @min(rest.len, api.limits.batch_writes);
        try c.writePrivateFields(rest[0..n]);
        rest = rest[n..];
    }
    const existing = try c.lists(arena);
    for (e.lists) |l| {
        const id = if (l.first) api.first_list_id else for (existing) |x| {
            if (x.mine and std.mem.eql(u8, x.name, l.name)) break x.id;
        } else try c.createList(arena, l.name);
        if (l.first) try c.renameList(id, l.name);
        for (l.entries) |entry| {
            try c.setListEntry(id, entry.key, entry.value);
            out.entries += 1;
        }
        if (l.shared) try c.setListMode(id, .shared);
        out.lists += 1;
    }
    const held = try freight.api.sources(freightOf(c), arena);
    for (e.sources) |s| {
        const there = for (held) |h| {
            if (std.mem.eql(u8, h.url, s.url)) break true;
        } else false;
        if (there) continue;
        const settings = try arena.alloc(freight.api.Setting, s.settings.len);
        for (s.settings, settings) |f, *o| o.* = .{ .name = f.name, .value = f.value };
        try freight.api.addSource(freightOf(c), s.url, settings);
        out.sources += 1;
    }
    return out;
}

/// An export (`text`, JSON), its values decoded, so a bad one is refused
/// (`error.BadExport`) before anything's written.
pub fn read(arena: std.mem.Allocator, text: []const u8) !Export {
    const e = std.json.parseFromSliceLeaky(Export, arena, text, .{ .ignore_unknown_fields = true }) catch return error.BadExport;
    if (e.cinematheque_export != version) return error.BadExport;
    const private = try arena.alloc(Keyed, e.private.len);
    for (e.private, private) |k, *o| {
        const fields = try arena.alloc(Field, k.fields.len);
        for (k.fields, fields) |f, *d| d.* = .{ .name = f.name, .value = try decode(arena, f.value) };
        o.* = .{ .key = k.key, .fields = fields };
    }
    const lists = try arena.alloc(List, e.lists.len);
    for (e.lists, lists) |l, *o| {
        const entries = try arena.alloc(Entry, l.entries.len);
        for (l.entries, entries) |x, *d| d.* = .{ .key = x.key, .value = try decode(arena, x.value) };
        o.* = l;
        o.entries = entries;
    }
    return .{ .private = private, .lists = lists, .sources = e.sources };
}

fn encode(arena: std.mem.Allocator, bytes: []const u8) ![]const u8 {
    const out = try arena.alloc(u8, b64.Encoder.calcSize(bytes.len));
    return b64.Encoder.encode(out, bytes);
}

fn decode(arena: std.mem.Allocator, text: []const u8) ![]const u8 {
    const out = try arena.alloc(u8, b64.Decoder.calcSizeForSlice(text) catch return error.BadExport);
    b64.Decoder.decode(out, text) catch return error.BadExport;
    return out;
}

const Fixture = @import("../fixture.zig").Fixture;

test "a person's progress, watched marks, lists, and sources carried to another library" {
    const io = std.testing.io;
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const from = try Fixture.open(io);
    defer from.close();
    try from.c.setProgress("t/m/alien/1979/v/-", "3600\t7020");
    try from.c.setPrivateField("t/s/firefly/-/e/s01e01", "finished", "1");
    try from.c.setListEntry(api.first_list_id, "t/m/alien/1979", "1");
    const kept = try from.c.createList(arena, "Kept");
    try from.c.setListEntry(kept, "t/s/firefly/-#1", "1");
    try freight.api.addSource(freightOf(from.c), "http://hal.local/Video/", &.{.{ .name = "skip", .value = "," }});
    var written: std.Io.Writer.Allocating = .init(arena);
    try exportTo(from.c, arena, &written.writer);

    const to = try Fixture.open(io);
    defer to.close();
    const got = try importFrom(to.c, arena, written.written());
    try std.testing.expectEqual(@as(usize, 2), got.keys);
    try std.testing.expectEqual(@as(usize, 1), got.sources);
    try std.testing.expectEqualStrings("3600\t7020", (try to.c.progress(arena, "t/m/alien/1979/v/-")).place.?);
    try std.testing.expectEqualStrings("1", (try to.c.getPrivateFields(arena, "t/s/firefly/-/e/s01e01"))[0].value);
    var found_kept = false;
    for (try to.c.lists(arena)) |l| {
        if (std.mem.eql(u8, l.id, api.first_list_id)) try std.testing.expectEqualStrings("t/m/alien/1979", l.entries[0].key);
        if (std.mem.eql(u8, l.name, "Kept")) {
            found_kept = true;
            try std.testing.expectEqualStrings("t/s/firefly/-#1", l.entries[0].key);
        }
    }
    try std.testing.expect(found_kept);
    const sources = try freight.api.sources(freightOf(to.c), arena);
    try std.testing.expectEqualStrings("http://hal.local/Video/", sources[0].url);
    // Again: nothing doubled.
    _ = try importFrom(to.c, arena, written.written());
    try std.testing.expectEqual(@as(usize, 1), (try freight.api.sources(freightOf(to.c), arena)).len);
    try std.testing.expectError(error.BadExport, importFrom(to.c, arena, "{}"));
}

test "fuzz: any export (a file to import) reads as one or is refused" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    try std.testing.fuzz({}, fuzzRead, .{ .corpus = try @import("../fuzz.zig").seeds(arena_state.allocator(), &.{
        \\{"cinematheque_export":1,"private":[{"key":"t/m/alien/1979/v/-","fields":[{"name":"finished","value":"MQ=="},{"name":"position","value":"MzYwMA=="}]}],
        \\"lists":[{"first":true,"name":"Watchlist","shared":false,"entries":[{"key":"t/m/alien/1979","value":"MQ=="}]},{"first":false,"name":"Kept","shared":true,"entries":[{"key":"t/s/firefly/-#1","value":"dwlTZXJlbml0eQk="}]}],
        \\"sources":[{"url":"http://hal.local/Video/","settings":[{"name":"skip","value":","}]}]}
        ,
        \\{"cinematheque_export":1,"private":[],"lists":[],"sources":[]}
        ,
    }) });
}

fn fuzzRead(_: void, smith: *std.testing.Smith) !void {
    var buf: [4096]u8 = undefined;
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    _ = read(arena_state.allocator(), @import("../fuzz.zig").bytes(smith, &buf)) catch |err| switch (err) {
        error.BadExport, error.OutOfMemory => return,
    };
}
