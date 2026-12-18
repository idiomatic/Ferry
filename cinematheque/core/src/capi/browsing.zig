//! The C interface (see ../capi.zig): browsing.

const std = @import("std");
const Db = @import("ferry").api.Collection;
const capi = @import("../capi.zig");
const views = @import("../views/views.zig");
const titles = @import("../video/titles.zig");
const long = @import("long.zig");
const Library = capi.Library;
const c = capi.c;

/// The grid's tiles (`cq_tile`). Any thread, on a connection of its own,
/// so the apps read it off the main thread as a long operation commits (it
/// reads the whole catalog).
export fn cq_tiles(lib: *Library) ?*const c.cq_tile_list {
    return capi.made(c.cq_tile_list, lib, tiles, .{});
}

fn tiles(lib: *Library, arena: std.mem.Allocator, out: *c.cq_tile_list) !void {
    const r = try long.connection(lib, arena);
    defer long.release(lib, r);
    const all = try views.tiles(r, arena);
    const items = try arena.alloc(c.cq_tile, all.len);
    for (all, items) |t, *o| o.* = .{
        .key = try z(arena, t.key),
        .name = try z(arena, t.name),
        .year = int(t.year),
        .kind = switch (t.kind) {
            .movie => c.CQ_MOVIE,
            .series => c.CQ_SERIES,
        },
        .season = int(t.season),
        .cover = if (t.cover) |v| cover: {
            const p = try arena.create(c.cq_cover);
            p.* = try coverOf(arena, v);
            break :cover p;
        } else null,
        .aspect = t.aspect orelse 0,
        .watched = t.watched,
        .progress = t.progress,
        .elapsed = t.elapsed,
        .runtime = t.runtime,
        .started = t.started,
        .items = t.items,
        .unavailable = t.unavailable,
        .order = .{ .title = @intCast(t.order.title), .released = int(t.order.released), .added = int(t.order.added), .modified = int(t.order.modified), .watched = int(t.order.watched) },
        .details = try z(arena, t.details),
    };
    out.* = .{ .items = items.ptr, .count = items.len };
}

/// One title in full (`cq_title_detail`): its metadata, covers, items, and
/// each copy's URL, ready to play; `NoSuchTitle` if there's none. Any
/// thread, on a connection of its own, as a long series' takes a while.
export fn cq_title(lib: *Library, key: [*:0]const u8) ?*const c.cq_title_detail {
    return capi.made(c.cq_title_detail, lib, title, .{std.mem.span(key)});
}

/// How much Play, on a display of `lines`, wants a quality (`titles.weight`,
/// the one ranking, a download's `playing` too). Any thread.
export fn cq_play_rank(lines: c_uint, height: c_int, plays: bool, present: bool) c_longlong {
    const h = std.math.cast(u16, height);
    return titles.weight(.{ .playing = lines }, .{ .height = h, .plays = plays, .present = present });
}

/// Each of `labels`' (`count` of them) quality's short name by its label
/// alone, in order (`views.shortName`), as a list of what's downloaded
/// shows them, where no title's other qualities tell them apart. Any thread.
export fn cq_quality_short_names(lib: *Library, labels: ?[*]const ?[*:0]const u8, count: usize) ?*const c.cq_strings {
    return capi.made(c.cq_strings, lib, shortNames, .{ labels, count });
}

fn shortNames(_: *Library, arena: std.mem.Allocator, out: *c.cq_strings, labels: ?[*]const ?[*:0]const u8, count: usize) !void {
    const in = try capi.cresult.spans(arena, labels, count);
    const names = try arena.alloc([]const u8, in.len);
    for (in, names) |label, *name| name.* = try views.shortName(arena, label);
    out.* = try capi.cresult.strings(c.cq_strings, arena, names);
}

