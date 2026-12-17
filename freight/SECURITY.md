# Security

Freight parses what sources' servers answer, what other members' devices write, and what reaches a device's folders. Each parser of untrusted input has a fuzz target, a test beside it run by `std.testing.fuzz`: plain `zig build test` runs each on its seeds once; `zig build test -Dtest-filter=<name> --fuzz=<runs>` fuzzes one (`-Dtest-filter=fuzz:` all of them). Who's trusted with what is [below](#whos-trusted); bounds past these are findings in [DEVELOPMENT.md](DEVELOPMENT.md#open). Ferry's own parsers, which Freight's requests go through, are in [Ferry's SECURITY.md](../ferry/SECURITY.md).

## Who's trusted

Ferry's ([its SECURITY.md](../ferry/SECURITY.md#whos-trusted)) holds; Freight adds:

* **Trusted:** this device's own sources and folders, and its own writes, so only it reaches its own network; members' devices, for sources' settings by their owners.
* **Not trusted, and bounded:**
  * **URLs written by other devices:** any member's source at this device's own network refused (`OwnNetwork`, at the address connected to); a device's own source filed by it alone, its `url` matching its ID, `managed` from its writer.
  * **Sources' listings and files:** names, entries, a listing's 2 minutes and 64 MiB, a crawl's 1 GiB, its listings in flight 64 MiB at once, and 3 redirects within the origin, as [Crawls](src/README.md#crawls) says; downloads never past their size, within their folder, of the size planned; files read as [Files read](src/README.md#files-read) bounds them.
  * **Requests to folders served:** anyone's, by a host no other site can take, then the app's policy ([Folders served](src/README.md#folders-served)' Who may read, and its Limit); nothing hidden, nothing a crawl wouldn't take; a refusal closing its connection.
* **Unresolved:** none.

## Reporting a vulnerability

Report one privately through GitHub's private vulnerability reporting on [idiomatic/Ferry](https://github.com/idiomatic/Ferry/security/advisories/new), not in a public issue.

## Parsers

| Parser | What it parses | From whom | Bounds | Fuzz target |
| --- | --- | --- | --- | --- |
| `crawl.parseIndex` | An `INDEX`: a path a line, with its size and time | A source's server, at any address a member writes (at this device's own network only if this device wrote it) | A listing 64 MiB within 2 minutes, a crawl's 1 GiB, its listings in flight 64 MiB at once, 2²² entries, 64 deep; no empty, `.`, or `..` segment, a segment 255 bytes, a path 4 KiB, no control character | [crawl.zig: INDEX listings](src/crawl.zig#L1047) |
| `Worker.parseJson` | A JSON listing (Caddy's, nginx's), by `std.json` | As `INDEX`es | As `INDEX`es | [crawl.zig: JSON listings](src/crawl.zig#L1076) |
| `Worker.parseHtml`, `unescapeHtml` | An HTML autoindex (nginx's, Apache's, Caddy's): links' targets, their entities and escapes | As `INDEX`es | As `INDEX`es | [crawl.zig: HTML listings](src/crawl.zig#L1087) |
| `crawl.timeMs`, `Snapshot.load` | Listings' times (RFC 3339, Unix seconds, HTTP dates), and a crawl's snapshot as kept | Sources' servers; the snapshot this device's own, of what they listed | A listing's | [crawl.zig: listings' times and snapshots](src/crawl.zig#L1105) |
| `url.fitForSource`, `device`, `fitForServed`, `reach`, `normalized`, `typed` | A source's address (and as compared and typed again), and where a device says it serves | Any member's device | A value 4 MiB (Ferry's) | [url.zig: sources' addresses](src/url.zig#L183) |
| `CopyValue.parse`, `everyOf`, `parseLastCrawl`, `piecesOf`, `relativeOrNull` | A copy (`<path>\t<size>\t<time>`), the crawl interval, a source's last crawl here, a snapshot's pieces, and a listed URL's path | Any member's device (copies, the interval); this device's own (the rest) | A value 4 MiB (Ferry's); the interval a year | [sources.zig: sources' values](src/sources.zig#L1256) |
| `folders.mountPath`, `parseRange`, `listable`, and a request's path decoded | A request's target and `Range` | Anyone reaching the folders' port | A path 4 KiB; one range; a refusal (403, 404) its connection's last answer; Ferry's server's 256 connections, 32 an address, a head's 30 seconds | [folders.zig: folders' requests](src/folders.zig#L510) |
| `access.hostAllowed`, `mountOf` | A request's `Host` (by Ferry's `privateHost`, or the app's own name) and a device's own source's mount | Anyone reaching the folders' port; any member's device (mounts) | As the server takes headers; a mount a value's 4 MiB (Ferry's) | [access.zig: folders' requests' paths and hosts](src/access.zig#L101) |
| `mp4.read`, through a `Window` | An MP4's atoms' headers, `mvhd`, `mdhd`, `elng`, `hdlr`, a track's `udta` > `name`, `stsd` and `esds`, `ilst`'s items (freeform ones too), and `chpl` | A source's server (as `INDEX`es), by range; a local file | 256 atoms a level, 1,024 a file; a read 1 MiB, a file's fetches 16 MiB; values 16 KiB, a freeform item 17 KiB, an `esds` 1 KiB; a track's name and tags 256 bytes; sizes cut at their container's end; chapters' titles UTF-8; each request within a minute, a copy's reads 2 minutes in all | [mp4.zig: any MP4](src/mp4.zig#L855) |
| `keep.Choice.parse` | A group's choice of items to keep (`all`, or the next N) | This device's own | At most 1,000 next | [keep.zig: a group's choice](src/keep.zig#L671) |
| `download.rangeStart`, `rangeTotal`, `safe` | A download's `Content-Range`, and a copy's path to fetch to | A source's server; any member's device (paths) | A file a petabyte, a minute to answer and a minute a mebibyte, tried again 64 times a pass at most, the free-space floor; nothing hidden along a path | [download.zig: downloads' answers and paths](src/download.zig#L1143) |

## Not fuzzed here

* **The standard library's parsers:** HTTP heads (`std.http.Client`; `std.http.Server`, in Ferry's server's buffer) and bodies' decompression (gzip, zstd), and URIs (`std.Uri`), which Freight's parsers call on what they take.
