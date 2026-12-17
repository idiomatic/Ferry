//! A command-line app's frame, for every app on Ferry: its command line
//! parsed (words, and options anywhere), its commands found and run (each
//! part's and the app's, registered in the order usage lists them), its
//! help printed from their usage, a usage error's synopsis on stderr
//! (exiting 2), a failure in words on stderr (exiting 1), and output with
//! control characters shown as `?`. It names no app or content type: an app
//! gives its name, words, and commands (`App`), and Ferry's commands
//! (commands.zig) are some of them.

const std = @import("std");
const Io = std.Io;
const api = @import("../api/api.zig");
const connecting = @import("../net/connecting.zig");
const shown_ = @import("../shown.zig");

pub const commands = @import("commands.zig");

/// An app's command line: its name, words, and commands, and the hooks
/// Ferry's commands call.
pub const App = struct {
    /// The command's name, as usage and `--version` say it.
    name: []const u8,
    /// Usage's head: its synopsis and what every command shares, ending in
    /// a blank line; each command's usage follows.
    head: []const u8,
    /// Its commands, in the order usage lists them. Several of one name
    /// (Ferry's `library` and Freight's) are tried in order, until one
    /// takes the command line.
    commands: []const Noun,
    /// Words standing for a command (`ls` for `note list`).
    aliases: []const Alias = &.{},
    /// `--version`'s line, without its newline.
    version: *const fn (arena: std.mem.Allocator) anyerror![]const u8,
    /// Ferry's suite of this device, on its data directory as given, else
    /// as Ferry finds it.
    open: *const fn (io: Io, gpa: std.mem.Allocator, data_dir: ?[]const u8) anyerror!*api.Suite,
    /// Run as a command first opens the library's collection.
    opened: ?*const fn (collection: *api.Collection, arena: std.mem.Allocator) anyerror!void = null,
    /// Words for errors, the app's and its parts' (Freight's), asked in
    /// order before Ferry's.
    explain: []const *const fn (err: anyerror) ?[]const u8 = &.{},
    /// Run as `device remove` removes a device (Freight's forgetting its
    /// downloads), given its ID.
    device_removed: []const *const fn (context: *Context, device: []const u8) anyerror!void = &.{},
    /// Lines `library show` adds after Ferry's (Freight's crawl interval).
    library_lines: []const *const fn (context: *Context) anyerror!void = &.{},
};

/// A command or a group of them: a noun's (`source`, `NOUN VERB …`), or an
/// action's (`crawl`, a single word with arguments).
pub const Noun = struct {
    name: []const u8,
    kind: Kind,
    /// Runs the command line, or returns `error.Usage` if it isn't one of
    /// its own.
    run: *const fn (context: *Context, command: Command) anyerror!void,
    /// Its usage: each command's first line indented two spaces, its
    /// description's continuation lines more; no blank lines.
    usage: []const u8,
    /// Its options taking no value (`--full`); every other takes one.
    flags: []const []const u8 = &.{},
};

pub const Kind = enum { noun, action };

/// A word standing for a noun's verb (`ls`, `note list`).
pub const Alias = struct { word: []const u8, noun: []const u8, verb: []const u8 };

