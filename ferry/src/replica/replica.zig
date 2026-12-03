//! One device's replica of one library, in SQLite: each field's winning
//! operation, the signed batches that vouch for operations, and a version
//! vector of what the replica has seen.

const std = @import("std");
const Io = std.Io;
const Ed25519 = std.crypto.sign.Ed25519;
const Blake3 = std.crypto.hash.Blake3;
const sqlite = @import("sqlite.zig");
const lists = @import("../library/lists.zig");
const keys = @import("../library/keys.zig");
const merkle = @import("merkle.zig");
const Hlc = @import("hlc.zig").Hlc;
const op_ = @import("op.zig");
const Op = op_.Op;
const Device = op_.Device;
const Hash = merkle.Hash;
const strings_ = @import("../app/strings.zig");
const owned_ = @import("../app/owned.zig");
const Strings = strings_.Strings;

/// The highest sequence number a device accepts: sequences are stored as
/// signed 64-bit integers, and a batch's `first + count` must not overflow.
pub const max_seq: u64 = std.math.maxInt(i63);

/// What frames may claim before their signatures are checked, so a gzip bomb
/// can't exhaust memory: one value; the text of one batch's operations (its
/// keys', fields', and values' bytes), the contract's 16 MiB, as this
/// device writes no more; and the batches held back for a response's end,
/// those of devices not yet known to act for members, 32 MiB: one batch at
/// its most, with room, or some thousands of a membership's small ones
/// (each counted as 4 KiB at least), so a device pulling from a stranger
/// holds little (an Apple TV too).
pub const max_value_len = 4 << 20;
pub const max_batch_bytes = 16 << 20;
pub const max_pending_bytes = 32 << 20;
/// The most a sync's frames hold unzipped, from a member's device: 4 times
/// a session's message (256 MiB, gzipped), as a library's frames (keys,
/// values, leaves, and signatures) gzip a few to one; past it, a gzip
/// bomb's ratio (about 1,000 to 1) is cut off.
pub const max_sync_bytes = 1 << 30;

/// The most devices a version vector may name (two streams each).
pub const max_vector_entries = 1 << 16;

const schema =
    \\PRAGMA journal_mode = WAL;
    \\PRAGMA synchronous = NORMAL;
    \\CREATE TABLE IF NOT EXISTS devices (
    \\  id INTEGER PRIMARY KEY,
    \\  key BLOB NOT NULL UNIQUE
    \\);
    \\CREATE TABLE IF NOT EXISTS batches (
    \\  device INTEGER NOT NULL,
    \\  first INTEGER NOT NULL,
    \\  count INTEGER NOT NULL,
    \\  root BLOB NOT NULL,
    \\  sig BLOB NOT NULL,
    \\  leaves BLOB NOT NULL,
    \\  PRIMARY KEY (device, first)
    \\) WITHOUT ROWID;
    \\CREATE TABLE IF NOT EXISTS winners (
    \\  key TEXT NOT NULL,
    \\  field TEXT NOT NULL,
    \\  kind INTEGER NOT NULL,
    \\  hlc INTEGER NOT NULL,
    \\  device INTEGER NOT NULL,
    \\  seq INTEGER NOT NULL,
    \\  value BLOB NOT NULL,
    \\  PRIMARY KEY (key, field)
    \\) WITHOUT ROWID;
    \\CREATE INDEX IF NOT EXISTS winners_by_device ON winners (device, seq);
    \\-- Per device (interned), the highest sequence number this replica
    \\-- covers, sent with sync requests.
    \\CREATE TABLE IF NOT EXISTS version_vector (
    \\  device INTEGER PRIMARY KEY,
    \\  seq INTEGER NOT NULL
    \\);
    \\-- The other's own state, which doesn't replicate (e.g., crawl snapshots).
    \\CREATE TABLE IF NOT EXISTS local (
    \\  key TEXT PRIMARY KEY,
    \\  value BLOB NOT NULL
    \\) WITHOUT ROWID;
    \\-- Each key's last change here, numbered as they come, kept by triggers
    \\-- on `winners`, so whatever writes it (another build too) is told.
    \\CREATE TABLE IF NOT EXISTS changes (
    \\  key TEXT PRIMARY KEY,
    \\  version INTEGER NOT NULL
    \\) WITHOUT ROWID;
    \\CREATE INDEX IF NOT EXISTS changes_by_version ON changes (version);
    \\CREATE TRIGGER IF NOT EXISTS winners_inserted AFTER INSERT ON winners BEGIN
    \\  INSERT INTO changes VALUES (new.key, (SELECT coalesce(max(version), 0) + 1 FROM changes))
    \\    ON CONFLICT (key) DO UPDATE SET version = excluded.version;
    \\END;
    \\CREATE TRIGGER IF NOT EXISTS winners_updated AFTER UPDATE ON winners BEGIN
    \\  INSERT INTO changes VALUES (new.key, (SELECT coalesce(max(version), 0) + 1 FROM changes))
    \\    ON CONFLICT (key) DO UPDATE SET version = excluded.version;
    \\END;
    \\CREATE TRIGGER IF NOT EXISTS winners_deleted AFTER DELETE ON winners BEGIN
    \\  INSERT INTO changes VALUES (old.key, (SELECT coalesce(max(version), 0) + 1 FROM changes))
    \\    ON CONFLICT (key) DO UPDATE SET version = excluded.version;
    \\END;
;

pub const VersionVector = []const Entry;

pub const Role = enum { whole, library, collection };

/// Whether a key is a library's: its membership, certificates, and names.
pub fn isLibraryKey(key: []const u8) bool {
    return std.mem.eql(u8, key, keys.members) or std.mem.eql(u8, key, keys.revoked) or std.mem.startsWith(u8, key, keys.certificates) or std.mem.startsWith(u8, key, keys.names);
}

pub const Entry = struct {
    device: Device,
    seq: u64,
};

pub const Outcome = enum {
    /// The operation now wins its field.
    won,
    /// Another operation already holds the field.
    lost,
    /// The version vector already covers it.
    known,
};

pub const Stats = struct {
    sent: usize = 0,
    won: usize = 0,
    lost: usize = 0,
    known: usize = 0,
    /// Operations in batches whose devices don't act for members.
    rejected: usize = 0,
    /// Batches held until later frames admitted their devices.
    deferred: usize = 0,
    /// Operations a removed device (or a removed member's) wrote past its
    /// cutoff.
    refused: usize = 0,
    batches: usize = 0,
    /// What a network transfer would carry: operations, plus each batch's
    /// device, range, signature, and leaves.
    wire_bytes: usize = 0,

    /// `other`'s counts added to these, as a sync's replicas' make its own.
    pub fn add(stats: *Stats, other: Stats) void {
        inline for (@typeInfo(Stats).@"struct".field_names) |name| @field(stats, name) += @field(other, name);
    }

    fn count(stats: *Stats, outcome: Outcome) void {
        stats.sent += 1;
        switch (outcome) {
            .won => stats.won += 1,
            .lost => stats.lost += 1,
            .known => stats.known += 1,
        }
    }
};

/// A signed batch of one device's consecutive operations.
pub const Batch = struct {
    device: Device,
    first: u64,
    leaves: []const Hash,
    root: Hash,
    sig: op_.Signature,

    pub const header_wire_len = 32 + 8 + 4 + 64;

    pub fn contains(batch: *const Batch, seq: u64) bool {
        return seq >= batch.first and seq < batch.first + batch.leaves.len;
    }
};

/// A device's secrets: its own seed, from which its device keys derive, and
/// its person's, which the person's devices share.
pub const Identity = struct {
    device: [32]u8,
    person: [32]u8,

    /// A device's identity when its person has no other devices yet: the
    /// person's seed derives from the device's.
    pub fn from(strings: *const Strings, device_seed: [32]u8) Identity {
        return .{ .device = device_seed, .person = derive(strings.suite.person, device_seed) };
    }
};

fn derive(context: []const u8, seed: [32]u8) [32]u8 {
    var out: [32]u8 = undefined;
    var h = Blake3.init(.{});
    h.update(context);
    h.update(&seed);
    h.final(&out);
    return out;
}

