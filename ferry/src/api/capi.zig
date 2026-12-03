//! The C interface ([ferry.h](../../include/ferry.h)): Ferry's API
//! ([api.zig](api.zig)) in the header's own types, translated, each result
//! made by `Result`.

const std = @import("std");
const ferry = @import("ferry");

const App = ferry.api.App;

const Suite = ferry.api.Suite;
const Collection = ferry.api.Collection;
const cresult = ferry.cresult;
const signed_len = ferry.api.signed_len;
const Prefix = cresult.Prefix;
const Result = cresult.Result;
const free = cresult.free;
const freeResult = cresult.freeResult;
const stringResult = cresult.stringResult;
const optional = cresult.optional;
const span = cresult.span;
const bytesOf = cresult.bytesOf;
const spans = cresult.spans;
const z = cresult.z;

/// The header's own types, translated, so an argument or result the header
/// and this file disagree on fails to compile.
const c = @import("ferry.h");

/// Each of the interface's enums names and numbers its values as the
/// header's does (`FERRY_FORM_PHONE` for `Form.phone`), `skip` the header's
/// values before them (a `NONE`); a mismatch fails to compile.
fn sameAsHeader(comptime E: type, comptime prefix: []const u8, comptime skip: comptime_int) void {
    const names = switch (@typeInfo(E)) {
        .@"enum" => |e| e.field_names,
        .@"union" => |u| u.field_names,
        else => @compileError("not an enum"),
    };
    for (names, 0..) |name, i| {
        var upper: [name.len]u8 = undefined;
        _ = std.ascii.upperString(&upper, name);
        const constant = prefix ++ upper;
        if (!@hasDecl(c, constant)) @compileError("ferry.h has no " ++ constant);
        if (@field(c, constant) != i + skip) @compileError(constant ++ " is numbered apart from the interface's");
    }
}

comptime {
    @setEvalBranchQuota(100_000);
    sameAsHeader(ferry.api.Form, "FERRY_FORM_", 0);
    sameAsHeader(std.meta.Tag(ferry.api.Owner), "FERRY_OWNER_", 0);
    sameAsHeader(ferry.api.Mode, "FERRY_MODE_", 0);
    sameAsHeader(ferry.api.Relation, "FERRY_RELATION_", 0);
    sameAsHeader(ferry.api.PairState, "FERRY_PAIR_", 0);
    sameAsHeader(ferry.api.Phase, "FERRY_PHASE_", 1);
    sameAsHeader(ferry.api.Method, "FERRY_METHOD_", 0);
    sameAsHeader(ferry.api.WebVerdict, "FERRY_WEB_", 0);
    sameAsHeader(ferry.api.BrowserState, "FERRY_BROWSER_", 0);
    sameAsHeader(Code, "FERRY_ERROR_", 0);
}

pub const Code = cresult.Code;
const code_names = cresult.code_names;

/// Why the last call on this thread failed, and its error's name.
threadlocal var last_error: Code = .none;
threadlocal var last_error_name: [*:0]const u8 = "";

const codeOf = cresult.codeOf;
const codeNamed = cresult.codeNamed;

/// Fails a call: records `e` as this thread's last error, and returns the
/// call's failure.
fn fail(comptime T: type, e: anyerror, failure: T) T {
    last_error = codeOf(e);
    last_error_name = @errorName(e);
    return failure;
}

/// The app a C caller gives as it opens: its strings and prefixes, borrowed for
/// the call, its content types one per prefix.
fn appOf(arena: std.mem.Allocator, a: *const c.FerryApp) error{ OutOfMemory, InvalidArgument }!App {
    const cSpan = struct {
        fn of(text: [*c]const u8) error{InvalidArgument}![]const u8 {
            if (text == null) return error.InvalidArgument;
            return std.mem.span(@as([*:0]const u8, text));
        }
    }.of;
    const c_prefixes = try cArray([*c]const u8, a.prefixes, a.prefix_count);
    const prefixes = try arena.alloc([]const u8, c_prefixes.len);
    for (prefixes, c_prefixes) |*p, x| p.* = try cSpan(x);
    const c_owned = try cArray(c.FerryOwned, a.owned, a.owned_count);
    const owned = try arena.alloc(ferry.api.Owned, c_owned.len);
    for (owned, c_owned) |*o, r| {
        o.* = .{ .prefix = try cSpan(r.prefix), .owner = switch (r.owner) {
            c.FERRY_OWNER_PERSON => .person,
            c.FERRY_OWNER_DEVICE => .device,
            c.FERRY_OWNER_CLAIMED => claimed: {
                const c_fields = try cArray([*c]const u8, r.fields, r.field_count);
                const fields = try arena.alloc([]const u8, c_fields.len);
                for (fields, c_fields) |*f, x| f.* = try cSpan(x);
                break :claimed .{ .claimed = .{ .claim = try cSpan(r.claim), .fields = fields } };
            },
            else => return error.InvalidArgument,
        } };
    }
    const types = try arena.alloc(ferry.api.ContentType, 1);
    types[0] = .{ .name = "app", .prefixes = prefixes, .owned = owned };
    const c_renamed = try cArray(c.FerryRenamedField, a.renamed_fields, a.renamed_count);
    const renamed = try arena.alloc([2][]const u8, c_renamed.len);
    for (renamed, c_renamed) |*r, x| r.* = .{ try cSpan(x.from), try cSpan(x.to) };
    return .{
        .suite = .{ .name = try cSpan(a.suite) },
        .service_type = try cSpan(a.service_type),
        .strings = .{
            .instance_prefix = try cSpan(a.strings.instance_prefix),
            .environment_prefix = try cSpan(a.strings.environment_prefix),
            .data_directory = try cSpan(a.strings.data_directory),
        },
        .types = types,
        .renamed_fields = renamed,
        .first_list = try cSpan(a.first_list),
        .build = if (a.build == null) "" else std.mem.span(@as([*:0]const u8, a.build)),
    };
}

/// A C array of `count` items, `InvalidArgument` if it's NULL with some.
fn cArray(comptime T: type, items: [*c]const T, count: usize) error{InvalidArgument}![]const T {
    if (count == 0) return &.{};
    if (items == null) return error.InvalidArgument;
    return items[0..count];
}

/// The allocator the C interface's handles and scratch come from.
const gpa = std.heap.c_allocator;

/// A call's status: 0, or -1 failing, saying why.
fn done(result: anyerror!void) c_int {
    result catch |e| return fail(c_int, e, -1);
    return 0;
}

/// A result of type `T`, made by `f(arena, out, args...)`; NULL failing,
/// saying why.
const made = cresult.made;

/// Frees a result begun, and fails the call: NULL.
fn failFree(comptime T: type, r: Result(T), e: anyerror) ?*const T {
    freeResult(r.value);
    return fail(?*const T, e, null);
}

fn writesOf(arena: std.mem.Allocator, writes: ?[*]const c.FerryWrite, count: usize) ![]const ferry.api.Write {
    if (count == 0) return &.{};
    const all = writes orelse return error.InvalidArgument;
    const out = try arena.alloc(ferry.api.Write, count);
    for (out, all[0..count]) |*o, w| o.* = .{
        .key = try span(w.key),
        .field = try span(w.field),
        .value = if (w.value == null and w.value_len == 0) null else try bytesOf(w.value, w.value_len),
    };
    return out;
}

fn fieldsOf(arena: std.mem.Allocator, fields: []const ferry.api.Field) ![]c.FerryField {
    const out = try arena.alloc(c.FerryField, fields.len);
    for (fields, out) |f, *o| o.* = .{ .name = try z(arena, f.name), .value = f.value.ptr, .value_len = f.value.len, .written_ms = f.written_ms, .own = f.own };
    return out;
}

