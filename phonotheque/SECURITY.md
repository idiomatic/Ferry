# Security

What Phonotheque parses that others give it, how each is bounded, and its fuzz target; who's trusted is [below](#whos-trusted). Ferry's parsers (sessions, pairing, operations, the web's checks) are in [Ferry's SECURITY.md](../ferry/SECURITY.md), Freight's (listings, `INDEX`, ranges, MP4s, folders served) in [Freight's](../freight/SECURITY.md).

## Who's trusted

Ferry's ([its](../ferry/SECURITY.md#whos-trusted)) and Freight's ([its](../freight/SECURITY.md#whos-trusted)) hold; Phonotheque adds:

* **Audio files and listings read:** a source's (a NAS's, another member's device's folder) bytes are untrusted: each reader bounded and in checked arithmetic, a damaged file filed unparsed and the crawl going on, never stopping it.
* **Transcripts:** a source's `.vtt.gz` untrusted, bounded as [Transcripts](apple/Phonotheque/Transcripts/README.md)' Shared says.
* **Folders, downloads, and transcripts served:** anyone's who reaches their port, by a host no other site can take ([Freight's Who may read](../freight/src/README.md#folders-served), and its Limit: anyone on the network, a removed member too); the Mac's to itself alone while Sources' switch is off, at loopback.
* **Fields written by other devices** (durations, markers, chapters, sizes, `art`): untrusted, added saturating and given the app no larger than the C interface's `int64_t`.
* **Parsers:** each of what others send has a fuzz target (or, for TranscriptKit's Swift, tests of damaged input) and a row [below](#parsers), with its bounds, and how to report a vulnerability is [below](#reporting-a-vulnerability).

## Reporting a vulnerability

Report it privately, by GitHub's [private vulnerability reporting](https://github.com/idiomatic/Ferry/security/advisories/new) on `idiomatic/Ferry`, not in a public issue: what's affected, how to reproduce it, and what it lets someone do.

## Parsers

Each target is a test named `fuzz: …`; `zig build test` runs it on its seeds alone, and `zig build test --fuzz=1M -Dtest-filter='fuzz: any ID3 tag'` (from this directory, one target at a time) searches, asserting no crash, leak, or bound exceeded. A track's readers are fuzzed over Freight's `window.Memory`, the file's claimed size its own or any larger, as a listing may say anything.

| Parser | Parses | From | Bounds | Fuzz target |
|---|---|---|---|---|
| A track's size ([read.zig](core/src/audio/read.zig)'s `read`) | The size a listing gives a track's file | Sources' listings | Refused (`Malformed`) past Freight's largest file, `download.max_size` (2⁵⁰ bytes), before any reader sees it | The readers' targets, by their claimed sizes |
| ID3 tags ([id3.zig](core/src/audio/id3.zig)'s `read`, with `frame`, `chapter`, `text`, `pictureAt`, `picAt`) | v2.2 to v2.4 frames: texts in each encoding, `CHAP` and its `TIT2`, `TXXX`, `COMM`, `APIC` and `PIC`'s place, an extended header | Sources' files (MP3s, AIFFs' `ID3 ` chunk), by range | Freight's window (a read 1 MiB, a file's fetches 16 MiB, the whole read 2 minutes); 512 frames a tag; a frame read 256 KiB at most (`max_frame`); a text kept 16 KiB at most (`max_text`, Freight's MP4 `max_value`), a longer one dropped, a marker's title emptied; a cover only placed, within the tag | `fuzz: any ID3 tag gives a track or an error` ([id3.zig](core/src/audio/id3.zig)) |
| OverDrive's markers ([id3.zig](core/src/audio/id3.zig)'s `overdrive`, `unescape`, `clockMs`) | `TXXX:OverDrive MediaMarkers`' XML: names, XML's five entities, `h:mm:ss.fff` times | Sources' files | Within its frame (256 KiB); a time finite, not negative, and under 2⁵³ ms, else the marker passed over | `fuzz: any OverDrive markers give markers in range` ([id3.zig](core/src/audio/id3.zig)) |
| MP3 streams ([mp3.zig](core/src/audio/mp3.zig)'s `read`) | The first frame's header, a Xing, Info, or VBRI header | Sources' files | The first frame sought within 8 KiB past the tag; a Xing header only where the file holds it; lengths in checked arithmetic, refused (`Malformed`) past a u64 | `fuzz: any MP3 gives a track or an error` ([mp3.zig](core/src/audio/mp3.zig)) |
| AIFF chunks ([aiff.zig](core/src/audio/aiff.zig)'s `read`, `extended`) | `FORM`, `COMM` (its 80-bit rate), `SSND`, `ID3 ` | Sources' files | 256 chunks; a rate below 1 Hz, or not finite, gives no length | `fuzz: any AIFF gives a track or an error` ([aiff.zig](core/src/audio/aiff.zig)) |
| MP4s ([mp4.zig](core/src/audio/mp4.zig)'s `read`, on Freight's `mp4.read`; `smpb`) | Items, sound tracks, `chpl`; iTunes' `iTunSMPB` | Sources' files | Freight's reader's ([its row](../freight/SECURITY.md#parsers)); valid samples in checked arithmetic | Freight's `fuzz: any MP4 (a source's) …` ([mp4.zig](../freight/src/mp4.zig)); `fuzz: any iTunSMPB gives samples or none` ([mp4.zig](core/src/audio/mp4.zig)) |
| Paths ([keys.zig](core/src/book/keys.zig)'s `hints`, `keysOf`, `normalize`; [crawl.zig](core/src/book/crawl.zig)'s `transcriptOf`) | A track's path into hints and keys; a transcript's into its book | Sources' listings | Freight's paths (4,096 bytes, 255 a name); numbers six digits at most | `fuzz: any track's path gives hints, and keys or none` ([keys.zig](core/src/book/keys.zig)); `fuzz: any transcript's path gives a book's key or none` ([crawl.zig](core/src/book/crawl.zig)) |
| Synced fields ([crawl.zig](core/src/book/crawl.zig)'s `Art.parse`; [views.zig](core/src/book/views.zig)'s `parseChapters`, durations, markers, `bytes`) | A book's `art`; a variant's `chapters` and `bytes`; tracks' `duration` and `markers` | Other devices' writes | Ferry's fields; times and sizes added saturating, and given the C interface no larger than an `int64_t` holds | `fuzz: any cover's field gives its parts or none` ([crawl.zig](core/src/book/crawl.zig)); `fuzz: any chapters field gives chapters in order within the variant, or none` ([views.zig](core/src/book/views.zig)); durations and markers by a test there |
| Transcripts ([Gzip.swift](apple/TranscriptKit/Gzip.swift)'s `decompress`, [WebVTT.swift](apple/TranscriptKit/WebVTT.swift)'s `words`) | gzip's header and trailer around deflate; WebVTT's inline timestamps and confidence classes | Sources' `.vtt.gz` | A file 16 MiB, unzipped 64 MiB, refused past either as it streams or unzips ([Transcript.swift](apple/Phonotheque/Transcripts/Transcript.swift)); a header's fields within the file; a time's parts in range (hours to 1,000,000, its ms three digits), else passed over | No fuzz target (Swift has none here): [DamagedTests.swift](apple/TranscriptKitTests/Tests/TranscriptKitTests/DamagedTests.swift) feeds them files cut short at every byte, every byte changed, headers past their end, a gzip bomb, and noise |

Not fuzzed here: Zig's own `std.fmt` and `std.unicode`, which the above use; the command line, which is the person's own; and the Apple app's Swift but TranscriptKit, which reads what the core's C interface gives it.

## What others can grow

* **A crawl's reading:** 16 workers, each holding one track's read at a time, Freight's window (16 MiB at most), freed once read, so about 256 MiB at most; a track keeps only what it found, its texts 16 KiB each, markers within its frames (512 a tag, 256 KiB each).
