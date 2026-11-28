# Development

Unbuilt work and open limits for Freight; each moves into [AGENTS.md](AGENTS.md) when it ships. Its routine tasks are in [Ferry's Routine table](../ferry/DEVELOPMENT.md#routine), which covered both.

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

* **Folders' refusals** answer a 403 or 404 keeping the connection open, where Ferry's server closes its own.
* **Limits the security audit accepted:**
  * Sources at any URL ([reach.zig](src/reach.zig)): another device's source at a private LAN address (192.168.0.0/16, 10.0.0.0/8, 172.16.0.0/12, fc00::/7) is crawled, raced, and downloaded from like any, as NASes live there, so a member can aim every device at a service on its LAN (a router's page) and see what it lists without credentials (a crawl sends none, and files only what a listing names). Only this device's own network (loopback, link-local) is refused, as only it reaches services bound to this device alone.
  * A player given a copy's URL connects on its own (AVFoundation, a browser), unchecked: the race asks nothing of a copy its scope refuses and puts it last, but an app playing one after the others fail fetches it.
  * HTTP leaves a device's folders' content readable on the wire (and a token seen there good for a day): accepted for now, on local networks.
  * A device's folders follow symlinks, out of the folder too: what's in a folder is its owner's to choose, and films are linked in from other drives.
