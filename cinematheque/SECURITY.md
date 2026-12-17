# Security

What Cinematheque parses that others give it, how each is bounded, and its fuzz target; who's trusted is [below](#whos-trusted). Ferry's parsers (sessions, pairing, operations, the web's checks) are in [Ferry's SECURITY.md](../ferry/SECURITY.md), Freight's (listings, `INDEX`, ranges, folders served) in [Freight's](../freight/SECURITY.md).

## Who's trusted

Ferry's ([its](../ferry/SECURITY.md#whos-trusted)) and Freight's ([its](../freight/SECURITY.md#whos-trusted)) hold; Cinematheque adds:

* **MP4s and images read:** covers and metadata by range, each read within a minute; texts as [Describing](core/README.md#library) bounds them, atoms as Freight's reader does, freed once parsed; a JPEG's frame header, in its first MiB, for its shape; images never replicated.
* **Browsers other than this computer's:** refused by the web client unless `--permissive`, and by Ferry's web checks; its API fetches only URLs within the library's sources.
* **Folders and media served:** anyone's who reaches their port, by a host no other site can take ([Freight's](../freight/src/README.md#folders-served) Who may read, and its Limit).
* **URLs written by other devices:** the apps open or fetch only http(s) (where FreightKit's `Reach` allows), a cover no more than its length, and only paths within a folder shown in Finder or played.
* **Text from others** (names, notes): the command-line app's output and logs show control characters as `?`.
* **Parsers:** each of what others send has a fuzz target and a row [below](#parsers), with its bounds, and how to report a vulnerability is [below](#reporting-a-vulnerability); the web client remembers at most 256 unreachable devices.

## Reporting a vulnerability

Report it privately, by GitHub's [private vulnerability reporting](https://github.com/idiomatic/Ferry/security/advisories/new) on `idiomatic/Ferry`, not in a public issue: what's affected, how to reproduce it, and what it lets someone do.

## Parsers

Each target is a test named `fuzz: …`; `zig build test` runs it on its seeds alone, and `zig build test --fuzz=1M -Dtest-filter='fuzz: any path'` (from this directory, one target at a time) searches, asserting no crash, leak, or bound exceeded (the C interface's tests repeat the core's targets, and give way, as "in use by another fuzzer", to the core's).

| Parser | Parses | From | Bounds | Fuzz target |
|---|---|---|---|---|
| Names ([naming.zig](core/src/video/naming.zig)'s `parse`, `namesQuality`, `readsAsTitle`, `isSeasonFolder`) | A file's path: titles, years, episodes, IDs, editions, parts, scene tokens, qualities | Sources' listings | Freight's paths (4,096 bytes, 255 a name); the last 16 names read; strings within the path or a 1 KiB scratch, else left as they are; nothing allocated | `fuzz: any path` ([naming_tests.zig](core/src/video/naming_tests.zig)) |
| Listings ([video.zig](core/src/video/video.zig)'s `parse`, with [titles.zig](core/src/video/titles.zig)'s `named`, `parseFile`, `keys`, `qualityOf`) | A source's paths, whole, into keys and qualities | Sources; settings from members | Freight's crawl (4 Mi entries); a title's key four names, its copy's key giving back its item and quality | `fuzz: any listing` ([video.zig](core/src/video/video.zig)) |
| MP4 items ([mp4.zig](core/src/art/mp4.zig)'s `keep`, on Freight's `mp4.read`) | Video's items' texts, `tvsn` and `tves` (their last four bytes), and a JPEG cover's first MiB | Sources' files, by range | Freight's reader's ([its row](../freight/SECURITY.md#parsers)): 256 atoms a level, 1,024 a file, a file's fetches 16 MiB; texts 16 KiB of UTF-8 (`max_text`); each request within a minute | Freight's `fuzz: any MP4` ([mp4.zig](../freight/src/mp4.zig)) |
| Tracks ([tracks.zig](core/src/art/tracks.zig)'s `lines`) | An MP4's tracks' languages and names, into lines | Sources' files, by range | Freight's track texts (256 bytes); 16 tracks of each kind; a name UTF-8 without control characters, trimmed, else none; a tag letters, digits, and hyphens, 35 bytes, else `mdhd`'s, lowercase letters | `fuzz: any track's name and languages` ([tracks.zig](core/src/art/tracks.zig)) |
| iTunes' freeform items ([itunes.zig](core/src/art/itunes.zig)'s `credits`, `rating`) | `iTunMOVI`'s property list, its tags alone (no XML library), its people's `name`s, entities decoded; `iTunEXTC`'s rating | Sources' files, by range | Freight's freeform item (17 KiB); 32 names a role, 256 bytes each, UTF-8 without control characters, else passed over; a rating 32 bytes; what's malformed ends it, keeping what came before | `fuzz: any iTunes freeform item` ([itunes.zig](core/src/art/itunes.zig)) |
| JPEG frame header ([jpeg.zig](core/src/art/jpeg.zig)'s `size`) | A cover's width and height | Sources' images | A cover read is 16 MiB at most ([art.zig](core/src/art/art.zig)'s `fetch`), an MP4's its first MiB; nothing allocated | `fuzz: any cover (a source's image)` ([jpeg.zig](core/src/art/jpeg.zig)) |
| Exports ([carry.zig](core/src/carry/carry.zig)'s `read`) | `import`'s JSON, values base64 | A file the person gives, maybe from elsewhere | 256 MiB read; refused whole (`BadExport`) before anything's written | `fuzz: any export` ([carry.zig](core/src/carry/carry.zig)) |
| Keys ([titles.zig](core/src/video/titles.zig)'s `copyOf`, `prefixSegments`, `pastTitle`, `normalize`, `detail`) | Copies' keys into items and qualities; a title's key | Other devices' writes; a browser's or command line's key | Ferry's keys; a copy has an item below its title, and `detail` takes only a title's key | `fuzz: any key (another device's)` ([titles.zig](core/src/video/titles.zig)) |
| Items and qualities ([views.zig](core/src/views/views.zig)'s `episodeCode`, `itemLabel`, `fullName`, `shortNames`, `height`) | Item keys into labels; quality labels and names into short names | Other devices' writes | Ferry's keys and fields | `fuzz: any item key and quality` ([views.zig](core/src/views/views.zig)) |
| Tiles' fields ([tiles.zig](core/src/views/tiles.zig)'s `aspectOf`, `seasonNumber`, `coverOf`) | Shapes (`667x1000`), seasons, covers | Other devices' writes | Ferry's fields | `fuzz: any shape, cover, or season` ([tiles.zig](core/src/views/tiles.zig)) |
| Covers' fields ([art.zig](core/src/art/art.zig)'s `Cover.parse`) | A cover's source, path, range, and stamp | Other devices' writes | Ferry's fields; a range fetched only within its sources (Freight's reach) | `fuzz: any cover's field` ([art.zig](core/src/art/art.zig)) |
| Episodes' keys ([keep.zig](core/src/keep/keep.zig)'s `episodeCode`; a series' choice is Freight's `Choice.parse`, [its SECURITY.md](../freight/SECURITY.md)) | Episodes' keys | Other devices' keys | Ferry's fields | `fuzz: any episode's key` ([keep.zig](core/src/keep/keep.zig)) |
| Web client's requests ([web.zig](cli/src/web/web.zig)'s `query`, `param`, `disposition`, `keyOf`; JSON bodies by `std.json` there and in [setup.zig](cli/src/web/setup.zig)) | Query parameters, percent-decoded; a download's file name; IDs in hex; bodies into structs | Browsers on this computer (any, with `--permissive`) | Bodies 64 KiB, each request's in an arena of its own; a cover 8 MiB, within a minute; only URLs within the library's sources fetched | `fuzz: any request's target` ([web.zig](cli/src/web/web.zig)) |

Not fuzzed here: Zig's own `std.json` and `std.Uri`, which the above use; the command line, which is the person's own; and the Apple apps' Swift, which reads what the core's C interface gives it.

## What others can grow

* **Unreachable devices** the web client remembers, to say once: 256 at most ([web.zig](cli/src/web/web.zig)'s `Asleep`), as anyone on the network can advertise ever more.
* **Describing's memory:** 16 workers, each holding one read at a time, what's fetched of an MP4 (16 MiB at most, Freight's window) or a sidecar cover (16 MiB), freed once read ([mp4.zig](core/src/art/mp4.zig)'s `read`, [art.zig](core/src/art/art.zig)'s `fetchShape`), so about 256 MiB at most; a job keeps only what it found, its texts 16 KiB each.
* **What describing writes** into the library: texts 16 KiB each, and 16 MiB a source in one run ([art.zig](core/src/art/art.zig)'s `max_source_text`), charged to each job's source; past it, its remaining titles wait for its next crawl. Limit: the budget is a run's, so a hostile server whose files change every crawl adds up to this each crawl; counting what's already held would mean scanning the library every run.
