//! Ferry's port: a session over TCP between two devices, its messages
//! encrypted, opened by a hello of one round trip.
//!
//! The device connecting sends `magic` and a fresh X25519 key, naming no
//! library, so an eavesdropper can't tell which two devices sync. The other
//! answers `magic`, a fresh X25519 key of its own, its device ID, and its
//! device's signature over the suite's session domain and everything sent
//! so far. A key each way comes of HKDF-SHA256 over the two fresh keys'
//! shared secret, salted by a hash of the whole hello; each message after
//! it is its kind and body, encrypted with ChaCha20-Poly1305 under its
//! direction's key, its number the nonce, its length (4 bytes) before it as
//! associated data. So a session has forward secrecy and can't be read,
//! changed, or taken over. Each library is named inside it (`certify`, and
//! each request's replica).
//!
//! The device connecting proves who it is in what it sends: each request is
//! signed by it, certified by its person, for the other device alone, and
//! fresh (sync.zig, libraries.zig), as answers' frames are bound to it.

const std = @import("std");
const Io = std.Io;
const X25519 = std.crypto.dh.X25519;
const Ed25519 = std.crypto.sign.Ed25519;
const Aead = std.crypto.aead.chacha_poly.ChaCha20Poly1305;
const Hkdf = std.crypto.kdf.hkdf.HkdfSha256;
const Sha256 = std.crypto.hash.sha2.Sha256;
const Strings = @import("../app/strings.zig").Strings;
const deadline = @import("deadline.zig");

/// The protocol, as the hello's magic ends: a device refuses another.
pub const protocol: u8 = 7;
pub const magic = [4]u8{ 'F', 'R', 'Y', protocol };

/// How long the hello may take, which a device answers at once: one that
/// doesn't (stopped in a debugger, its socket still taking connections)
/// costs seconds.
pub const hello_ms = 10 * 1000;

/// The most a message's body holds: a sync's frames, gzipped, 256 MiB (a
/// library's first sync whole), and a request.
pub const max_body = (256 << 20) + 4096;

/// The most a message holds before the device connecting has proved who it
/// is (by a request checked): a request's most, so anyone completing the
/// hello, which takes no identity, can make a device hold little.
pub const unproved_body = 1 << 20;

/// The most an answer holds for the device connecting, but frames from a
/// device it knows to be a member's (`allow`): a refusal, a certificate,
/// the libraries in common, a version.
pub const answer_body = 64 << 10;

/// The most frames hold from a device not known to be a member's, as a
/// device joining a library pulls its membership before it knows who's in
/// it: a membership's frames, not a collection's. A membership is members,
/// certificates, removals, and names, some hundreds of bytes a device or
/// person, so a mebibyte, gzipped, holds thousands.
pub const unverified_frames = 1 << 20;

/// What a message is.
pub const Kind = enum(u8) {
    /// The device connecting's: a replica's ID and its signed request.
    pull = 1,
    /// The answer: the frames, gzipped.
    frames,
    /// The device connecting's: a replica's ID, its request's length and
    /// request, then the frames, gzipped.
    push,
    /// The answer: taken.
    pushed,
    /// The device connecting's: which libraries the other holds of its
    /// person's (libraries.zig).
    libraries,
    /// The answer: the other's person, and those libraries.
    held,
    /// The device connecting's: what the other device's build is.
    version,
    /// The answer: the app's bytes, unread.
    versioned,
    /// Any request's answer, refused: why (`Reason`), and, refusing a
    /// removed device, the answering device's signature saying so.
    refused,
    /// The device connecting's: the other's certificate in a library (its
    /// ID), as a session carries every library two devices share.
    certify,
    /// The answer: the certificate (96).
    certified,
    /// The device answering's, unasked, in a session that stays open: a
    /// replica (its ID) the device connecting has pulled changed, for it to
    /// pull again. No answer.
    changed,
    /// The device connecting's, while a session stays open with nothing to
    /// say: the other answers `pong`, so each knows the other's there.
    ping,
    pong,
    /// The device connecting's, in a session that stays open (a link's):
    /// tell it of changes to what it pulls (`changed`), as it reads every
    /// message, a sync reading only answers. No answer.
    watch,
};

