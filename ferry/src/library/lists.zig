//! A person's lists (a Watchlist, Favorites), private as their progress
//! is: `private/<person>/lists`, a field per list's ID naming it (empty once
//! deleted, for good), and each list's entries at `private/<person>/list/<id>`, a
//! field per entry's key (any string its app puts there, under its content
//! types' prefixes, opaque to Ferry), its value the app's too (`1`, or
//! what it keeps of one not yet in the collection), empty once off it. The
//! Watchlist, the first, is a list like any other, but keeps its entries at
//! `private/<person>/watchlist` (its ID `watchlist`, as first stored), and is
//! named as its app names it (`App.first_list`) until renamed.
//!
//! A list shared with every member moves its entries to a public key of
//! its own, `lists/<owner>/<id>`, beside its `name`, which other devices admit
//! only from its owner's devices; its owner's private index still names it.
//! Its mode is a log of changes (`mode:<random>`, `shared` or `private`,
//! each written once), the latest-written current, so a mode as of any
//! write's clock can be told however they arrive. Made private again, its
//! entries go back, and the public copy is emptied: other devices hold what
//! they received, so unsharing hides a list, it doesn't recall it.
//!
//! A collaborative list is a shared one every member changes the entries
//! of: each puts theirs at a key of their own, `lists/<member>/c/<owner>/<id>`,
//! which every device admits from that member's devices as it does any
//! `lists/<person>/…`, so no device turns a change away for arriving before
//! the mode allowing it. Read, while it's collaborative, an entry is the
//! newest of the owner's and every member's writes of it (by clock, then
//! key). Only its owner names, deletes, or changes its mode; made shared or
//! private again, the entries as merged are written back to the owner's own
//! key first, so what members put on it stays.

const std = @import("std");
const Io = std.Io;
const replica_ = @import("../replica/replica.zig");
const Replica = replica_.Replica;
const names_ = @import("names.zig");
const keys = @import("keys.zig");
const testkit = @import("../testkit.zig");

/// The first list's ID, as its entries were first stored.
pub const first_list_id = "watchlist";

/// A name's most bytes: a list's name is a word or two.
const max_name = 200;
/// An entry's key's most bytes.
const max_entry = 1024;

pub const List = struct {
    /// Its ID; another member's, `<owner>/<id>`, as each person has a
    /// Watchlist.
    id: []const u8,
    name: []const u8,
    /// Its owner's person ID, in hex.
    owner: []const u8,
    /// Another member's name, as everyone sees it, if set.
    ownerName: []const u8 = "",
    /// Whether it's this person's own, which only they change.
    mine: bool = true,
    /// Whether it's its owner's alone, or every member sees it.
    mode: Mode = .private,
    /// What's on it, in key order.
    entries: []const Entry,
};

/// An entry on a list: its key, and its value, the app's own (`1`, say).
pub const Entry = struct {
    key: []const u8,
    value: []const u8,
};

/// Who sees a list, and who changes it: its owner alone, every member
/// seeing it, or every member changing its entries too, as its mode's log
/// names it (`private`, `shared`, `collaborative`).
pub const Mode = enum { private, shared, collaborative };

/// This person's lists, then other members' shared ones, each by name.
pub fn lists(replica: *Replica, arena: std.mem.Allocator, first_name: []const u8) ![]const List {
    var out: std.ArrayList(List) = .empty;
    const me = try arena.dupe(u8, &std.fmt.bytesToHex(replica.personId(), .lower));
    var named_watchlist = false;
    const s = try replica.db.prepare("SELECT field, value FROM winners WHERE key = ?1");
    defer s.finalize();
    try s.bind(.{try key(replica, arena, null)});
    while (try s.step()) {
        const id = try arena.dupe(u8, s.blob(0));
        if (std.mem.eql(u8, id, first_list_id)) named_watchlist = true;
        if (s.blob(1).len == 0 or !validId(id)) continue;
        try out.append(arena, .{ .id = id, .name = try arena.dupe(u8, s.blob(1)), .owner = me, .entries = &.{} });
    }
    if (!named_watchlist) try out.append(arena, .{ .id = first_list_id, .name = first_name, .owner = me, .entries = &.{} });
    for (out.items) |*l| {
        l.mode = try modeOf(replica, try public(arena, me, l.id));
        l.entries = switch (l.mode) {
            .private => try listed(replica, arena, try key(replica, arena, l.id)),
            .shared => try listed(replica, arena, try public(arena, me, l.id)),
            .collaborative => try merged(replica, arena, me, l.id),
        };
    }
    sort(out.items);
    const mine = out.items.len;
    try others(replica, arena, me, &out);
    sort(out.items[mine..]);
    return out.items;
}

