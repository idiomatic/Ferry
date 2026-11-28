//! What Ferry's API's files share (see api.zig): its imports, and helpers
//! that make its results.

const std = @import("std");
const api = @import("api.zig");
const App = api.App;
const Error = api.Error;
const Field = api.Field;
const FieldCount = api.FieldCount;
const Entry = api.Entry;
const Scan = api.Scan;
const Page = api.Page;
const Changes = api.Changes;
const Signer = api.Signer;
const Suite = @import("suite.zig").Suite;

pub const store_ = @import("../library/store.zig");
pub const replica_ = @import("../replica/replica.zig");
pub const strings_ = @import("../app/strings.zig");
pub const reads_ = @import("../replica/reads.zig");
pub const names_ = @import("../library/names.zig");
pub const id_ = @import("../app/id.zig");
pub const signed_ = @import("../library/signed.zig");
pub const progress_ = @import("progress.zig");

/// An error as the API names it: its own, else `Storage`, the device's
/// storage failing.
pub fn wrap(e: anyerror) Error {
    inline for (@typeInfo(Error).error_set.error_names.?) |name| if (e == @field(anyerror, name)) return @field(Error, name);
    if (@import("../net/client.zig").unreachable_(e)) return error.Unreachable;
    // Another device's answer that isn't one: refused, not this device's
    // storage failing.
    return switch (e) {
        error.Malformed, error.BadSeal, error.BadCertificate, error.UnknownReplica, error.EndOfStream, error.ConnectionResetByPeer, error.BrokenPipe => error.Refused,
        else => error.Storage,
    };
}

/// `app` copied into `arena`, as a C caller's is only borrowed.
pub fn dupeApp(arena: std.mem.Allocator, app: App) !App {
    var out = app;
    out.suite.name = try arena.dupe(u8, app.suite.name);
    out.service_type = try arena.dupe(u8, app.service_type);
    const types = try arena.alloc(@import("../app/content_type.zig").ContentType, app.types.len);
    for (app.types, types) |t, *o| {
        const prefixes = try arena.alloc([]const u8, t.prefixes.len);
        for (t.prefixes, prefixes) |x, *y| y.* = try arena.dupe(u8, x);
        const owned = try arena.alloc(@import("../app/owned.zig").Owned, t.owned.len);
        for (t.owned, owned) |x, *y| y.* = .{ .prefix = try arena.dupe(u8, x.prefix), .owner = switch (x.owner) {
            .person, .device => x.owner,
            .claimed => |cl| claimed: {
                const fields = try arena.alloc([]const u8, cl.fields.len);
                for (cl.fields, fields) |f, *g| g.* = try arena.dupe(u8, f);
                break :claimed .{ .claimed = .{ .claim = try arena.dupe(u8, cl.claim), .fields = fields } };
            },
        } };
        o.* = .{ .name = try arena.dupe(u8, t.name), .prefixes = prefixes, .owned = owned };
    }
    out.types = types;
    const renamed = try arena.alloc([2][]const u8, app.renamed_fields.len);
    for (app.renamed_fields, renamed) |x, *y| y.* = .{ try arena.dupe(u8, x[0]), try arena.dupe(u8, x[1]) };
    out.renamed_fields = renamed;
    out.first_list = try arena.dupe(u8, app.first_list);
    out.build = try arena.dupe(u8, app.build);
    // Its strings, too, through `Suite.strings`, which copies them.
    return out;
}

pub const url_ = @import("../net/url.zig");
pub const lists_ = @import("../library/lists.zig");
pub const sync_ = @import("../net/sync.zig");

/// An invitation found: its library's creator, what to show of it, and the
/// device that told of it.
pub const Invited = struct { creator: [32]u8, members: u32, name: []const u8, url: []const u8 };

/// Offering to pair: the offer, and its host, serving it.
pub const Pairing = struct {
    offer: @import("../net/pair.zig").Offer,
    arena: std.heap.ArenaAllocator,
    host: @import("../net/host.zig").Host,
};

/// A key in hex, 64 digits.
pub fn keyArg(text: []const u8) Error![32]u8 {
    return store_.parseKey(std.mem.trim(u8, text, " \n")) catch error.InvalidArgument;
}

pub const keys_ = @import("../library/keys.zig");
pub const common_dir_ = @import("../library/common_dir.zig");
pub const browsers_ = @import("../library/browsers.zig");
pub const web_ = @import("../net/web.zig");

/// A suite's server while it serves: what it answers, the host, and its
/// links.
pub const Serving = struct {
    arena: std.heap.ArenaAllocator,
    router: @import("../net/routes.zig").Router,
    host: @import("../net/host.zig").Host,
    /// Its sessions that stay open: links it makes, and those it answers.
    links: @import("../net/links.zig").Manager,
};