/// A refusal: why, and what goes with it.
pub const Refusal = struct { reason: Reason, rest: []const u8 };

/// Why a request was refused.
pub const Reason = enum(u8) {
    malformed = 1,
    bad_signature,
    bad_certificate,
    stale,
    wrong_recipient,
    not_a_member,
    removed,
    unknown_replica,

    pub fn err(r: Reason) anyerror {
        return switch (r) {
            .malformed => error.Malformed,
            .bad_signature => error.BadSignature,
            .bad_certificate => error.BadCertificate,
            .stale => error.Stale,
            .wrong_recipient => error.WrongRecipient,
            .not_a_member => error.NotAMember,
            .removed => error.Removed,
            .unknown_replica => error.UnknownReplica,
        };
    }

    /// The reason for a request's error, as `readRequest`s give them.
    pub fn of(e: anyerror) Reason {
        return switch (e) {
            error.BadSignature => .bad_signature,
            error.BadCertificate => .bad_certificate,
            error.Stale => .stale,
            error.WrongRecipient => .wrong_recipient,
            else => .malformed,
        };
    }
};

const first_len = magic.len + 32;
const answer_signed_len = magic.len + 32 + 32;
const answer_len = answer_signed_len + 64;

/// What the hello's signature and keys are bound to: the suite's name
/// and ` session`, then everything sent.
fn transcript(strings: *const Strings, first: []const u8, answer_signed: []const u8) Sha256 {
    var h = Sha256.init(.{});
    h.update(strings.suite.name);
    h.update(" session");
    h.update(first);
    h.update(answer_signed);
    return h;
}

/// A message: its kind and body.
pub const Message = struct { kind: Kind, body: []const u8 };