fn pageOf(arena: std.mem.Allocator, page: ferry.api.Page) !c.FerryPage {
    const out = try arena.alloc([*c]const u8, page.keys.len);
    for (page.keys, out) |k, *o| o.* = try z(arena, k);
    return .{ .keys = out.ptr, .count = out.len, .next = if (page.next) |n| try z(arena, n) else null };
}

fn scanOf(arena: std.mem.Allocator, found: ferry.api.Scan) !c.FerryScan {
    const out = try arena.alloc(c.FerryEntry, found.entries.len);
    for (found.entries, out) |e, *o| {
        const fields = try fieldsOf(arena, e.fields);
        o.* = .{ .key = try z(arena, e.key), .fields = fields.ptr, .field_count = fields.len };
    }
    return .{ .entries = out.ptr, .count = out.len, .next = if (found.next) |n| try z(arena, n) else null };
}

// The suite.

// Opening
export fn ferry_open_suite(c_app: ?*const c.FerryApp, data_dir: ?[*:0]const u8, common_dir: ?[*:0]const u8, service_type: ?[*:0]const u8) ?*Suite {
    return openSuite(c_app orelse return fail(?*Suite, error.InvalidArgument, null), data_dir, common_dir, service_type) catch |e| fail(?*Suite, e, null);
}
fn openSuite(c_app: *const c.FerryApp, data_dir: ?[*:0]const u8, common_dir: ?[*:0]const u8, service_type: ?[*:0]const u8) !*Suite {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const app = try appOf(arena.allocator(), c_app);
    const threaded = try gpa.create(std.Io.Threaded);
    errdefer gpa.destroy(threaded);
    threaded.* = .init(gpa, .{});
    errdefer threaded.deinit();
    const suite = try Suite.open(gpa, threaded.io(), app, optional(data_dir), optional(common_dir), optional(service_type));
    suite.owned_io = threaded;
    return suite;
}
export fn ferry_close_suite(suite: ?*Suite) void {
    (suite orelse return).close();
}
export fn ferry_take_common_membership(suite: ?*Suite) c_int {
    return done((suite orelse return fail(c_int, error.InvalidArgument, -1)).takeCommonMembership());
}
export fn ferry_suite_status(suite: ?*Suite) ?*const c.FerryStatus {
    const r = Result(c.FerryStatus).init() catch |e| return fail(?*const c.FerryStatus, e, null);
    const st = (suite orelse return failFree(c.FerryStatus, r, error.InvalidArgument)).status(r.allocator) catch |e| return failFree(c.FerryStatus, r, e);
    r.value.* = .{ .person = (z(r.allocator, st.person) catch |e| return failFree(c.FerryStatus, r, e)), .device = (z(r.allocator, st.device) catch |e| return failFree(c.FerryStatus, r, e)), .paired = st.paired, .libraries = st.libraries, .instance = (z(r.allocator, st.instance) catch |e| return failFree(c.FerryStatus, r, e)) };
    return r.value;
}

// Libraries: a device may be in several; each app keeps a collection of each.
export fn ferry_libraries(suite: ?*Suite) ?*const c.FerryLibraries {
    const r = Result(c.FerryLibraries).init() catch |e| return fail(?*const c.FerryLibraries, e, null);
    librariesOf(r, suite orelse return failFree(c.FerryLibraries, r, error.InvalidArgument)) catch |e| return failFree(c.FerryLibraries, r, e);
    return r.value;
}
fn librariesOf(r: Result(c.FerryLibraries), suite: *Suite) !void {
    const all = try suite.libraries(r.allocator);
    const items = try r.allocator.alloc(c.FerryLibraryInfo, all.len);
    for (all, items) |l, *o| o.* = .{ .id = try z(r.allocator, l.id), .name = if (l.name) |n| try z(r.allocator, n) else null, .members = l.members };
    r.value.* = .{ .items = items.ptr, .count = items.len };
}
export fn ferry_invitations(suite: ?*Suite) ?*const c.FerryLibraries {
    const r = Result(c.FerryLibraries).init() catch |e| return fail(?*const c.FerryLibraries, e, null);
    invitationsOf(r, suite orelse return failFree(c.FerryLibraries, r, error.InvalidArgument)) catch |e| return failFree(c.FerryLibraries, r, e);
    return r.value;
}
fn invitationsOf(r: Result(c.FerryLibraries), suite: *Suite) !void {
    const all = try suite.invitations(r.allocator);
    const items = try r.allocator.alloc(c.FerryLibraryInfo, all.len);
    for (all, items) |l, *o| o.* = .{ .id = try z(r.allocator, l.id), .name = if (l.name) |n| try z(r.allocator, n) else null, .members = l.members };
    r.value.* = .{ .items = items.ptr, .count = items.len };
}
export fn ferry_accept_invitation(suite: ?*Suite, library: ?[*:0]const u8) c_int {
    const s = suite orelse return fail(c_int, error.InvalidArgument, -1);
    return done(s.acceptInvitation(span(library) catch |e| return fail(c_int, e, -1)));
}
export fn ferry_create_library(suite: ?*Suite, name: ?[*:0]const u8) ?[*:0]const u8 {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const id = (suite orelse return fail(?[*:0]const u8, error.InvalidArgument, null)).createLibrary(arena.allocator(), span(name) catch |e| return fail(?[*:0]const u8, e, null)) catch |e| return fail(?[*:0]const u8, e, null);
    return stringResult(id) catch |e| fail(?[*:0]const u8, e, null);
}
export fn ferry_name_library(suite: ?*Suite, library: ?[*:0]const u8, name: ?[*:0]const u8) c_int {
    const s = suite orelse return fail(c_int, error.InvalidArgument, -1);
    return done(s.nameLibrary(span(library) catch |e| return fail(c_int, e, -1), span(name) catch |e| return fail(c_int, e, -1)));
}
export fn ferry_leave_library(suite: ?*Suite, library: ?[*:0]const u8) c_int {
    const s = suite orelse return fail(c_int, error.InvalidArgument, -1);
    return done(s.leaveLibrary(span(library) catch |e| return fail(c_int, e, -1)));
}
export fn ferry_forget_identity(suite: ?*Suite) c_int {
    return done((suite orelse return fail(c_int, error.InvalidArgument, -1)).forgetIdentity());
}