/// A command line: its words, and its options (`--name value`, or flags,
/// `--name`, with an empty value), each as given, in order.
pub const Args = struct {
    words: []const []const u8,
    options: []const Option,
    /// The alias the words began with, which help shows alone.
    alias: ?Alias = null,

    pub const Option = struct { name: []const u8, value: []const u8 };

    /// Options every command line may give.
    pub const global_flags = [_][]const u8{ "--help", "--version" };

    /// A command line's words and options, one at a time, as `parse` and
    /// choosing a command's flags (`firstWord`) both take them: `-h` is
    /// `--help`; a word beginning `--` an option, a flag if among `flags`
    /// (or `global_flags`), else taking the next word, `error.Usage` if
    /// that's missing; any other a word.
    const Tokens = struct {
        argv: []const []const u8,
        flags: []const []const u8,
        i: usize = 0,

        const Token = union(enum) { word: []const u8, option: Option };

        fn next(t: *Tokens) error{Usage}!?Token {
            if (t.i == t.argv.len) return null;
            const arg = t.argv[t.i];
            t.i += 1;
            if (std.mem.eql(u8, arg, "-h")) return .{ .option = .{ .name = "--help", .value = "" } };
            if (!std.mem.startsWith(u8, arg, "--")) return .{ .word = arg };
            if (among(&global_flags, arg) or among(t.flags, arg)) return .{ .option = .{ .name = arg, .value = "" } };
            if (t.i == t.argv.len) return error.Usage;
            t.i += 1;
            return .{ .option = .{ .name = arg, .value = t.argv[t.i - 1] } };
        }
    };

    /// `argv` (without the program's name) parsed, taken as `Tokens` says
    /// with `flags`. An alias's word is replaced by its noun and verb.
    pub fn parse(arena: std.mem.Allocator, argv: []const []const u8, flags: []const []const u8, aliases: []const Alias) !Args {
        var words: std.ArrayList([]const u8) = .empty;
        var options: std.ArrayList(Option) = .empty;
        var tokens: Tokens = .{ .argv = argv, .flags = flags };
        while (try tokens.next()) |token| switch (token) {
            .word => |w| try words.append(arena, w),
            .option => |o| try options.append(arena, o),
        };
        var a: Args = .{ .words = words.items, .options = options.items };
        if (words.items.len > 0) for (aliases) |alias| if (std.mem.eql(u8, words.items[0], alias.word)) {
            words.items[0] = alias.noun;
            try words.insert(arena, 1, alias.verb);
            a.words = words.items;
            a.alias = alias;
            break;
        };
        return a;
    }

    /// An option's value, the last given; null if it wasn't.
    pub fn get(a: *const Args, name: []const u8) ?[]const u8 {
        var i = a.options.len;
        while (i > 0) {
            i -= 1;
            if (std.mem.eql(u8, a.options[i].name, name)) return a.options[i].value;
        }
        return null;
    }

    /// Every value of an option given more than once (`--skip A --skip B`),
    /// in order.
    pub fn all(a: *const Args, arena: std.mem.Allocator, name: []const u8) ![]const []const u8 {
        var out: std.ArrayList([]const u8) = .empty;
        for (a.options) |o| if (std.mem.eql(u8, o.name, name)) try out.append(arena, o.value);
        return out.items;
    }

    pub fn has(a: *const Args, name: []const u8) bool {
        return a.get(name) != null;
    }

    /// Fails unless every option given is among `allowed` (or `--data`).
    pub fn only(a: *const Args, allowed: []const []const u8) !void {
        for (a.options) |o| {
            if (std.mem.eql(u8, o.name, "--data")) continue;
            if (!among(allowed, o.name)) return error.Usage;
        }
    }

    /// How many options were given, besides `--data`.
    pub fn count(a: *const Args) usize {
        var n: usize = 0;
        for (a.options) |o| n += @intFromBool(!std.mem.eql(u8, o.name, "--data"));
        return n;
    }

    /// An option's positive whole number, or `default`; anything else isn't
    /// a command line.
    pub fn number(a: *const Args, name: []const u8, default: usize) !usize {
        const n = if (a.get(name)) |v| std.fmt.parseInt(usize, v, 10) catch return error.Usage else default;
        return if (n == 0) error.Usage else n;
    }

    /// `--port`'s, if given.
    pub fn port(a: *const Args) !?u16 {
        return if (a.get("--port")) |v| std.fmt.parseInt(u16, v, 10) catch error.Usage else null;
    }
};

fn among(list: []const []const u8, name: []const u8) bool {
    for (list) |l| if (std.mem.eql(u8, l, name)) return true;
    return false;
}

/// A command's words after its noun and verb (an action's after its word),
/// and its options.
pub const Command = struct {
    /// Empty for an action.
    verb: []const u8,
    rest: []const []const u8,
    args: *const Args,

    /// Whether this is `verb` with `arity` words after it, and options only
    /// among `options`.
    pub fn is(c: Command, verb: []const u8, arity: usize, options: []const []const u8) bool {
        return std.mem.eql(u8, c.verb, verb) and c.rest.len == arity and if (c.args.only(options)) |_| true else |_| false;
    }
};

