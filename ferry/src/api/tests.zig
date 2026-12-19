//! Ferry's API's tests (see api.zig), through its suites and collections.

const std = @import("std");
const api = @import("api.zig");
const common = @import("common.zig");
const App = api.App;
const Error = api.Error;
const limits = api.limits;
const WebRequest = api.WebRequest;
const WebVerdict = api.WebVerdict;
const BrowserState = api.BrowserState;
const Write = api.Write;
const Changes = api.Changes;
const Form = api.Form;
const Progress = api.Progress;
const Mode = api.Mode;
const sync_ = common.sync_;
const Suite = @import("suite.zig").Suite;
const Collection = @import("collection.zig").Collection;

const sample: App = @import("../app/sample.zig").app;
const testkit = @import("../testkit.zig");

test "opening refuses an app ill formed" {
    var threaded: std.Io.Threaded = .init(std.testing.allocator, .{});
    defer threaded.deinit();
    const io = threaded.io();
    var bad = sample;
    bad.service_type = "_a--b._tcp";
    try std.testing.expectError(error.ServiceType, Suite.open(std.testing.allocator, io, bad, null, null));
    try std.testing.expectError(error.ServiceType, Suite.open(std.testing.allocator, io, sample, null, .{ .service_type = "_a--b._tcp", .pair_type = "_a-pair._tcp" }));
    // A pairing type too long for a service name, or the two alike.
    try std.testing.expectError(error.ServiceType, Suite.open(std.testing.allocator, io, sample, null, .{ .service_type = "_a._tcp", .pair_type = "_a-pairing-types-x._tcp" }));
    try std.testing.expectError(error.ServiceType, Suite.open(std.testing.allocator, io, sample, null, .{ .service_type = "_a._tcp", .pair_type = "_a._tcp" }));
}

