# Development

Unbuilt work and open questions for Freight (accepted limits are [AGENTS.md](AGENTS.md)'s `Limit:` lines); each moves into [AGENTS.md](AGENTS.md) when it ships. Its routine tasks are in [the monorepo's Routine table](../DEVELOPMENT.md#routine).

## To come

* **Listings in JSON only,** from [folders.zig](src/folders.zig), dropping HTML, once no app's browser reads them.
* **Downloads** reconciling on their own as an app's wanted list changes, not only as the app plans them.
* **Reading by range,** for describing and playing, through `Io`, held to deadlines and cancelable.
* **Listings:** WebDAV `PROPFIND`, and Apache's and nginx's HTML dates, so re-crawls skip unchanged directories.
* **Moved files:** matched by size and modification time, else by hashes of the first and last 64 KiB, so progress and lists follow them.
* **Crawl intervals:** per source, and at a time of day (overnight).
* **Range probe:** flag sources not answering `Range: bytes=0-0` with 206 (as Python's `http.server`), which players can't stream from.
* **Discovery:** suggest static servers advertising `_http._tcp` or `_webdav._tcp`; sources with an HTTP user name and password.
* **Management:** by desktop devices with access to a source's files: renaming, checksums, subtitles, cover art, and text. A static server is otherwise read-only.
* **Watching folders:** a device's own folders crawled as they change. On the Mac, FSEvents on its folders and downloads, crawling that source once changes settle, regardless of the interval; network volumes (`volumeIsLocalKey` false) aren't watched, as FSEvents misses other machines' changes. On Linux, `serve --media` likewise by inotify through `Io`.

## Open

* **Bounds the fuzzing pass found** ([SECURITY.md](SECURITY.md)), inferred from the code, not measured: a listing is held whole, up to 64 MiB, with what parsing makes of it (`std.json`'s items, for JSON), in each of a crawl's 4 workers at once, so a source's server can make a crawl hold 256 MiB and more; a smaller bound, or parsing as it streams, would close it.
* **Folders' refusals** answer a 403 or 404 keeping the connection open, where Ferry's server closes its own.
* **A race's addresses:** copy racing takes a name's first 8 addresses ([race.zig](src/race.zig)'s `addressesOf`), which on a host with VMs' bridges may all be IPv6, so a server there listening on IPv4 alone isn't reached; Freight's folders listen on both (`::`), so only another server is affected. Found as the `.local` copy-racing test failed with its server on IPv4 alone.