pub const Replica = struct {
    gpa: std.mem.Allocator,
    io: Io,
    /// Its app's and suite's, which its signatures and derivations begin.
    strings: *const Strings,
    db: sqlite.Db,
    library: op_.Library,
    /// The person who created the library, from whom its ID derives: a
    /// member from the start, without a `members` write, until removed.
    genesis: Device,
    /// The person this device acts for, who certifies its key.
    person: Ed25519.KeyPair,
    key_pair: Ed25519.KeyPair,
    own: i64,
    seq: u64,
    /// The device's private stream: its own key, numbering, and batches, for
    /// its person's private data (`p/<person>/...`), which replicates only among
    /// that person's devices.
    private_pair: Ed25519.KeyPair,
    private_own: i64 = 0,
    private_seq: u64 = 0,
    hlc: Hlc = .{},
    /// Check signatures of received batches; off only to measure their cost.
    verify: bool = true,
    /// A reader's: its writes refused (`ReadOnly`).
    read_only: bool = false,
    /// What it holds: a library and its collection in one (`whole`, as an
    /// older replica and tests do); a library's membership alone
    /// (`library`: members, revocations, certificates, names); or a
    /// collection, which takes its membership from `membership`.
    role: Role = .whole,
    /// A collection's library, which says who's a member, which streams are
    /// certified, and who's removed; its own `revoked` cuts off a removed
    /// device's streams in its own numbering.
    membership: ?*Replica = null,
    /// Whether `membership` is this replica's own, allocated by `gpa`, so
    /// `close` closes and frees it too, and the replica may be moved.
    owns_membership: bool = false,
    /// A library's membership's: the suite's common directory (borrowed),
    /// where the suite's other apps on this device drop it too (see
    /// common_dir.zig): its own writes are made holding its directory's lock, the
    /// others' taken in first, and its own dropped after.
    common_dir: ?[]const u8 = null,
    /// Set while it holds that lock, so a write within takes it once.
    in_common: bool = false,
    /// The wall-clock time operations are received at, in milliseconds,
    /// set by syncing: an operation dated more than a day past it is
    /// refused, else it could hold its field for good, and push every
    /// device's clock to its end. Unset, as in tests, any date is taken.
    now_ms: ?u64 = null,
    /// Interned device keys: `keys[id - 1]` is the key of device `id`.
    keys: std.ArrayList(Device) = .empty,
    ids: std.AutoHashMapUnmanaged(Device, i64) = .empty,
    body: std.ArrayList(u8) = .empty,
    /// Leaves of local writes not yet signed, starting at `pending_first`.
    pending: std.ArrayList(Hash) = .empty,
    pending_first: u64 = 0,
    /// Their text: keys', fields', and values' bytes.
    pending_text: usize = 0,
    batching: bool = false,
    /// The streams' numbering when `begin` started, to restore on `rollback`.
    begun_seq: u64 = 0,
    begun_private_seq: u64 = 0,
    /// Whether this connection has checked the device's own certificates,
    /// its stream's and its private stream's, before writing on them.
    checked_certificate: bool = false,
    checked_private_certificate: bool = false,
    /// Whether a removal dropped winners this replica held (see `cut`), so
    /// its next pull asks for everything (`requestVector`), taking again
    /// what it held before them; kept in `local` as `refill`.
    refilling: bool = false,
    select_winner: sqlite.Stmt,
    upsert_winner: sqlite.Stmt,
    select_version: sqlite.Stmt,
    upsert_version: sqlite.Stmt,
    insert_device: sqlite.Stmt,
    insert_batch: sqlite.Stmt,

    /// Opens a replica of the library `creator` created, as the device and
    /// person `identity` gives. A device writes its certificate with its first
    /// write, so devices that only read never need one.
    pub fn open(gpa: std.mem.Allocator, io: Io, strings: *const Strings, path: [:0]const u8, creator: Device, identity: Identity) !Replica {
        const db = try sqlite.Db.open(path, io);
        // The replica closes the database once it's built, not before.
        var built = false;
        errdefer if (!built) db.close();
        try db.exec(schema);
        var replica: Replica = .{
            .gpa = gpa,
            .io = io,
            .strings = strings,
            .db = db,
            .library = libraryId(creator),
            .genesis = creator,
            .person = try Ed25519.KeyPair.generateDeterministic(identity.person),
            .key_pair = try Ed25519.KeyPair.generateDeterministic(identity.device),
            .private_pair = try Ed25519.KeyPair.generateDeterministic(derive(strings.suite.private, identity.device)),
            .own = 0,
            .seq = 0,
            .select_winner = try db.prepare("SELECT kind, hlc, device, value FROM winners WHERE key = ?1 AND field = ?2"),
            .upsert_winner = try db.prepare(
                \\INSERT INTO winners VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7)
                \\ON CONFLICT (key, field) DO UPDATE SET
                \\  kind = excluded.kind, hlc = excluded.hlc, device = excluded.device,
                \\  seq = excluded.seq, value = excluded.value
            ),
            .select_version = try db.prepare("SELECT seq FROM version_vector WHERE device = ?1"),
            .upsert_version = try db.prepare(
                \\INSERT INTO version_vector VALUES (?1, ?2)
                \\ON CONFLICT (device) DO UPDATE SET seq = max(seq, excluded.seq)
            ),
            .insert_device = try db.prepare("INSERT INTO devices (key) VALUES (?1) RETURNING id"),
            .insert_batch = try db.prepare("INSERT OR IGNORE INTO batches VALUES (?1, ?2, ?3, ?4, ?5, ?6)"),
        };
        built = true;
        errdefer replica.close();
        const s = try db.prepare("SELECT id, key FROM devices ORDER BY id");
        defer s.finalize();
        while (try s.step()) try replica.intern(s.int(0), s.blob(1)[0..32].*);
        replica.own = try replica.deviceId(replica.device());
        replica.seq = try replica.seen(replica.own);
        replica.private_own = try replica.deviceId(replica.private_pair.public_key.toBytes());
        replica.private_seq = try replica.seen(replica.private_own);
        replica.refilling = try db.scalar("SELECT count(*) FROM local WHERE key = 'refill'") > 0;
        try replica.observeOwn();
        return replica;
    }

    /// The person's ID and signature over the suite's `device` string, the
    /// library, and the device's ID, or, for a private stream, its
    /// `private` string, the library, and that stream's key.
    pub fn certificate(replica: *const Replica, private: bool) ![96]u8 {
        const key = if (private) replica.private_pair.public_key.toBytes() else replica.device();
        const sig = try replica.person.sign(certMessage(replica.strings, replica.certLibrary(), key, private).bytes(), null);
        var value: [96]u8 = undefined;
        value[0..32].* = replica.person.public_key.toBytes();
        value[32..].* = sig.toBytes();
        return value;
    }

    /// Makes this replica the collection of `membership`'s library for the
    /// app of `service_type`, its ID derived from both; `membership` must
    /// stay put and open while it is.
    pub fn collectionOf(replica: *Replica, membership: *Replica, service_type: []const u8) void {
        replica.role = .collection;
        replica.library = @import("../app/id.zig").collection(membership.library, service_type);
        replica.membership = membership;
    }

    /// The library a certificate names: this replica's, or a collection's
    /// library's.
    pub fn certLibrary(replica: *const Replica) op_.Library {
        return if (replica.membership) |l| l.library else replica.library;
    }

    /// Writes this device's certificate, at `wall_ms`, so a fresh one wins
    /// over one that didn't verify.
    fn certify(replica: *Replica, wall_ms: u64) anyerror!void {
        var key: keys.CertKey = undefined;
        try replica.write(wall_ms, certKey(&key, replica.device()), "user", &try replica.certificate(false));
    }

    /// Writes this device's certificate in its library unless it's there: as
    /// a device joins one, so its first sync carries it, and its library's
    /// devices, which link only with devices they certify, link with it.
    pub fn certifyHere(replica: *Replica, wall_ms: u64) !void {
        return replica.checkCertificate(wall_ms);
    }

    /// Writes another device's certificate in this library, signed by this
    /// device's person: one of the person's own, as it's paired.
    pub fn certifyDevice(replica: *Replica, wall_ms: u64, device_id: Device) !void {
        if (replica.membership) |l| return l.certifyDevice(wall_ms, device_id);
        const sig = try replica.person.sign(certMessage(replica.strings, replica.certLibrary(), device_id, false).bytes(), null);
        var value: [96]u8 = undefined;
        value[0..32].* = replica.person.public_key.toBytes();
        value[32..].* = sig.toBytes();
        var key: keys.CertKey = undefined;
        try replica.write(wall_ms, certKey(&key, device_id), "user", &value);
    }

    /// A device's first write is its certificate; one that doesn't verify
    /// (or none) is written afresh, checked once a connection.
    fn checkCertificate(replica: *Replica, wall_ms: u64) !void {
        if (replica.checked_certificate) return;
        // A collection's device is certified in its library.
        if (replica.membership) |l| {
            try l.checkCertificate(wall_ms);
            replica.checked_certificate = true;
            return;
        }
        if (!try replica.ownCertified(false)) try replica.certify(wall_ms);
        replica.checked_certificate = true;
    }

    /// The hybrid logical clock of the write that holds `key`'s `field`, if
    /// one does.
    pub fn clock(replica: *Replica, key: []const u8, field: []const u8) !?u64 {
        const s = try replica.winner(key, field) orelse return null;
        defer s.reset();
        return @bitCast(s.int(1));
    }

    /// The statement holding `key`'s `field`'s winner (`kind`, `hlc`,
    /// `device`, and `value`), to reset once read; null if there's none.
    pub fn winner(replica: *Replica, key: []const u8, field: []const u8) !?sqlite.Stmt {
        if (replica.librarys(key)) |l| return l.winner(key, field);
        const s = replica.select_winner;
        errdefer s.reset();
        try s.bind(.{ key, field });
        if (try s.step()) return s;
        s.reset();
        return null;
    }

    /// Whether this device's own certificate, or its private stream's, as
    /// held, is valid for this library and names its person. Its own writes
    /// pass without one, so only others would notice one that isn't, by
    /// refusing every write on the stream (as an older build's may be).
    fn ownCertified(replica: *Replica, private: bool) !bool {
        const key = if (private) replica.private_pair.public_key.toBytes() else replica.device();
        const c = try replica.certified(key, &.{}) orelse return false;
        return c.private == private and std.mem.eql(u8, &c.person, &replica.personId());
    }

    pub fn personId(replica: *const Replica) Device {
        return replica.person.public_key.toBytes();
    }

    /// Writes `fields` of the private `key` (which must be this person's,
    /// `private/<person>/...`) as one batch of the device's private stream: one
    /// to 1,024 of them, their text within `max_batch_bytes`.
    pub fn writePrivate(replica: *Replica, wall_ms: u64, key: []const u8, fields: []const [2][]const u8) !void {
        const hex = std.fmt.bytesToHex(replica.personId(), .lower);
        if (!keys.isPrivateOf(key, &hex)) return error.NotPrivate;
        // A batch holds 1 to `merkle.max_leaves` operations.
        if (fields.len == 0 or fields.len > merkle.max_leaves) return error.BadBatchSize;
        // As `writeOp`'s.
        if (key.len > std.math.maxInt(u16)) return error.TooLong;
        var text = key.len * fields.len;
        for (fields) |f| {
            if (f[0].len > std.math.maxInt(u16) or f[1].len > max_value_len) return error.TooLong;
            text += f[0].len + f[1].len;
        }
        if (text > max_batch_bytes) return error.TooLong;
        try replica.checkNotRemoved();
        try replica.flush();
        // The private stream's certificate travels on the device's own.
        try replica.checkCertificate(wall_ms);
        try replica.checkPrivateCertificate(wall_ms);
        // Stored, numbered, and signed together or not at all, as `writeOp`.
        const alone = !replica.batching;
        if (alone) try replica.begin();
        errdefer if (alone) replica.rollback();
        var leaves: std.ArrayList(Hash) = .empty;
        defer leaves.deinit(replica.gpa);
        const first = replica.private_seq + 1;
        for (fields) |f| {
            replica.private_seq += 1;
            const op = try replica.encodeOwn(replica.private_pair.public_key.toBytes(), replica.private_seq, wall_ms, .lww, key, f[0], f[1]);
            try leaves.append(replica.gpa, merkle.leaf(replica.body.items));
            _ = try replica.merge(op, replica.private_own);
        }
        const root = merkle.root(leaves.items);
        try replica.storeBatch(replica.private_own, first, leaves.items, root, try signBatch(replica, replica.private_pair, first, leaves.items.len, root));
        try replica.advance(replica.private_own, replica.private_seq);
        if (alone) try replica.commit();
    }

    /// The private stream's certificate, in the library, written once a
    /// connection unless held.
    fn checkPrivateCertificate(replica: *Replica, wall_ms: u64) !void {
        if (replica.checked_private_certificate) return;
        if (replica.membership) |l| {
            try l.checkCertificate(wall_ms);
            try l.checkPrivateCertificate(wall_ms);
        } else if (!try replica.ownCertified(true)) {
            var cert_key: keys.CertKey = undefined;
            try replica.write(wall_ms, certKey(&cert_key, replica.private_pair.public_key.toBytes()), "private", &try replica.certificate(true));
        }
        replica.checked_private_certificate = true;
    }

    /// One of a device's two streams: its own, or its private one.
    pub const Stream = enum { own, private };

    /// An operation re-issued as it was first written: its kind and clock.
    pub const Reissued = struct {
        kind: op_.Kind,
        hlc: u64,
        key: []const u8,
        field: []const u8,
        value: []const u8,

        /// Its key's, field's, and value's bytes, as a batch's limit counts.
        pub fn text(o: Reissued) usize {
            return o.key.len + o.field.len + o.value.len;
        }
    };

    /// Writes `ops` (1 to 1,024, none a key its library holds, their text
    /// within `max_batch_bytes`) as one batch of `stream`, each at its own
    /// clock and kind, as a migration re-issues what a device wrote; after
    /// the stream's certificate, as any write.
    pub fn reissue(replica: *Replica, wall_ms: u64, stream: Stream, ops: []const Reissued) !void {
        if (ops.len == 0 or ops.len > merkle.max_leaves) return error.BadBatchSize;
        var text: usize = 0;
        for (ops) |o| {
            if (replica.librarys(o.key) != null) return error.LibraryKey;
            if (o.key.len > std.math.maxInt(u16) or o.field.len > std.math.maxInt(u16) or o.value.len > max_value_len) return error.TooLong;
            text += o.text();
        }
        if (text > max_batch_bytes) return error.TooLong;
        try replica.checkNotRemoved();
        try replica.flush();
        try replica.checkCertificate(wall_ms);
        if (stream == .private) try replica.checkPrivateCertificate(wall_ms);
        try replica.begin();
        errdefer replica.rollback();
        const pair = if (stream == .private) replica.private_pair else replica.key_pair;
        const id = if (stream == .private) replica.private_own else replica.own;
        const seq = if (stream == .private) &replica.private_seq else &replica.seq;
        var leaves: std.ArrayList(Hash) = .empty;
        defer leaves.deinit(replica.gpa);
        const first = seq.* + 1;
        for (ops) |o| {
            seq.* += 1;
            replica.hlc.observe(o.hlc);
            const op: Op = .{ .library = replica.library, .device = pair.public_key.toBytes(), .seq = seq.*, .hlc = o.hlc, .kind = o.kind, .key = o.key, .field = o.field, .value = o.value };
            try op.encode(replica.gpa, &replica.body);
            try leaves.append(replica.gpa, merkle.leaf(replica.body.items));
            _ = try replica.merge(op, id);
        }
        const root = merkle.root(leaves.items);
        try replica.storeBatch(id, first, leaves.items, root, try signBatch(replica, pair, first, leaves.items.len, root));
        try replica.advance(id, seq.*);
        try replica.commit();
    }

    /// Adds `person` to the library's members.
    pub fn addMember(replica: *Replica, wall_ms: u64, person: Device) !void {
        if (replica.membership) |l| return l.addMember(wall_ms, person);
        try replica.setMember(wall_ms, keys.members, &std.fmt.bytesToHex(person, .lower), true);
    }

    pub fn isMemberPerson(replica: *Replica, person: Device) !bool {
        if (replica.membership) |l| return l.isMemberPerson(person);
        return try replica.isMember(keys.members, &std.fmt.bytesToHex(person, .lower));
    }

    /// Whether `person` was a member and was removed (a removal standing,
    /// for good): their devices are told so, as a removed device is, though
    /// this one may never have known them.
    pub fn wasRemovedPerson(replica: *Replica, person: Device) !bool {
        if (replica.membership) |l| return l.wasRemovedPerson(person);
        const length = try replica.causalLength(keys.members, &std.fmt.bytesToHex(person, .lower));
        return length > 0 and length % 2 == 0;
    }

    /// What a device's batches may hold: everything (its person is a
    /// member), nothing yet (no certificate naming a member), or, for a
    /// removed device (or a removed member's), writes through its cutoff.
    const Admission = union(enum) { all, none, through: u64 };

    pub fn admission(replica: *Replica, device_id: Device, ops: []const Op) !Admission {
        if (std.mem.eql(u8, &device_id, &replica.device())) return .all;
        if (std.mem.eql(u8, &device_id, &replica.private_pair.public_key.toBytes())) return .all;
        const c = try replica.certified(device_id, ops) orelse return .none;
        if (try replica.revoked(device_id)) |seq| return .{ .through = seq };
        // Removed from the library, before this collection's cutoff is
        // written: nothing past what it holds.
        if (replica.membership) |l| if (try l.revoked(device_id) != null)
            return .{ .through = try replica.seen(try replica.deviceId(device_id)) };
        if (try replica.isMemberPerson(c.person)) return .all;
        return .none;
    }

    pub const Certified = struct { person: Device, private: bool };

    /// The person whose valid certificate, from `ops` or already held, names
    /// `device_id`, and whether it names a private stream.
    pub fn certified(replica: *Replica, device_id: Device, ops: []const Op) !?Certified {
        // A collection's certificates are its library's, none carried here.
        if (replica.membership) |l| return l.certified(device_id, &.{});
        var key_buf: keys.CertKey = undefined;
        const key = certKey(&key_buf, device_id);
        for ([_]bool{ false, true }) |private| {
            const field = if (private) "private" else "user";
            var cert: ?[96]u8 = null;
            for (ops) |op| if (std.mem.eql(u8, op.key, key) and std.mem.eql(u8, op.field, field) and op.value.len == 96) {
                cert = op.value[0..96].*;
            };
            if (cert == null) if (try replica.winner(key, field)) |s| {
                defer s.reset();
                if (s.blob(3).len == 96) cert = s.blob(3)[0..96].*;
            };
            const c = cert orelse continue;
            if (verifyCertificate(replica.strings, replica.library, device_id, private, c)) |person| return .{ .person = person, .private = private };
        }
        return null;
    }

    pub fn certifiedPerson(replica: *Replica, device_id: Device, ops: []const Op) !?Device {
        const c = try replica.certified(device_id, ops) orelse return null;
        return if (c.private) null else c.person;
    }

    /// Refuses private data written by anyone but its person's private stream,
    /// and anything else a private stream writes.
    fn checkPrivate(replica: *Replica, device_id: Device, ops: []const Op, refused: *std.StaticBitSet(merkle.max_leaves)) !void {
        // This device's own private stream is its person's, certificate or
        // not: a replica rebuilt from devices (e.g., after tvOS purged it) may
        // get the stream's batches before the public one carrying its
        // certificate.
        const own = std.mem.eql(u8, &device_id, &replica.private_pair.public_key.toBytes());
        const c: ?Certified = if (own) .{ .person = replica.personId(), .private = true } else try replica.certified(device_id, ops);
        for (ops, 0..) |op, i| {
            const is_private = std.mem.startsWith(u8, op.key, keys.private);
            if (c != null and c.?.private) {
                const hex = std.fmt.bytesToHex(c.?.person, .lower);
                if (!keys.isPrivateOf(op.key, &hex)) refused.set(i);
            } else if (is_private) refused.set(i);
        }
    }

    /// Refuses what no device may write: an operation of the wrong kind
    /// for its key (`members` causal lengths, 1 or a removal's even one;
    /// everything else last-writer-wins), one dated more than a day past
    /// `now_ms`, and a certificate (`certificates/<key>`) but a device's own (`user`)
    /// or, for a private stream, one naming the writer's person when none
    /// held names another (`private`), so no one can claim another's
    /// stream and be sent its private data.
    fn checkOps(replica: *Replica, device_id: Device, ops: []const Op, refused: *std.StaticBitSet(merkle.max_leaves)) !void {
        const horizon: ?u64 = if (replica.now_ms) |now| (now +| std.time.ms_per_day) << 16 else null;
        for (ops, 0..) |op, i| {
            // A library holds its membership alone; a collection, all but
            // that (its own cutoffs, `revoked`, aside).
            const library_key = isLibraryKey(op.key);
            switch (replica.role) {
                .whole => {},
                .library => if (!library_key) {
                    refused.set(i);
                    continue;
                },
                .collection => if (library_key and !std.mem.eql(u8, op.key, keys.revoked)) {
                    refused.set(i);
                    continue;
                },
            }
            const counted = std.mem.eql(u8, op.key, keys.members);
            const ok = if (counted)
                op.kind == .causal_length and op.value.len == 4 and validLength(op_.causalLength(op.value))
            else
                op.kind == .lww;
            if (!ok or horizon != null and op.hlc > horizon.?) {
                refused.set(i);
            } else if (std.mem.startsWith(u8, op.key, keys.certificates) and !try replica.certificateAllowed(device_id, op, ops)) {
                refused.set(i);
            } else if (std.mem.eql(u8, op.key, keys.revoked) and !removalAllowed(op)) {
                refused.set(i);
            } else if (std.mem.startsWith(u8, op.key, keys.lists) and !listFieldValid(op)) {
                refused.set(i);
            } else if (owned_.find(replica.strings.owned, op.key)) |rule| {
                if (!try replica.ownedAllowed(rule, device_id, op, ops)) refused.set(i);
            }
        }
    }

    /// A cutoff (`revoked`) is 8 bytes, a sequence number a stream can
    /// reach (past it, no device could store it).
    fn removalAllowed(op: Op) bool {
        return op.value.len == 8 and std.mem.readInt(u64, op.value[0..8], .little) <= max_seq and parseHex(op.field) != null;
    }

    /// Whether `writer` may write `op` under its key's rule (owned.zig).
    fn ownedAllowed(replica: *Replica, rule: owned_.Owned, writer: Device, op: Op, ops: []const Op) !bool {
        switch (rule.owner) {
            .person => {
                const owner = owned_.ownerOf(rule, op.key) orelse return false;
                const author = try replica.certifiedPerson(writer, ops) orelse return false;
                return std.mem.eql(u8, &author, &owner);
            },
            .device => {
                const owner = owned_.ownerOf(rule, op.key) orelse return false;
                return std.mem.eql(u8, &writer, &owner);
            },
            .claimed => |c| {
                // Only `<prefix><hash>` keys are claimed; others under the
                // prefix are anyone's.
                if (op.key.len != rule.prefix.len + 16) return true;
                if (!owned_.ownsField(c, op.field)) return true;
                const claim = std.mem.eql(u8, op.field, c.claim);
                if (claim and op.value.len == 0) return true;
                if (claim and !owned_.names(rule, op.key, op.value)) return false;
                // Whose the key is: a standing claim's writer, or this batch's.
                if (try replica.winner(op.key, c.claim)) |s| {
                    defer s.reset();
                    if (s.blob(3).len > 0) return std.mem.eql(u8, &try replica.keyOf(s.int(2)), &writer);
                }
                if (claim) return true;
                for (ops) |o| if (std.mem.eql(u8, o.key, op.key) and std.mem.eql(u8, o.field, c.claim) and o.value.len > 0) return true;
                return false;
            },
        }
    }

    /// A shared list's field (`lists/<owner>/<id>`) is one a list has, a
    /// member's for a collaborative one (`lists/<member>/c/<owner>/<id>`) an
    /// entry; the first person's devices alone write each (`owned.core`).
    fn listFieldValid(op: Op) bool {
        if (lists.parsePublic(op.key) != null) return lists.validPublicField(op.field, op.value);
        if (lists.parseContribution(op.key) != null) return lists.validContributionField(op.field, op.value);
        return false;
    }

    fn validLength(length: u32) bool {
        return length == 1 or length > 0 and length % 2 == 0;
    }

    fn certificateAllowed(replica: *Replica, writer: Device, op: Op, ops: []const Op) !bool {
        const subject = (if (op.key.len == @sizeOf(keys.CertKey)) parseHex(op.key[keys.certificates.len..]) else null) orelse return false;
        if (std.mem.eql(u8, op.field, "user")) return std.mem.eql(u8, &subject, &writer);
        if (!std.mem.eql(u8, op.field, "private") or op.value.len != 96) return false;
        const person = verifyCertificate(replica.strings, replica.library, subject, true, op.value[0..96].*) orelse return false;
        const author = try replica.certifiedPerson(writer, ops) orelse return false;
        if (!std.mem.eql(u8, &person, &author)) return false;
        const s = try replica.winner(op.key, "private") orelse return true;
        defer s.reset();
        if (s.blob(3).len == 96) if (verifyCertificate(replica.strings, replica.library, subject, true, s.blob(3)[0..96].*)) |held|
            return std.mem.eql(u8, &held, &person);
        return true;
    }

    /// The last number of stream `id`'s batches held, 0 for none.
    fn storedThrough(replica: *Replica, id: i64) !u64 {
        const s = try replica.db.prepare("SELECT coalesce(max(first + count - 1), 0) FROM batches WHERE device = ?1");
        defer s.finalize();
        try s.bind(.{id});
        return if (try s.step()) @intCast(s.int(0)) else 0;
    }

    /// Whether the stream `id` holds a batch over any of `first`'s `count`
    /// numbers but this one (the same range and root). As batches held
    /// don't overlap, only the nearest at or before `first` can reach it,
    /// so it's two lookups, not a scan of every batch before.
    fn overlaps(replica: *Replica, id: i64, first: u64, count: usize, root: Hash) !bool {
        const s = try replica.db.prepare(
            \\SELECT 1 FROM (SELECT first, count, root FROM batches WHERE device = ?1 AND first <= ?2 ORDER BY first DESC LIMIT 1)
            \\  WHERE first + count > ?2 AND NOT (first = ?2 AND count = ?3 AND root = ?4)
            \\UNION ALL
            \\SELECT 1 FROM (SELECT 1 FROM batches WHERE device = ?1 AND first > ?2 AND first < ?2 + ?3 LIMIT 1)
        );
        defer s.finalize();
        try s.bind(.{ id, first, count, sqlite.asBlob(&root) });
        return try s.step();
    }

    /// Devices certified for `person`, by the certificates held.
    pub fn devicesOf(replica: *Replica, arena: std.mem.Allocator, person: Device) ![]Device {
        if (replica.membership) |l| return l.devicesOf(arena, person);
        var out: std.ArrayList(Device) = .empty;
        const s = try replica.db.prepare("SELECT key, value FROM winners WHERE key >= '" ++ keys.certificates ++ "' AND key < '" ++ keys.past(keys.certificates) ++ "' AND field = 'user'");
        defer s.finalize();
        while (try s.step()) {
            const value = s.blob(1);
            if (value.len != 96 or !std.mem.eql(u8, value[0..32], &person)) continue;
            try out.append(arena, parseHex(s.blob(0)[keys.certificates.len..]) orelse continue);
        }
        return out.items;
    }

    /// Every device a certificate held names, of any person's, unverified:
    /// for ordering, never admitting.
    pub fn certifiedDevices(replica: *Replica, arena: std.mem.Allocator) ![]Device {
        if (replica.membership) |l| return l.certifiedDevices(arena);
        var out: std.ArrayList(Device) = .empty;
        const s = try replica.db.prepare("SELECT key FROM winners WHERE key >= '" ++ keys.certificates ++ "' AND key < '" ++ keys.past(keys.certificates) ++ "' AND field = 'user' AND length(value) = 96");
        defer s.finalize();
        while (try s.step()) try out.append(arena, parseHex(s.blob(0)[keys.certificates.len..]) orelse continue);
        return out.items;
    }

    /// Removes one device (of this person's, or any member's) without its
    /// person: its streams, its own and its private one, are cut off where
    /// this replica has seen them, so writes through there stand and later
    /// ones are refused, and it's served no more. It still holds its person's
    /// secret, so it isn't kept out of the person's other devices' data that
    /// it already has, and could pair afresh as another device.
    pub fn revokeDevice(replica: *Replica, wall_ms: u64, device_id: Device) !void {
        if (std.mem.eql(u8, &device_id, &replica.device())) return error.ThisDevice;
        // In the library's numbering, then this collection's.
        if (replica.membership) |l| try l.revokeStreams(wall_ms, device_id);
        try replica.revokeStreams(wall_ms, device_id);
    }

    /// Removes this device from the library, as it leaves: cutting off its
    /// own streams just past these writes, in one transaction, so other
    /// devices take the removal and refuse anything after. Once removed, it does
    /// nothing, so leaving can be tried again until a sync reaches another
    /// device. (`revokeDevice` refuses this device: cut off where it is, its
    /// own removal would be past the cut.)
    pub fn removeSelf(replica: *Replica, wall_ms: u64) anyerror!void {
        if (replica.membership) |l| try l.removeSelf(wall_ms);
        // Shared with the suite's other apps, as `writeOp`.
        if (replica.common_dir) |root| if (!replica.in_common and !replica.batching) return replica.inCommon(root, wall_ms, removeSelf, .{ replica, wall_ms });
        if (try replica.revoked(replica.device()) != null) return;
        try replica.begin();
        errdefer replica.rollback();
        // A certificate this writes first would be numbered before the cut.
        try replica.checkCertificate(wall_ms);
        var arena_state = std.heap.ArenaAllocator.init(replica.gpa);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        // Its private streams, where they are.
        const private = try replica.privateStreams(arena, replica.device());
        const cuts = try arena.alloc(u64, private.len);
        for (private, cuts) |p, *s| s.* = try replica.seen(try replica.deviceId(p));
        var seq: [8]u8 = undefined;
        for (private, cuts) |p, s| {
            std.mem.writeInt(u64, &seq, s, .little);
            try replica.write(wall_ms, keys.revoked, &std.fmt.bytesToHex(p, .lower), &seq);
        }
        // Its own stream's cut comes last, taking in this write itself.
        std.mem.writeInt(u64, &seq, replica.seq + 1, .little);
        try replica.write(wall_ms, keys.revoked, &std.fmt.bytesToHex(replica.device(), .lower), &seq);
        try replica.commit();
    }

    /// Cuts off a device's streams, its own and its private one, where this
    /// replica has seen them (`revoked`, a field per stream); merging it
    /// drops what the stream wrote past there (see `cut`).
    fn revokeStreams(replica: *Replica, wall_ms: u64, device_id: Device) !void {
        var arena_state = std.heap.ArenaAllocator.init(replica.gpa);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        var streams: std.ArrayList(Device) = .empty;
        try streams.append(arena, device_id);
        try streams.appendSlice(arena, try replica.privateStreams(arena, device_id));
        for (streams.items) |stream| {
            var seq: [8]u8 = undefined;
            std.mem.writeInt(u64, &seq, try replica.seen(try replica.deviceId(stream)), .little);
            try replica.write(wall_ms, keys.revoked, &std.fmt.bytesToHex(stream, .lower), &seq);
        }
    }

    /// A device's private streams, whose certificates it wrote.
    fn privateStreams(replica: *Replica, arena: std.mem.Allocator, device_id: Device) ![]const Device {
        if (replica.membership) |l| return l.privateStreams(arena, device_id);
        var out: std.ArrayList(Device) = .empty;
        // By the keys' range (`+device`), not the device index, which for a
        // device that crawled the library is nearly every row.
        const s = try replica.db.prepare("SELECT key FROM winners WHERE key >= '" ++ keys.certificates ++ "' AND key < '" ++ keys.past(keys.certificates) ++ "' AND field = 'private' AND +device = ?1");
        defer s.finalize();
        try s.bind(.{try replica.deviceId(device_id)});
        while (try s.step()) try out.append(arena, parseHex(s.blob(0)[keys.certificates.len..]) orelse continue);
        return out.items;
    }

    /// Every stream cut off (removed devices', and their private streams'),
    /// by its ID in hex.
    pub fn revokedStreams(replica: *Replica, arena: std.mem.Allocator) ![]const []const u8 {
        const s = try replica.db.prepare("SELECT field FROM winners WHERE key = 'revoked' AND length(value) = 8");
        defer s.finalize();
        var out: std.ArrayList([]const u8) = .empty;
        while (try s.step()) try out.append(arena, try arena.dupe(u8, s.blob(0)));
        return out.items;
    }

    /// Where a stream of a removed device was cut off, if it was.
    pub fn revoked(replica: *Replica, stream: Device) !?u64 {
        const s = try replica.winner(keys.revoked, &std.fmt.bytesToHex(stream, .lower)) orelse return null;
        defer s.reset();
        const value = s.blob(3);
        if (value.len != 8) return null;
        return std.mem.readInt(u64, value[0..8], .little);
    }

    /// Removes `person` from the library, and cuts off each of their devices
    /// as `revokeDevice` does: their writes up to what this replica has
    /// seen stand; later ones are refused. A device the remover didn't
    /// know isn't admitted, its person no longer a member.
    pub fn removeMember(replica: *Replica, wall_ms: u64, person: Device) !void {
        var arena_state = std.heap.ArenaAllocator.init(replica.gpa);
        defer arena_state.deinit();
        try replica.m().setMember(wall_ms, keys.members, &std.fmt.bytesToHex(person, .lower), false);
        for (try replica.devicesOf(arena_state.allocator(), person)) |dev| {
            if (std.mem.eql(u8, &dev, &replica.device())) continue;
            if (replica.membership) |l| try l.revokeStreams(wall_ms, dev);
            try replica.revokeStreams(wall_ms, dev);
        }
    }

    /// The replica that holds the membership: a collection's library, else
    /// this one.
    fn m(replica: *Replica) *Replica {
        return replica.membership orelse replica;
    }

    /// Writes this collection's cutoff for each stream its library has cut
    /// off that it hasn't, where it holds the stream, as a device learns of
    /// a removal; refusing the stream's later batches from then on.
    pub fn applyRevocations(replica: *Replica, wall_ms: u64) !void {
        const l = replica.membership orelse return;
        // Removed here, it writes nothing more (`checkNotRemoved`).
        if (try replica.revoked(replica.device()) != null) return;
        var arena_state = std.heap.ArenaAllocator.init(replica.gpa);
        defer arena_state.deinit();
        const own = std.fmt.bytesToHex(replica.device(), .lower);
        for (try l.revokedStreams(arena_state.allocator())) |hex| {
            // Its own cut last, as nothing is written after it.
            if (std.mem.eql(u8, hex, &own)) continue;
            try replica.applyRevocation(wall_ms, hex);
        }
        if (try l.revoked(replica.device()) != null) try replica.applyRevocation(wall_ms, &own);
    }

    fn applyRevocation(replica: *Replica, wall_ms: u64, hex: []const u8) !void {
        const stream = parseHex(hex) orelse return;
        if (try replica.revoked(stream) != null) return;
        var seq: [8]u8 = undefined;
        std.mem.writeInt(u64, &seq, try replica.seen(try replica.deviceId(stream)), .little);
        try replica.write(wall_ms, keys.revoked, hex, &seq);
    }

    /// Applies a stream's cutoff (a `revoked` field, `stream_hex`, and its
    /// last sequence number that stands): drops the winners the stream
    /// wrote past it; if any, the next pull refills (see `refilling`).
    fn cut(replica: *Replica, stream_hex: []const u8, value: []const u8) !void {
        if (value.len != 8) return;
        const stream = parseHex(stream_hex) orelse return;
        // As another connection may have learned of it.
        const id = try replica.deviceId(stream);
        // A cutoff past any sequence number (which only its own writer
        // holds, as others refuse it) cuts nothing off.
        const through = std.math.cast(i64, std.mem.readInt(u64, value[0..8], .little)) orelse return;
        const s = try replica.db.prepare("DELETE FROM winners WHERE device = ?1 AND seq > ?2 AND key NOT LIKE '" ++ keys.certificates ++ "%'");
        defer s.finalize();
        try s.bind(.{ id, through });
        _ = try s.step();
        if (replica.db.changes() == 0) return;
        try replica.setLocal("refill", "1");
        replica.refilling = true;
    }

    /// The vector a pull sends: this replica's, or none while refilling,
    /// so the other device sends every winner it holds.
    pub fn requestVector(replica: *Replica, arena: std.mem.Allocator) !VersionVector {
        return if (replica.refilling) &.{} else replica.versionVector(arena);
    }

    /// Ends refilling, once a pull that asked for everything has taken it.
    pub fn refilled(replica: *Replica) !void {
        if (!replica.refilling) return;
        try replica.removeLocal("refill");
        replica.refilling = false;
    }

    pub fn close(replica: *Replica) void {
        if (replica.owns_membership) if (replica.membership) |l| {
            l.close();
            replica.gpa.destroy(l);
        };
        for ([_]sqlite.Stmt{
            replica.select_winner,  replica.upsert_winner, replica.select_version,
            replica.upsert_version, replica.insert_device, replica.insert_batch,
        }) |s| s.finalize();
        replica.db.close();
        replica.keys.deinit(replica.gpa);
        replica.ids.deinit(replica.gpa);
        replica.body.deinit(replica.gpa);
        replica.pending.deinit(replica.gpa);
    }

    pub fn device(replica: *const Replica) Device {
        return replica.key_pair.public_key.toBytes();
    }

    fn intern(replica: *Replica, id: i64, key: Device) !void {
        std.debug.assert(id == replica.keys.items.len + 1);
        try replica.keys.append(replica.gpa, key);
        try replica.ids.put(replica.gpa, key, id);
    }

    pub fn deviceId(replica: *Replica, key: Device) !i64 {
        if (replica.ids.get(key)) |id| return id;
        // Another connection (a server's, taking a push) may have added it.
        try replica.internAdded();
        if (replica.ids.get(key)) |id| return id;
        const id = blk: {
            const s = replica.insert_device;
            defer s.reset();
            try s.bind(.{sqlite.asBlob(&key)});
            if (!try s.step()) return error.Sqlite;
            break :blk s.int(0);
        };
        // Devices another connection added meanwhile come first.
        if (id != replica.keys.items.len + 1) try replica.internAdded();
        if (replica.ids.get(key) == null) try replica.intern(id, key);
        return id;
    }

    /// The key of device `id`, learning of devices other connections added
    /// if it's one this connection hasn't seen.
    pub fn keyOf(replica: *Replica, id: i64) !Device {
        if (id < 1) return error.Sqlite;
        if (id > replica.keys.items.len) try replica.internAdded();
        if (id > replica.keys.items.len) return error.Sqlite;
        return replica.keys.items[@intCast(id - 1)];
    }

    /// Learns the devices other connections added since this one last did.
    fn internAdded(replica: *Replica) !void {
        const s = try replica.db.prepare("SELECT id, key FROM devices WHERE id > ?1 ORDER BY id");
        defer s.finalize();
        try s.bind(.{replica.keys.items.len});
        while (try s.step()) try replica.intern(s.int(0), s.blob(1)[0..32].*);
    }

    /// Catches up with what another connection to the same database wrote:
    /// devices it learned of, and this device's sequence numbers. Only one
    /// connection may write as this device at a time.
    pub fn refresh(replica: *Replica) !void {
        try replica.internAdded();
        // Past any batch of its own it holds, as another app on this device,
        // writing as it, may have numbered some it took in.
        replica.seq = @max(try replica.seen(replica.own), try replica.storedThrough(replica.own));
        replica.private_seq = @max(try replica.seen(replica.private_own), try replica.storedThrough(replica.private_own));
        try replica.observeOwn();
    }

    /// Folds in the clocks of this device's latest writes (another
    /// connection's, or before a restart), so a write now orders after them
    /// even in the same millisecond, or after the wall clock stepped back,
    /// and never loses to one of its own.
    fn observeOwn(replica: *Replica) !void {
        const s = try replica.db.prepare("SELECT hlc FROM winners WHERE device = ?1 ORDER BY seq DESC LIMIT 1");
        defer s.finalize();
        for ([_]i64{ replica.own, replica.private_own }) |id| {
            defer s.reset();
            try s.bind(.{id});
            if (try s.step()) replica.hlc.observe(@bitCast(s.int(0)));
        }
    }

    /// This device's own `key`, which doesn't replicate, if set.
    pub fn local(replica: *Replica, arena: std.mem.Allocator, key: []const u8) !?[]u8 {
        const s = try replica.db.prepare("SELECT value FROM local WHERE key = ?1");
        defer s.finalize();
        try s.bind(.{key});
        return if (try s.step()) try arena.dupe(u8, s.blob(0)) else null;
    }

    pub fn setLocal(replica: *Replica, key: []const u8, value: []const u8) !void {
        if (replica.read_only) return error.ReadOnly;
        const s = try replica.db.prepare("INSERT OR REPLACE INTO local VALUES (?1, ?2)");
        defer s.finalize();
        try s.bind(.{ key, sqlite.asBlob(value) });
        _ = try s.step();
    }

    pub fn removeLocal(replica: *Replica, key: []const u8) !void {
        if (replica.read_only) return error.ReadOnly;
        const s = try replica.db.prepare("DELETE FROM local WHERE key = ?1");
        defer s.finalize();
        try s.bind(.{key});
        _ = try s.step();
    }

    /// This device's own keys starting with `prefix`, in order.
    pub fn localKeys(replica: *Replica, arena: std.mem.Allocator, prefix: []const u8) ![]const []const u8 {
        var out: std.ArrayList([]const u8) = .empty;
        const s = try replica.db.prepare("SELECT key FROM local WHERE substr(key, 1, length(?1)) = ?1 ORDER BY key");
        defer s.finalize();
        try s.bind(.{prefix});
        while (try s.step()) try out.append(arena, try arena.dupe(u8, s.blob(0)));
        return out.items;
    }

    /// Starts a transaction; local writes until `commit` share one signature.
    /// It takes the write lock at once (waiting for another connection's,
    /// as a server applying a push may hold it), since a deferred one that
    /// read first would fail to write once another had committed.
    pub fn begin(replica: *Replica) !void {
        if (replica.read_only) return error.ReadOnly;
        try replica.db.exec("BEGIN IMMEDIATE");
        errdefer replica.db.exec("ROLLBACK") catch {};
        // Its streams as they stand, holding the write lock: another
        // connection (another thread's, another app's) may have written as
        // this device since.
        try replica.refresh();
        replica.batching = true;
        replica.begun_seq = replica.seq;
        replica.begun_private_seq = replica.private_seq;
    }

    /// Abandons the transaction `begin` started, and with it the writes it
    /// numbered, so the streams' numbering matches what's stored.
    pub fn rollback(replica: *Replica) void {
        replica.db.exec("ROLLBACK") catch {};
        replica.batching = false;
        replica.pending.clearRetainingCapacity();
        replica.pending_text = 0;
        replica.seq = replica.begun_seq;
        replica.private_seq = replica.begun_private_seq;
        // What the transaction learned that went with it: devices it
        // interned (whose ids the table will hand out again), and whether
        // the certificates were checked (their writes may have been undone).
        const known = replica.db.scalar("SELECT coalesce(max(id), 0) FROM devices") catch 0;
        while (replica.keys.items.len > known) _ = replica.ids.remove(replica.keys.pop().?);
        replica.checked_certificate = false;
        replica.checked_private_certificate = false;
    }

    pub fn commit(replica: *Replica) !void {
        try replica.flush();
        replica.batching = false;
        try replica.db.exec("COMMIT");
    }

    pub fn write(replica: *Replica, wall_ms: u64, key: []const u8, field: []const u8, value: []const u8) !void {
        try replica.writeOp(.lww, wall_ms, key, field, value);
    }

    /// Adds or removes `element` of the set at `key` (`members`, the only
    /// set). Removal is for good: an element removed can't be added again
    /// (a person removed comes back as someone new).
    pub fn setMember(replica: *Replica, wall_ms: u64, key: []const u8, element: []const u8, present: bool) anyerror!void {
        // Its length as it stands, with the suite's other apps' writes.
        if (replica.common_dir) |root| if (!replica.in_common and !replica.batching) return replica.inCommon(root, wall_ms, setMember, .{ replica, wall_ms, key, element, present });
        const length = try replica.causalLength(key, element);
        if ((length % 2 == 1) == present) return;
        if (present and length > 0) return error.RemovedForGood;
        var value: [4]u8 = undefined;
        std.mem.writeInt(u32, &value, length + 1, .little);
        try replica.writeOp(.causal_length, wall_ms, key, element, &value);
    }

    /// The library's members: its creator, unless removed, then the people
    /// added and not removed.
    pub fn members(replica: *Replica, arena: std.mem.Allocator) ![]Device {
        if (replica.membership) |l| return l.members(arena);
        var out: std.ArrayList(Device) = .empty;
        if (try replica.isMemberPerson(replica.genesis)) try out.append(arena, replica.genesis);
        const s = try replica.db.prepare("SELECT field, value FROM winners WHERE key = 'members' ORDER BY field");
        defer s.finalize();
        while (try s.step()) {
            if (op_.causalLength(s.blob(1)) % 2 == 0) continue;
            const person = parseHex(s.blob(0)) orelse continue;
            if (!std.mem.eql(u8, &person, &replica.genesis)) try out.append(arena, person);
        }
        return out.items;
    }

    pub fn isMember(replica: *Replica, key: []const u8, element: []const u8) !bool {
        return try replica.causalLength(key, element) % 2 == 1;
    }

    fn causalLength(replica: *Replica, key: []const u8, element: []const u8) !u32 {
        if (try replica.winner(key, element)) |s| {
            defer s.reset();
            return op_.causalLength(s.blob(3));
        }
        // The creator was a member from the start.
        return if (std.mem.eql(u8, key, keys.members) and std.mem.eql(u8, element, &std.fmt.bytesToHex(replica.genesis, .lower))) 1 else 0;
    }

    /// Calls `f` (which reads what it writes over, and writes), holding the
    /// common directory's lock, the others' membership taken in first, this
    /// one's dropped after (see common_dir.zig).
    fn inCommon(replica: *Replica, root: []const u8, wall_ms: u64, comptime f: anytype, args: anytype) anyerror!void {
        const common_dir_ = @import("../library/common_dir.zig");
        var arena_state = std.heap.ArenaAllocator.init(replica.gpa);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        const dir = try common_dir_.directory(arena, root, replica.library);
        const held = try common_dir_.lock(replica.io, arena, dir);
        defer held.close(replica.io);
        replica.in_common = true;
        defer replica.in_common = false;
        _ = try common_dir_.take(replica.io, arena, replica, dir, wall_ms);
        try @call(.auto, f, args);
        _ = try common_dir_.drop(replica.io, arena, replica, dir, wall_ms);
    }

    /// The library replica that holds `key`, if this is a collection and
    /// `key` the library's (all of membership but its own cutoffs).
    fn librarys(replica: *Replica, key: []const u8) ?*Replica {
        const l = replica.membership orelse return null;
        return if (isLibraryKey(key) and !std.mem.eql(u8, key, keys.revoked)) l else null;
    }

    pub fn writeOp(replica: *Replica, kind: op_.Kind, wall_ms: u64, key: []const u8, field: []const u8, value: []const u8) !void {
        // A collection's writes of its library's keys are its library's.
        if (replica.librarys(key)) |l| return l.writeOp(kind, wall_ms, key, field, value);
        // Shared with the suite's other apps: written holding the lock.
        if (replica.common_dir) |root| if (!replica.in_common and !replica.batching) return replica.inCommon(root, wall_ms, writeOp, .{ replica, kind, wall_ms, key, field, value });
        // What its encoding can carry, and other devices take: else the
        // write, signed into the stream, would stop them taking any more.
        if (key.len > std.math.maxInt(u16) or field.len > std.math.maxInt(u16) or value.len > max_value_len) return error.TooLong;
        try replica.checkNotRemoved();
        var own_key: keys.CertKey = undefined;
        if (!std.mem.eql(u8, key, certKey(&own_key, replica.device()))) try replica.checkCertificate(wall_ms);
        if (!replica.batching) {
            // A write of its own is stored, numbered, and signed together
            // or not at all, so a failure between can't leave a number
            // with no batch to prove it.
            try replica.begin();
            errdefer replica.rollback();
            try replica.writeOp(kind, wall_ms, key, field, value);
            return replica.commit();
        }
        // Signed as a batch of its own past what other devices take.
        const text = key.len + field.len + value.len;
        if (replica.pending_text + text > max_batch_bytes) try replica.flush();
        replica.seq += 1;
        const op = try replica.encodeOwn(replica.device(), replica.seq, wall_ms, kind, key, field, value);
        if (replica.pending.items.len == 0) replica.pending_first = op.seq;
        try replica.pending.append(replica.gpa, merkle.leaf(replica.body.items));
        replica.pending_text += text;
        _ = try replica.merge(op, replica.own);
        try replica.advance(replica.own, op.seq);
        if (!replica.batching or replica.pending.items.len == merkle.max_leaves) try replica.flush();
    }

    /// `error.Removed` once this device's stream is cut off here (it left,
    /// though no device has taken that yet, or another removed it), as
    /// every other device would refuse what it writes past the cut.
    fn checkNotRemoved(replica: *Replica) !void {
        // A cutoff past any sequence number cuts nothing (see `cut`).
        if (try replica.revoked(replica.device())) |through| if (through <= max_seq) return error.Removed;
    }

    /// An operation of this device's on `stream` (its own, or its private
    /// one), numbered `seq` and clocked now, its encoding in `body`.
    fn encodeOwn(replica: *Replica, stream: Device, seq: u64, wall_ms: u64, kind: op_.Kind, key: []const u8, field: []const u8, value: []const u8) !Op {
        const op: Op = .{ .library = replica.library, .device = stream, .seq = seq, .hlc = replica.hlc.tick(wall_ms), .kind = kind, .key = key, .field = field, .value = value };
        try op.encode(replica.gpa, &replica.body);
        return op;
    }

    /// Signs pending local writes as one batch.
    fn flush(replica: *Replica) !void {
        const leaves = replica.pending.items;
        if (leaves.len == 0) return;
        const root = merkle.root(leaves);
        const sig = try signBatch(replica, replica.key_pair, replica.pending_first, leaves.len, root);
        try replica.storeBatch(replica.own, replica.pending_first, leaves, root, sig);
        replica.pending.clearRetainingCapacity();
        replica.pending_text = 0;
    }

    fn storeBatch(replica: *Replica, id: i64, first: u64, leaves: []const Hash, root: Hash, sig: op_.Signature) !void {
        const s = replica.insert_batch;
        defer s.reset();
        try s.bind(.{ id, first, leaves.len, sqlite.asBlob(&root), sqlite.asBlob(&sig), sqlite.asBlob(std.mem.sliceAsBytes(leaves)) });
        _ = try s.step();
    }

    /// A batch's root, once it matches its device's signature. `leaves`
    /// holds the batch's leaves, except where `ops` fall, which are rebuilt
    /// from the operations themselves.
    pub fn checkBatch(replica: *Replica, batch: Batch, leaves: []Hash, ops: []const Op) !Hash {
        for (ops) |op| {
            if (!std.mem.eql(u8, &op.library, &replica.library)) return error.WrongLibrary;
            if (!std.mem.eql(u8, &op.device, &batch.device) or op.seq < batch.first or op.seq >= batch.first + leaves.len) return error.NoBatch;
            try op.encode(replica.gpa, &replica.body);
            leaves[op.seq - batch.first] = merkle.leaf(replica.body.items);
        }
        const root = merkle.root(leaves);
        if (replica.verify) try verifyBatch(replica.strings, replica.library, batch.device, batch.first, leaves.len, root, batch.sig);
        return root;
    }

    /// Applies a checked batch (its `root`, as `checkBatch` gave it), or
    /// `error.Unauthorized` if its device isn't admitted (yet).
    pub fn admitBatch(replica: *Replica, batch: Batch, leaves: []const Hash, ops: []const Op, root: Hash, stats: *Stats) !void {
        const admitted = try replica.admission(batch.device, ops);
        if (admitted == .none) return error.Unauthorized;
        var bad: std.StaticBitSet(merkle.max_leaves) = .empty;
        try replica.checkPrivate(batch.device, ops, &bad);
        try replica.checkOps(batch.device, ops, &bad);
        const id = try replica.deviceId(batch.device);
        // A stream numbers each write once: a batch over a range another
        // already holds, but for that one itself, is refused, else a device
        // could be left holding numbers whose batch doesn't hold them.
        if (try replica.overlaps(id, batch.first, leaves.len, root)) {
            stats.refused += ops.len;
            return;
        }
        try replica.storeBatch(id, batch.first, leaves, root, batch.sig);
        const seen_seq = try replica.seen(id);
        for (ops, 0..) |op, i| {
            // Known, unless refilling, when what it held is taken again.
            if (op.seq <= seen_seq and !replica.refilling) {
                stats.count(.known);
                continue;
            }
            if (bad.isSet(i) or admitted == .through and op.seq > admitted.through) {
                stats.refused += 1;
                continue;
            }
            replica.hlc.observe(op.hlc);
            stats.count(try replica.merge(op, id));
        }
    }

    fn merge(replica: *Replica, op: Op, id: i64) !Outcome {
        if (try replica.winner(op.key, op.field)) |s| {
            // Freed at once, for the checks the hooks below make.
            defer s.reset();
            const newer = switch (op.kind) {
                // Last writer wins, by hybrid logical clock, then device ID.
                .lww => blk: {
                    const hlc: u64 = @bitCast(s.int(1));
                    const order = std.mem.order(u8, &op.device, &try replica.keyOf(s.int(2)));
                    // But a removal only stands or tightens: the lower
                    // cutoff wins, so no one can undo another's.
                    if (std.mem.eql(u8, op.key, keys.revoked)) {
                        const held = s.blob(3);
                        if (held.len != 8) break :blk true;
                        break :blk std.mem.readInt(u64, op.value[0..8], .little) < std.mem.readInt(u64, held[0..8], .little);
                    }
                    break :blk op.hlc > hlc or (op.hlc == hlc and order == .gt);
                },
                // A removal (an even causal length) wins over any addition,
                // so it's for good; else the longer wins.
                .causal_length => outranks(op_.causalLength(op.value), op_.causalLength(s.blob(3))),
            };
            if (!newer) return .lost;
        }
        const u = replica.upsert_winner;
        defer u.reset();
        try u.bind(.{ op.key, op.field, @backingInt(op.kind), @as(i64, @bitCast(op.hlc)), id, op.seq, sqlite.asBlob(op.value) });
        _ = try u.step();
        if (std.mem.eql(u8, op.key, keys.revoked)) try replica.cut(op.field, op.value);
        return .won;
    }

    fn outranks(length: u32, held: u32) bool {
        const removed = length > 0 and length % 2 == 0;
        const held_removed = held > 0 and held % 2 == 0;
        return if (removed != held_removed) removed else length > held;
    }

    /// The highest sequence number of device `id` that this replica covers.
    fn seen(replica: *Replica, id: i64) !u64 {
        const s = replica.select_version;
        defer s.reset();
        try s.bind(.{id});
        return if (try s.step()) @intCast(s.int(0)) else 0;
    }

    pub fn advance(replica: *Replica, id: i64, seq: u64) !void {
        const u = replica.upsert_version;
        defer u.reset();
        try u.bind(.{ id, seq });
        _ = try u.step();
    }

    /// The version vector without other people's private streams than `reader`'s.
    /// A stream without a certificate held might be private, so it's left
    /// out, but for this device's own streams: its public one, and its
    /// private one (taken before its certificate, as a lost replica does),
    /// which is this person's.
    pub fn readableVector(replica: *Replica, arena: std.mem.Allocator, reader: Device) !VersionVector {
        var out: std.ArrayList(Entry) = .empty;
        const own_private = replica.private_pair.public_key.toBytes();
        for (try replica.versionVector(arena)) |entry| {
            const person = if (std.mem.eql(u8, &entry.device, &own_private))
                replica.personId()
            else if (std.mem.eql(u8, &entry.device, &replica.device()))
                reader // this device's own public stream, whatever its certificate
            else if (try replica.certified(entry.device, &.{})) |c| (if (c.private) c.person else reader) else continue;
            if (!std.mem.eql(u8, &person, &reader)) continue;
            try out.append(arena, entry);
        }
        return out.items;
    }

    pub fn versionVector(replica: *Replica, arena: std.mem.Allocator) !VersionVector {
        var entries: std.ArrayList(Entry) = .empty;
        // Most recently learned devices first, which puts a relayed device's
        // batches ahead of the invitation that admits it, as can happen.
        const s = try replica.db.prepare("SELECT device, seq FROM version_vector ORDER BY device DESC");
        defer s.finalize();
        while (try s.step()) {
            try entries.append(arena, .{ .device = try replica.keyOf(s.int(0)), .seq = @intCast(s.int(1)) });
        }
        return entries.items;
    }

    /// Order-independent fingerprint of every field's winning value.
    pub fn digest(replica: *Replica) ![32]u8 {
        var hasher = Blake3.init(.{});
        const s = try replica.db.prepare("SELECT key, field, value FROM winners ORDER BY key, field");
        defer s.finalize();
        while (try s.step()) {
            for (0..3) |i| {
                const column = s.blob(@intCast(i));
                var len: [4]u8 = undefined;
                std.mem.writeInt(u32, &len, @intCast(column.len), .little);
                hasher.update(&len);
                hasher.update(column);
            }
        }
        var out: [32]u8 = undefined;
        hasher.final(&out);
        return out;
    }

    /// Reads the batch of device `id` that holds `seq` into `leaves`.
    pub fn loadBatch(replica: *Replica, id: i64, seq: u64, leaves: *std.ArrayList(Hash)) !Batch {
        const s = try replica.db.prepare(
            \\SELECT first, root, sig, leaves FROM batches
            \\WHERE device = ?1 AND first <= ?2 ORDER BY first DESC LIMIT 1
        );
        defer s.finalize();
        try s.bind(.{ id, seq });
        if (!try s.step()) return error.NoBatch;
        leaves.clearRetainingCapacity();
        try leaves.appendSlice(replica.gpa, std.mem.bytesAsSlice(Hash, s.blob(3)));
        const batch: Batch = .{
            .device = try replica.keyOf(id),
            .first = @intCast(s.int(0)),
            .leaves = leaves.items,
            .root = s.blob(1)[0..32].*,
            .sig = s.blob(2)[0..64].*,
        };
        if (!batch.contains(seq)) return error.NoBatch;
        return batch;
    }
};