pub const Session = struct {
    reader: *Io.Reader,
    writer: *Io.Writer,
    send_key: [32]u8,
    receive_key: [32]u8,
    sent: u64 = 0,
    received: u64 = 0,
    /// The other device: its key, and its certificate in the library last
    /// asked of (`certify`; zeros before).
    device: [32]u8,
    certificate: [96]u8 = @splat(0),
    /// The most a message received may hold: `unproved_body` for the device
    /// answering until a request proves who's connected (`proved`);
    /// `answer_body` for the device connecting, but as it allows more
    /// (`allow`). Atomic, as a session's own reading task reads it.
    limit: std.atomic.Value(usize) = .init(max_body),
    /// Whether the device connecting has proved who it is, by a request
    /// checked (`proved`), as the device answering knows it.
    is_proved: bool = false,
    /// Held around each message sent, as two tasks send in a session that
    /// stays open (answers, and `changed`).
    io: Io,
    sending: Io.Mutex = .init,
    /// Where answers arrive, if a task of its own reads the session (one
    /// staying open, whose `changed` may come between); else read here.
    inbox: ?*Inbox = null,

    /// Takes messages up to `max_body`, as the device connecting has
    /// proved who it is.
    pub fn proved(s: *Session) void {
        s.allow(max_body);
        s.is_proved = true;
    }

    /// Takes messages up to `n` bytes from now on.
    pub fn allow(s: *Session, n: usize) void {
        s.limit.store(n, .release);
    }

    /// Sends a message of `kind`, its body `parts` one after another.
    pub fn send(s: *Session, arena: std.mem.Allocator, kind: Kind, parts: []const []const u8) !void {
        try s.sending.lock(s.io);
        defer s.sending.unlock(s.io);
        const head, const sealed = try s.seal(arena, kind, parts);
        // Within a request head's time and a minute a mebibyte, so a device
        // that stops reading holds no task (and its connection) for good; a
        // session timed out mid-message is done.
        const ms: i64 = 30 * 1000 + @as(i64, @intCast(sealed.len / step_bytes + 1)) * 60 * 1000;
        try deadline.within(s.io, ms, writeSealed, .{ s.writer, &head, sealed });
    }

    /// The next message sent, sealed: its head (its length) and the rest.
    fn seal(s: *Session, arena: std.mem.Allocator, kind: Kind, parts: []const []const u8) !struct { [4]u8, []u8 } {
        var len: usize = 1;
        for (parts) |p| len += p.len;
        if (len > max_body + 1) return error.TooLarge;
        const plain = try arena.alloc(u8, len);
        plain[0] = @backingInt(kind);
        var at: usize = 1;
        for (parts) |p| {
            @memcpy(plain[at..][0..p.len], p);
            at += p.len;
        }
        const sealed = try arena.alloc(u8, len + Aead.tag_length);
        var head: [4]u8 = undefined;
        std.mem.writeInt(u32, &head, @intCast(sealed.len), .little);
        Aead.encrypt(sealed[0..len], sealed[len..][0..Aead.tag_length], plain, &head, nonce(s.sent), s.send_key);
        s.sent += 1;
        return .{ head, sealed };
    }

    fn writeSealed(writer: *Io.Writer, head: *const [4]u8, sealed: []const u8) Io.Writer.Error!void {
        try writer.writeAll(head);
        try writer.writeAll(sealed);
        try writer.flush();
    }

    /// The next message, or `error.EndOfStream` once the other device is
    /// done: its length within `first_ms` (refused past `max_body`), the
    /// rest within a minute a mebibyte, so a device that stops sending
    /// holds its connection only so long.
    pub fn receiveWithin(s: *Session, io: Io, arena: std.mem.Allocator, first_ms: i64) !Message {
        var head: [4]u8 = undefined;
        try deadline.within(io, first_ms, Io.Reader.readSliceAll, .{ s.reader, &head });
        const len = try s.lengthOf(head);
        // Held only as it comes, a mebibyte a minute, not as it's claimed.
        var sealed: std.ArrayList(u8) = .empty;
        while (sealed.items.len < len) {
            const step = @min(len - sealed.items.len, step_bytes);
            try sealed.ensureUnusedCapacity(arena, step);
            try deadline.within(io, 60 * 1000, Io.Reader.readSliceAll, .{ s.reader, sealed.unusedCapacitySlice()[0..step] });
            sealed.items.len += step;
        }
        return s.open(arena, head, sealed.items);
    }

    /// A message's length, as its head says, if it's one this session takes.
    fn lengthOf(s: *const Session, head: [4]u8) !usize {
        const len = std.mem.readInt(u32, &head, .little);
        if (len < 1 + Aead.tag_length) return error.Malformed;
        if (len > s.limit.load(.acquire) + 1 + Aead.tag_length) return error.TooLarge;
        return len;
    }

    /// The next message, waiting as long as it takes (as tests do).
    pub fn receive(s: *Session, arena: std.mem.Allocator) !Message {
        var head: [4]u8 = undefined;
        try s.reader.readSliceAll(&head);
        const len = try s.lengthOf(head);
        const sealed = try arena.alloc(u8, len);
        try s.reader.readSliceAll(sealed);
        return s.open(arena, head, sealed);
    }

    fn open(s: *Session, arena: std.mem.Allocator, head: [4]u8, sealed: []const u8) !Message {
        const len = sealed.len;
        const plain = try arena.alloc(u8, len - Aead.tag_length);
        Aead.decrypt(plain, sealed[0..plain.len], sealed[plain.len..][0..Aead.tag_length].*, &head, nonce(s.received), s.receive_key) catch return error.BadSeal;
        s.received += 1;
        return .{ .kind = std.enums.fromInt(Kind, plain[0]) orelse return error.Malformed, .body = plain[1..] };
    }

    /// A message's answer: of `kind`, else refused, why in `refusal`.
    pub const Answer = union(enum) { given: []const u8, refused: Refusal };

    /// The next message, within `first_ms`, as `kind` or a refusal.
    pub fn answer(s: *Session, io: Io, arena: std.mem.Allocator, first_ms: i64, kind: Kind) !Answer {
        const m = if (s.inbox) |box| try box.take(io, arena, first_ms) else try s.receiveWithin(io, arena, first_ms);
        return answerOf(m, kind);
    }

    /// A message read as an answer: of `kind`, else a refusal.
    fn answerOf(m: Message, kind: Kind) !Answer {
        if (m.kind == kind) return .{ .given = m.body };
        if (m.kind != .refused or m.body.len < 1) return error.Malformed;
        return .{ .refused = .{ .reason = std.enums.fromInt(Reason, m.body[0]) orelse return error.Malformed, .rest = m.body[1..] } };
    }

    /// Refuses a request, why, and what goes with it (a removed device's
    /// signature).
    pub fn refuse(s: *Session, arena: std.mem.Allocator, reason: Reason, rest: []const u8) !void {
        try s.send(arena, .refused, &.{ &.{@backingInt(reason)}, rest });
    }
};

