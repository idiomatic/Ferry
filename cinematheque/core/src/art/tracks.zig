//! A video's audio and subtitle tracks, as describing keeps them, from
//! Freight's reading of its MP4's tracks (`hdlr`, `mdhd`, `elng`, `udta`
//! > `name`): each a line, `<language> TAB <name>`, either part perhaps
//! empty. A language is ISO 639-1's two letters where it has them
//! (`mdhd`'s `fra` is `fr`), else its three, or `elng`'s BCP 47 tag
//! (`en-US`) as written; a name is the track's, or else its handler's
//! unless that's a tool's generic one ("SoundHandler", "Core Media
//! Audio"). From sources' files, untrusted: names bounded and free of
//! control characters, tags of letters, digits, and hyphens.

const std = @import("std");
const freight = @import("freight");

/// The most tracks kept of each kind: a file with more is cut there.
pub const max_tracks = 16;

/// The most of a name kept, as Freight reads no longer.
pub const max_name = freight.mp4.max_track_text;

/// The most of a BCP 47 tag kept, as RFC 5646 advises a tag's room.
const max_tag = 35;

pub const Kind = enum {
    audio,
    subtitles,

    /// A track's kind by its handler: sound, or subtitles and captions
    /// (`sbtl` Apple's, `text` QuickTime's, `subt` and `clcp` ISO's and
    /// closed captions').
    pub fn of(handler: [4]u8) ?Kind {
        if (std.mem.eql(u8, &handler, "soun")) return .audio;
        for ([_]*const [4]u8{ "sbtl", "text", "subt", "clcp" }) |h| if (std.mem.eql(u8, &handler, h)) return .subtitles;
        return null;
    }
};

/// A file's tracks of each kind, its lines joined by newlines, in its
/// order; empty for a kind it has none of.
pub fn lines(arena: std.mem.Allocator, tracks: []const freight.mp4.Track) !std.EnumArray(Kind, []const u8) {
    var out: std.EnumArray(Kind, std.ArrayList(u8)) = .initFill(.empty);
    var counts: std.EnumArray(Kind, usize) = .initFill(0);
    for (tracks) |t| {
        const kind = Kind.of(t.handler) orelse continue;
        if (counts.get(kind) == max_tracks) continue;
        counts.getPtr(kind).* += 1;
        const list = out.getPtr(kind);
        if (list.items.len > 0) try list.append(arena, '\n');
        var buf: [3]u8 = undefined;
        try list.appendSlice(arena, language(t, &buf) orelse "");
        try list.append(arena, '\t');
        try list.appendSlice(arena, name(t) orelse "");
    }
    var joined: std.EnumArray(Kind, []const u8) = .initFill("");
    for (std.enums.values(Kind)) |k| joined.set(k, out.get(k).items);
    return joined;
}

/// A track's language: `elng`'s tag if it's one, else `mdhd`'s, two
/// letters where it has them (in `buf`).
fn language(t: freight.mp4.Track, buf: *[3]u8) ?[]const u8 {
    if (t.extended_language) |tag| if (tag.len <= max_tag and isTag(tag)) return tag;
    buf.* = t.language orelse return null;
    const three: []const u8 = buf;
    for (three) |c| if (!std.ascii.isLower(c)) return null;
    const terminology = for (bibliographic) |b| {
        if (std.mem.eql(u8, b[0], three)) break b[1];
    } else three;
    for (languages) |l| if (std.mem.eql(u8, l[1], terminology)) {
        buf[0..2].* = l[0][0..2].*;
        return buf[0..2];
    };
    return three;
}

fn isTag(tag: []const u8) bool {
    if (tag.len == 0 or tag[0] == '-' or tag[tag.len - 1] == '-') return false;
    for (tag) |c| if (!std.ascii.isAlphanumeric(c) and c != '-') return false;
    return true;
}

/// A track's name: its own, else its handler's unless generic; trimmed,
/// and none if it's not UTF-8 or holds a control character.
fn name(t: freight.mp4.Track) ?[]const u8 {
    if (t.name) |n| if (clean(n)) |c| return c;
    const h = clean(t.handler_name orelse return null) orelse return null;
    return if (generic(h)) null else h;
}

fn clean(text: []const u8) ?[]const u8 {
    const s = std.mem.trim(u8, text, " ");
    if (s.len == 0 or s.len > max_name or !std.unicode.utf8ValidateSlice(s)) return null;
    for (s) |c| if (std.ascii.isControl(c) or c == 0x7f) return null;
    return s;
}

/// A tool's name for every track of a kind (ffmpeg's "SoundHandler",
/// GPAC's "GPAC ISO Audio Handler", Apple's "Core Media Audio"), not one's
/// own.
fn generic(h: []const u8) bool {
    return std.ascii.findIgnoreCase(h, "handler") != null or std.ascii.startsWithIgnoreCase(h, "core media");
}