/// The person keys of a device's identity when the person's seed derives from the
/// device's (see `Identity.from`).
pub fn personKeyPair(strings: *const Strings, seed: [32]u8) !Ed25519.KeyPair {
    return Ed25519.KeyPair.generateDeterministic(Identity.from(strings, seed).person);
}

/// A library's ID derives from its creator's person ID.
pub fn libraryId(creator: Device) op_.Library {
    var out: [32]u8 = undefined;
    Blake3.hash(&creator, &out, .{});
    return out[0..16].*;
}

pub const certKey = keys.certKey;

pub const CertMessage = strings_.Message(strings_.max_len + 16 + 32);

/// What a person signs for a device's stream (`private`, its private one):
/// the suite's separator, the library, and the stream's key.
pub fn certMessage(strings: *const Strings, library: op_.Library, device_id: Device, private: bool) CertMessage {
    return .of(&.{ if (private) strings.suite.private else strings.suite.device, &library, &device_id });
}

pub fn parseHex(hex: []const u8) ?Device {
    var out: Device = undefined;
    if (hex.len != 64) return null;
    _ = std.fmt.hexToBytes(&out, hex) catch return null;
    return out;
}

/// The person a certificate names, if its signature holds.
pub fn verifyCertificate(strings: *const Strings, library: op_.Library, device_id: Device, private: bool, cert: [96]u8) ?Device {
    const message = certMessage(strings, library, device_id, private);
    var hash: [32]u8 = undefined;
    var h = Blake3.init(.{});
    h.update(message.bytes());
    h.update(&cert);
    h.final(&hash);
    const good = verdicts.get(hash) orelse good: {
        const good = verifies(message.bytes(), cert);
        verdicts.put(hash, good);
        break :good good;
    };
    return if (good) cert[0..32].* else null;
}