fn sort(items: []List) void {
    std.mem.sort(List, items, {}, struct {
        fn less(_: void, a: List, b: List) bool {
            return std.ascii.lessThanIgnoreCase(a.name, b.name) or (std.ascii.eqlIgnoreCase(a.name, b.name) and std.mem.lessThan(u8, a.id, b.id));
        }
    }.less);
}

/// Other members' shared and collaborative lists, named.
fn others(replica: *Replica, arena: std.mem.Allocator, me: []const u8, out: *std.ArrayList(List)) !void {
    const members = try replica.members(arena);
    const names = try names_.names(replica, arena);
    const s = try replica.db.prepare("SELECT value, key FROM winners WHERE key >= '" ++ keys.lists ++ "' AND key < '" ++ keys.past(keys.lists) ++ "' AND field = 'name' AND length(value) > 0");
    defer s.finalize();
    while (try s.step()) {
        const k = try arena.dupe(u8, s.blob(1));
        const parsed = parsePublic(k) orelse continue;
        if (std.mem.eql(u8, parsed.owner, me)) continue;
        const owner = replica_.parseHex(parsed.owner) orelse continue;
        for (members) |m| {
            if (std.mem.eql(u8, &m, &owner)) break;
        } else continue;
        const mode = try modeOf(replica, k);
        const on = switch (mode) {
            .private => continue,
            .shared => try listed(replica, arena, k),
            .collaborative => try merged(replica, arena, parsed.owner, parsed.id),
        };
        try out.append(arena, .{
            .id = k[keys.lists.len..],
            .name = try arena.dupe(u8, s.blob(0)),
            .owner = parsed.owner,
            .ownerName = names_.nameOf(names, parsed.owner) orelse "",
            .mine = false,
            .mode = mode,
            .entries = on,
        });
    }
}

/// Sets a list of this person's to `mode`: its entries, as they read now
/// (a collaborative one's merged), moved where its mode keeps them (a
/// private list's to its private key; else the public one, those no longer
/// on it emptied there), written before what they left is emptied, so a
/// failure between leaves them in both, not neither; then the mode's log.
pub fn setMode(io: Io, replica: *Replica, arena: std.mem.Allocator, wall_ms: u64, id: []const u8, mode: Mode) !void {
    const list = try own(replica, arena, id);
    if (list.mode == mode) return;
    const public_key = try public(arena, list.owner, id);
    const private_key = try key(replica, arena, id);
    var now: std.ArrayList([2][]const u8) = .empty;
    for (list.entries) |e| try now.append(arena, .{ e.key, e.value });
    switch (mode) {
        .private => {
            try writePrivate(replica, wall_ms, private_key, now.items);
            try writePublic(replica, wall_ms, public_key, &.{ .{ "name", "" }, .{ try newMode(io, arena), @tagName(mode) } }, try emptied(arena, try entries(replica, arena, public_key)));
        },
        .shared, .collaborative => {
            // What the public key holds that's no longer on it (taken off
            // by a member, while it was collaborative), emptied.
            var off: std.ArrayList([2][]const u8) = .empty;
            for (try entries(replica, arena, public_key)) |f| {
                for (now.items) |n| {
                    if (std.mem.eql(u8, n[0], f[0])) break;
                } else try off.append(arena, .{ f[0], "" });
            }
            try writePublic(replica, wall_ms, public_key, &.{ .{ "name", list.name }, .{ try newMode(io, arena), @tagName(mode) } }, try std.mem.concat(arena, [2][]const u8, &.{ now.items, off.items }));
            if (list.mode == .private) try writePrivate(replica, wall_ms, private_key, try emptied(arena, now.items));
        },
    }
}

/// A field of the mode's log, written once: `mode:` and a random suffix.
fn newMode(io: Io, arena: std.mem.Allocator) ![]const u8 {
    var bytes: [8]u8 = undefined;
    io.random(&bytes);
    return std.fmt.allocPrint(arena, "mode:{s}", .{std.fmt.bytesToHex(bytes, .lower)});
}

