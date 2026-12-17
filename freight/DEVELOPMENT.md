# Development

Unbuilt work and open questions for Freight (accepted limits are the `Limit:` lines in the docs [AGENTS.md](AGENTS.md) maps); each moves into those docs when it ships. Its routine tasks are in [the monorepo's Routine table](../DEVELOPMENT.md#routine).

## Findings

From the code review and security audit of 2026-12-03 (since `e287964`), by severity; each to fix, or to accept as a `Limit:` where it applies.

* **Medium: the crawl budget counts a listing about twice:** [crawl.zig:505](src/crawl.zig:505)'s `Lease.alloc` counts a growing buffer's new allocation while its old one is still counted, and its spare capacity, so a listing alone is refused past about 25 MiB of the 64 MiB budget, fetched again alone, and may hold about 96 MiB, not the 64 MiB [Crawls](src/README.md#crawls) says. Count bytes read, not capacity, with a test that fails on the double count.
* **Medium: a folder whose volume can't be checked is recorded as local:** [volumes.zig:64](src/volumes.zig:64)'s `onNetwork` is false when `statfs` fails (a share not mounted as the server opens), and [sources.zig:567](src/sources.zig:567)'s `onDisk` takes this device's sources as on disk while `folders/network` is missing or stale, so a NAS's items stop downloading. Record local folders positively, treat unknown as not on disk, and record again as volumes change.
* **Medium: a hung share can freeze `freight_serve` and `freight_set_folders`:** [volumes.zig:67](src/volumes.zig:67)'s `statfs` blocks on an unresponsive mount, on the collection's thread (inferred); read flags from `getfsstat(MNT_NOWAIT)` as the same file does elsewhere.
* **Low: `freight_set_folders` writes the collection, its thread unsaid:** [freight.h:335](include/freight.h:335); say "on the collection's thread", as `freight_serve` does.
* **Low: `setFolders` serves the new folders yet may report failure:** [server.zig:126](src/server.zig:126): it records the network folders after serving; record first.
* **Low: no test of `recordNetwork` and `onDisk`:** [sources.zig:567](src/sources.zig:567): a folder on disk, one on a network volume, and the record missing.
* **Low: the budget test may never refuse a listing:** [crawl.zig:939](src/crawl.zig:939): count refusals and require one.
* **Low: `refuse` takes a status to pick its body:** [folders.zig:189](src/folders.zig:189), a control flag; two functions.
* **Low: Cinematheque decides `onDisk` in Swift:** its [Library+Sources.swift:239](../cinematheque/apple/Cinematheque/Shared/Library/Library+Sources.swift:239) checks `volumeIsLocal` itself, so its button and Freight's plan can disagree; expose `onDisk` in freight.h.
* **Low: a device's own source is shown by where it's served, not by its device's name:** [sources.zig:680](src/sources.zig:680)'s `shownPath` takes its host from its address: the Mac's network name ("terras-Virtual-Machine › Transcripts", not its Ferry name, "hal"), `127.0.0.1` while it serves to itself alone, and its device's ID while that device hasn't said where it serves (seen in Phonotheque's Settings › Sources, 2026-12-08; Cinematheque's folders alike, inferred). Name it by its device's Ferry name where there's one.

* **Question: a download changed in place blocks its own path forever:** [download.zig](src/download.zig)'s `reconcile` forgets a recorded download whose size changed (as if deleted by hand), then `fetch` refuses the file as another's (`PathTaken`, `replaces` false, as only downloads whose size still matches are `recorded`), every pass, though the file was this device's. Seen 2026-12-17: two downloaded movies, each with an audio track renamed in place by some tool (8 bytes shorter), each then failing every pass. The app now says which file and what to do; whether Freight should instead keep its record of a path it fetched (`downloads/file/`) after a size change, and replace it (losing the edit) or adopt it as held (a copy that differs from its sources'), is to decide.

From the documentation audit of 2026-12-08 (since `9358062`):


## To come

* **Listings in JSON only,** from [folders.zig](src/folders.zig), dropping HTML, once no app's browser reads them.
* **Downloads** reconciling on their own as an app's wanted list changes, not only as the app plans them.
* **Downloads from the command line:** `download run` (or `serve`) fetching what's wanted, by the app's plan and Freight's `Fetcher`, so a server without a player keeps its downloads; `download list` shows what's wanted and held until then.
* **Reading by range** for playing, through `Io`, held to deadlines and cancelable, as describing's is ([window.zig](src/window.zig)).
* **An MP4's chapter track** (QuickTime's: a `chap` reference to a text track, its samples' times and titles), beside `chpl`, as Apple's tools write chapters only there: a few requests more (the text track's `stts`, `stsz`, and `stco`, then its samples).
* **An app's fetches through Freight:** a range read and a whole file in the C interface (`freight_get_range`, `freight_fetch`, on `reach`), so FreightKit's covers and files are checked at the address connected to, closing `Reach`'s limit ([its README](apple/FreightKit/README.md)).
* **Listings:** WebDAV `PROPFIND`, and Apache's and nginx's HTML dates, so re-crawls skip unchanged directories.
* **Moved files:** matched by size and modification time, else by hashes of the first and last 64 KiB, so progress and lists follow them.
* **Crawl intervals:** per source, and at a time of day (overnight).
* **Range probe:** flag sources not answering `Range: bytes=0-0` with 206 (as Python's `http.server`), which players can't stream from.
* **Discovery:** suggest static servers advertising `_http._tcp` or `_webdav._tcp`; sources with an HTTP user name and password.
* **Management:** by desktop devices with access to a source's files: renaming, checksums, subtitles, cover art, and text. A static server is otherwise read-only.
* **Watching folders:** a device's own folders crawled as they change. On the Mac, FSEvents on its folders and downloads, crawling that source once changes settle, regardless of the interval; network volumes (`volumeIsLocalKey` false) aren't watched, as FSEvents misses other machines' changes. On Linux, `serve --media` likewise by inotify through `Io`.

## Open

* **A race's addresses:** copy racing takes a name's first 8 addresses ([race.zig](src/race.zig)'s `addressesOf`), which on a host with VMs' bridges may all be IPv6, so a server there listening on IPv4 alone isn't reached; Freight's folders listen on both (`::`), so only another server is affected. Found as the `.local` copy-racing test failed with its server on IPv4 alone.