test "a collection's data inline, private, and this device's own, through the API" {
    var threaded: std.Io.Threaded = .init(std.testing.allocator, .{});
    defer threaded.deinit();
    const io = threaded.io();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const dir = try std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}", .{tmp.sub_path});

    const suite = try Suite.open(std.testing.allocator, io, sample, dir, null);
    defer suite.close();
    try std.testing.expectEqual(@as(usize, 0), (try suite.libraries(arena)).len);
    try std.testing.expectError(error.NoLibrary, Collection.open(suite, "00"));
    // Described by a generic name, as tvOS gives one: named, as it creates
    // a library, by its host (not serving, as the network names it).
    try suite.describe(.{ .name = "Apple TV", .model = "AppleTV14,1", .form = .tv });
    const library = try suite.createLibrary(arena, "Home");
    {
        const named = (try suite.devices(arena, library))[0];
        try std.testing.expect(named.name != null and !std.mem.eql(u8, named.name.?, "Apple TV"));
        try std.testing.expectEqual(Form.tv, named.form);
        // Unnamed again, for what follows.
        try suite.describe(.{ .name = "", .model = "AppleTV14,1", .form = .tv });
    }
    try std.testing.expectError(error.TooMany, suite.createLibrary(arena, "Again"));
    try std.testing.expectEqualStrings(library, (try suite.libraries(arena))[0].id);
    try std.testing.expectEqual(@as(u32, 1), (try suite.status(arena)).libraries);
    // This device is listed as its person's.
    const own = try suite.devices(arena, library);
    try std.testing.expectEqual(@as(usize, 1), own.len);
    try std.testing.expect(own[0].you);

    const c = try Collection.open(suite, library);
    defer c.close();
    try c.setField("s/hal/03-daisy", "title", "Daisy");
    try c.writeFields(&.{
        .{ .key = "s/hal/04-bicycle", .field = "title", .value = "Bicycle" },
        .{ .key = "s/hal/03-daisy", .field = "number", .value = "3" },
    });
    const daisy = try c.getFields(arena, "s/hal/03-daisy");
    try std.testing.expectEqual(@as(usize, 2), daisy.len);
    try std.testing.expectEqualStrings("number", daisy[0].name);
    try std.testing.expect(daisy[0].written_ms > 0);
    try c.clearField("s/hal/03-daisy", "number");
    try std.testing.expectEqual(@as(usize, 1), (try c.getFields(arena, "s/hal/03-daisy")).len);
    const page = try c.keys(arena, "s/", null, 1);
    try std.testing.expectEqualStrings("s/hal/03-daisy", page.keys[0]);
    try std.testing.expectEqualStrings("s/hal/04-bicycle", (try c.keys(arena, "s/", page.next, 1)).keys[0]);
    try std.testing.expectEqualStrings("Bicycle", (try c.scan(arena, "s/", &.{"title"}, null, 10)).entries[1].fields[0].value);
    // Outside its content types, or over a limit: refused.
    try std.testing.expectError(error.OutsideTypes, c.setField("x/elsewhere", "a", "b"));
    try std.testing.expectError(error.OutsideTypes, c.setField("members", "a", "b"));
    const big = try arena.alloc(u8, limits.value + 1);
    @memset(big, 'a');
    try std.testing.expectError(error.TooLarge, c.setField("s/hal/03-daisy", "title", big));

    // Private, by keys relative to this person's.
    try c.setPrivateField("s/hal/03-daisy", "progress", "12");
    try std.testing.expectEqualStrings("12", (try c.getPrivateFields(arena, "s/hal/03-daisy"))[0].value);
    try std.testing.expectEqualStrings("s/hal/03-daisy", (try c.privateKeys(arena, "s/", null, 10)).keys[0]);
    try std.testing.expectEqual(@as(usize, 0), (try c.getFields(arena, "s/hal/03-daisy/progress")).len);

    // This device's own.
    try c.setLocal("listing:a", "x");
    try std.testing.expectEqualStrings("x", try c.getLocal(arena, "listing:a"));
    try std.testing.expectEqualStrings("listing:a", (try c.localKeys(arena, "listing:", null, 10)).keys[0]);
    try c.removeLocal("listing:a");
    try std.testing.expectError(error.NoSuchKey, c.getLocal(arena, "listing:a"));

    // Changes, since a version, or all from 0.
    const all_keys = try c.changes(arena, 0, null, 100);
    try std.testing.expect(all_keys.keys.len >= 2);
    const now = all_keys.version;
    try c.setField("s/hal/05-pod-bay", "title", "Pod Bay");
    try c.setPrivateField("s/hal/04-bicycle", "seen", "1");
    const since = try c.changes(arena, now, null, 100);
    try std.testing.expect(since.version > now);
    try std.testing.expectEqual(@as(usize, 2), since.keys.len);
    try std.testing.expectEqualStrings("s/hal/04-bicycle", since.keys[0]);
    try std.testing.expectEqualStrings("s/hal/05-pod-bay", since.keys[1]);
    const first = try c.changes(arena, now, null, 1);
    try std.testing.expectEqual(@as(usize, 1), first.keys.len);
    try std.testing.expectEqualStrings("s/hal/05-pod-bay", (try c.changes(arena, now, first.next, 1)).keys[0]);
    // A limit of 0 is none: one page, the last.
    const unlimited = try c.changes(arena, now, null, 0);
    try std.testing.expectEqual(@as(usize, 2), unlimited.keys.len);
    try std.testing.expectEqual(@as(?[]const u8, null), unlimited.next);

    // Served, for devices alone.
    const served_port = try suite.serve();
    var client: std.http.Client = .{ .allocator = std.testing.allocator, .io = io };
    defer client.deinit();
    // A browser can't speak its sessions: closed unanswered.
    if (client.fetch(.{ .location = .{ .url = try std.fmt.allocPrint(arena, "http://127.0.0.1:{d}/ferry/pair", .{served_port}) }, .method = .POST, .payload = "" })) |_| return error.TestUnexpectedResult else |_| {}
    try std.testing.expectEqual(served_port, try suite.serve());
    suite.stopServing();

    // Syncing with a device that isn't there says so, and fails nothing else.
    const unanswered = try c.syncWith(arena, "http://127.0.0.1:1/");
    try std.testing.expect(unanswered.failure != null);
    try std.testing.expect(c.steps().phase == null);

    // A reader, on a connection of its own, sees what's committed.
    const reader = try c.openReader();
    defer reader.close();
    try std.testing.expectEqualStrings("Bicycle", (try reader.getFields(arena, "s/hal/04-bicycle"))[0].value);
    try std.testing.expectEqual(@as(usize, 2), (try reader.privateKeys(arena, "s/", null, 10)).keys.len);
    try std.testing.expect((try reader.changes(arena, 0, null, 100)).keys.len >= 3);

    // Progress, this person's and each device's last.
    try c.setProgress("s/hal/03-daisy", "page 4");
    const p = try c.progress(arena, "s/hal/03-daisy");
    try std.testing.expectEqualStrings("page 4", p.place.?);
    // When it was written, as an item was last played.
    try std.testing.expect(p.written_ms > 1_700_000_000_000);
    try std.testing.expectEqual(@as(usize, 1), p.devices.len);
    try c.clearProgress("s/hal/03-daisy");
    const cleared = try c.progress(arena, "s/hal/03-daisy");
    try std.testing.expect(cleared.place == null and cleared.written_ms == 0);

    // Lists, their entries' values the app's.
    const id = try c.createList(arena, "Favorites");
    try c.setListEntry(id, "s/hal/03-daisy", "1");
    try c.setListEntry(id, "s/hal/09-later", "w\tLater\t");
    try std.testing.expectError(error.OutsideTypes, c.setListEntry(id, "x/elsewhere", "1"));
    const all = try c.lists(arena);
    try std.testing.expectEqualStrings("Favorites", all[0].name);
    try std.testing.expectEqual(@as(usize, 2), all[0].entries.len);
    try c.setListMode(id, .shared);
    try std.testing.expectEqual(Mode.shared, (try c.lists(arena))[0].mode);
    try c.setListEntry(id, "s/hal/03-daisy", "");
    try std.testing.expectEqual(@as(usize, 1), (try c.lists(arena))[0].entries.len);
    try c.removeList(id);
    try std.testing.expectEqualStrings("Favorites", (try c.lists(arena))[0].name);
}