/// A list's public key's latest mode; private if it has none.
fn modeOf(replica: *Replica, public_key: []const u8) !Mode {
    const s = try replica.db.prepare(
        \\SELECT value FROM winners WHERE key = ?1 AND field >= 'mode:' AND field < 'mode;'
        \\  ORDER BY hlc DESC, field DESC LIMIT 1
    );
    defer s.finalize();
    try s.bind(.{public_key});
    if (!try s.step()) return .private;
    // Admission takes no other (see `validPublicField`).
    return std.meta.stringToEnum(Mode, s.blob(0)) orelse error.Malformed;
}

/// A list key's entries' fields and values.
fn entries(replica: *Replica, arena: std.mem.Allocator, k: []const u8) ![]const [2][]const u8 {
    var out: std.ArrayList([2][]const u8) = .empty;
    for (try listed(replica, arena, k)) |e| try out.append(arena, .{ e.key, e.value });
    return out.items;
}

fn emptied(arena: std.mem.Allocator, fields: []const [2][]const u8) ![]const [2][]const u8 {
    const out = try arena.alloc([2][]const u8, fields.len);
    for (fields, out) |f, *o| o.* = .{ f[0], "" };
    return out;
}

/// Writes `fields` of a private key, in batches, as a write takes at most
/// so many, and so much.
fn writePrivate(replica: *Replica, wall_ms: u64, k: []const u8, fields: []const [2][]const u8) !void {
    var at: usize = 0;
    while (at < fields.len) {
        var n: usize = 0;
        var text: usize = 0;
        while (at + n < fields.len and n < 512) : (n += 1) {
            const size = k.len + fields[at + n][0].len + fields[at + n][1].len;
            if (n > 0 and text + size > replica_.max_batch_bytes) break;
            text += size;
        }
        try replica.writePrivate(wall_ms, k, fields[at..][0..n]);
        at += n;
    }
}

/// Writes `first`, then `fields`, of a public key, together.
fn writePublic(replica: *Replica, wall_ms: u64, k: []const u8, first: []const [2][]const u8, fields: []const [2][]const u8) !void {
    try replica.begin();
    errdefer replica.rollback();
    for (first) |f| try replica.write(wall_ms, k, f[0], f[1]);
    for (fields) |f| try replica.write(wall_ms, k, f[0], f[1]);
    try replica.commit();
}

/// Writes fields of a list's entries, where they are: an own list's at its
/// key, private or public; another member's collaborative one's at this
/// person's own key for it.
pub fn writeEntries(replica: *Replica, arena: std.mem.Allocator, wall_ms: u64, list: List, fields: []const [2][]const u8) !void {
    if (!list.mine) {
        if (list.mode != .collaborative) return error.ReadOnly;
        const me = std.fmt.bytesToHex(replica.personId(), .lower);
        const own_id = list.id[list.owner.len + 1 ..];
        return writePublic(replica, wall_ms, try contribution(arena, &me, list.owner, own_id), &.{}, fields);
    }
    switch (list.mode) {
        .private => try writePrivate(replica, wall_ms, try key(replica, arena, list.id), fields),
        .shared, .collaborative => try writePublic(replica, wall_ms, try public(arena, list.owner, list.id), &.{}, fields),
    }
}

/// Makes a list, empty, returning its ID.
pub fn create(io: Io, replica: *Replica, arena: std.mem.Allocator, wall_ms: u64, name: []const u8) ![]const u8 {
    const n = try checkName(name);
    var bytes: [8]u8 = undefined;
    io.random(&bytes);
    const id = try arena.dupe(u8, &std.fmt.bytesToHex(bytes, .lower));
    try replica.writePrivate(wall_ms, try key(replica, arena, null), &.{.{ id, n }});
    return id;
}

pub fn rename(replica: *Replica, arena: std.mem.Allocator, wall_ms: u64, id: []const u8, name: []const u8) !void {
    const n = try checkName(name);
    const list = try own(replica, arena, id);
    try replica.writePrivate(wall_ms, try key(replica, arena, null), &.{.{ id, n }});
    if (list.mode != .private) try writePublic(replica, wall_ms, try public(arena, list.owner, id), &.{.{ "name", n }}, &.{});
}