/// Answers a session's own reading task takes for whoever asked: one at a
/// time, as a session's requests are, each copied out of the reader's way.
pub const Inbox = struct {
    gpa: std.mem.Allocator,
    buffer: [1]Owned = undefined,
    queue: Io.Queue(Owned),

    const Owned = struct { kind: Kind, body: []u8 };

    pub fn init(box: *Inbox, gpa: std.mem.Allocator) void {
        box.* = .{ .gpa = gpa, .queue = undefined };
        box.queue = .init(&box.buffer);
    }

    /// Hands `m` to whoever's waiting for an answer.
    pub fn put(box: *Inbox, io: Io, m: Message) !void {
        const body = try box.gpa.dupe(u8, m.body);
        errdefer box.gpa.free(body);
        try box.queue.putOne(io, .{ .kind = m.kind, .body = body });
    }

    /// The next answer, within `ms`, copied into `arena`; `EndOfStream` once
    /// the reader's done.
    pub fn take(box: *Inbox, io: Io, arena: std.mem.Allocator, ms: i64) !Message {
        const got = deadline.withinReleasing(io, ms, Io.Queue(Owned).getOne, .{ &box.queue, io }, box) catch |err| return switch (err) {
            error.Closed => error.EndOfStream,
            else => err,
        };
        defer box.gpa.free(got.body);
        return .{ .kind = got.kind, .body = try arena.dupe(u8, got.body) };
    }

    /// Frees an answer taken as its deadline passed (`take`).
    pub fn release(box: *Inbox, _: Io, got: Owned) void {
        box.gpa.free(got.body);
    }

    /// No more answers: whoever waits is told the session ended.
    pub fn close(box: *Inbox, io: Io) void {
        box.queue.close(io);
    }

    /// Frees what was never taken.
    pub fn deinit(box: *Inbox, io: Io) void {
        // All of it, canceled or not, closed first so taking never waits.
        box.queue.close(io);
        const was = io.swapCancelProtection(.blocked);
        defer _ = io.swapCancelProtection(was);
        while (box.queue.getOne(io)) |got| box.gpa.free(got.body) else |_| {}
    }
};

/// How much of a message is read at a time, each within a minute.
const step_bytes = 1 << 20;

fn nonce(n: u64) [Aead.nonce_length]u8 {
    var out: [Aead.nonce_length]u8 = @splat(0);
    std.mem.writeInt(u64, out[0..8], n, .little);
    return out;
}

/// A session's two keys: the device connecting's (`initiator`), and the
/// device answering's.
const Keys = struct { initiator: [32]u8, responder: [32]u8 };