test "a device pairs as another of a person's, and the person names, models, and removes it, then leaves" {
    const io = std.testing.io;
    const gpa = std.testing.allocator;
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const dir = try std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    const advertised = testkit.discovery("ft");
    const a = try Suite.open(gpa, io, sample, try std.fmt.allocPrint(arena, "{s}/a", .{dir}), advertised);
    defer a.close();
    const b = try Suite.open(gpa, io, sample, try std.fmt.allocPrint(arena, "{s}/b", .{dir}), advertised);
    defer b.close();
    const id = try a.createLibrary(arena, "");
    try std.testing.expectError(error.PersonExists, a.pairOffer(arena, "Perihelion", ""));

    // b offers, on a port of its own; a wrong code is refused, the right
    // one taken.
    try std.testing.expectEqual(@as(?u16, null), b.pairPort());
    const code = (try b.pairOffer(arena, "Hal", "iPhone14,4")).offering;
    try std.testing.expectEqual(b.pairing.?.host.port, b.pairPort().?);
    const url = try std.fmt.allocPrint(arena, "http://127.0.0.1:{d}/", .{b.pairing.?.host.port});
    var wrong = try arena.dupe(u8, code);
    wrong[0] = if (wrong[0] == '9') '0' else wrong[0] + 1;
    try std.testing.expectError(error.WrongCode, a.pairOwnDevice(arena, url, wrong));
    const paired = try a.pairOwnDevice(arena, url, code);
    try std.testing.expect(try b.pairState(arena) == .paired);
    try std.testing.expectEqualStrings((try a.status(arena)).person, paired.person);
    try std.testing.expectEqualStrings(paired.person, (try b.status(arena)).person);
    try std.testing.expectEqualStrings(id, (try b.libraries(arena))[0].id);

    // a's devices: b, recorded as the person's, and a, once named.
    const a_device = (try a.status(arena)).device;
    try a.nameDevice(a_device, "Perihelion");
    // Described, as it starts: a name of its own kept, its model and its
    // person's name recorded once a sync's run.
    try a.describe(.{ .name = "iPhone", .model = "iPhone14,4", .form = .phone, .person = "Hal" });
    a.recordDescription();
    try std.testing.expectEqualStrings("Hal", (try a.members(arena, id))[0].name.?);
    const listed = try a.devices(arena, id);
    try std.testing.expectEqual(@as(usize, 2), listed.len);
    for (listed) |d| if (d.you) {
        try std.testing.expectEqualStrings("Perihelion", d.name.?);
        try std.testing.expectEqual(Form.phone, d.form);
        try std.testing.expect(d.model != null);
    } else try std.testing.expectEqualStrings(paired.device, d.id);

    // b syncs with a, named as a's key is in the library, not as anyone
    // at its address advertised.
    {
        const port = try a.serve();
        defer a.stopServing();
        const at_b = try Collection.open(b, id);
        defer at_b.close();
        const members_before = try at_b.membershipVersion();
        const synced = try at_b.syncWith(arena, try std.fmt.allocPrint(arena, "http://127.0.0.1:{d}/", .{port}));
        try std.testing.expectEqual(@as(?Error, null), synced.failure);
        try std.testing.expectEqualStrings("Perihelion", synced.name.?);
        // The person's name, set on a, is b's as the sync commits it, on
        // a connection of its own, so the version an app polls changes.
        try std.testing.expect(try at_b.membershipVersion() != members_before);
        try std.testing.expectEqualStrings("Hal", (try b.members(arena, id))[0].name.?);
        // Counted, and alike once synced: each its library's creator's.
        try std.testing.expect(synced.counts.batches > 0 and synced.counts.bytes > 0);
        const at_a = try Collection.open(a, id);
        defer at_a.close();
        try std.testing.expectEqualStrings(try at_a.digest(arena), try at_b.digest(arena));
        try std.testing.expectEqualStrings((try a.status(arena)).person, (try at_b.status(arena)).creator);
        // A device added by address, kept as its base URL, then forgotten.
        try std.testing.expectEqualStrings("http://hal.local:51234", try at_b.addDeviceAddress(arena, "http://hal.local:51234/"));
        try std.testing.expectEqual(@as(usize, 1), (try at_b.deviceAddresses(arena)).len);
        _ = try at_b.forgetDeviceAddress(arena, "http://hal.local:51234");
        try std.testing.expectEqual(@as(usize, 0), (try at_b.deviceAddresses(arena)).len);
    }

    // The library named, a member added and removed for good.
    try a.nameLibrary(id, "Home");
    try std.testing.expectEqualStrings("Home", (try a.libraries(arena))[0].name.?);
    const art: [64]u8 = @splat('a');
    try a.addMember(id, &art);
    try std.testing.expectEqual(@as(usize, 2), (try a.members(arena, id)).len);
    try a.removeMember(id, &art);
    try std.testing.expectEqual(@as(usize, 1), (try a.members(arena, id)).len);
    try std.testing.expectError(error.InvalidArgument, a.addMember(id, "skynet"));
    try std.testing.expectError(error.NoLibrary, a.members(arena, "00"));

    // b removed: a's devices are a's alone. b hears so as it syncs, then
    // leaves without reaching anyone, as none would take its removal.
    try a.removeDevice(id, paired.device);
    try std.testing.expectEqual(@as(usize, 1), (try a.devices(arena, id)).len);
    {
        const port = try a.serve();
        const at_b = try Collection.open(b, id);
        const before = try at_b.dataVersion();
        const members_before = try at_b.membershipVersion();
        {
            // Another connection's commit changes it; its own reads don't.
            const other = try Collection.open(b, id);
            defer other.close();
            try other.setField("s/hal/03-daisy", "name", "Daisy");
        }
        try std.testing.expect(try at_b.dataVersion() != before);
        // A name written through the suite, the membership's.
        try b.nameDevice((try b.status(arena)).device, "Hal");
        try std.testing.expect(try at_b.membershipVersion() != members_before);
        const told = try at_b.syncWith(arena, try std.fmt.allocPrint(arena, "http://127.0.0.1:{d}/", .{port}));
        try std.testing.expectEqual(@as(?Error, error.Removed), told.failure);
        at_b.close();
        a.stopServing();
        try b.leaveLibrary(id);
        try std.testing.expectEqual(@as(usize, 0), (try b.libraries(arena)).len);
    }
    const c = try Collection.open(a, id);
    try std.testing.expectError(error.Busy, a.leaveLibrary(id));
    c.close();
    try a.leaveLibrary(id);
    try std.testing.expectEqual(@as(usize, 0), (try a.libraries(arena)).len);
    try std.testing.expect(!(try a.status(arena)).paired);
}