/// What every command acts with: this device's data directory, Ferry's
/// suite and collection of its library (opened as a command first needs
/// them, closed as it ends), and where to print.
pub const Context = struct {
    io: Io,
    gpa: std.mem.Allocator,
    arena: std.mem.Allocator,
    app: *const App,
    /// As given (`--data`); else Ferry's suite finds it (the environment's
    /// `DATA`, else the platform's).
    data_dir: ?[]const u8,
    out: *Io.Writer,
    /// Standard error, for failures of one of several (a source, a device)
    /// while the rest go on.
    err: *Io.Writer,
    opened: ?*api.Suite = null,
    collection: ?*api.Collection = null,

    pub fn suite(c: *Context) !*api.Suite {
        if (c.opened) |s| return s;
        c.opened = try c.app.open(c.io, c.gpa, c.data_dir);
        return c.opened.?;
    }

    /// Ferry's collection of the library, for this command;
    /// `error.NoLibrary` if this device is in none.
    pub fn db(c: *Context) !*api.Collection {
        if (c.collection) |col| return col;
        const s = try c.suite();
        const libraries = try s.libraries(c.arena);
        if (libraries.len == 0) return error.NoLibrary;
        c.collection = try api.Collection.open(s, libraries[0].id);
        if (c.app.opened) |f| try f(c.collection.?, c.arena);
        return c.collection.?;
    }

    /// The library's ID, in hex.
    pub fn library(c: *Context) ![]const u8 {
        return (try c.db()).library;
    }

    /// Closes the collection, as leaving the library takes it.
    pub fn closeCollection(c: *Context) void {
        if (c.collection) |col| col.close();
        c.collection = null;
    }

    pub fn close(c: *Context) void {
        c.closeCollection();
        if (c.opened) |s| s.close();
        c.opened = null;
    }

    /// This device's person's ID, in hex.
    pub fn person(c: *Context) ![]const u8 {
        return (try (try c.suite()).status(c.arena)).person;
    }

    /// This device's ID, in hex.
    pub fn device(c: *Context) ![]const u8 {
        return (try (try c.suite()).status(c.arena)).device;
    }

    /// Whether this device is in a library yet.
    pub fn inLibrary(c: *Context) !bool {
        return (try (try c.suite()).libraries(c.arena)).len > 0;
    }

    pub fn now(c: *const Context) u64 {
        return @intCast(Io.Timestamp.now(c.io, .real).toMilliseconds());
    }

    /// Says on stderr that `what` (a source's URL, a device's) failed, and
    /// why, in words, the rest going on: standard output flushed first, so
    /// the two read in order.
    pub fn warn(c: *Context, what: []const u8, err: anyerror) void {
        c.out.flush() catch {};
        c.err.print("error: {f}: {s}\n", .{ value(what), c.explain(err) }) catch {};
        c.err.flush() catch {};
    }

    /// What went wrong, in words: the app's and its parts' first, then
    /// Ferry's, else the error's name.
    pub fn explain(c: *const Context, err: anyerror) []const u8 {
        return explainBy(c.app, err);
    }
};

/// What went wrong, in words, as `app` says it: its own words and its
/// parts' (`App.explain`) first, then Ferry's, else the error's name; for
/// an app saying an error outside a command (its web client's).
pub fn explainBy(app: *const App, err: anyerror) []const u8 {
    for (app.explain) |f| if (f(err)) |words| return words;
    return commands.explain(err) orelse @errorName(err);
}

/// How a command line ended, as its exit status.
pub const Status = enum(u8) { ok = 0, failed = 1, usage = 2 };

/// Runs a command line (`argv`, without the program's name), printing to
/// `out` and `err` as given (filter them: `Filtered`): `-h` or `--help`
/// shows usage (a noun's or an action's alone if given) on `out`;
/// `--version`, the app's; a command line that isn't one shows its noun's
/// usage, else all of it, on `err` (`usage`); a failure, `error:` and what
/// went wrong in words, on `err` (`failed`).
pub fn run(app: *const App, io: Io, gpa: std.mem.Allocator, arena: std.mem.Allocator, argv: []const []const u8, out: *Io.Writer, err: *Io.Writer) Status {
    defer out.flush() catch {};
    defer err.flush() catch {};
    const status = runOrFail(app, io, gpa, arena, argv, out, err) catch |e| {
        out.flush() catch {};
        err.print("error: {s}\n", .{explainBy(app, e)}) catch {};
        return .failed;
    };
    return status;
}