/// Deletes a list, for good: its name emptied, so no device brings it
/// back, and its entries taken off it.
pub fn remove(replica: *Replica, arena: std.mem.Allocator, wall_ms: u64, id: []const u8) !void {
    const list = try own(replica, arena, id);
    try replica.writePrivate(wall_ms, try key(replica, arena, null), &.{.{ id, "" }});
    var off: std.ArrayList([2][]const u8) = .empty;
    for (list.entries) |e| try off.append(arena, .{ e.key, "" });
    // A shared one's name emptied too, so other members' devices drop it.
    if (list.mode != .private)
        try writePublic(replica, wall_ms, try public(arena, list.owner, id), &.{.{ "name", "" }}, off.items)
    else
        try writePrivate(replica, wall_ms, try key(replica, arena, id), off.items);
}

/// Puts an entry on a list, its value the app's (`1`, say), or takes it
/// off (an empty value): one of this person's, or another member's
/// collaborative one (`<owner>/<id>`).
pub fn setEntry(replica: *Replica, arena: std.mem.Allocator, wall_ms: u64, id: []const u8, entry: []const u8, value: []const u8) !void {
    if (!validEntry(entry)) return error.InvalidArgument;
    const list = for (try lists(replica, arena, "")) |l| {
        if (std.mem.eql(u8, l.id, id)) break l;
    } else return error.NotFound;
    try writeEntries(replica, arena, wall_ms, list, &.{.{ entry, value }});
}

/// Whether a field names an entry: neither a list's `name` nor its mode's
/// log, and of a key's length.
fn validEntry(field: []const u8) bool {
    return field.len > 0 and field.len <= max_entry and !std.mem.eql(u8, field, "name") and !std.mem.startsWith(u8, field, "mode:");
}

/// One of this person's own lists, which only they change.
pub fn own(replica: *Replica, arena: std.mem.Allocator, id: []const u8) !List {
    // Found by ID, its name unread.
    for (try lists(replica, arena, "")) |l| if (l.mine and std.mem.eql(u8, l.id, id)) return l;
    return error.NotFound;
}

/// The entries at a list's key, private or public, in key order.
fn listed(replica: *Replica, arena: std.mem.Allocator, k: []const u8) ![]const Entry {
    var out: std.ArrayList(Entry) = .empty;
    const s = try replica.db.prepare("SELECT field, value FROM winners WHERE key = ?1 AND length(value) > 0 ORDER BY field");
    defer s.finalize();
    try s.bind(.{k});
    while (try s.step()) {
        if (!validEntry(s.blob(0))) continue;
        try out.append(arena, .{ .key = try arena.dupe(u8, s.blob(0)), .value = try arena.dupe(u8, s.blob(1)) });
    }
    return out.items;
}

/// A collaborative list's entries as they read: for each, the newest of its
/// owner's write (at the public key) and every member's (at theirs, by
/// clock, then key, so every device picks alike), those with a value.
fn merged(replica: *Replica, arena: std.mem.Allocator, owner: []const u8, id: []const u8) ![]const Entry {
    const public_key = try public(arena, owner, id);
    const suffix = try std.fmt.allocPrint(arena, "/c/{s}/{s}", .{ owner, id });
    var newest: std.StringArrayHashMapUnmanaged(struct { value: []const u8, hlc: i64, key: []const u8 }) = .empty;
    const s = try replica.db.prepare("SELECT key, field, value, hlc FROM winners WHERE key >= '" ++ keys.lists ++ "' AND key < '" ++ keys.past(keys.lists) ++ "' AND (key = ?1 OR substr(key, -length(?2)) = ?2)");
    defer s.finalize();
    try s.bind(.{ public_key, suffix });
    while (try s.step()) {
        const k = s.blob(0);
        if (!std.mem.eql(u8, k, public_key)) {
            const c = parseContribution(k) orelse continue;
            if (!std.mem.eql(u8, c.owner, owner) or !std.mem.eql(u8, c.id, id)) continue;
        }
        const field = s.blob(1);
        if (!validEntry(field)) continue;
        const hlc = s.int(3);
        const gop = try newest.getOrPut(arena, try arena.dupe(u8, field));
        if (gop.found_existing and (gop.value_ptr.hlc > hlc or gop.value_ptr.hlc == hlc and std.mem.order(u8, gop.value_ptr.key, k) != .lt)) continue;
        gop.value_ptr.* = .{ .value = try arena.dupe(u8, s.blob(2)), .hlc = hlc, .key = try arena.dupe(u8, k) };
    }
    var out: std.ArrayList(Entry) = .empty;
    for (newest.keys(), newest.values()) |field, v| if (v.value.len > 0) try out.append(arena, .{ .key = field, .value = v.value });
    std.mem.sort(Entry, out.items, {}, struct {
        fn less(_: void, a: Entry, b: Entry) bool {
            return std.mem.lessThan(u8, a.key, b.key);
        }
    }.less);
    return out.items;
}