test "a device in two libraries: joined to another person's, then its own, each its own collection, both served" {
    const io = std.testing.io;
    const gpa = std.testing.allocator;
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const dir = try std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    const advertised = testkit.discovery("ft");
    const hal = try Suite.open(gpa, io, sample, try std.fmt.allocPrint(arena, "{s}/hal", .{dir}), advertised);
    defer hal.close();
    const art = try Suite.open(gpa, io, sample, try std.fmt.allocPrint(arena, "{s}/art", .{dir}), advertised);
    defer art.close();

    // Hal's library, which Art joins as a new member.
    const hals = try hal.createLibrary(arena, "Hal's");
    const code = (try art.pairOffer(arena, "Art", "")).offering;
    _ = try hal.pairNewPerson(arena, hals, try std.fmt.allocPrint(arena, "http://127.0.0.1:{d}", .{art.pairing.?.host.port}), code);
    try std.testing.expect(try art.pairState(arena) == .paired);
    // Then Art's own, beside it.
    const arts = try art.createLibrary(arena, "Art's");
    try std.testing.expectError(error.TooMany, art.createLibrary(arena, ""));
    const listed = try art.libraries(arena);
    try std.testing.expectEqual(@as(usize, 2), listed.len);
    try std.testing.expectEqual(@as(u32, 2), (try art.status(arena)).libraries);
    try std.testing.expectEqualStrings("Art's", (for (listed) |l| {
        if (std.mem.eql(u8, l.id, arts)) break l;
    } else unreachable).name.?);

    // Each collection its own.
    {
        const in_hals = try Collection.open(art, hals);
        defer in_hals.close();
        try in_hals.setField("s/1", "name", "Daisy");
        const in_arts = try Collection.open(art, arts);
        defer in_arts.close();
        try in_arts.setField("s/2", "name", "Bicycle");
        try std.testing.expectEqual(@as(usize, 0), (try in_arts.getFields(arena, "s/1")).len);
    }

    // Art serves both; Hal syncs its own library's with Art's.
    _ = try art.serve();
    defer art.stopServing();
    const at_hal = try Collection.open(hal, hals);
    defer at_hal.close();
    const synced = try at_hal.syncWith(arena, try std.fmt.allocPrint(arena, "http://127.0.0.1:{d}", .{art.serving.?.host.port}));
    try std.testing.expectEqual(@as(?Error, null), synced.failure);
    try std.testing.expectEqualStrings("Daisy", (try at_hal.getFields(arena, "s/1"))[0].value);
    try std.testing.expectEqual(@as(usize, 0), (try at_hal.getFields(arena, "s/2")).len);
    // Who wrote a field, by its writer's certificate: Art's, then Hal's own.
    try std.testing.expectEqualStrings((try art.status(arena)).person, try at_hal.author(arena, "s/1", "name"));
    try at_hal.setField("s/3", "name", "Hal");
    try std.testing.expectEqualStrings((try hal.status(arena)).person, try at_hal.author(arena, "s/3", "name"));
    try std.testing.expectError(error.NoSuchKey, at_hal.author(arena, "s/3", "skynet"));

    // Art leaves its own: Hal's remains, in the first place.
    try art.leaveLibrary(arts);
    try std.testing.expectEqual(@as(usize, 1), (try art.libraries(arena)).len);
    try std.testing.expectEqualStrings(hals, (try art.libraries(arena))[0].id);
}

test "an invitation: a library listing this device's person, found by asking, joined, and synced" {
    const io = std.testing.io;
    const gpa = std.testing.allocator;
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const dir = try std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    const advertised = testkit.discovery("ft");
    const hal = try Suite.open(gpa, io, sample, try std.fmt.allocPrint(arena, "{s}/hal", .{dir}), advertised);
    defer hal.close();
    const art = try Suite.open(gpa, io, sample, try std.fmt.allocPrint(arena, "{s}/art", .{dir}), advertised);
    defer art.close();
    const arts = try art.createLibrary(arena, "Art's");
    const hals = try hal.createLibrary(arena, "Hal's");
    {
        const c = try Collection.open(hal, hals);
        defer c.close();
        try c.setField("s/1", "name", "Daisy");
    }
    _ = try hal.serve();
    defer hal.stopServing();
    const url = try std.fmt.allocPrint(arena, "http://127.0.0.1:{d}", .{hal.serving.?.host.port});

    // Not a member yet: nothing to join.
    try std.testing.expectEqual(@as(usize, 0), (try art.invitationsFrom(arena, url)).len);
    try std.testing.expectError(error.NoLibrary, art.acceptInvitation(hals));
    // Added by Hal: invited.
    try hal.addMember(hals, (try art.status(arena)).person);
    const found = try art.invitationsFrom(arena, url);
    try std.testing.expectEqual(@as(usize, 1), found.len);
    try std.testing.expectEqualStrings(hals, found[0].id);
    try std.testing.expectEqualStrings("Hal's", found[0].name.?);
    try std.testing.expectEqual(@as(u32, 2), found[0].members);

    try art.acceptInvitation(hals);
    try std.testing.expectEqual(@as(usize, 2), (try art.libraries(arena)).len);
    const c = try Collection.open(art, hals);
    defer c.close();
    try std.testing.expectEqualStrings("Daisy", (try c.getFields(arena, "s/1"))[0].value);
    // Its own untouched, and nothing more to join.
    try std.testing.expectEqual(@as(usize, 0), (try art.invitationsFrom(arena, url)).len);
    _ = arts;

    // Asked, Hal's device tells Art's person the library they share and
    // its collection, as it serves them, nothing of its own person; a
    // stranger, nothing at all.
    const libraries = @import("../net/libraries.zig");
    const told = try libraries.ask(io, arena, try art.asker(), url, @intCast(std.Io.Timestamp.now(io, .real).toMilliseconds()), 10 * 1000);
    try std.testing.expectEqualStrings((try hal.status(arena)).device, &std.fmt.bytesToHex(told.device, .lower));
    try std.testing.expect(told.serves(c.replica.library) and told.serves(c.replica.certLibrary()));
    const stranger = try Suite.open(gpa, io, sample, try std.fmt.allocPrint(arena, "{s}/skynet", .{dir}), advertised);
    defer stranger.close();
    try std.testing.expectEqual(@as(usize, 0), (try libraries.ask(io, arena, try stranger.asker(), url, @intCast(std.Io.Timestamp.now(io, .real).toMilliseconds()), 10 * 1000)).libraries.len);

    // One ask a session: a second is refused, as each opens every library.
    {
        const session = @import("../net/session.zig");
        var reader_buf: [64 * 1024]u8 = undefined;
        var writer_buf: [4096]u8 = undefined;
        const who = try art.asker();
        var opening: @import("../net/sync.zig").Opening = undefined;
        var s = try opening.open(io, who.strings, url, session.hello_ms, &reader_buf, &writer_buf);
        defer opening.close(io);
        for (0..2) |i| {
            const body = try libraries.writeRequest(who.strings, who.person, @intCast(std.Io.Timestamp.now(io, .real).toMilliseconds()), s.device);
            try s.send(arena, .libraries, &.{&body});
            switch (try s.answer(io, arena, 10 * 1000, .held)) {
                .given => try std.testing.expectEqual(@as(usize, 0), i),
                .refused => try std.testing.expectEqual(@as(usize, 1), i),
            }
        }
    }
}

