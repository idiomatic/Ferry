# Architecture

What Cinematheque keeps in a library, and what its devices answer on the network. How a library is made of operations, how devices sign, merge, and sync them, and how they pair and serve are [Ferry](../ferry/README.md)'s ([AGENTS.md](../ferry/AGENTS.md), [CONTRACT.md](../ferry/CONTRACT.md)); [AGENTS.md](AGENTS.md) states Cinematheque's requirements; the code has the final word.

## Keys and fields

Video's, under its content type's prefixes (`t/` and `u/`), written by [video.zig](core/src/video/video.zig), [titles.zig](core/src/video/titles.zig), and [art.zig](core/src/art/art.zig); beside them, Freight's ([sources.zig](../freight/sources.zig)) and Ferry's ([keys.zig](../ferry/library/keys.zig), [lists.zig](../ferry/library/lists.zig), [names.zig](../ferry/library/names.zig)) as video uses them. Values are UTF-8: numbers in decimal, flags `1` and `0`, records tab-separated; a field is emptied, never deleted. Hex is a 32-byte ID's.

| Key | Fields | Whose |
|---|---|---|
| `t/<m\|s>/<title>/<year or ->` | `name`, `year`, `description`, `genre`, `released`, `network`, `sort`, `added`; `art`, `art:s01`... (source, path, offset, length, stamp, tab-separated); `shape`, `shape:s01`... (`667x1000` or `-`) | Video |
| `.../v/<edition>`, `.../e/s03e17`, `.../e/s00-<title>`, `.../p/<n>` | `edition`, `season`, `episode`, `title`, `description`, `duration` (ms), `read` | Video |
| `.../r/<quality>`, `u/<path>` (unparsed) | `held:<source>`: path, size, time, tab-separated; empty once gone | Freight, keyed by video |
| `sources/<source>` | `url`, `name`, `managed`, `crawled` (ms), `absent:<dir>` (ms; empty once back); video's settings `skip`, `quality-by` (`path`, or empty with `rendition`), and `rendition` | Freight |
| `sources/crawl` | `every`: hours (`1`, `3`, `24`, `168`; empty, 24) or `0`, only when asked | Freight |
| `servers/<device hex>/` | `address`, where it serves its own folders | Freight |
| `names/<hex>` | `name`; a device's `user` (person hex), `model` | Ferry |
| `private/<person hex>/<item key>` | `position`, `duration` (ms), `finished` | Video, on Ferry's private streams |
| `private/<person hex>/lists` | per list ID its name, empty once deleted | Ferry |
| `private/<person hex>/watchlist`, `.../list/<ID>` | per `<title key>` or `<title key>#<season>`: `1`, a placeholder (`w`, name, note, tab-separated), or empty | Ferry, entries video's |
| `lists/<owner hex>/<ID>` | `name`; `mode:<16 hex>` (`shared` or `private`); titles, as a list's | Ferry |

Ferry's own (`members`, `revoked`, `certificates/`) are in Ferry's [AGENTS.md](../ferry/AGENTS.md#libraries-and-collections). A device's own state, never replicated (`local`), holds crawl listings, addresses added, and downloads' (`downloads/dir`, `downloads/source`, and each file's record).

A cover is a byte range of a file in a source, its stamp what describing read it from (the cover's file's size and time, the video's beside a poster, and describing's version), so a title is described again only when that changes; images never replicate.

## On the network

| Where | Answered by | For |
|---|---|---|
| Ferry's port (sessions over TCP, [session.zig](../ferry/net/session.zig)) | Every device serving, on `_ferry._tcp`, its record empty | Syncs, libraries in common, the app's version |
| `GET`, `POST /pair` (HTTP, [pair.zig](../ferry/net/pair.zig)) | A new device offering to pair, on `_ferry-pair._tcp` | Pairing by code |
| `GET`, `HEAD` (HTTP, [folders.zig](../freight/folders.zig)) | A device's folders and downloads, on a port of their own; the command-line app's `--media`, beside its web client | Files, listings, `INDEX` |
| `/api/` and the page (HTTP, [web.zig](cli/src/web/web.zig)) | The command-line app's web client | Browsers |

The version a session answers is JSON: `app` (the command-line app, or `macOS app`, `tvOS app`, `iOS app`), `version`, `revision`, `mode`, and `zig` ([version.zig](core/src/app/version.zig)).

Media: paths percent-decoded, queries ignored, a `..` segment 403. Files with `Accept-Ranges: bytes` and `ETag` `"<mtime>-<size>"` in hex, one `Range` 206; directories as Caddy's JSON with `Accept: application/json`, else HTML; any directory's `INDEX` (per file its path, size, and Unix time, per directory its path and `/`), made as it's asked for; names starting with `.` left out. Who may read is the app's policy: the Mac's folders by a folder's token (`x-ferry-token`, or `?ferry=` in a copy's URL), the command-line app's media by a browser on its computer (or any, with `--permissive`), else a token.

## Measurements

The prototypes the core grew from (on an Apple M2; retired after commit `436e5ea` of the legacy history (`idiomatic/Cinematheque-legacy`, private), restored there by `git checkout 436e5ea -- experiments`) found: 409,500 operations (100,000 copies) built and synced cold in 1.1 s each, 4.0 MB gzipped on the wire, 56 MB on disk, where signing each operation took 17 s; 100,000 files listed by one `INDEX` request in 8 ms, or 8,503 listings in 0.2 s, 0.9 s with 32 workers at a 4 ms round trip, and an unchanged re-crawl in 503 requests; 100,000 paths parsed in 80 ms; Bonjour and Avahi finding each other; a four-facet query over 4,500 titles in 13 ms in SQLite, 43 µs with bitmaps; and remuxes of a minute's video in 0.1–0.4 s, which AVFoundation plays (not MKV, nor HEVC tagged `hev1`).
