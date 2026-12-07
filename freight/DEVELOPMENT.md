# Development

Unbuilt work and open questions for Freight (accepted limits are [AGENTS.md](AGENTS.md)'s `Limit:` lines); each moves into [AGENTS.md](AGENTS.md) when it ships. Its routine tasks are in [the monorepo's Routine table](../DEVELOPMENT.md#routine).

## Findings

From the code review of 2026-12-07 (since `47da64c`), by severity; each to fix, or to accept as a `Limit:` where it applies.

* **Medium: a trickling server holds a reconcile without end:** [download.zig:772](src/download.zig:772) requeues a file whenever its `.part` grew at all, so a server sending a few bytes a try holds a pass as long as the file has bytes, undoing `fetchFrom`'s pacing ([download.zig:181](src/download.zig:181)). Fix: requeue only after 1 MiB a try, or cap tries per pass; say the bound in AGENTS.md; test a server sending 1 byte and stalling.
* **Medium (inferred): FileCache can run two fetches into one `.part`:** [FileCache.swift:89](apple/FreightKit/Sources/FreightKit/FileCache.swift:89) drops a key's fetch as its last waiter cancels, its task still running, so asking again starts a second into the same part ([FileCache.swift:124](apple/FreightKit/Sources/FreightKit/FileCache.swift:124)), the first's `defer` removing it: a failed move, or a mixed file kept. Fix: keep the entry until its task ends, or a part name a fetch; test cancel then ask.
* **Low: the API's two inline `url.typed`:** [api.zig:706](src/api.zig:706) and [api.zig:722](src/api.zig:722) escape and add the slash by hand, trimming what [url.zig](src/url.zig)'s `typed` doesn't, so one address typed makes different sources through C and the command line. Fix: call `typed`, its trimming one rule, in the spec.
* **Low: a move is refused only onto the same bytes:** [sources.zig:235](src/sources.zig:235) compares URLs byte for byte, so `HTTP://NAS.local/x` or `:80` passes, a second source for one server. Fix: normalize as FreightKit's `sourceAddress` does; test case and port.
* **Low: an empty `.part` left on cancel or stop:** [download.zig:116](src/download.zig:116) returns before the empty-part cleanup at [download.zig:130](src/download.zig:130). Fix: the cleanup as a `defer` in `fetch`.
* **Low: the waiting control's help differs from the spec:** [PageDownload.swift:68](apple/FreightKit/Sources/FreightKit/PageDownload.swift:68) says "Waiting to Download (click to cancel)", the spec "Waiting to Download"; untested. Fix: one of them, and a test.
* **Low: `copyPath` takes an empty or absolute path:** [Sources.swift:155](apple/FreightKit/Sources/FreightKit/Sources.swift:155) returns `""` for the source itself and `/x` for `%2Fx`; callers check with `within` today. Fix: nil for both, tested.

From the code review and security audit of 2026-12-03 (since `e287964`), by severity; each to fix, or to accept as a `Limit:` where it applies.

* **Medium: the crawl budget counts a listing about twice:** [crawl.zig:513](src/crawl.zig:513)'s `Lease.alloc` counts a growing buffer's new allocation while its old one is still counted, and its spare capacity, so a listing alone is refused past about 25 MiB of the 64 MiB budget, fetched again alone, and may hold about 96 MiB, not the 64 MiB AGENTS.md says. Count bytes read, not capacity, with a test that fails on the double count.
* **Medium: a folder whose volume can't be checked is recorded as local:** [volumes.zig:63](src/volumes.zig:63)'s `onNetwork` is false when `statfs` fails (a share not mounted as the server opens), and [sources.zig:525](src/sources.zig:525)'s `onDisk` takes this device's sources as on disk while `folders/network` is missing or stale, so a NAS's items stop downloading. Record local folders positively, treat unknown as not on disk, and record again as volumes change.
* **Medium: a hung share can freeze `freight_serve` and `freight_set_folders`:** [volumes.zig:66](src/volumes.zig:66)'s `statfs` blocks on an unresponsive mount, on the collection's thread (inferred); read flags from `getfsstat(MNT_NOWAIT)` as the same file does elsewhere.
* **Low: `freight_set_folders` writes the collection, its thread unsaid:** [freight.h:320](include/freight.h:320); say "on the collection's thread", as `freight_serve` does.
* **Low: `setFolders` serves the new folders yet may report failure:** [server.zig:105](src/server.zig:105): it records the network folders after serving; record first.
* **Low: no test of `recordNetwork` and `onDisk`:** [sources.zig:525](src/sources.zig:525): a folder on disk, one on a network volume, and the record missing.
* **Low: the budget test may never refuse a listing:** [crawl.zig:857](src/crawl.zig:857): count refusals and require one.
* **Low: `refuse` takes a status to pick its body:** [folders.zig:189](src/folders.zig:189), a control flag; two functions.
* **Low: Cinematheque decides `onDisk` in Swift:** its [Library+Sources.swift:245](../cinematheque/apple/Cinematheque/Shared/Library/Library+Sources.swift:245) checks `volumeIsLocal` itself, so its button and Freight's plan can disagree; expose `onDisk` in freight.h.

## To come

* **Listings in JSON only,** from [folders.zig](src/folders.zig), dropping HTML, once no app's browser reads them.
* **Downloads** reconciling on their own as an app's wanted list changes, not only as the app plans them.
* **Downloads from the command line:** `download run` (or `serve`) fetching what's wanted, by the app's plan and Freight's `Fetcher`, so a server without a player keeps its downloads; `download list` shows what's wanted and held until then.
* **Reading by range** for playing, through `Io`, held to deadlines and cancelable, as describing's is ([window.zig](src/window.zig)).
* **An MP4's chapter track** (QuickTime's: a `chap` reference to a text track, its samples' times and titles), beside `chpl`, as Apple's tools write chapters only there: a few requests more (the text track's `stts`, `stsz`, and `stco`, then its samples).
* **An app's fetches through Freight:** a range read and a whole file in the C interface (`freight_get_range`, `freight_fetch`, on `reach`), so FreightKit's covers and files are checked at the address connected to, closing `Reach`'s limit ([AGENTS.md](AGENTS.md#freightkit)).
* **Listings:** WebDAV `PROPFIND`, and Apache's and nginx's HTML dates, so re-crawls skip unchanged directories.
* **Moved files:** matched by size and modification time, else by hashes of the first and last 64 KiB, so progress and lists follow them.
* **Crawl intervals:** per source, and at a time of day (overnight).
* **Range probe:** flag sources not answering `Range: bytes=0-0` with 206 (as Python's `http.server`), which players can't stream from.
* **Discovery:** suggest static servers advertising `_http._tcp` or `_webdav._tcp`; sources with an HTTP user name and password.
* **Management:** by desktop devices with access to a source's files: renaming, checksums, subtitles, cover art, and text. A static server is otherwise read-only.
* **Watching folders:** a device's own folders crawled as they change. On the Mac, FSEvents on its folders and downloads, crawling that source once changes settle, regardless of the interval; network volumes (`volumeIsLocalKey` false) aren't watched, as FSEvents misses other machines' changes. On Linux, `serve --media` likewise by inotify through `Io`.

## Open

* **A race's addresses:** copy racing takes a name's first 8 addresses ([race.zig](src/race.zig)'s `addressesOf`), which on a host with VMs' bridges may all be IPv6, so a server there listening on IPv4 alone isn't reached; Freight's folders listen on both (`::`), so only another server is affected. Found as the `.local` copy-racing test failed with its server on IPv4 alone.