fn verifies(message: []const u8, cert: [96]u8) bool {
    const person = Ed25519.PublicKey.fromBytes(cert[0..32].*) catch return false;
    Ed25519.Signature.fromBytes(cert[32..96].*).verify(message, person) catch return false;
    return true;
}

/// Certificates' verdicts, by a hash of what was verified (message and
/// certificate), as one can't change for the same bytes and names and
/// statuses check every device's at each read, an Ed25519 verification
/// each. A slot a hash, the last there kept; passed by, not waited for,
/// while another thread holds it.
const Verdicts = struct {
    const Verdict = struct { hash: [32]u8, good: bool };

    lock: std.atomic.Mutex = .unlocked,
    entries: [256]?Verdict = @splat(null),

    fn get(v: *Verdicts, hash: [32]u8) ?bool {
        if (!v.lock.tryLock()) return null;
        defer v.lock.unlock();
        const e = v.entries[hash[0]] orelse return null;
        return if (std.mem.eql(u8, &e.hash, &hash)) e.good else null;
    }

    fn put(v: *Verdicts, hash: [32]u8, good: bool) void {
        if (!v.lock.tryLock()) return;
        defer v.lock.unlock();
        v.entries[hash[0]] = .{ .hash = hash, .good = good };
    }
};

var verdicts: Verdicts = .{};