/// ISO 639-1's languages: their two letters and ISO 639-2/T's three, as
/// the Unicode CLDR gives them (by Foundation's `Locale.LanguageCode`).
const languages = [_]struct { []const u8, []const u8 }{
    .{ "aa", "aar" },
    .{ "ab", "abk" },
    .{ "ae", "ave" },
    .{ "af", "afr" },
    .{ "ak", "aka" },
    .{ "am", "amh" },
    .{ "an", "arg" },
    .{ "ar", "ara" },
    .{ "as", "asm" },
    .{ "av", "ava" },
    .{ "ay", "aym" },
    .{ "az", "aze" },
    .{ "ba", "bak" },
    .{ "be", "bel" },
    .{ "bg", "bul" },
    .{ "bi", "bis" },
    .{ "bm", "bam" },
    .{ "bn", "ben" },
    .{ "bo", "bod" },
    .{ "br", "bre" },
    .{ "bs", "bos" },
    .{ "ca", "cat" },
    .{ "ce", "che" },
    .{ "ch", "cha" },
    .{ "co", "cos" },
    .{ "cr", "cre" },
    .{ "cs", "ces" },
    .{ "cu", "chu" },
    .{ "cv", "chv" },
    .{ "cy", "cym" },
    .{ "da", "dan" },
    .{ "de", "deu" },
    .{ "dv", "div" },
    .{ "dz", "dzo" },
    .{ "ee", "ewe" },
    .{ "el", "ell" },
    .{ "en", "eng" },
    .{ "eo", "epo" },
    .{ "es", "spa" },
    .{ "et", "est" },
    .{ "eu", "eus" },
    .{ "fa", "fas" },
    .{ "ff", "ful" },
    .{ "fi", "fin" },
    .{ "fj", "fij" },
    .{ "fo", "fao" },
    .{ "fr", "fra" },
    .{ "fy", "fry" },
    .{ "ga", "gle" },
    .{ "gd", "gla" },
    .{ "gl", "glg" },
    .{ "gn", "grn" },
    .{ "gu", "guj" },
    .{ "gv", "glv" },
    .{ "ha", "hau" },
    .{ "he", "heb" },
    .{ "hi", "hin" },
    .{ "ho", "hmo" },
    .{ "hr", "hrv" },
    .{ "ht", "hat" },
    .{ "hu", "hun" },
    .{ "hy", "hye" },
    .{ "hz", "her" },
    .{ "ia", "ina" },
    .{ "id", "ind" },
    .{ "ie", "ile" },
    .{ "ig", "ibo" },
    .{ "ii", "iii" },
    .{ "ik", "ipk" },
    .{ "io", "ido" },
    .{ "is", "isl" },
    .{ "it", "ita" },
    .{ "iu", "iku" },
    .{ "ja", "jpn" },
    .{ "jv", "jav" },
    .{ "ka", "kat" },
    .{ "kg", "kon" },
    .{ "ki", "kik" },
    .{ "kj", "kua" },
    .{ "kk", "kaz" },
    .{ "kl", "kal" },
    .{ "km", "khm" },
    .{ "kn", "kan" },
    .{ "ko", "kor" },
    .{ "kr", "kau" },
    .{ "ks", "kas" },
    .{ "ku", "kur" },
    .{ "kv", "kom" },
    .{ "kw", "cor" },
    .{ "ky", "kir" },
    .{ "la", "lat" },
    .{ "lb", "ltz" },
    .{ "lg", "lug" },
    .{ "li", "lim" },
    .{ "ln", "lin" },
    .{ "lo", "lao" },
    .{ "lt", "lit" },
    .{ "lu", "lub" },
    .{ "lv", "lav" },
    .{ "mg", "mlg" },
    .{ "mh", "mah" },
    .{ "mi", "mri" },
    .{ "mk", "mkd" },
    .{ "ml", "mal" },
    .{ "mn", "mon" },
    .{ "mr", "mar" },
    .{ "ms", "msa" },
    .{ "mt", "mlt" },
    .{ "my", "mya" },
    .{ "na", "nau" },
    .{ "nb", "nob" },
    .{ "nd", "nde" },
    .{ "ne", "nep" },
    .{ "ng", "ndo" },
    .{ "nl", "nld" },
    .{ "nn", "nno" },
    .{ "no", "nor" },
    .{ "nr", "nbl" },
    .{ "nv", "nav" },
    .{ "ny", "nya" },
    .{ "oc", "oci" },
    .{ "oj", "oji" },
    .{ "om", "orm" },
    .{ "or", "ori" },
    .{ "os", "oss" },
    .{ "pa", "pan" },
    .{ "pi", "pli" },
    .{ "pl", "pol" },
    .{ "ps", "pus" },
    .{ "pt", "por" },
    .{ "qu", "que" },
    .{ "rm", "roh" },
    .{ "rn", "run" },
    .{ "ro", "ron" },
    .{ "ru", "rus" },
    .{ "rw", "kin" },
    .{ "sa", "san" },
    .{ "sc", "srd" },
    .{ "sd", "snd" },
    .{ "se", "sme" },
    .{ "sg", "sag" },
    .{ "si", "sin" },
    .{ "sk", "slk" },
    .{ "sl", "slv" },
    .{ "sm", "smo" },
    .{ "sn", "sna" },
    .{ "so", "som" },
    .{ "sq", "sqi" },
    .{ "sr", "srp" },
    .{ "ss", "ssw" },
    .{ "st", "sot" },
    .{ "su", "sun" },
    .{ "sv", "swe" },
    .{ "sw", "swa" },
    .{ "ta", "tam" },
    .{ "te", "tel" },
    .{ "tg", "tgk" },
    .{ "th", "tha" },
    .{ "ti", "tir" },
    .{ "tk", "tuk" },
    .{ "tn", "tsn" },
    .{ "to", "ton" },
    .{ "tr", "tur" },
    .{ "ts", "tso" },
    .{ "tt", "tat" },
    .{ "tw", "twi" },
    .{ "ty", "tah" },
    .{ "ug", "uig" },
    .{ "uk", "ukr" },
    .{ "ur", "urd" },
    .{ "uz", "uzb" },
    .{ "ve", "ven" },
    .{ "vi", "vie" },
    .{ "vo", "vol" },
    .{ "wa", "wln" },
    .{ "wo", "wol" },
    .{ "xh", "xho" },
    .{ "yi", "yid" },
    .{ "yo", "yor" },
    .{ "za", "zha" },
    .{ "zh", "zho" },
    .{ "zu", "zul" },
};