/// The earlier suite's: the sample's, in another suite.
const earlier: App = earlier: {
    var a = sample;
    a.suite.name = "org.example.earlier";
    break :earlier a;
};

/// A source of a device's own (`sampledevice://`) not carried.
fn keepSource(arena: std.mem.Allocator, context: []const u8, key: []const u8, fields: []const api.Carry.Op) anyerror![]const api.Carry.Op {
    _ = arena;
    _ = key;
    for (fields) |f| if (std.mem.eql(u8, f.field, "url") and std.mem.startsWith(u8, f.value, context)) return &.{};
    return fields;
}

const carrying: api.Carry = .{ .previous_suite = earlier.suite.name, .shared = &.{.{ .prefix = "su/", .keep = keepSource, .context = "sampledevice://" }} };

fn urlOf(arena: std.mem.Allocator, port: u16) ![]const u8 {
    return std.fmt.allocPrint(arena, "http://127.0.0.1:{d}/", .{port});
}

/// `c` synced with `server`, served meanwhile; it reached it.
fn syncedWith(arena: std.mem.Allocator, c: *Collection, server: *Suite) !void {
    const port = try server.serve();
    defer server.stopServing();
    try std.testing.expectEqual(@as(?Error, null), (try c.syncWith(arena, try urlOf(arena, port))).failure);
}

fn listNamed(lists: []const api.List, name: []const u8) ?api.List {
    for (lists) |l| if (std.mem.eql(u8, l.name, name)) return l;
    return null;
}