/// What a stream's key signs for a batch: its library, the stream, where the
/// batch starts and how many operations it holds, and their root, so a batch
/// can't be presented with another range than it was signed for.
fn batchMessage(strings: *const Strings, library: op_.Library, device: Device, first: u64, count: usize, root: Hash) strings_.Message(strings_.max_len + 16 + 32 + 8 + 4 + 32) {
    var first_bytes: [8]u8 = undefined;
    std.mem.writeInt(u64, &first_bytes, first, .little);
    var count_bytes: [4]u8 = undefined;
    std.mem.writeInt(u32, &count_bytes, @intCast(count), .little);
    return .of(&.{ strings.app.batch, &library, &device, &first_bytes, &count_bytes, &root });
}

fn signBatch(replica: *const Replica, pair: Ed25519.KeyPair, first: u64, count: usize, root: Hash) !op_.Signature {
    return (try pair.sign(batchMessage(replica.strings, replica.library, pair.public_key.toBytes(), first, count, root).bytes(), null)).toBytes();
}

pub fn verifyBatch(strings: *const Strings, library: op_.Library, device: Device, first: u64, count: usize, root: Hash, sig: op_.Signature) !void {
    try Ed25519.Signature.fromBytes(sig).verify(batchMessage(strings, library, device, first, count, root).bytes(), try Ed25519.PublicKey.fromBytes(device));
}

// The sync frames' parts, re-exported for their callers.
const frames = @import("frames.zig");
pub const writeVector = frames.writeVector;
pub const readVector = frames.readVector;
pub const Binding = frames.Binding;
pub const writeSync = frames.writeSync;
pub const Theirs = frames.Theirs;
pub const readSync = frames.readSync;
pub const sync = frames.sync;