fn runOrFail(app: *const App, io: Io, gpa: std.mem.Allocator, arena: std.mem.Allocator, argv: []const []const u8, out: *Io.Writer, err: *Io.Writer) !Status {
    const args = switch (try parseFor(app, arena, argv)) {
        .args => |a| a,
        .usage => |topic| return usage(app, arena, err, topic),
    };
    const w = args.words;
    if (args.has("--help")) {
        // An alias's help is its command's alone.
        const topic = if (w.len == 0) null else if (args.alias != null) try std.fmt.allocPrint(arena, "{s} {s}", .{ w[0], w[1] }) else w[0];
        try help(app, arena, out, topic);
        return .ok;
    }
    if (args.has("--version")) {
        try out.print("{s}\n", .{try app.version(arena)});
        return .ok;
    }
    if (w.len == 0) return usage(app, arena, err, null);
    var found = false;
    var kind: Kind = .noun;
    for (app.commands) |n| if (std.mem.eql(u8, n.name, w[0])) {
        found = true;
        kind = n.kind;
    };
    if (!found) return usage(app, arena, err, null);
    // A noun alone isn't a command line.
    if (kind == .noun and w.len == 1) return usage(app, arena, err, w[0]);
    var context: Context = .{ .io = io, .gpa = gpa, .arena = arena, .app = app, .data_dir = args.get("--data"), .out = out, .err = err };
    defer context.close();
    const command: Command = switch (kind) {
        .action => .{ .verb = "", .rest = w[1..], .args = &args },
        .noun => .{ .verb = w[1], .rest = w[2..], .args = &args },
    };
    for (app.commands) |n| {
        if (!std.mem.eql(u8, n.name, w[0])) continue;
        n.run(&context, command) catch |e| switch (e) {
            error.Usage => continue,
            else => return e,
        };
        return .ok;
    }
    return usage(app, arena, err, w[0]);
}

/// `argv` parsed with the flags of the command it names (several commands
/// of one name sharing theirs), so a word one command declares a flag can
/// be an option taking a value in another; else with none, for help or
/// usage. A command line that isn't one gives the command it names, if
/// any, for its usage.
fn parseFor(app: *const App, arena: std.mem.Allocator, argv: []const []const u8) !Parsed {
    for (app.commands, 0..) |n, i| {
        // Each name once, at its first command.
        const first = for (app.commands[0..i]) |m| {
            if (std.mem.eql(u8, m.name, n.name)) break false;
        } else true;
        if (!first) continue;
        var flags: std.ArrayList([]const u8) = .empty;
        for (app.commands) |m| if (std.mem.eql(u8, m.name, n.name)) try flags.appendSlice(arena, m.flags);
        const word = firstWord(argv, flags.items, app.aliases) orelse continue;
        if (!std.mem.eql(u8, word, n.name)) continue;
        return if (Args.parse(arena, argv, flags.items, app.aliases)) |a| .{ .args = a } else |e| switch (e) {
            error.Usage => .{ .usage = n.name },
            else => e,
        };
    }
    return if (Args.parse(arena, argv, &.{}, app.aliases)) |a| .{ .args = a } else |e| switch (e) {
        error.Usage => .{ .usage = null },
        else => e,
    };
}

const Parsed = union(enum) {
    args: Args,
    /// Not a command line: the command it names, if any.
    usage: ?[]const u8,
};

/// The first word of `argv` as `Args.parse` takes it with `flags` (an
/// alias's noun for an alias), by its tokenizer (`Args.Tokens`); null if
/// there's none before an option's value goes missing at its end.
fn firstWord(argv: []const []const u8, flags: []const []const u8, aliases: []const Alias) ?[]const u8 {
    var tokens: Args.Tokens = .{ .argv = argv, .flags = flags };
    while (tokens.next() catch return null) |token| switch (token) {
        .option => {},
        .word => |w| {
            for (aliases) |alias| if (std.mem.eql(u8, w, alias.word)) return alias.noun;
            return w;
        },
    };
    return null;
}