fn keys(shared: [32]u8, hash: [32]u8) Keys {
    const prk = Hkdf.extract(&hash, &shared);
    var out: Keys = undefined;
    Hkdf.expand(&out.initiator, "ferry session initiator", prk);
    Hkdf.expand(&out.responder, "ferry session responder", prk);
    return out;
}

/// The device connecting's side: opens a session with the device at the
/// other end of `reader` and `writer`, which proves who it is by its key's
/// signature; `error.Protocol` if it speaks another, or isn't Ferry's (a web
/// server's port, answering `HTTP/1.1 400`). Unbounded: callers bound it
/// (sync.zig's `Opening`).
pub fn initiate(io: Io, strings: *const Strings, reader: *Io.Reader, writer: *Io.Writer) !Session {
    const ephemeral = X25519.KeyPair.generate(io);
    var first: [first_len]u8 = undefined;
    first[0..4].* = magic;
    first[4..36].* = ephemeral.public_key;
    try writer.writeAll(&first);
    try writer.flush();
    var answer: [answer_len]u8 = undefined;
    try reader.readSliceAll(answer[0..4]);
    if (!std.mem.eql(u8, answer[0..4], &magic)) return error.Protocol;
    try reader.readSliceAll(answer[4..]);
    const theirs = answer[4..36].*;
    const device = answer[36..68].*;
    const hash = transcript(strings, &first, answer[0..answer_signed_len]);
    var signed = hash;
    const key = Ed25519.PublicKey.fromBytes(device) catch return error.BadSignature;
    var digest: [32]u8 = undefined;
    signed.final(&digest);
    Ed25519.Signature.fromBytes(answer[answer_signed_len..][0..64].*).verify(&digest, key) catch return error.BadSignature;
    var whole = hash;
    whole.update(answer[answer_signed_len..]);
    var whole_digest: [32]u8 = undefined;
    whole.final(&whole_digest);
    const k = keys(try X25519.scalarmult(ephemeral.secret_key, theirs), whole_digest);
    return .{ .reader = reader, .writer = writer, .send_key = k.initiator, .receive_key = k.responder, .device = device, .limit = .init(answer_body), .io = io };
}

/// The device answering's side, as `device`: the hello read and answered;
/// one of another protocol told this one's, and `error.Protocol`.
pub fn accept(io: Io, strings: *const Strings, reader: *Io.Reader, writer: *Io.Writer, device: Ed25519.KeyPair) !Session {
    var first: [first_len]u8 = undefined;
    try reader.readSliceAll(&first);
    if (!std.mem.eql(u8, first[0..3], magic[0..3])) return error.Malformed;
    var answer: [answer_len]u8 = @splat(0);
    answer[0..4].* = magic;
    if (first[3] != protocol) {
        try writer.writeAll(answer[0..4]);
        try writer.flush();
        return error.Protocol;
    }
    const ephemeral = X25519.KeyPair.generate(io);
    answer[4..36].* = ephemeral.public_key;
    answer[36..68].* = device.public_key.toBytes();
    var hash = transcript(strings, &first, answer[0..answer_signed_len]);
    var digest: [32]u8 = undefined;
    var signed = hash;
    signed.final(&digest);
    answer[answer_signed_len..][0..64].* = (try device.sign(&digest, null)).toBytes();
    hash.update(answer[answer_signed_len..]);
    var whole_digest: [32]u8 = undefined;
    hash.final(&whole_digest);
    try writer.writeAll(&answer);
    try writer.flush();
    const k = keys(try X25519.scalarmult(ephemeral.secret_key, first[4..36].*), whole_digest);
    return .{ .reader = reader, .writer = writer, .send_key = k.responder, .receive_key = k.initiator, .device = @splat(0), .limit = .init(unproved_body), .io = io };
}

// Tests, over a pipe of two in-memory buffers each way.

const testkit = @import("../testkit.zig");