// Membership, per library.
export fn ferry_members(suite: ?*Suite, library: ?[*:0]const u8) ?*const c.FerryMembers {
    return made(c.FerryMembers, membersOf, .{ suite, library });
}
fn membersOf(arena: std.mem.Allocator, out: *c.FerryMembers, suite: ?*Suite, library: ?[*:0]const u8) !void {
    const all = try (suite orelse return error.InvalidArgument).members(arena, try span(library));
    const items = try arena.alloc(c.FerryMember, all.len);
    for (all, items) |m, *o| o.* = .{ .id = try z(arena, m.id), .name = try oz(arena, m.name), .you = m.you };
    out.* = .{ .items = items.ptr, .count = items.len };
}
export fn ferry_add_member(suite: ?*Suite, library: ?[*:0]const u8, person_id: ?[*:0]const u8) c_int {
    const s = suite orelse return fail(c_int, error.InvalidArgument, -1);
    return done(s.addMember(span(library) catch |e| return fail(c_int, e, -1), span(person_id) catch |e| return fail(c_int, e, -1)));
}
export fn ferry_remove_member(suite: ?*Suite, library: ?[*:0]const u8, person_id: ?[*:0]const u8) c_int {
    const s = suite orelse return fail(c_int, error.InvalidArgument, -1);
    return done(s.removeMember(span(library) catch |e| return fail(c_int, e, -1), span(person_id) catch |e| return fail(c_int, e, -1)));
}
export fn ferry_devices(suite: ?*Suite, library: ?[*:0]const u8) ?*const c.FerryDevices {
    return made(c.FerryDevices, devicesOf, .{ suite, library });
}
fn devicesOf(arena: std.mem.Allocator, out: *c.FerryDevices, suite: ?*Suite, library: ?[*:0]const u8) !void {
    const all = try (suite orelse return error.InvalidArgument).devices(arena, try span(library));
    const items = try arena.alloc(c.FerryDevice, all.len);
    for (all, items) |d, *o| o.* = .{ .id = try z(arena, d.id), .name = try oz(arena, d.name), .you = d.you, .model = try oz(arena, d.model), .form = @intCast(@backingInt(d.form)), .seen_ms = d.seen_ms orelse 0 };
    out.* = .{ .items = items.ptr, .count = items.len };
}
export fn ferry_remove_device(suite: ?*Suite, library: ?[*:0]const u8, device_id: ?[*:0]const u8) c_int {
    const s = suite orelse return fail(c_int, error.InvalidArgument, -1);
    return done(s.removeDevice(span(library) catch |e| return fail(c_int, e, -1), span(device_id) catch |e| return fail(c_int, e, -1)));
}
export fn ferry_name_device(suite: ?*Suite, device_id: ?[*:0]const u8, name: ?[*:0]const u8) c_int {
    const s = suite orelse return fail(c_int, error.InvalidArgument, -1);
    return done(s.nameDevice(span(device_id) catch |e| return fail(c_int, e, -1), span(name) catch |e| return fail(c_int, e, -1)));
}
export fn ferry_name_person(suite: ?*Suite, person_id: ?[*:0]const u8, name: ?[*:0]const u8) c_int {
    const s = suite orelse return fail(c_int, error.InvalidArgument, -1);
    return done(s.namePerson(span(person_id) catch |e| return fail(c_int, e, -1), span(name) catch |e| return fail(c_int, e, -1)));
}
export fn ferry_describe_device(suite: ?*Suite, description: ?*const c.FerryDescription) c_int {
    const s = suite orelse return fail(c_int, error.InvalidArgument, -1);
    const d = description orelse return fail(c_int, error.InvalidArgument, -1);
    const f = std.enums.fromInt(ferry.api.Form, d.form) orelse return fail(c_int, error.InvalidArgument, -1);
    return done(s.describe(.{
        .name = span(d.name) catch |e| return fail(c_int, e, -1),
        .model = span(d.model) catch |e| return fail(c_int, e, -1),
        .form = f,
        .person = optional(d.person),
    }));
}
export fn ferry_nearby(suite: ?*Suite) ?*const c.FerryNearbyDevices {
    return made(c.FerryNearbyDevices, nearbyOf, .{suite});
}
fn nearbyOf(arena: std.mem.Allocator, out: *c.FerryNearbyDevices, suite: ?*Suite) !void {
    const all = try (suite orelse return error.InvalidArgument).nearby(arena);
    const items = try arena.alloc(c.FerryNearby, all.len);
    for (all, items) |n, *o| o.* = .{
        .url = try z(arena, n.url),
        .device = try oz(arena, n.device),
        .model = try oz(arena, n.model),
        .host = try oz(arena, n.host),
        .person = try oz(arena, n.person),
        .person_id = try oz(arena, n.person_id),
        .relation = @intCast(@backingInt(n.relation)),
        .added = n.added,
    };
    out.* = .{ .items = items.ptr, .count = items.len };
}

// Pairing: a new device receives its person by a code, once in its suite.
export fn ferry_pair_offer(suite: ?*Suite, name: ?[*:0]const u8, model: ?[*:0]const u8) ?*const c.FerryPairState {
    return made(c.FerryPairState, pairOffer, .{ suite, name, model });
}
fn pairOffer(arena: std.mem.Allocator, out: *c.FerryPairState, suite: ?*Suite, name: ?[*:0]const u8, model: ?[*:0]const u8) !void {
    out.* = try pairStateOf(arena, try (suite orelse return error.InvalidArgument).pairOffer(arena, try span(name), try span(model)));
}
export fn ferry_pair_state(suite: ?*Suite) ?*const c.FerryPairState {
    return made(c.FerryPairState, pairState, .{suite});
}
fn pairState(arena: std.mem.Allocator, out: *c.FerryPairState, suite: ?*Suite) !void {
    out.* = try pairStateOf(arena, try (suite orelse return error.InvalidArgument).pairState(arena));
}
fn pairStateOf(arena: std.mem.Allocator, state: ferry.api.PairState) !c.FerryPairState {
    return switch (state) {
        .idle => .{ .status = c.FERRY_PAIR_IDLE, .code = null },
        .offering => |code| .{ .status = c.FERRY_PAIR_OFFERING, .code = try z(arena, code) },
        .paired => .{ .status = c.FERRY_PAIR_PAIRED, .code = null },
        .closed => .{ .status = c.FERRY_PAIR_CLOSED, .code = null },
    };
}
export fn ferry_connect_now(suite: ?*Suite) void {
    (suite orelse return).connectNow();
}
export fn ferry_pair_port(suite: ?*Suite) c_int {
    return (suite orelse return fail(c_int, error.InvalidArgument, -1)).pairPort() orelse -1;
}
export fn ferry_pair_stop(suite: ?*Suite) void {
    (suite orelse return).pairStop();
}
export fn ferry_pair_own_device(suite: ?*Suite, url: ?[*:0]const u8, code: ?[*:0]const u8) ?*const c.FerryPaired {
    return made(c.FerryPaired, pairOwnDevice, .{ suite, url, code });
}
fn pairOwnDevice(arena: std.mem.Allocator, out: *c.FerryPaired, suite: ?*Suite, url: ?[*:0]const u8, code: ?[*:0]const u8) !void {
    out.* = try pairedOf(arena, try (suite orelse return error.InvalidArgument).pairOwnDevice(arena, try span(url), try span(code)));
}
export fn ferry_pair_new_person(suite: ?*Suite, library: ?[*:0]const u8, url: ?[*:0]const u8, code: ?[*:0]const u8) ?*const c.FerryPaired {
    return made(c.FerryPaired, pairNewPerson, .{ suite, library, url, code });
}
fn pairNewPerson(arena: std.mem.Allocator, out: *c.FerryPaired, suite: ?*Suite, library: ?[*:0]const u8, url: ?[*:0]const u8, code: ?[*:0]const u8) !void {
    out.* = try pairedOf(arena, try (suite orelse return error.InvalidArgument).pairNewPerson(arena, try span(library), try span(url), try span(code)));
}
export fn ferry_pair_browser(suite: ?*Suite, code: ?[*:0]const u8) c_int {
    const s = suite orelse return fail(c_int, error.InvalidArgument, -1);
    return done(s.pairBrowser(span(code) catch |e| return fail(c_int, e, -1)));
}
export fn ferry_browsers(suite: ?*Suite) ?*const c.FerryBrowsers {
    return made(c.FerryBrowsers, browsersOf, .{suite});
}
fn browsersOf(arena: std.mem.Allocator, out: *c.FerryBrowsers, suite: ?*Suite) !void {
    const all = try (suite orelse return error.InvalidArgument).browsers(arena);
    const items = try arena.alloc(c.FerryBrowser, all.len);
    for (all, items) |b, *o| o.* = .{ .id = try z(arena, b.id), .person = try z(arena, b.person), .paired_ms = b.paired_ms };
    out.* = .{ .items = items.ptr, .count = items.len };
}
export fn ferry_forget_browser(suite: ?*Suite, id: ?[*:0]const u8) c_int {
    const s = suite orelse return fail(c_int, error.InvalidArgument, -1);
    return done(s.forgetBrowser(span(id) catch |e| return fail(c_int, e, -1)));
}
fn pairedOf(arena: std.mem.Allocator, p: ferry.api.Paired) !c.FerryPaired {
    return .{ .person = try z(arena, p.person), .device = try z(arena, p.device) };
}