test "what a suite set aside is carried: each person's own by each device, the library's by its creator, newer values standing" {
    const io = std.testing.io;
    const gpa = std.testing.allocator;
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const dir = try std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    const advertised = testkit.discovery("ft");
    const dirs = .{ .hal = try std.fmt.allocPrint(arena, "{s}/hal", .{dir}), .perihelion = try std.fmt.allocPrint(arena, "{s}/perihelion", .{dir}), .art = try std.fmt.allocPrint(arena, "{s}/art", .{dir}), .solo = try std.fmt.allocPrint(arena, "{s}/solo", .{dir}) };

    // The earlier suite: Hal's library, on Hal's two devices (hal and
    // perihelion), Art a member on art.
    {
        const hal = try Suite.open(gpa, io, earlier, dirs.hal, advertised);
        defer hal.close();
        const perihelion = try Suite.open(gpa, io, earlier, dirs.perihelion, advertised);
        defer perihelion.close();
        const art = try Suite.open(gpa, io, earlier, dirs.art, advertised);
        defer art.close();
        const id = try hal.createLibrary(arena, "Home");
        const code = (try perihelion.pairOffer(arena, "Perihelion", "")).offering;
        _ = try hal.pairOwnDevice(arena, try urlOf(arena, perihelion.pairing.?.host.port), code);
        try std.testing.expect(try perihelion.pairState(arena) == .paired);
        const art_code = (try art.pairOffer(arena, "Art", "")).offering;
        _ = try hal.pairNewPerson(arena, id, try urlOf(arena, art.pairing.?.host.port), art_code);
        try std.testing.expect(try art.pairState(arena) == .paired);
        try hal.namePerson((try hal.status(arena)).person, "Hal");
        try perihelion.nameDevice((try perihelion.status(arena)).device, "Perihelion");
        const c = try Collection.open(hal, id);
        defer c.close();
        try c.setField("su/nas", "url", "http://nas.local/Video/");
        try c.setField("su/nas", "skip", "1");
        try c.setField("su/own", "url", "sampledevice://hal/Movies/");
        try c.setField("s/1", "name", "Daisy");
        try c.setProgress("s/1", "10");
        const favorites = try c.createList(arena, "Favorites");
        try c.setListEntry(favorites, "s/1", "1");
        const shared = try c.createList(arena, "Shared");
        try c.setListEntry(shared, "s/2", "1");
        try c.setListMode(shared, .shared);
        const p = try Collection.open(perihelion, id);
        defer p.close();
        try syncedWith(arena, p, hal);
        try p.setProgress("s/2", "20");
        const a = try Collection.open(art, id);
        defer a.close();
        try syncedWith(arena, a, hal);
        try a.setProgress("s/1", "99");
        _ = try a.createList(arena, "Art's");
        // And a library of one device.
        const solo = try Suite.open(gpa, io, earlier, dirs.solo, advertised);
        defer solo.close();
        const s = try Collection.open(solo, try solo.createLibrary(arena, ""));
        defer s.close();
        try s.setField("su/nas", "url", "http://nas.local/Video/");
        try s.setProgress("s/1", "5");
    }

    // A device creating the library carries as it does.
    {
        const solo = try Suite.open(gpa, io, sample, dirs.solo, advertised);
        defer solo.close();
        solo.carry = carrying;
        const s = try Collection.open(solo, try solo.createLibrary(arena, ""));
        defer s.close();
        try std.testing.expect(!(try solo.status(arena)).carry_pending);
        try std.testing.expectEqualStrings("http://nas.local/Video/", (try s.getFields(arena, "su/nas"))[0].value);
        try std.testing.expectEqualStrings("5", (try s.progress(arena, "s/1")).place.?);
    }

    // This suite: each set aside, in no library, waiting to carry.
    const hal = try Suite.open(gpa, io, sample, dirs.hal, advertised);
    defer hal.close();
    const perihelion = try Suite.open(gpa, io, sample, dirs.perihelion, advertised);
    defer perihelion.close();
    const art = try Suite.open(gpa, io, sample, dirs.art, advertised);
    defer art.close();
    for ([_]*Suite{ hal, perihelion, art }) |s| {
        const status = try s.status(arena);
        try std.testing.expect(status.carry_pending);
        try std.testing.expectEqual(@as(u32, 0), status.libraries);
    }

    // Hal creates the library on hal, and sets a place before carrying.
    const id = try hal.createLibrary(arena, "Home");
    const h = try Collection.open(hal, id);
    defer h.close();
    hal.carry = carrying;
    try h.setProgress("s/1", "11");
    // Perihelion joins, as Hal's, and carries first, after its first sync.
    const code = (try perihelion.pairOffer(arena, "Perihelion", "")).offering;
    _ = try hal.pairOwnDevice(arena, try urlOf(arena, perihelion.pairing.?.host.port), code);
    try std.testing.expect(try perihelion.pairState(arena) == .paired);
    const p = try Collection.open(perihelion, id);
    defer p.close();
    perihelion.carry = carrying;
    try std.testing.expect((try perihelion.status(arena)).carry_pending);
    try syncedWith(arena, p, hal);
    try std.testing.expect(!(try perihelion.status(arena)).carry_pending);
    // Hal's then, as its sync reaches no one, not having Perihelion's:
    // both carry the same lists at once.
    _ = try h.syncWith(arena, "http://127.0.0.1:1/");
    try std.testing.expect(!(try hal.status(arena)).carry_pending);
    try syncedWith(arena, h, perihelion);
    try syncedWith(arena, p, hal);
    try std.testing.expectEqualStrings(try h.digest(arena), try p.digest(arena));

    for ([_]*Collection{ h, p }) |c| {
        // The place set since stands; the rest as it was, each device's own.
        const one = try c.progress(arena, "s/1");
        try std.testing.expectEqualStrings("11", one.place.?);
        try std.testing.expectEqualStrings("20", (try c.progress(arena, "s/2")).place.?);
        // Its lists once each, by their IDs, a shared one shared still.
        const lists = try c.lists(arena);
        var own: usize = 0;
        for (lists) |l| own += @intFromBool(l.mine);
        try std.testing.expectEqual(@as(usize, 3), own); // and the first list
        const favorites = listNamed(lists, "Favorites").?;
        try std.testing.expectEqual(@as(usize, 1), favorites.entries.len);
        try std.testing.expectEqualStrings("s/1", favorites.entries[0].key);
        try std.testing.expectEqual(Mode.shared, listNamed(lists, "Shared").?.mode);
        try std.testing.expect(listNamed(lists, "Art's") == null);
        // The library's own, as its creator carried it: a source with its
        // settings, not a device's own, nor the catalog.
        try std.testing.expectEqual(@as(usize, 2), (try c.getFields(arena, "su/nas")).len);
        try std.testing.expectEqual(@as(usize, 0), (try c.getFields(arena, "su/own")).len);
        try std.testing.expectEqual(@as(usize, 0), (try c.getFields(arena, "s/1")).len);
        try std.testing.expectEqualStrings((try hal.status(arena)).device, try c.writer(arena, "su/nas", "url"));
    }
    try std.testing.expectEqualStrings("Hal", (try hal.members(arena, id))[0].name.?);
    // Each device named as it was, as its person's.
    for (try perihelion.devices(arena, id)) |d| if (d.you) try std.testing.expectEqualStrings("Perihelion", d.name.?);

    // Art joins as someone new, carrying their own alone.
    const art_code = (try art.pairOffer(arena, "Art", "")).offering;
    _ = try hal.pairNewPerson(arena, id, try urlOf(arena, art.pairing.?.host.port), art_code);
    try std.testing.expect(try art.pairState(arena) == .paired);
    const a = try Collection.open(art, id);
    defer a.close();
    art.carry = carrying;
    try syncedWith(arena, a, hal);
    try std.testing.expect(!(try art.status(arena)).carry_pending);
    try std.testing.expectEqualStrings("99", (try a.progress(arena, "s/1")).place.?);
    try std.testing.expect(listNamed(try a.lists(arena), "Art's").?.mine);
    try std.testing.expectEqualStrings((try hal.status(arena)).device, try a.writer(arena, "su/nas", "url"));
    // Hal's devices hear nothing of Art's own.
    try syncedWith(arena, h, art);
    try std.testing.expectEqualStrings("11", (try h.progress(arena, "s/1")).place.?);
    try std.testing.expect(listNamed(try h.lists(arena), "Art's") == null);

    // Once: carried, nothing more is.
    const before = try h.digest(arena);
    _ = try h.syncWith(arena, "http://127.0.0.1:1/");
    try std.testing.expectEqualStrings(before, try h.digest(arena));
}