/// The lists' names' key (no `id`), or a list's entries'.
fn key(replica: *Replica, arena: std.mem.Allocator, id: ?[]const u8) ![]const u8 {
    const person = std.fmt.bytesToHex(replica.personId(), .lower);
    const list = id orelse return std.fmt.allocPrint(arena, keys.private ++ "{s}/lists", .{person});
    if (std.mem.eql(u8, list, first_list_id)) return std.fmt.allocPrint(arena, keys.private ++ "{s}/watchlist", .{person});
    return std.fmt.allocPrint(arena, keys.private ++ "{s}/list/{s}", .{ person, list });
}

/// A shared list's public key.
fn public(arena: std.mem.Allocator, owner: []const u8, id: []const u8) ![]const u8 {
    return std.fmt.allocPrint(arena, keys.lists ++ "{s}/{s}", .{ owner, id });
}

/// A member's key for their changes to a collaborative list.
fn contribution(arena: std.mem.Allocator, member: []const u8, owner: []const u8, id: []const u8) ![]const u8 {
    return std.fmt.allocPrint(arena, keys.lists ++ "{s}/c/{s}/{s}", .{ member, owner, id });
}

/// A member's collaborative key's member, owner (64 hex digits each), and
/// list ID, if it's well formed.
pub fn parseContribution(k: []const u8) ?struct { member: []const u8, owner: []const u8, id: []const u8 } {
    const n = keys.lists.len;
    if (k.len < n + 64 + 3 + 64 + 2 or !std.mem.startsWith(u8, k, keys.lists)) return null;
    const member = k[n..][0..64];
    if (!isHex(member) or !std.mem.eql(u8, k[n + 64 ..][0..3], "/c/")) return null;
    const owner = k[n + 67 ..][0..64];
    if (!isHex(owner) or k[n + 67 + 64] != '/') return null;
    const id = k[n + 67 + 65 ..];
    return if (validId(id)) .{ .member = member, .owner = owner, .id = id } else null;
}

fn isHex(s: []const u8) bool {
    for (s) |c| if (!std.ascii.isDigit(c) and !(c >= 'a' and c <= 'f')) return false;
    return true;
}

/// Whether a field of a member's collaborative key is one it has: an
/// entry, as only the owner names a list or changes its mode.
pub fn validContributionField(field: []const u8, value: []const u8) bool {
    _ = value;
    return validEntry(field);
}

/// A public list key's owner (64 hex digits) and ID, if it's well formed.
pub fn parsePublic(k: []const u8) ?struct { owner: []const u8, id: []const u8 } {
    const n = keys.lists.len;
    if (k.len < n + 64 + 2 or !std.mem.startsWith(u8, k, keys.lists) or k[n + 64] != '/') return null;
    const owner = k[n..][0..64];
    for (owner) |c| if (!std.ascii.isDigit(c) and !(c >= 'a' and c <= 'f')) return null;
    const id = k[n + 65 ..];
    return if (validId(id)) .{ .owner = owner, .id = id } else null;
}

/// Whether a field of a public list key is one a list has: its `name`, a
/// change of its mode (`mode:` and 16 hex digits, a `Mode`'s name), or an
/// entry.
pub fn validPublicField(field: []const u8, value: []const u8) bool {
    if (std.mem.eql(u8, field, "name")) return value.len <= max_name;
    if (std.mem.startsWith(u8, field, "mode:")) {
        if (field.len != 5 + 16) return false;
        for (field[5..]) |c| if (!std.ascii.isHex(c)) return false;
        return std.meta.stringToEnum(Mode, value) != null;
    }
    return validEntry(field);
}

/// An ID this code makes (16 hex digits), or the Watchlist's: none from
/// another device can name a key of another kind.
fn validId(id: []const u8) bool {
    if (std.mem.eql(u8, id, first_list_id)) return true;
    if (id.len != 16) return false;
    for (id) |c| if (!std.ascii.isHex(c)) return false;
    return true;
}