/// An optional string, NUL-terminated in `arena`.
fn oz(arena: std.mem.Allocator, text: ?[]const u8) !?[*:0]const u8 {
    return if (text) |t| try z(arena, t) else null;
}

// The web.
export fn ferry_check_web(suite: ?*Suite, request: ?*const c.FerryWebRequest) ?*const c.FerryWebCheck {
    return made(c.FerryWebCheck, checkWeb, .{ suite, request });
}
fn checkWeb(arena: std.mem.Allocator, out: *c.FerryWebCheck, suite: ?*Suite, request: ?*const c.FerryWebRequest) !void {
    const checked = try (suite orelse return error.InvalidArgument).checkWeb(arena, try webRequestOf(request));
    out.* = .{ .verdict = @backingInt(checked.verdict), .person = try oz(arena, checked.person) };
}
export fn ferry_begin_browser_pairing(suite: ?*Suite, request: ?*const c.FerryWebRequest) ?*const c.FerryBrowserPairing {
    return made(c.FerryBrowserPairing, beginBrowserPairing, .{ suite, request });
}
fn beginBrowserPairing(arena: std.mem.Allocator, out: *c.FerryBrowserPairing, suite: ?*Suite, request: ?*const c.FerryWebRequest) !void {
    const begun = try (suite orelse return error.InvalidArgument).beginBrowserPairing(arena, try webRequestOf(request));
    out.* = .{ .code = try z(arena, begun.code), .set_cookie = try z(arena, begun.set_cookie) };
}
export fn ferry_browser_state(suite: ?*Suite, cookie: ?[*:0]const u8) c_int {
    const s = suite orelse return fail(c_int, error.InvalidArgument, -1);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const state = s.browserState(arena.allocator(), optional(cookie)) catch |e| return fail(c_int, e, -1);
    return @backingInt(state);
}
fn webRequestOf(request: ?*const c.FerryWebRequest) !ferry.api.WebRequest {
    const r = request orelse return error.InvalidArgument;
    return .{
        .method = std.enums.fromInt(ferry.api.Method, r.method) orelse return error.InvalidArgument,
        .host = optional(r.host),
        .origin = optional(r.origin),
        .fetch_site = optional(r.fetch_site),
        .cookie = optional(r.cookie),
        .from = std.Io.net.IpAddress.parse(try span(r.from), 0) catch return error.InvalidArgument,
        .ferry_request = optional(r.ferry_request),
    };
}

comptime {
    if (!std.mem.eql(u8, c.FERRY_REQUEST_HEADER, ferry.api.request_header)) @compileError("FERRY_REQUEST_HEADER is the interface's");
    if (!std.mem.eql(u8, c.FERRY_REQUEST_VALUE, ferry.api.request_value)) @compileError("FERRY_REQUEST_VALUE is the interface's");
}

// Serving, long, returning once listening.
export fn ferry_serve(suite: ?*Suite) c_int {
    const s = suite orelse return fail(c_int, error.InvalidArgument, -1);
    const got = s.serve() catch |e| return fail(c_int, e, -1);
    return got;
}
export fn ferry_stop_serving(suite: ?*Suite) void {
    (suite orelse return).stopServing();
}

// A collection.

// Opening
export fn ferry_open_collection(suite: ?*Suite, library: ?[*:0]const u8) ?*Collection {
    return Collection.open(suite orelse return fail(?*Collection, error.InvalidArgument, null), span(library) catch |e| return fail(?*Collection, e, null)) catch |e| fail(?*Collection, e, null);
}
export fn ferry_close_collection(collection: ?*Collection) void {
    (collection orelse return).close();
}
export fn ferry_collection_status(collection: ?*Collection) ?*const c.FerryCollectionStatus {
    return made(c.FerryCollectionStatus, collectionStatus, .{collection});
}
fn collectionStatus(arena: std.mem.Allocator, out: *c.FerryCollectionStatus, collection: ?*Collection) !void {
    const st = try (collection orelse return error.InvalidArgument).status(arena);
    out.* = .{ .person = try z(arena, st.person), .device = try z(arena, st.device), .library = try z(arena, st.library), .creator = try z(arena, st.creator), .others = st.others };
}
export fn ferry_digest(collection: ?*Collection) ?[*:0]const u8 {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const text = (collection orelse return fail(?[*:0]const u8, error.InvalidArgument, null)).digest(arena_state.allocator()) catch |e| return fail(?[*:0]const u8, e, null);
    return cresult.stringResult(text) catch |e| fail(?[*:0]const u8, e, null);
}
export fn ferry_add_device_address(collection: ?*Collection, url: ?[*:0]const u8) ?[*:0]const u8 {
    return addressCall(collection, url, Collection.addDeviceAddress);
}
export fn ferry_forget_device_address(collection: ?*Collection, url: ?[*:0]const u8) ?[*:0]const u8 {
    return addressCall(collection, url, Collection.forgetDeviceAddress);
}
fn addressCall(collection: ?*Collection, url: ?[*:0]const u8, comptime f: anytype) ?[*:0]const u8 {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const col = collection orelse return fail(?[*:0]const u8, error.InvalidArgument, null);
    const given = span(url) catch |e| return fail(?[*:0]const u8, e, null);
    const kept = f(col, arena_state.allocator(), given) catch |e| return fail(?[*:0]const u8, e, null);
    return cresult.stringResult(kept) catch |e| fail(?[*:0]const u8, e, null);
}
export fn ferry_device_addresses(collection: ?*Collection) ?*const c.FerryPage {
    return made(c.FerryPage, deviceAddresses, .{collection});
}
fn deviceAddresses(arena: std.mem.Allocator, out: *c.FerryPage, collection: ?*Collection) !void {
    const all = try (collection orelse return error.InvalidArgument).deviceAddresses(arena);
    const keys = try arena.alloc([*c]const u8, all.len);
    for (all, keys) |a, *k| k.* = try z(arena, a);
    out.* = .{ .keys = keys.ptr, .count = keys.len, .next = null };
}
export fn ferry_steps(collection: ?*Collection) c.FerrySteps {
    const s = (collection orelse return .{}).steps();
    return .{
        .phase = if (s.phase) |p| switch (p) {
            .crawling => c.FERRY_PHASE_CRAWLING,
            .syncing => c.FERRY_PHASE_SYNCING,
        } else c.FERRY_PHASE_NONE,
        .done = s.done,
        .total = s.total,
    };
}