test "a browser pairs as this person's through a front-end: a code shown, taken here, its cookie then known" {
    const io = std.testing.io;
    const gpa = std.testing.allocator;
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const dir = try std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    const suite = try Suite.open(gpa, io, sample, dir, testkit.discovery("ft"));
    defer suite.close();
    _ = try suite.createLibrary(arena, "");
    try std.testing.expectError(error.WrongCode, suite.pairBrowser("123456"));
    const here: std.Io.net.IpAddress = .{ .ip4 = .loopback(8080) };
    const there = try std.Io.net.IpAddress.parse("192.168.1.20", 50000);
    const asking: WebRequest = .{ .method = .post, .host = "192.168.1.5:8080", .from = there, .ferry_request = api.request_value };

    // A browser on this device is answered; one elsewhere, not yet.
    try std.testing.expectEqual(WebVerdict.allowed, (try suite.checkWeb(arena, .{ .method = .get, .host = "localhost:8080", .from = here })).verdict);
    try std.testing.expectEqual(WebVerdict.unpaired, (try suite.checkWeb(arena, .{ .method = .get, .host = "192.168.1.5:8080", .from = there })).verdict);
    try std.testing.expectEqual(WebVerdict.host, (try suite.checkWeb(arena, .{ .method = .get, .host = "rebind.skynet.example", .from = here })).verdict);
    try std.testing.expectEqual(WebVerdict.cross_site, (try suite.checkWeb(arena, .{ .method = .post, .host = "localhost:8080", .fetch_site = "cross-site", .from = here })).verdict);
    // A change, from this device too, needs Ferry's request header.
    try std.testing.expectEqual(WebVerdict.unmarked, (try suite.checkWeb(arena, .{ .method = .post, .host = "localhost:8080", .from = here })).verdict);
    try std.testing.expectEqual(WebVerdict.allowed, (try suite.checkWeb(arena, .{ .method = .post, .host = "localhost:8080", .from = here, .ferry_request = api.request_value })).verdict);

    // Asked from another site's page: refused. Asked rightly: a code, and
    // a cookie.
    try std.testing.expectError(error.Refused, suite.beginBrowserPairing(arena, .{ .method = .post, .host = "192.168.1.5:8080", .origin = "http://skynet.example", .from = there, .ferry_request = api.request_value }));
    try std.testing.expectError(error.Refused, suite.beginBrowserPairing(arena, .{ .method = .post, .host = "192.168.1.5:8080", .from = there }));
    const begun = try suite.beginBrowserPairing(arena, asking);
    try std.testing.expectEqual(@as(usize, 6), begun.code.len);
    try std.testing.expect(std.mem.indexOf(u8, begun.set_cookie, "; HttpOnly") != null);
    try std.testing.expect(std.mem.indexOf(u8, begun.set_cookie, "; SameSite=Strict") != null);
    try std.testing.expect(std.mem.startsWith(u8, begun.set_cookie, "ferry-org.example.sample="));
    const cookie = try std.fmt.allocPrint(arena, "theme=dark; {s}", .{begun.set_cookie[0..std.mem.indexOfScalar(u8, begun.set_cookie, ';').?]});
    try std.testing.expectEqual(BrowserState.waiting, try suite.browserState(arena, cookie));
    try std.testing.expectEqual(BrowserState.none, try suite.browserState(arena, "ferry-skynet=1"));
    try std.testing.expectEqual(BrowserState.none, try suite.browserState(arena, null));

    // A wrong code is refused; the right one pairs it, and its requests are
    // then this person's.
    var wrong = try arena.dupe(u8, begun.code);
    wrong[0] = if (wrong[0] == '9') '0' else wrong[0] + 1;
    try std.testing.expectError(error.WrongCode, suite.pairBrowser(wrong));
    try suite.pairBrowser(begun.code);
    try std.testing.expectEqual(BrowserState.paired, try suite.browserState(arena, cookie));
    const checked = try suite.checkWeb(arena, .{ .method = .get, .host = "192.168.1.5:8080", .cookie = cookie, .from = there });
    try std.testing.expectEqual(WebVerdict.allowed, checked.verdict);
    try std.testing.expectEqualStrings((try suite.status(arena)).person, checked.person.?);
    const paired = try suite.browsers(arena);
    try std.testing.expectEqual(@as(usize, 1), paired.len);
    try std.testing.expectEqualStrings((try suite.status(arena)).person, paired[0].person);
    // Once only.
    try std.testing.expectError(error.WrongCode, suite.pairBrowser(begun.code));

    // Forgotten: a stranger again.
    try suite.forgetBrowser(paired[0].id);
    try std.testing.expectEqual(BrowserState.none, try suite.browserState(arena, cookie));
    try std.testing.expectEqual(WebVerdict.unpaired, (try suite.checkWeb(arena, .{ .method = .get, .host = "192.168.1.5:8080", .cookie = cookie, .from = there })).verdict);
}