pub fn checkName(name: []const u8) ![]const u8 {
    const n = std.mem.trim(u8, name, " \t\r\n");
    if (n.len == 0 or n.len > max_name or !std.unicode.utf8ValidateSlice(n)) return error.InvalidArgument;
    for (n) |c| if (c < 0x20 or c == 0x7f) return error.InvalidArgument;
    return n;
}

test "lists: the first list first, then made, renamed, listed, and deleted" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var r = try testkit.replica(1);
    defer r.close();

    // The Watchlist, unnamed, is there from the start.
    try std.testing.expectEqual(@as(usize, 1), (try lists(&r, arena, "Favorites")).len);
    try setEntry(&r, arena, 1, first_list_id, "s/hal/03-daisy", "1");
    const favorites = try create(std.testing.io, &r, arena, 2, "  Favorites ");
    try setEntry(&r, arena, 3, favorites, "s/hal#1", "1");
    var all = try lists(&r, arena, "Favorites");
    try std.testing.expectEqualStrings("Favorites", all[0].name);
    try std.testing.expectEqualStrings("s/hal#1", all[0].entries[0].key);
    try std.testing.expectEqualStrings("Favorites", all[1].name);
    try std.testing.expectEqualStrings("s/hal/03-daisy", all[1].entries[0].key);

    // The Watchlist renamed keeps its entries; deleted, it's gone for good.
    try rename(&r, arena, 4, first_list_id, "To Watch");
    all = try lists(&r, arena, "Favorites");
    try std.testing.expectEqualStrings("To Watch", all[1].name);
    try std.testing.expectEqual(@as(usize, 1), all[1].entries.len);
    try remove(&r, arena, 5, first_list_id);
    all = try lists(&r, arena, "Favorites");
    try std.testing.expectEqual(@as(usize, 1), all.len);
    try std.testing.expectError(error.NotFound, setEntry(&r, arena, 6, first_list_id, "s/hal/03-daisy", "1"));

    try std.testing.expectError(error.InvalidArgument, create(std.testing.io, &r, arena, 7, "  "));
    try std.testing.expectError(error.InvalidArgument, rename(&r, arena, 7, favorites, "a\nb"));
    try std.testing.expectError(error.InvalidArgument, setEntry(&r, arena, 7, favorites, "name", "1"));
}

test "a list shared keeps its entries, renamed and changed where they are" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var r = try testkit.replica(1);
    defer r.close();
    try setEntry(&r, arena, 1, first_list_id, "s/hal/03-daisy", "1");
    try setMode(std.testing.io, &r, arena, 2, first_list_id, .shared);
    var l = (try lists(&r, arena, "Favorites"))[0];
    try std.testing.expectEqual(Mode.shared, l.mode);
    try std.testing.expectEqualStrings("s/hal/03-daisy", l.entries[0].key);
    // Its private copy emptied, its entries public.
    try std.testing.expectEqual(@as(usize, 0), (try entries(&r, arena, try key(&r, arena, first_list_id))).len);
    try setEntry(&r, arena, 3, first_list_id, "s/hal/04-bicycle", "kept for later");
    try rename(&r, arena, 4, first_list_id, "Ours");
    l = (try lists(&r, arena, "Favorites"))[0];
    try std.testing.expectEqual(@as(usize, 2), l.entries.len);
    try std.testing.expectEqualStrings("Ours", l.name);
    // Shared again, nothing changes; made private, its entries come back.
    try setMode(std.testing.io, &r, arena, 5, first_list_id, .shared);
    try setMode(std.testing.io, &r, arena, 6, first_list_id, .private);
    l = (try lists(&r, arena, "Favorites"))[0];
    try std.testing.expectEqual(Mode.private, l.mode);
    try std.testing.expectEqual(@as(usize, 2), l.entries.len);
    try std.testing.expectEqual(@as(usize, 0), (try entries(&r, arena, try public(arena, l.owner, first_list_id))).len);
    // Deleted while shared, its public name's emptied too.
    try setMode(std.testing.io, &r, arena, 7, first_list_id, .shared);
    try remove(&r, arena, 8, first_list_id);
    try std.testing.expectEqual(@as(usize, 0), (try lists(&r, arena, "Favorites")).len);
}