test "a session opens with one round trip, both sides agreeing keys, and messages go both ways sealed" {
    const io = std.testing.io;
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const strings = &testkit.strings;
    const hal = try Ed25519.KeyPair.generateDeterministic(@splat(3));
    // The initiator's hello and the responder's answer, through buffers.
    var to_responder: Io.Writer.Allocating = .init(arena);
    var to_initiator: Io.Writer.Allocating = .init(arena);
    // The responder answers a hello it's given whole, then the initiator's
    // side is checked on its answer.
    const ephemeral = X25519.KeyPair.generate(io);
    var first: [first_len]u8 = undefined;
    first[0..4].* = magic;
    first[4..36].* = ephemeral.public_key;
    var responder_in: Io.Reader = .fixed(&first);
    const responder = try accept(io, strings, &responder_in, &to_initiator.writer, hal);
    // The initiator's side, as `initiate` reads the answer.
    const answer = to_initiator.written();
    try std.testing.expectEqual(answer_len, answer.len);
    const hash = transcript(strings, &first, answer[0..answer_signed_len]);
    var digest: [32]u8 = undefined;
    var signed = hash;
    signed.final(&digest);
    try Ed25519.Signature.fromBytes(answer[answer_signed_len..][0..64].*).verify(&digest, hal.public_key);
    var whole = hash;
    whole.update(answer[answer_signed_len..]);
    var whole_digest: [32]u8 = undefined;
    whole.final(&whole_digest);
    const k = keys(try X25519.scalarmult(ephemeral.secret_key, answer[4..36].*), whole_digest);
    try std.testing.expectEqualSlices(u8, &k.initiator, &responder.receive_key);
    try std.testing.expectEqualSlices(u8, &k.responder, &responder.send_key);

    // Messages each way, read back; nothing of them in the clear.
    var a = responder;
    a.writer = &to_initiator.writer;
    to_initiator.clearRetainingCapacity();
    try a.send(arena, .frames, &.{ "Daisy, ", "Daisy" });
    var b: Session = .{ .reader = undefined, .writer = &to_responder.writer, .send_key = k.initiator, .receive_key = k.responder, .device = hal.public_key.toBytes(), .io = std.testing.io };
    try std.testing.expect(std.mem.indexOf(u8, to_initiator.written(), "Daisy") == null);
    var into_b: Io.Reader = .fixed(to_initiator.written());
    b.reader = &into_b;
    const got = try b.receive(arena);
    try std.testing.expectEqual(Kind.frames, got.kind);
    try std.testing.expectEqualStrings("Daisy, Daisy", got.body);
    try b.send(arena, .pull, &.{"give me your answer, do"});
    var into_a: Io.Reader = .fixed(to_responder.written());
    a.reader = &into_a;
    try std.testing.expectEqualStrings("give me your answer, do", (try a.receive(arena)).body);

    // A message changed, replayed, or out of order is refused.
    to_initiator.clearRetainingCapacity();
    try a.send(arena, .frames, &.{"one"});
    try a.send(arena, .frames, &.{"two"});
    const sent = try arena.dupe(u8, to_initiator.written());
    const first_msg_end = 4 + std.mem.readInt(u32, sent[0..4], .little);
    var changed = try arena.dupe(u8, sent);
    changed[changed.len - 1] ^= 1;
    var c = b;
    var into_c: Io.Reader = .fixed(changed);
    c.reader = &into_c;
    _ = try c.receive(arena);
    try std.testing.expectError(error.BadSeal, c.receive(arena));
    var d = b;
    // The second without the first: out of order.
    var into_d: Io.Reader = .fixed(sent[first_msg_end..]);
    d.reader = &into_d;
    try std.testing.expectError(error.BadSeal, d.receive(arena));
}