test "devices serving keep a session open, each one's changes reaching the other as they're made" {
    const io = std.testing.io;
    const gpa = std.testing.allocator;
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const dir = try std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    const advertised = testkit.discovery("fl");
    const hal = try Suite.open(gpa, io, sample, try std.fmt.allocPrint(arena, "{s}/hal", .{dir}), advertised);
    defer hal.close();
    const art = try Suite.open(gpa, io, sample, try std.fmt.allocPrint(arena, "{s}/art", .{dir}), advertised);
    defer art.close();
    _ = try art.createLibrary(arena, "Art's");
    const hals = try hal.createLibrary(arena, "Hal's");
    try hal.addMember(hals, (try art.status(arena)).person);
    const hal_port = try hal.serve();
    defer hal.stopServing();
    const hal_url = try std.fmt.allocPrint(arena, "http://127.0.0.1:{d}", .{hal_port});
    _ = try art.invitationsFrom(arena, hal_url);
    try art.acceptInvitation(hals);
    const art_port = try art.serve();
    defer art.stopServing();
    const art_url = try std.fmt.allocPrint(arena, "http://127.0.0.1:{d}", .{art_port});

    // The device with the lower ID links with the other, by its address.
    const hal_lower = std.mem.order(u8, (try hal.status(arena)).device, (try art.status(arena)).device) == .lt;
    const linking = if (hal_lower) hal else art;
    {
        const c = try Collection.open(linking, hals);
        defer c.close();
        _ = try c.addDeviceAddress(arena, if (hal_lower) art_url else hal_url);
    }
    linking.connectNow();

    const at_hal = try Collection.open(hal, hals);
    defer at_hal.close();
    const at_art = try Collection.open(art, hals);
    defer at_art.close();
    // No sync asked for: each change arrives by the link, either way.
    try at_hal.setField("s/1", "name", "Daisy");
    try arrives(io, at_art, "s/1", "Daisy");
    try at_art.setField("s/2", "name", "Bicycle");
    try arrives(io, at_hal, "s/2", "Bicycle");

    // Then quiet: a sync's own note of when it was changes nothing to tell,
    // so the link syncs no more until something does. The syncs the last
    // change set off may still be under way (each side sees a change only
    // as it looks, each second, then tells the other), longer on a loaded
    // machine, so quiet is 3 seconds with no sync, within 30.
    try quiets(io, arena, at_hal, 30, 300);

    // Art removed: the link carries nothing more to Art's device.
    try hal.removeMember(hals, (try art.status(arena)).person);
    try at_hal.setField("s/3", "name", "Pod Bay");
    try std.testing.expectError(error.TestUnexpectedResult, arrivesWithin(io, at_art, "s/3", "Pod Bay", 30));
}

/// When `c` last synced with each device, as its own notes say, together.
fn seenAt(arena: std.mem.Allocator, c: *Collection) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    for ((try c.localKeys(arena, sync_.seen_prefix, null, 100)).keys) |k| try out.print(arena, "{s}={s};", .{ k, try c.getLocal(arena, k) });
    return out.items;
}

/// Waits for `c`'s syncs to stop: `quiet` tenths of a second with none (as
/// `seenAt` says), within `tenths`; fails if they go on.
fn quiets(io: std.Io, arena: std.mem.Allocator, c: *Collection, quiet: usize, tenths: usize) !void {
    var last = try seenAt(arena, c);
    var still: usize = 0;
    for (0..tenths) |_| {
        try io.sleep(.fromMilliseconds(100), .awake);
        const now = try seenAt(arena, c);
        if (std.mem.eql(u8, now, last)) {
            still += 1;
            if (still == quiet) return;
        } else {
            last = now;
            still = 0;
        }
    }
    return error.TestUnexpectedResult;
}

/// Waits up to ten seconds for `key`'s `name` to be `value` at `c`.
fn arrives(io: std.Io, c: *Collection, key: []const u8, value: []const u8) !void {
    return arrivesWithin(io, c, key, value, 100);
}

/// As `arrives`, waiting `tenths` tenths of a second.
fn arrivesWithin(io: std.Io, c: *Collection, key: []const u8, value: []const u8, tenths: usize) !void {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    for (0..tenths) |_| {
        _ = arena_state.reset(.retain_capacity);
        for (try c.getFields(arena_state.allocator(), key)) |f| if (std.mem.eql(u8, f.name, "name") and std.mem.eql(u8, f.value, value)) return;
        try io.sleep(.fromMilliseconds(100), .awake);
    }
    return error.TestUnexpectedResult;
}

test "writes beyond a batch's worth go as several, and a scan in one page finds them all" {
    var threaded: std.Io.Threaded = .init(std.testing.allocator, .{});
    defer threaded.deinit();
    const io = threaded.io();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const dir = try std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    const suite = try Suite.open(std.testing.allocator, io, sample, dir, null);
    defer suite.close();
    const c = try Collection.open(suite, try suite.createLibrary(arena, ""));
    defer c.close();
    const writes = try arena.alloc(Write, limits.batch_writes * 2 + 1);
    for (writes, 0..) |*w, i| w.* = .{ .key = try std.fmt.allocPrint(arena, "s/hal-{d}", .{i}), .field = "name", .value = "HAL" };
    try c.writeAll(writes);
    try std.testing.expectEqual(writes.len, (try c.scanAll(arena, "s/", &.{"name"})).len);
}