/// The private field a person's progress in a key is, and, after `:` and a
/// device's ID, that device's last.
pub const progress_field = "progress";

pub fn isProgress(field: []const u8) bool {
    return std.mem.eql(u8, field, progress_field) or (std.mem.startsWith(u8, field, progress_field ++ ":") and field.len == progress_field.len + 1 + 64);
}

/// A page of keys of `app`'s changed since `since` (all, from 0), private
/// ones relative to this person's, after `after`, at most `limit` (0 for
/// no limit, as a scan's).
pub fn changesOf(r: *replica_.Replica, arena: std.mem.Allocator, app: App, since: i64, after: ?[]const u8, limit: u32) !Changes {
    const version = try r.db.scalar("SELECT coalesce(max(version), 0) FROM changes");
    const s = try r.db.prepare(if (since == 0)
        "SELECT DISTINCT key FROM winners WHERE key > ?1 ORDER BY key LIMIT ?2"
    else
        "SELECT key FROM changes WHERE key > ?1 AND version > ?3 ORDER BY key LIMIT ?2");
    defer s.finalize();
    try s.bindText(1, after orelse "");
    // SQLite takes a negative limit for none.
    try s.bindInt(2, if (limit == 0) -1 else @as(i64, limit) + 1);
    if (since != 0) try s.bindInt(3, since);
    const own = try keys_.privateKey(arena, r.personId(), "");
    var keys: std.ArrayList([]const u8) = .empty;
    var scanned: usize = 0;
    var last: []const u8 = "";
    while (try s.step()) {
        if (limit != 0 and scanned == limit) return .{ .version = version, .keys = keys.items, .next = last };
        scanned += 1;
        last = try arena.dupe(u8, s.blob(0));
        const key = if (std.mem.startsWith(u8, last, own)) last[own.len..] else last;
        for (app.types) |t| for (t.prefixes) |p| if (std.mem.startsWith(u8, key, p)) {
            try keys.append(arena, key);
            break;
        };
    }
    return .{ .version = version, .keys = keys.items, .next = null };
}

pub fn signerOf(arena: std.mem.Allocator, r: *replica_.Replica, signed: [signed_.len]u8, bytes: []const u8, now_ms: u64, within_ms: u64) Error!Signer {
    const by = signed_.checkWithin(arena, r, signed, bytes, now_ms, within_ms) catch |e| return wrap(e);
    return .{ .device = try hex(arena, by.device), .person = try hex(arena, by.person) };
}

pub fn parseHex32(text: []const u8) ?[32]u8 {
    if (text.len != 64) return null;
    var out: [32]u8 = undefined;
    _ = std.fmt.hexToBytes(&out, text) catch return null;
    return out;
}

/// A 32-byte key or 16-byte ID in hex.
pub fn hex(arena: std.mem.Allocator, bytes: anytype) ![]const u8 {
    return arena.dupe(u8, &std.fmt.bytesToHex(bytes, .lower));
}

pub fn writerOf(r: *replica_.Replica, arena: std.mem.Allocator, key: []const u8, field: []const u8) Error![]const u8 {
    const by = (reads_.Reads.of(r).writer(key, field) catch |e| return wrap(e)) orelse return error.NoSuchKey;
    return hex(arena, by);
}

pub fn countsOf(r: *replica_.Replica, arena: std.mem.Allocator, prefix: []const u8) Error![]const FieldCount {
    const all = reads_.Reads.of(r).countFields(arena, prefix) catch |e| return wrap(e);
    const out = try arena.alloc(FieldCount, all.len);
    for (all, out) |x, *o| o.* = .{ .field = x.field, .count = x.count };
    return out;
}

pub fn fieldsOf(arena: std.mem.Allocator, fields: []const reads_.Field) ![]const Field {
    const out = try arena.alloc(Field, fields.len);
    for (fields, out) |f, *o| o.* = .{ .name = f.name, .value = f.value, .written_ms = @intCast(f.written_ms), .own = f.own };
    return out;
}

pub fn scanOf(arena: std.mem.Allocator, s: reads_.Scan) !Scan {
    const out = try arena.alloc(Entry, s.entries.len);
    for (s.entries, out) |e, *o| o.* = .{ .key = e.key, .fields = try fieldsOf(arena, e.fields) };
    return .{ .entries = out, .next = s.next };
}

pub fn pageOf(arena: std.mem.Allocator, s: Scan) !Page {
    const out = try arena.alloc([]const u8, s.entries.len);
    for (s.entries, out) |e, *o| o.* = e.key;
    return .{ .keys = out, .next = s.next };
}