test "a hello names no library, and one of another protocol is refused, saying so" {
    const io = std.testing.io;
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const strings = &testkit.strings;
    const hal = try Ed25519.KeyPair.generateDeterministic(@splat(3));
    // The device connecting's hello: the magic and a fresh key alone.
    var sent: Io.Writer.Allocating = .init(arena);
    var nothing: Io.Reader = .fixed(&.{});
    try std.testing.expectError(error.EndOfStream, initiate(io, strings, &nothing, &sent.writer));
    try std.testing.expectEqual(@as(usize, magic.len + 32), sent.written().len);
    // Of another protocol: told this one's, refused on both sides.
    var first: [first_len]u8 = undefined;
    first[0..4].* = magic;
    first[3] = protocol + 1;
    first[4..36].* = X25519.KeyPair.generate(io).public_key;
    var out: Io.Writer.Allocating = .init(arena);
    var in: Io.Reader = .fixed(&first);
    try std.testing.expectError(error.Protocol, accept(io, strings, &in, &out.writer, hal));
    try std.testing.expectEqual(protocol, out.written()[3]);
    var told: Io.Reader = .fixed(&.{ 'F', 'R', 'Y', protocol - 1 });
    var sink: Io.Writer.Allocating = .init(arena);
    try std.testing.expectError(error.Protocol, initiate(io, strings, &told, &sink.writer));
    // Not Ferry's at all (a web server's answer): another protocol too.
    var web: Io.Reader = .fixed("HTTP/1.1 400 Bad Request\r\n\r\n");
    try std.testing.expectError(error.Protocol, initiate(io, strings, &web, &sink.writer));
}

test "an answer signed by another key than it names is refused" {
    const io = std.testing.io;
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const strings = &testkit.strings;
    const hal = try Ed25519.KeyPair.generateDeterministic(@splat(3));
    // The initiator's own first message, captured as it writes it.
    var sent: Io.Writer.Allocating = .init(arena);
    var nothing: Io.Reader = .fixed(&.{});
    try std.testing.expectError(error.EndOfStream, initiate(io, strings, &nothing, &sent.writer));
    var in: Io.Reader = .fixed(sent.written());
    var out: Io.Writer.Allocating = .init(arena);
    _ = try accept(io, strings, &in, &out.writer, hal);
    // Another device's ID put in its place: its signature fails.
    const answer = try arena.dupe(u8, out.written());
    answer[36] ^= 1;
    const hash = transcript(strings, sent.written(), answer[0..answer_signed_len]);
    var digest: [32]u8 = undefined;
    var signed = hash;
    signed.final(&digest);
    const skynet = Ed25519.PublicKey.fromBytes(answer[36..68].*) catch return;
    if (Ed25519.Signature.fromBytes(answer[answer_signed_len..][0..64].*).verify(&digest, skynet)) |_| return error.TestUnexpectedResult else |_| {}
}

test "the device answering takes little from a device not yet proved, and a message's length no more than comes" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var head: [4]u8 = undefined;
    std.mem.writeInt(u32, &head, @intCast(unproved_body + 1 + Aead.tag_length + 1), .little);
    var in: Io.Reader = .fixed(&head);
    var s: Session = .{ .reader = &in, .writer = undefined, .send_key = @splat(0), .receive_key = @splat(0), .device = @splat(0), .limit = .init(unproved_body), .io = std.testing.io };
    try std.testing.expectError(error.TooLarge, s.receive(arena));
    // Once proved, as large as a replica takes.
    s.proved();
    var again: Io.Reader = .fixed(&head);
    s.reader = &again;
    try std.testing.expectError(error.EndOfStream, s.receive(arena));
    // The device connecting takes a small answer, but as it allows more.
    s.allow(answer_body);
    var small: Io.Reader = .fixed(&head);
    s.reader = &small;
    try std.testing.expectError(error.TooLarge, s.receive(arena));
}

// Fuzz targets: what another device sends a session, as `std.testing.fuzz`
// varies it.

/// The device answering, reading a hello.
fn fuzzAccept(_: void, smith: *std.testing.Smith) !void {
    var buf: [256]u8 = undefined;
    var in: Io.Reader = .fixed(buf[0..smith.slice(&buf)]);
    var out_buf: [256]u8 = undefined;
    var out: Io.Writer.Discarding = .init(&out_buf);
    const device = try Ed25519.KeyPair.generateDeterministic(@splat(3));
    _ = accept(std.testing.io, &testkit.strings, &in, &out.writer, device) catch {};
}

