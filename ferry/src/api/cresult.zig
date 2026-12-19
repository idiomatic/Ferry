//! What the C interfaces (libferry's, Freight's, and an app's
//! own beside them) share: each result in an arena of its own, kept just
//! before it, which `ferry_free` frees whole whatever the result's type or
//! library; and C's arguments
//! taken as Zig's.

const std = @import("std");

/// Kept just before every result: the arena holding it and all it points
/// to, so `ferry_free` frees them whole whatever the result's type.
pub const Prefix = extern struct {
    arena: *std.heap.ArenaAllocator,
    reserved: u64 = 0,
};

/// A result of type `T` for C, and the arena to allocate what it points to
/// in; `ferry_free` frees both.
pub fn Result(comptime T: type) type {
    comptime std.debug.assert(@alignOf(T) <= @alignOf(Prefix));
    return struct {
        allocator: std.mem.Allocator,
        value: *T,

        pub fn init() std.mem.Allocator.Error!@This() {
            const arena = try std.heap.c_allocator.create(std.heap.ArenaAllocator);
            arena.* = .init(std.heap.c_allocator);
            errdefer free(arena);
            const bytes = try arena.allocator().alignedAlloc(u8, .of(Prefix), @sizeOf(Prefix) + @sizeOf(T));
            const prefix: *Prefix = @ptrCast(bytes.ptr);
            prefix.* = .{ .arena = arena };
            return .{ .allocator = arena.allocator(), .value = @ptrCast(@alignCast(bytes.ptr + @sizeOf(Prefix))) };
        }
    };
}

pub fn freeResult(value: *const anyopaque) void {
    const at: [*]const u8 = @ptrCast(value);
    const prefix: *const Prefix = @ptrCast(@alignCast(at - @sizeOf(Prefix)));
    free(prefix.arena);
}

/// A string result: `text`, NUL-terminated, just after its prefix, as
/// `ferry_free` takes it.
pub fn stringResult(text: []const u8) ![*:0]const u8 {
    const arena = try std.heap.c_allocator.create(std.heap.ArenaAllocator);
    arena.* = .init(std.heap.c_allocator);
    errdefer free(arena);
    const all = try arena.allocator().alignedAlloc(u8, .of(Prefix), @sizeOf(Prefix) + text.len + 1);
    const prefix: *Prefix = @ptrCast(all.ptr);
    prefix.* = .{ .arena = arena };
    const out = all[@sizeOf(Prefix)..];
    @memcpy(out[0..text.len], text);
    out[text.len] = 0;
    return @ptrCast(out.ptr);
}

pub fn optional(text: ?[*:0]const u8) ?[]const u8 {
    return if (text) |t| std.mem.span(t) else null;
}

pub fn span(text: ?[*:0]const u8) error{InvalidArgument}![]const u8 {
    return std.mem.span(text orelse return error.InvalidArgument);
}

pub fn bytesOf(value: ?[*]const u8, len: usize) error{InvalidArgument}![]const u8 {
    if (len == 0) return "";
    return (value orelse return error.InvalidArgument)[0..len];
}

pub fn spans(arena: std.mem.Allocator, texts: ?[*]const ?[*:0]const u8, count: usize) ![]const []const u8 {
    if (count == 0) return &.{};
    const all = texts orelse return error.InvalidArgument;
    const out = try arena.alloc([]const u8, count);
    for (out, 0..) |*o, i| o.* = try span(all[i]);
    return out;
}

/// Strings for a result, each NUL-terminated, as `T` holds them (a header's
/// `items` and `count`).
pub fn strings(comptime T: type, arena: std.mem.Allocator, items: []const []const u8) !T {
    const out = try arena.alloc([*c]const u8, items.len);
    for (items, out) |t, *o| o.* = try z(arena, t);
    return .{ .items = out.ptr, .count = out.len };
}

/// A C enum's value as the Zig enum it mirrors, failing for any other.
pub fn enumFrom(comptime E: type, value: c_int) error{InvalidArgument}!E {
    return std.enums.fromInt(E, value) orelse error.InvalidArgument;
}

/// `FerryError`, as the header numbers it.
pub const Code = enum(c_int) {
    none = 0,
    busy,
    no_library,
    person_exists,
    wrong_code,
    closed,
    removed,
    not_a_member,
    refused,
    stale,
    bad_signature,
    wrong_recipient,
    path_taken,
    source_exists,
    bad_address,
    too_many,
    too_deep,
    invalid_argument,
    no_such_key,
    outside_types,
    too_large,
    storage,
    canceled,
    no_one_reached,
    @"unreachable",
    protocol,
    unknown_library,
    read_only,
    no_identity,
    suite,
    service_type,
    strings,
    shared_prefix,
    reserved_prefix,
    bad_prefix,
    owned_prefix,
    out_of_memory,
    other,
};

/// Each code's name, as Zig names its error (`no_library`, "NoLibrary").
pub const code_names = names: {
    const fields = @typeInfo(Code).@"enum".field_names;
    var out: [fields.len][*:0]const u8 = undefined;
    for (fields, 0..) |field, i| {
        var name: [field.len:0]u8 = undefined;
        var n: usize = 0;
        var upper = true;
        for (field) |ch| {
            if (ch == '_') {
                upper = true;
                continue;
            }
            name[n] = if (upper) std.ascii.toUpper(ch) else ch;
            n += 1;
            upper = false;
        }
        name[n] = 0;
        const final = name[0..n :0].*;
        out[i] = &final;
    }
    out[@backingInt(Code.none)] = "";
    break :names out;
};

/// The code for an error, by its name; `other` for one the interface
/// doesn't number (the system's, the network's).
pub fn codeOf(e: anyerror) Code {
    return codeNamed(@errorName(e));
}

/// The code for an error's name, as `codeOf`.
pub fn codeNamed(name: []const u8) Code {
    for (code_names, 0..) |code, i| {
        if (std.mem.eql(u8, std.mem.span(code), name)) return @fromBackingInt(@intCast(i));
    }
    return .other;
}

extern fn ferry_set_error(@"error": Code, name: [*:0]const u8) void;

/// Records why a call failed, as `ferry_error` and `ferry_error_name` then
/// say on this thread.
pub fn fail(err: anyerror) void {
    ferry_set_error(codeOf(err), @errorName(err));
}

/// A result of type `T`, freed by `ferry_free`: `f(arena, out, args...)`
/// fills `out`, allocating what it points to in `arena`; NULL, the error
/// recorded, if it fails.
pub fn made(comptime T: type, comptime f: anytype, args: anytype) ?*const T {
    const r = Result(T).init() catch |err| {
        fail(err);
        return null;
    };
    @call(.auto, f, .{ r.allocator, r.value } ++ args) catch |err| {
        freeResult(r.value);
        fail(err);
        return null;
    };
    return r.value;
}

/// `text` as a string result, or NULL for none.
pub fn optionalString(text: ?[]const u8) ?[*:0]const u8 {
    return stringResult(text orelse return null) catch |err| {
        fail(err);
        return null;
    };
}

/// A copy of `text`, NUL-terminated, for a result.
pub fn z(arena: std.mem.Allocator, text: []const u8) ![*:0]const u8 {
    return (try std.mem.concatWithSentinel(arena, u8, &.{text}, 0)).ptr;
}

pub fn free(arena: *std.heap.ArenaAllocator) void {
    arena.deinit();
    std.heap.c_allocator.destroy(arena);
}