// Data inline: a content type's small values, one field of a key at a time,
// under its content types' prefixes, values its own bytes (a key and field at
// most 64 KiB, a value 4 MiB, a batch 16 MiB). The private ones are this
// person's, on this device's private stream: their keys are relative,
// Ferry storing them under private/<person>/ itself.
export fn ferry_set_field(collection: ?*Collection, key: ?[*:0]const u8, field: ?[*:0]const u8, value: ?[*]const u8, value_len: usize) c_int {
    const col = collection orelse return fail(c_int, error.InvalidArgument, -1);
    col.setField(span(key) catch |e| return fail(c_int, e, -1), span(field) catch |e| return fail(c_int, e, -1), bytesOf(value, value_len) catch |e| return fail(c_int, e, -1)) catch |e| return fail(c_int, e, -1);
    return 0;
}
export fn ferry_clear_field(collection: ?*Collection, key: ?[*:0]const u8, field: ?[*:0]const u8) c_int {
    const col = collection orelse return fail(c_int, error.InvalidArgument, -1);
    col.clearField(span(key) catch |e| return fail(c_int, e, -1), span(field) catch |e| return fail(c_int, e, -1)) catch |e| return fail(c_int, e, -1);
    return 0;
}
export fn ferry_write_fields(collection: ?*Collection, writes: ?[*]const c.FerryWrite, count: usize) c_int {
    const col = collection orelse return fail(c_int, error.InvalidArgument, -1);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    col.writeFields(writesOf(arena.allocator(), writes, count) catch |e| return fail(c_int, e, -1)) catch |e| return fail(c_int, e, -1);
    return 0;
}
export fn ferry_get_fields(collection: ?*Collection, key: ?[*:0]const u8) ?*const c.FerryFields {
    const r = Result(c.FerryFields).init() catch |e| return fail(?*const c.FerryFields, e, null);
    const col = collection orelse return failFree(c.FerryFields, r, error.InvalidArgument);
    const fields = col.getFields(r.allocator, span(key) catch |e| return failFree(c.FerryFields, r, e)) catch |e| return failFree(c.FerryFields, r, e);
    const items = fieldsOf(r.allocator, fields) catch |e| return failFree(c.FerryFields, r, e);
    r.value.* = .{ .items = items.ptr, .count = items.len };
    return r.value;
}
export fn ferry_keys(collection: ?*Collection, prefix: ?[*:0]const u8, after: ?[*:0]const u8, limit: u32) ?*const c.FerryPage {
    const r = Result(c.FerryPage).init() catch |e| return fail(?*const c.FerryPage, e, null);
    const col = collection orelse return failFree(c.FerryPage, r, error.InvalidArgument);
    const page = col.keys(r.allocator, span(prefix) catch |e| return failFree(c.FerryPage, r, e), optional(after), limit) catch |e| return failFree(c.FerryPage, r, e);
    r.value.* = pageOf(r.allocator, page) catch |e| return failFree(c.FerryPage, r, e);
    return r.value;
}
export fn ferry_changes(collection: ?*Collection, since: c_longlong, after: ?[*:0]const u8, limit: u32) ?*const c.FerryChanges {
    return made(c.FerryChanges, changesOf, .{ collection, since, after, limit });
}
fn changesOf(arena: std.mem.Allocator, out: *c.FerryChanges, collection: ?*Collection, since: c_longlong, after: ?[*:0]const u8, limit: u32) !void {
    out.* = try changesFrom(arena, try (collection orelse return error.InvalidArgument).changes(arena, since, optional(after), limit));
}
export fn ferry_data_version(collection: ?*Collection) c_longlong {
    const col = collection orelse return fail(c_longlong, error.InvalidArgument, -1);
    return col.dataVersion() catch |e| fail(c_longlong, e, -1);
}
export fn ferry_membership_version(collection: ?*Collection) c_longlong {
    const col = collection orelse return fail(c_longlong, error.InvalidArgument, -1);
    return col.membershipVersion() catch |e| fail(c_longlong, e, -1);
}