fn title(lib: *Library, arena: std.mem.Allocator, out: *c.cq_title_detail, key: []const u8) !void {
    const r = try long.connection(lib, arena);
    defer long.release(lib, r);
    const t = try views.title(r, arena, key);
    const items = try arena.alloc(c.cq_item, t.items.len);
    for (t.items, items) |item, *o| {
        const qualities = try arena.alloc(c.cq_quality, item.qualities.len);
        for (item.qualities, qualities) |q, *qo| {
            const copies = try arena.alloc(c.cq_copy, q.copies.len);
            for (q.copies, copies) |cp, *co| co.* = .{ .url = try z(arena, cp.url), .size = cp.size, .mtime = try z(arena, cp.mtime), .source = try z(arena, cp.source), .unavailable = cp.unavailable };
            qo.* = .{ .label = try z(arena, q.label), .name = try z(arena, q.name), .short_name = try z(arena, q.short), .height = int(q.height), .plays = q.plays, .present = q.present, .copies = copies.ptr, .copy_count = copies.len };
        }
        const fields = try fieldsOf(arena, item.fields);
        o.* = .{
            .key = try z(arena, item.key),
            .season = int(item.season),
            .number = int(item.number),
            .aired = if (item.aired) |a| try z(arena, a) else null,
            .label = try z(arena, item.label),
            .name = try z(arena, item.name),
            .fields = fields.ptr,
            .field_count = fields.len,
            .qualities = qualities.ptr,
            .quality_count = qualities.len,
            .position = item.position,
            .duration = item.duration,
            .watched = item.watched,
            .next = item.next,
            .version = try z(arena, item.version),
            .described = item.described,
            .after = if (item.after) |a| try z(arena, a) else null,
        };
    }
    const fields = try fieldsOf(arena, t.fields);
    const covers = try arena.alloc(c.cq_field_cover, t.covers.map.count());
    for (t.covers.map.keys(), t.covers.map.values(), covers) |k, v, *o| o.* = .{ .field = try z(arena, k), .cover = try coverOf(arena, v) };
    const season_summaries = try arena.alloc(c.cq_series_summary, t.season_summaries.len);
    for (t.season_summaries, season_summaries) |sm, *o| o.* = try summaryOf(arena, sm);
    const summary: ?*c.cq_series_summary = if (t.summary) |_| try arena.create(c.cq_series_summary) else null;
    if (summary) |o| o.* = try summaryOf(arena, t.summary.?);
    out.* = .{
        .key = try z(arena, t.key),
        .name = try z(arena, t.name),
        .year = int(t.year),
        .fields = fields.ptr,
        .field_count = fields.len,
        .covers = covers.ptr,
        .cover_count = covers.len,
        .items = items.ptr,
        .item_count = items.len,
        .seasons = t.seasons.ptr,
        .season_count = t.seasons.len,
        .summary = summary,
        .season_summaries = if (t.season_summaries.len > 0) season_summaries.ptr else null,
    };
}

fn summaryOf(arena: std.mem.Allocator, s: views.Summary) !c.cq_series_summary {
    const sizes = try arena.alloc(c.cq_quality_size, s.sizes.len);
    for (s.sizes, sizes) |q, *o| o.* = .{ .label = try z(arena, q.label), .short_name = try z(arena, q.short), .height = int(q.height), .size = q.size, .episodes = q.episodes };
    const gaps = try arena.alloc(c.cq_gap, s.gaps.len);
    for (s.gaps, gaps) |g, *o| o.* = .{ .season = g.season, .first = int(g.first), .last = int(g.last) };
    const starring = try creditedOf(arena, s.starring);
    const directors = try creditedOf(arena, s.directors);
    const writers = try creditedOf(arena, s.writers);
    return .{
        .first_year = int(s.first_year),
        .last_year = int(s.last_year),
        .seasons = s.seasons,
        .specials = s.specials,
        .episodes = s.episodes,
        .typical_ms = s.typical_ms,
        .total_ms = s.total_ms,
        .timed = s.timed,
        .credited = s.credited,
        .sizes = sizes.ptr,
        .size_count = sizes.len,
        .gaps = gaps.ptr,
        .gap_count = gaps.len,
        .more_gaps = s.more_gaps,
        .starring = starring.ptr,
        .starring_count = starring.len,
        .directors = directors.ptr,
        .director_count = directors.len,
        .writers = writers.ptr,
        .writer_count = writers.len,
    };
}

fn creditedOf(arena: std.mem.Allocator, list: []const views.Credited) ![]c.cq_credited {
    const out = try arena.alloc(c.cq_credited, list.len);
    for (list, out) |n, *o| o.* = .{ .name = try z(arena, n.name), .episodes = n.episodes };
    return out;
}

const z = capi.z;

/// An optional count as C has it: -1 for none.
fn int(v: anytype) c_int {
    return if (v) |x| @intCast(x) else -1;
}

fn coverOf(arena: std.mem.Allocator, v: views.CoverJson) !c.cq_cover {
    const others = try arena.alloc([*c]const u8, v.others.len);
    for (v.others, others) |u, *o| o.* = try z(arena, u);
    return .{ .url = try z(arena, v.url), .others = others.ptr, .other_count = others.len, .offset = v.offset, .length = v.length, .stamp = try z(arena, v.stamp) };
}

fn fieldsOf(arena: std.mem.Allocator, fields: std.json.ArrayHashMap([]const u8)) ![]c.cq_field {
    const out = try arena.alloc(c.cq_field, fields.map.count());
    for (fields.map.keys(), fields.map.values(), out) |k, v, *o| o.* = .{ .name = try z(arena, k), .value = try z(arena, v) };
    return out;
}