/// Runs the command line as `main` does, and exits with its status.
pub fn main(app: *const App, init: std.process.Init) noreturn {
    // Connecting as Ferry does (connecting.zig).
    const io = connecting.of(init.io);
    const arena = init.arena.allocator();
    var out_buffer: [8192]u8 = undefined;
    var stdout = Io.File.stdout().writer(io, &out_buffer);
    var filtered_out_buffer: [1024]u8 = undefined;
    var out: Filtered = .init(&stdout.interface, &filtered_out_buffer);
    var err_buffer: [1024]u8 = undefined;
    var stderr = Io.File.stderr().writer(io, &err_buffer);
    var filtered_err_buffer: [512]u8 = undefined;
    var err: Filtered = .init(&stderr.interface, &filtered_err_buffer);
    const argv = init.minimal.args.toSlice(arena) catch std.process.exit(@backingInt(Status.failed));
    const status = run(app, io, init.gpa, arena, if (argv.len > 0) argv[1..] else argv, &out.interface, &err.interface);
    std.process.exit(@backingInt(status));
}

/// The whole usage: its head, then each command's, a blank line between
/// nouns (none between several of one name).
pub fn usageText(app: *const App, arena: std.mem.Allocator) ![]const u8 {
    var text: std.ArrayList(u8) = .empty;
    try text.appendSlice(arena, app.head);
    for (app.commands, 0..) |n, i| {
        if (i > 0 and !std.mem.eql(u8, app.commands[i - 1].name, n.name)) try text.append(arena, '\n');
        try text.appendSlice(arena, n.usage);
        if (!std.mem.endsWith(u8, n.usage, "\n")) try text.append(arena, '\n');
    }
    return text.items;
}

/// Prints the usage of `topic`'s commands (a noun's, an action's, or an
/// alias's `noun verb`), or all of it if there are none.
pub fn help(app: *const App, arena: std.mem.Allocator, out: *Io.Writer, topic: ?[]const u8) !void {
    defer out.flush() catch {};
    const text = try usageText(app, arena);
    const t = topic orelse return out.print("{s}", .{text});
    var showing = false;
    var shown = false;
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |line| {
        // A command's first line is indented two spaces, and its
        // description's continuation lines more.
        if (std.mem.startsWith(u8, line, "  ") and line.len > 2 and line[2] != ' ') {
            const command = line[2..];
            showing = std.mem.startsWith(u8, command, t) and (command.len == t.len or command[t.len] == ' ');
        } else if (!std.mem.startsWith(u8, line, "   ")) showing = false;
        if (!showing) continue;
        try out.print("{s}\n", .{line});
        shown = true;
    }
    if (!shown) return out.print("{s}", .{text});
    try out.print("\nRun {s} -h for every command.\n", .{app.name});
}

/// Shows `topic`'s usage (all of it if none) on stderr, for a command line
/// that isn't one.
fn usage(app: *const App, arena: std.mem.Allocator, err: *Io.Writer, topic: ?[]const u8) Status {
    help(app, arena, err, topic) catch {};
    return .usage;
}

/// Output shown safely, as `main` writes standard output and error, and
/// `logFn` logs ([shown.zig](../shown.zig)).
pub const Filtered = shown_.Filtered;

/// A value from others on a line of output, its newlines and tabs escaped
/// (`{f}`; [shown.zig](../shown.zig)); every command writes each so.
pub const value = shown_.value;

/// A list held an item a line, on one line, joined by `, ` (`{f}`).
pub const names = shown_.names;

/// Logs as `std.log.defaultLog` does, its message through `Filtered`, so
/// what's logged from other devices and files (a path, a name, an
/// address) can't act on the terminal: an app's command line sets it as
/// its `std_options.logFn`.
pub fn logFn(
    comptime level: std.log.Level,
    comptime scope: @EnumLiteral(),
    comptime format: []const u8,
    args: anytype,
) void {
    const io = std.Options.debug_io;
    const prev = io.swapCancelProtection(.blocked);
    defer _ = io.swapCancelProtection(prev);
    var buffer: [64]u8 = undefined;
    const t = std.debug.lockStderr(&buffer).terminal();
    defer std.debug.unlockStderr();
    var filtered_buffer: [64]u8 = undefined;
    var f: Filtered = .init(t.writer, &filtered_buffer);
    logTo(level, scope, format, args, t, &f.interface) catch {};
}