fn changesFrom(arena: std.mem.Allocator, ch: ferry.api.Changes) !c.FerryChanges {
    const keys = try arena.alloc([*c]const u8, ch.keys.len);
    for (ch.keys, keys) |k, *o| o.* = try z(arena, k);
    return .{ .version = ch.version, .keys = keys.ptr, .count = keys.len, .next = if (ch.next) |n| try z(arena, n) else null };
}
export fn ferry_set_private_field(collection: ?*Collection, key: ?[*:0]const u8, field: ?[*:0]const u8, value: ?[*]const u8, value_len: usize) c_int {
    const col = collection orelse return fail(c_int, error.InvalidArgument, -1);
    col.setPrivateField(span(key) catch |e| return fail(c_int, e, -1), span(field) catch |e| return fail(c_int, e, -1), bytesOf(value, value_len) catch |e| return fail(c_int, e, -1)) catch |e| return fail(c_int, e, -1);
    return 0;
}
export fn ferry_clear_private_field(collection: ?*Collection, key: ?[*:0]const u8, field: ?[*:0]const u8) c_int {
    const col = collection orelse return fail(c_int, error.InvalidArgument, -1);
    col.clearPrivateField(span(key) catch |e| return fail(c_int, e, -1), span(field) catch |e| return fail(c_int, e, -1)) catch |e| return fail(c_int, e, -1);
    return 0;
}
export fn ferry_write_private_fields(collection: ?*Collection, writes: ?[*]const c.FerryWrite, count: usize) c_int {
    const col = collection orelse return fail(c_int, error.InvalidArgument, -1);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    col.writePrivateFields(writesOf(arena.allocator(), writes, count) catch |e| return fail(c_int, e, -1)) catch |e| return fail(c_int, e, -1);
    return 0;
}
export fn ferry_get_private_fields(collection: ?*Collection, key: ?[*:0]const u8) ?*const c.FerryFields {
    const r = Result(c.FerryFields).init() catch |e| return fail(?*const c.FerryFields, e, null);
    const col = collection orelse return failFree(c.FerryFields, r, error.InvalidArgument);
    const fields = col.getPrivateFields(r.allocator, span(key) catch |e| return failFree(c.FerryFields, r, e)) catch |e| return failFree(c.FerryFields, r, e);
    const items = fieldsOf(r.allocator, fields) catch |e| return failFree(c.FerryFields, r, e);
    r.value.* = .{ .items = items.ptr, .count = items.len };
    return r.value;
}
export fn ferry_private_keys(collection: ?*Collection, prefix: ?[*:0]const u8, after: ?[*:0]const u8, limit: u32) ?*const c.FerryPage {
    const r = Result(c.FerryPage).init() catch |e| return fail(?*const c.FerryPage, e, null);
    const col = collection orelse return failFree(c.FerryPage, r, error.InvalidArgument);
    const page = col.privateKeys(r.allocator, span(prefix) catch |e| return failFree(c.FerryPage, r, e), optional(after), limit) catch |e| return failFree(c.FerryPage, r, e);
    r.value.* = pageOf(r.allocator, page) catch |e| return failFree(c.FerryPage, r, e);
    return r.value;
}
export fn ferry_scan(collection: ?*Collection, prefix: ?[*:0]const u8, fields: ?[*]const ?[*:0]const u8, field_count: usize, after: ?[*:0]const u8, limit: u32) ?*const c.FerryScan {
    const r = Result(c.FerryScan).init() catch |e| return fail(?*const c.FerryScan, e, null);
    const col = collection orelse return failFree(c.FerryScan, r, error.InvalidArgument);
    const names = spans(r.allocator, fields, field_count) catch |e| return failFree(c.FerryScan, r, e);
    const found = col.scan(r.allocator, span(prefix) catch |e| return failFree(c.FerryScan, r, e), names, optional(after), limit) catch |e| return failFree(c.FerryScan, r, e);
    r.value.* = scanOf(r.allocator, found) catch |e| return failFree(c.FerryScan, r, e);
    return r.value;
}
export fn ferry_scan_private(collection: ?*Collection, prefix: ?[*:0]const u8, fields: ?[*]const ?[*:0]const u8, field_count: usize, after: ?[*:0]const u8, limit: u32) ?*const c.FerryScan {
    const r = Result(c.FerryScan).init() catch |e| return fail(?*const c.FerryScan, e, null);
    const col = collection orelse return failFree(c.FerryScan, r, error.InvalidArgument);
    const names = spans(r.allocator, fields, field_count) catch |e| return failFree(c.FerryScan, r, e);
    const found = col.scanPrivate(r.allocator, span(prefix) catch |e| return failFree(c.FerryScan, r, e), names, optional(after), limit) catch |e| return failFree(c.FerryScan, r, e);
    r.value.* = scanOf(r.allocator, found) catch |e| return failFree(c.FerryScan, r, e);
    return r.value;
}
export fn ferry_set_local(collection: ?*Collection, key: ?[*:0]const u8, value: ?[*]const u8, value_len: usize) c_int {
    const col = collection orelse return fail(c_int, error.InvalidArgument, -1);
    col.setLocal(span(key) catch |e| return fail(c_int, e, -1), bytesOf(value, value_len) catch |e| return fail(c_int, e, -1)) catch |e| return fail(c_int, e, -1);
    return 0;
}
export fn ferry_get_local(collection: ?*Collection, key: ?[*:0]const u8) ?*const c.FerryValue {
    const r = Result(c.FerryValue).init() catch |e| return fail(?*const c.FerryValue, e, null);
    const col = collection orelse return failFree(c.FerryValue, r, error.InvalidArgument);
    const value = col.getLocal(r.allocator, span(key) catch |e| return failFree(c.FerryValue, r, e)) catch |e| return failFree(c.FerryValue, r, e);
    r.value.* = .{ .value = value.ptr, .value_len = value.len };
    return r.value;
}
export fn ferry_remove_local(collection: ?*Collection, key: ?[*:0]const u8) c_int {
    const col = collection orelse return fail(c_int, error.InvalidArgument, -1);
    col.removeLocal(span(key) catch |e| return fail(c_int, e, -1)) catch |e| return fail(c_int, e, -1);
    return 0;
}
export fn ferry_local_keys(collection: ?*Collection, prefix: ?[*:0]const u8, after: ?[*:0]const u8, limit: u32) ?*const c.FerryPage {
    return made(c.FerryPage, localKeysOf, .{ Collection, collection, prefix, after, limit });
}
export fn ferry_field_writer(collection: ?*Collection, key: ?[*:0]const u8, field: ?[*:0]const u8) ?[*:0]const u8 {
    return writerOf(Collection, collection, key, field);
}
export fn ferry_field_author(collection: ?*Collection, key: ?[*:0]const u8, field: ?[*:0]const u8) ?[*:0]const u8 {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const col = collection orelse return fail(?[*:0]const u8, error.InvalidArgument, null);
    const by = col.author(arena.allocator(), span(key) catch |e| return fail(?[*:0]const u8, e, null), span(field) catch |e| return fail(?[*:0]const u8, e, null)) catch |e| return fail(?[*:0]const u8, e, null);
    return stringResult(by) catch |e| fail(?[*:0]const u8, e, null);
}
export fn ferry_count_fields(collection: ?*Collection, prefix: ?[*:0]const u8) ?*const c.FerryFieldCounts {
    return made(c.FerryFieldCounts, countsOf, .{ Collection, collection, prefix });
}
fn localKeysOf(arena: std.mem.Allocator, out: *c.FerryPage, comptime T: type, of: ?*T, prefix: ?[*:0]const u8, after: ?[*:0]const u8, limit: u32) !void {
    out.* = try pageOf(arena, try (of orelse return error.InvalidArgument).localKeys(arena, try span(prefix), optional(after), limit));
}
fn writerOf(comptime T: type, of: ?*T, key: ?[*:0]const u8, field: ?[*:0]const u8) ?[*:0]const u8 {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const x = of orelse return fail(?[*:0]const u8, error.InvalidArgument, null);
    const by = x.writer(arena.allocator(), span(key) catch |e| return fail(?[*:0]const u8, e, null), span(field) catch |e| return fail(?[*:0]const u8, e, null)) catch |e| return fail(?[*:0]const u8, e, null);
    return stringResult(by) catch |e| fail(?[*:0]const u8, e, null);
}
fn countsOf(arena: std.mem.Allocator, out: *c.FerryFieldCounts, comptime T: type, of: ?*T, prefix: ?[*:0]const u8) !void {
    const all = try (of orelse return error.InvalidArgument).countFields(arena, try span(prefix));
    const items = try arena.alloc(c.FerryFieldCount, all.len);
    for (all, items) |x, *o| o.* = .{ .field = try z(arena, x.field), .count = x.count };
    out.* = .{ .items = items.ptr, .count = items.len };
}
export fn ferry_open_reader(collection: ?*Collection) ?*Collection {
    return (collection orelse return fail(?*Collection, error.InvalidArgument, null)).openReader() catch |e| fail(?*Collection, e, null);
}

// Signed requests.

comptime {
    if (c.FERRY_SIGNED_LEN != signed_len) @compileError("FERRY_SIGNED_LEN is the interface's");
}

export fn ferry_sign(collection: ?*Collection, recipient: ?[*:0]const u8, bytes: ?[*]const u8, len: usize, out: ?[*]u8) c_int {
    const col = collection orelse return fail(c_int, error.InvalidArgument, -1);
    const to = out orelse return fail(c_int, error.InvalidArgument, -1);
    const word = col.sign(span(recipient) catch |e| return fail(c_int, e, -1), bytesOf(bytes, len) catch |e| return fail(c_int, e, -1)) catch |e| return fail(c_int, e, -1);
    to[0..signed_len].* = word;
    return 0;
}
export fn ferry_check_signed(collection: ?*Collection, signed: ?[*]const u8, bytes: ?[*]const u8, len: usize) ?*const c.FerrySigner {
    return made(c.FerrySigner, checkSigned, .{ Collection, collection, signed, bytes, len });
}
fn checkSigned(arena: std.mem.Allocator, out: *c.FerrySigner, comptime T: type, of: ?*T, signed: ?[*]const u8, bytes: ?[*]const u8, len: usize) !void {
    const word = (signed orelse return error.InvalidArgument)[0..signed_len].*;
    const by = try (of orelse return error.InvalidArgument).checkSigned(arena, word, try bytesOf(bytes, len));
    out.* = .{ .device = (try arena.dupeSentinel(u8, by.device, 0)).ptr, .person = (try arena.dupeSentinel(u8, by.person, 0)).ptr };
}

export fn ferry_sync(collection: ?*Collection) ?*const c.FerrySyncs {
    return made(c.FerrySyncs, syncs, .{ collection, Collection.sync });
}
fn syncs(arena: std.mem.Allocator, out: *c.FerrySyncs, collection: ?*Collection, comptime f: anytype) !void {
    const all = try f(collection orelse return error.InvalidArgument, arena);
    const items = try arena.alloc(c.FerrySynced, all.len);
    for (all, items) |x, *o| o.* = try syncedOf(arena, x);
    out.* = .{ .items = items.ptr, .count = items.len };
}
fn syncedOf(arena: std.mem.Allocator, x: ferry.api.Synced) !c.FerrySynced {
    const n = x.counts;
    return .{ .url = try z(arena, x.url), .name = if (x.name) |name| try z(arena, name) else null, .new_ops = x.new, .sent = x.sent, .failure = if (x.failure) |e| @intCast(@backingInt(codeOf(e))) else 0, .received = n.received, .won = n.won, .lost = n.lost, .known = n.known, .rejected = n.rejected, .refused = n.refused, .batches = n.batches, .bytes = n.bytes, .ms = x.ms };
}
export fn ferry_sync_with(collection: ?*Collection, url: ?[*:0]const u8) ?*const c.FerrySynced {
    return made(c.FerrySynced, syncWith, .{ collection, url });
}
fn syncWith(arena: std.mem.Allocator, out: *c.FerrySynced, collection: ?*Collection, url: ?[*:0]const u8) !void {
    out.* = try syncedOf(arena, try (collection orelse return error.InvalidArgument).syncWith(arena, try span(url)));
}
export fn ferry_sync_recent(collection: ?*Collection) ?*const c.FerrySyncs {
    return made(c.FerrySyncs, syncs, .{ collection, Collection.syncRecent });
}