test "fuzz: a session's hello" {
    try std.testing.fuzz({}, fuzzAccept, .{ .corpus = testkit.seeds(&.{
        &.{&(magic ++ @as([32]u8, @splat(9)))},
        &.{"FRY\x06" ++ @as([32]u8, @splat(9))},
        &.{"GET / HTTP/1.1\r\n"},
    }) });
}

/// The device connecting, reading the hello's answer.
fn fuzzInitiate(_: void, smith: *std.testing.Smith) !void {
    var buf: [512]u8 = undefined;
    var in: Io.Reader = .fixed(buf[0..smith.slice(&buf)]);
    var out_buf: [256]u8 = undefined;
    var out: Io.Writer.Discarding = .init(&out_buf);
    _ = initiate(std.testing.io, &testkit.strings, &in, &out.writer) catch {};
}

test "fuzz: a session hello's answer" {
    try std.testing.fuzz({}, fuzzInitiate, .{ .corpus = testkit.seeds(&.{
        &.{&(magic ++ @as([answer_len - 4]u8, @splat(9)))},
        &.{"FRY\x08"},
    }) });
}

/// Messages after the hello, as they come: lengths and seals.
fn fuzzReceive(_: void, smith: *std.testing.Smith) !void {
    var buf: [64 << 10]u8 = undefined;
    var in: Io.Reader = .fixed(buf[0..smith.slice(&buf)]);
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    var s: Session = .{ .reader = &in, .writer = undefined, .send_key = @splat(0), .receive_key = @splat(0), .device = @splat(0), .limit = .init(unproved_body), .io = std.testing.io };
    while (s.receive(arena_state.allocator())) |_| {} else |_| {}
}

test "fuzz: a session's messages, sealed" {
    try std.testing.fuzz({}, fuzzReceive, .{ .corpus = testkit.seeds(&.{
        &.{"\x11\x00\x00\x00" ++ @as([17]u8, @splat(0))},
        &.{"\xff\xff\xff\xff"},
    }) });
}

/// Messages after the hello, opened (as the other device sealed them, its
/// session's keys known): each as an answer to a pull, or a refusal. No
/// task is begun, as `std.testing.io`'s would outlive a run's allocator.
fn fuzzAnswer(_: void, smith: *std.testing.Smith) !void {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var sealed: Io.Writer.Allocating = .init(arena);
    var sender: Session = .{ .reader = undefined, .writer = &sealed.writer, .send_key = @splat(1), .receive_key = @splat(2), .device = @splat(0), .io = std.testing.io };
    var buf: [4096]u8 = undefined;
    while (true) {
        const plain = buf[0..smith.slice(&buf)];
        if (plain.len == 0) break;
        const kind = std.enums.fromInt(Kind, plain[0]) orelse continue;
        // Sealed as `send` does, without its deadline's task, which would
        // outlive the run's allocator.
        const head, const body = try sender.seal(arena, kind, &.{plain[1..]});
        try sealed.writer.writeAll(&head);
        try sealed.writer.writeAll(body);
    }
    var in: Io.Reader = .fixed(sealed.written());
    var s: Session = .{ .reader = &in, .writer = undefined, .send_key = @splat(2), .receive_key = @splat(1), .device = @splat(0), .limit = .init(answer_body), .io = std.testing.io };
    while (s.receive(arena)) |m| {
        _ = Session.answerOf(m, .frames) catch {};
    } else |_| {}
}

test "fuzz: a session's messages, opened, as answers" {
    try std.testing.fuzz({}, fuzzAnswer, .{ .corpus = testkit.seeds(&.{
        &.{ "\x02frames", "\x09\x01", "\x09\x63", "\x09" },
        &.{ "\x0d", "\x0e" },
    }) });
}