/// ISO 639-2/B's codes that differ from /T's, as some tools write them.
const bibliographic = [_]struct { []const u8, []const u8 }{
    .{ "alb", "sqi" },
    .{ "arm", "hye" },
    .{ "baq", "eus" },
    .{ "bur", "mya" },
    .{ "chi", "zho" },
    .{ "cze", "ces" },
    .{ "dut", "nld" },
    .{ "fre", "fra" },
    .{ "geo", "kat" },
    .{ "ger", "deu" },
    .{ "gre", "ell" },
    .{ "ice", "isl" },
    .{ "mac", "mkd" },
    .{ "mao", "mri" },
    .{ "may", "msa" },
    .{ "per", "fas" },
    .{ "rum", "ron" },
    .{ "slo", "slk" },
    .{ "tib", "bod" },
    .{ "wel", "cym" },
};

fn testTrack(handler: *const [4]u8, lang: ?*const [3]u8, extended: ?[]const u8, handler_name: ?[]const u8, track_name: ?[]const u8) freight.mp4.Track {
    return .{ .handler = handler.*, .language = if (lang) |l| l.* else null, .extended_language = extended, .handler_name = handler_name, .name = track_name };
}

test "tracks' lines: languages two letters where they have them, elng's tag first; names their own, else a handler's not generic" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const got = try lines(arena_state.allocator(), &.{
        testTrack("vide", "eng", null, "VideoHandler", null),
        testTrack("soun", "eng", null, "SoundHandler", "Surround 5.1"),
        testTrack("soun", "fre", null, "Core Media Audio", null),
        testTrack("soun", "deu", "de-CH", "Stereo", null),
        testTrack("sbtl", "yue", null, "SubtitleHandler", null),
        testTrack("text", null, "-x", null, " Forced\x01 "),
        testTrack("clcp", "eng", null, "Closed Captions", null),
    });
    try std.testing.expectEqualStrings("en\tSurround 5.1\nfr\t\nde-CH\tStereo", got.get(.audio));
    try std.testing.expectEqualStrings("yue\t\n\t\nen\tClosed Captions", got.get(.subtitles));
}

test "a file's tracks past max_tracks of a kind are left out" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const many: [max_tracks + 1]freight.mp4.Track = @splat(testTrack("soun", "eng", null, null, null));
    try std.testing.expectEqual(max_tracks, std.mem.count(u8, (try lines(arena_state.allocator(), &many)).get(.audio), "en"));
}

test "fuzz: any track's name and languages (a source's) give lines of one track each" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    try std.testing.fuzz({}, fuzzTrack, .{ .corpus = try @import("../fuzz.zig").seeds(arena_state.allocator(), &.{ "engde-CH\x00Surround 5.1", "fre\x00\x00Core Media Audio" }) });
}

fn fuzzTrack(_: void, smith: *std.testing.Smith) !void {
    var buf: [1024]u8 = undefined;
    const in = @import("../fuzz.zig").bytes(smith, &buf);
    if (in.len < 3) return;
    // Its language's three bytes, then its tag, handler name, and name,
    // NUL-separated.
    var parts = std.mem.splitScalar(u8, in[3..], 0);
    const t: freight.mp4.Track = .{ .handler = "soun".*, .language = in[0..3].*, .extended_language = parts.next(), .handler_name = parts.next(), .name = parts.next() };
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const got = (try lines(arena_state.allocator(), &.{t})).get(.audio);
    try std.testing.expectEqual(@as(usize, 1), std.mem.count(u8, got, "\t"));
    try std.testing.expect(std.mem.indexOfScalar(u8, got, '\n') == null and std.unicode.utf8ValidateSlice(got));
}