// This person's progress and lists.
export fn ferry_set_progress(collection: ?*Collection, key: ?[*:0]const u8, place: ?[*]const u8, place_len: usize) c_int {
    const col = collection orelse return fail(c_int, error.InvalidArgument, -1);
    return done(col.setProgress(span(key) catch |e| return fail(c_int, e, -1), bytesOf(place, place_len) catch |e| return fail(c_int, e, -1)));
}
export fn ferry_progress(collection: ?*Collection, key: ?[*:0]const u8) ?*const c.FerryProgress {
    return made(c.FerryProgress, progressOf, .{ collection, key });
}
fn progressOf(arena: std.mem.Allocator, out: *c.FerryProgress, collection: ?*Collection, key: ?[*:0]const u8) !void {
    const p = try (collection orelse return error.InvalidArgument).progress(arena, try span(key));
    const devices = try arena.alloc(c.FerryDeviceProgress, p.devices.len);
    for (p.devices, devices) |d, *o| o.* = .{ .device = try z(arena, d.device), .place = d.place.ptr, .place_len = d.place.len };
    out.* = .{ .place = if (p.place) |v| v.ptr else null, .place_len = if (p.place) |v| v.len else 0, .written_ms = p.written_ms, .devices = devices.ptr, .device_count = devices.len };
}
export fn ferry_clear_progress(collection: ?*Collection, key: ?[*:0]const u8) c_int {
    const col = collection orelse return fail(c_int, error.InvalidArgument, -1);
    return done(col.clearProgress(span(key) catch |e| return fail(c_int, e, -1)));
}
export fn ferry_lists(collection: ?*Collection) ?*const c.FerryLists {
    return made(c.FerryLists, listsOf, .{collection});
}
fn listsOf(arena: std.mem.Allocator, out: *c.FerryLists, collection: ?*Collection) !void {
    const all = try (collection orelse return error.InvalidArgument).lists(arena);
    const items = try arena.alloc(c.FerryList, all.len);
    for (all, items) |l, *o| {
        const entries = try arena.alloc(c.FerryListEntry, l.entries.len);
        for (l.entries, entries) |e, *x| x.* = .{ .key = try z(arena, e.key), .value = try z(arena, e.value) };
        o.* = .{
            .id = try z(arena, l.id),
            .name = try z(arena, l.name),
            .owner = try z(arena, l.owner),
            .owner_name = if (l.owner_name) |n| try z(arena, n) else null,
            .mine = l.mine,
            .mode = @backingInt(l.mode),
            .entries = entries.ptr,
            .entry_count = entries.len,
        };
    }
    out.* = .{ .items = items.ptr, .count = items.len };
}
export fn ferry_create_list(collection: ?*Collection, name: ?[*:0]const u8) ?[*:0]const u8 {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const col = collection orelse return fail(?[*:0]const u8, error.InvalidArgument, null);
    const id = col.createList(arena.allocator(), span(name) catch |e| return fail(?[*:0]const u8, e, null)) catch |e| return fail(?[*:0]const u8, e, null);
    return stringResult(id) catch |e| fail(?[*:0]const u8, e, null);
}
export fn ferry_rename_list(collection: ?*Collection, id: ?[*:0]const u8, name: ?[*:0]const u8) c_int {
    const col = collection orelse return fail(c_int, error.InvalidArgument, -1);
    return done(col.renameList(span(id) catch |e| return fail(c_int, e, -1), span(name) catch |e| return fail(c_int, e, -1)));
}
export fn ferry_remove_list(collection: ?*Collection, id: ?[*:0]const u8) c_int {
    const col = collection orelse return fail(c_int, error.InvalidArgument, -1);
    return done(col.removeList(span(id) catch |e| return fail(c_int, e, -1)));
}
export fn ferry_set_list_entry(collection: ?*Collection, id: ?[*:0]const u8, key: ?[*:0]const u8, value: ?[*:0]const u8) c_int {
    const col = collection orelse return fail(c_int, error.InvalidArgument, -1);
    return done(col.setListEntry(span(id) catch |e| return fail(c_int, e, -1), span(key) catch |e| return fail(c_int, e, -1), span(value) catch |e| return fail(c_int, e, -1)));
}
export fn ferry_set_list_mode(collection: ?*Collection, id: ?[*:0]const u8, mode: c.FerryMode) c_int {
    const col = collection orelse return fail(c_int, error.InvalidArgument, -1);
    const m = std.enums.fromInt(ferry.api.Mode, mode) orelse return fail(c_int, error.InvalidArgument, -1);
    return done(col.setListMode(span(id) catch |e| return fail(c_int, e, -1), m));
}

/// Ferry's version, as its builder stamped it; static, never freed.
export fn ferry_version() [*:0]const u8 {
    return ferry.version ++ "";
}

export fn ferry_free(result: ?*const anyopaque) void {
    const bytes: [*]const u8 = @ptrCast(result orelse return);
    const prefix: *const Prefix = @ptrCast(@alignCast(bytes - @sizeOf(Prefix)));
    free(prefix.arena);
}

export fn ferry_error() Code {
    return last_error;
}

export fn ferry_error_name() [*:0]const u8 {
    return last_error_name;
}

export fn ferry_set_error(@"error": Code, name: [*:0]const u8) void {
    // `other` with a name Ferry numbers is that error.
    last_error = if (@"error" == .other) codeNamed(std.mem.span(name)) else @"error";
    last_error_name = if (last_error != .other) code_names[@intCast(@backingInt(last_error))] else name;
}

export fn ferry_name_error(@"error": c_int) ?[*:0]const u8 {
    if (@"error" < 0 or @"error" >= code_names.len) return null;
    return code_names[@intCast(@"error")];
}

test "the header declares the interface's functions, in its order" {
    var declared = std.mem.tokenizeScalar(u8, @embedFile("ferry.h text"), '\n');
    var exported = std.mem.splitSequence(u8, @embedFile("capi.zig"), "\nexport fn ");
    _ = exported.next();
    while (exported.next()) |rest| {
        const name = rest[0..std.mem.indexOfScalar(u8, rest, '(').?];
        while (declared.next()) |line| {
            if (std.mem.startsWith(u8, line, "//") or line[0] == ' ') continue; // comments, and struct members
            const open = std.mem.indexOf(u8, line, "(") orelse continue;
            const start = std.mem.lastIndexOfAny(u8, line[0..open], " *") orelse continue;
            try std.testing.expectEqualStrings(name, line[start + 1 .. open]);
            break;
        } else return error.Undeclared;
    }
    while (declared.next()) |line| {
        if (line[0] != ' ' and !std.mem.startsWith(u8, line, "//") and std.mem.indexOf(u8, line, "ferry_") != null and std.mem.indexOf(u8, line, "(") != null) return error.Unexported;
    }
}