/// The level and scope on `t`, colored as `std.log.defaultLog` colors them,
/// then the message on `message` (`t`'s writer, filtered).
fn logTo(
    comptime level: std.log.Level,
    comptime scope: @EnumLiteral(),
    comptime format: []const u8,
    args: anytype,
    t: Io.Terminal,
    message: *Io.Writer,
) Io.Writer.Error!void {
    t.setColor(switch (level) {
        .err => .red,
        .warn => .yellow,
        .info => .green,
        .debug => .magenta,
    }) catch {};
    t.setColor(.bold) catch {};
    try t.writer.writeAll(level.asText());
    t.setColor(.reset) catch {};
    t.setColor(.dim) catch {};
    t.setColor(.bold) catch {};
    if (scope != .default) try t.writer.print("({t})", .{scope});
    try t.writer.writeAll(": ");
    t.setColor(.reset) catch {};
    try message.print(format ++ "\n", args);
    try message.flush();
}

test "a log's message is filtered, its level's colors not" {
    var out: Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    var buffer: [8]u8 = undefined;
    var f: Filtered = .init(&out.writer, &buffer);
    const t: Io.Terminal = .{ .writer = &out.writer, .mode = .escape_codes };
    try logTo(.warn, .default, "answering {s}: {t}", .{ "/a\x1b[2J\u{202e}b", error.ReadFailed }, t, &f.interface);
    try std.testing.expectEqualStrings("\x1b[33m\x1b[1mwarning\x1b[0m\x1b[2m\x1b[1m: \x1b[0manswering /a?[2J?b: ReadFailed\n", out.written());
}

test {
    _ = commands;
    _ = @import("tests.zig");
}

test "a command's first word is the one parsing takes" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const aliases = [_]Alias{.{ .word = "ls", .noun = "note", .verb = "list" }};
    const flags = [_][]const u8{"--full"};
    const lines = [_][]const []const u8{
        &.{ "--data", "d", "source", "add" },
        &.{ "-h", "--full", "source" },
        &.{ "--version", "--skip", "A", "ls" },
        &.{ "--full", "x", "y" },
    };
    for (lines) |argv| {
        const a = try Args.parse(arena, argv, &flags, &aliases);
        try std.testing.expectEqualStrings(a.words[0], firstWord(argv, &flags, &aliases).?);
    }
    // An option's value missing at its end: no command line, no word.
    try std.testing.expectError(error.Usage, Args.parse(arena, &.{"--skip"}, &flags, &aliases));
    try std.testing.expectEqual(null, firstWord(&.{"--skip"}, &flags, &aliases));
}

test "a command line's words and options, flags, values, aliases, and repeats" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const aliases = [_]Alias{.{ .word = "ls", .noun = "note", .verb = "list" }};
    const a = try Args.parse(arena, &.{ "--data", "d", "source", "add", "--full", "u", "--skip", "A", "--skip", "B", "-h" }, &.{"--full"}, &aliases);
    try std.testing.expectEqual(@as(usize, 3), a.words.len);
    try std.testing.expectEqualStrings("d", a.get("--data").?);
    try std.testing.expect(a.has("--full") and a.has("--help"));
    try std.testing.expectEqualStrings("B", a.get("--skip").?);
    try std.testing.expectEqual(@as(usize, 2), (try a.all(arena, "--skip")).len);
    try std.testing.expectEqual(@as(usize, 4), a.count());
    try std.testing.expectError(error.Usage, a.only(&.{"--full"}));
    try std.testing.expectError(error.Usage, Args.parse(arena, &.{ "crawl", "--workers" }, &.{}, &.{}));
    const l = try Args.parse(arena, &.{ "ls", "x" }, &.{}, &aliases);
    try std.testing.expectEqualStrings("note", l.words[0]);
    try std.testing.expectEqualStrings("list", l.words[1]);
    try std.testing.expect(l.alias != null);
    const n = try Args.parse(arena, &.{ "crawl", "--workers", "0" }, &.{}, &.{});
    try std.testing.expectError(error.Usage, n.number("--workers", 16));
}