test "an error is recorded by its code, the system's as other" {
    try std.testing.expect(fail(c_int, error.ServiceType, -1) == -1);
    try std.testing.expectEqual(Code.service_type, ferry_error());
    try std.testing.expectEqualStrings("ServiceType", std.mem.span(ferry_error_name()));
    _ = fail(c_int, error.ConnectionRefused, -1);
    try std.testing.expectEqual(Code.other, ferry_error());
    try std.testing.expectEqualStrings("ConnectionRefused", std.mem.span(ferry_error_name()));
}

test "opening checks the app it's given" {
    const prefixes = [_][*c]const u8{ "s/", "su/" };
    var a: c.FerryApp = .{
        .suite = "org.example.sample",
        .service_type = "_sample._tcp",
        .strings = .{
            .instance_prefix = "sample-",
            .environment_prefix = "SAMPLE_",
            .data_directory = "Sample",
        },
        .prefixes = &prefixes,
        .prefix_count = prefixes.len,
        .first_list = "Favorites",
    };
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var path_buf: [256]u8 = undefined;
    const dir = try std.fmt.bufPrintSentinel(&path_buf, ".zig-cache/tmp/{s}", .{tmp.sub_path}, 0);
    var common_buf: [256]u8 = undefined;
    const common = try std.fmt.bufPrintSentinel(&common_buf, "{s}/shared", .{dir}, 0);
    const suite = ferry_open_suite(&a, dir, common, null) orelse return error.TestUnexpectedResult;
    defer ferry_close_suite(suite);
    // Its app was borrowed only for the call.
    a.prefixes = &[_][*c]const u8{"zz/"};
    const library = ferry_create_library(suite, "Home") orelse return error.TestUnexpectedResult;
    defer ferry_free(library);
    const collection = ferry_open_collection(suite, library) orelse return error.TestUnexpectedResult;
    defer ferry_close_collection(collection);
    try std.testing.expectEqual(@as(c_int, 0), ferry_set_field(collection, "s/hal/03-daisy", "title", "Daisy", 5));
    try std.testing.expectEqual(@as(c_int, -1), ferry_set_field(collection, "zz/x", "title", "Daisy", 5));
    try std.testing.expectEqual(Code.outside_types, ferry_error());
    const fields = ferry_get_fields(collection, "s/hal/03-daisy") orelse return error.TestUnexpectedResult;
    defer ferry_free(fields);
    try std.testing.expectEqual(@as(usize, 1), fields.count);
    try std.testing.expectEqualStrings("Daisy", fields.items[0].value[0..fields.items[0].value_len]);
    const libraries = ferry_libraries(suite) orelse return error.TestUnexpectedResult;
    defer ferry_free(libraries);
    try std.testing.expectEqualStrings(std.mem.span(library), std.mem.span(libraries.items[0].id));
    // Served, for devices; a browser's checks made for its front-end.
    const port = ferry_serve(suite);
    try std.testing.expect(port > 0);
    const asked: c.FerryWebRequest = .{ .method = c.FERRY_METHOD_GET, .host = "192.168.1.5:8080", .origin = null, .fetch_site = null, .cookie = null, .from = "192.168.1.20", .ferry_request = null };
    const checked = ferry_check_web(suite, &asked) orelse return error.TestUnexpectedResult;
    defer ferry_free(checked);
    try std.testing.expectEqual(@as(c_uint, c.FERRY_WEB_UNPAIRED), checked.verdict);
    // A change needs Ferry's request header: beginning pairing is one.
    var unmarked = asked;
    unmarked.method = c.FERRY_METHOD_POST;
    const refused = ferry_check_web(suite, &unmarked) orelse return error.TestUnexpectedResult;
    defer ferry_free(refused);
    try std.testing.expectEqual(@as(c_uint, c.FERRY_WEB_UNMARKED), refused.verdict);
    try std.testing.expect(ferry_begin_browser_pairing(suite, &unmarked) == null);
    try std.testing.expectEqual(Code.refused, ferry_error());
    var marked = unmarked;
    marked.ferry_request = c.FERRY_REQUEST_VALUE;
    const begun = ferry_begin_browser_pairing(suite, &marked) orelse return error.TestUnexpectedResult;
    defer ferry_free(begun);
    try std.testing.expectEqual(@as(usize, 6), std.mem.span(begun.code).len);
    try std.testing.expectEqual(@as(c_int, c.FERRY_BROWSER_NONE), ferry_browser_state(suite, null));
    var bad = asked;
    bad.from = "skynet";
    try std.testing.expect(ferry_check_web(suite, &bad) == null);
    try std.testing.expectEqual(Code.invalid_argument, ferry_error());
    ferry_stop_serving(suite);
    a.prefixes = &prefixes;
    a.service_type = "_a--b._tcp";
    try std.testing.expect(ferry_open_suite(&a, null, null, null) == null);
    try std.testing.expectEqual(Code.service_type, ferry_error());
    a.service_type = "_sample._tcp";
    a.strings.environment_prefix = "SAMPLE";
    try std.testing.expect(ferry_open_suite(&a, null, null, null) == null);
    try std.testing.expectEqual(Code.strings, ferry_error());
    try std.testing.expect(ferry_open_suite(null, null, null, null) == null);
    try std.testing.expectEqual(Code.invalid_argument, ferry_error());
    // An array missing with a count given.
    a.strings.environment_prefix = "SAMPLE_";
    for (0..3) |which| {
        var missing = a;
        switch (which) {
            0 => missing.prefixes = null,
            1 => missing.owned_count = 1,
            else => missing.renamed_count = 1,
        }
        try std.testing.expect(ferry_open_suite(&missing, null, null, null) == null);
        try std.testing.expectEqual(Code.invalid_argument, ferry_error());
    }
}

test "ferry_name_error names each code as Zig names its error" {
    try std.testing.expectEqualStrings("NoLibrary", std.mem.span(ferry_name_error(@backingInt(Code.no_library)).?));
    try std.testing.expectEqualStrings("Other", std.mem.span(ferry_name_error(@backingInt(Code.other)).?));
    try std.testing.expectEqualStrings("", std.mem.span(ferry_name_error(0).?));
    try std.testing.expect(ferry_name_error(-1) == null);
    try std.testing.expect(ferry_name_error(code_names.len) == null);
}

test "every API error has a code, and every code but none and other an error" {
    const errors = @typeInfo(ferry.api.Error).error_set.error_names.?;
    for (errors) |name| {
        for (code_names) |code| {
            if (std.mem.eql(u8, std.mem.span(code), name)) break;
        } else return error.Uncoded;
    }
    for (code_names[1 .. code_names.len - 1]) |code| {
        for (errors) |name| {
            if (std.mem.eql(u8, std.mem.span(code), name)) break;
        } else return error.NoSuchError;
    }
}

test "ferry_version is the stamped version" {
    try std.testing.expectEqualStrings(ferry.version, std.mem.span(ferry_version()));
}

test "a result is freed whole, with all it points to" {
    const Pair = extern struct { name: [*:0]const u8, count: u64 };
    const r = try Result(Pair).init();
    r.value.* = .{ .name = try r.allocator.dupeSentinel(u8, "hal", 0), .count = 1 };
    try std.testing.expectEqualStrings("hal", std.mem.span(r.value.name));
    ferry_free(r.value);
    ferry_free(null);
}

test "a call without its handle fails, saying why" {
    try std.testing.expectEqual(@as(c_int, -1), ferry_accept_invitation(null, "0"));
    try std.testing.expectEqual(Code.invalid_argument, ferry_error());
    try std.testing.expectEqualStrings("InvalidArgument", std.mem.span(ferry_error_name()));
    try std.testing.expect(ferry_collection_status(null) == null);
}
