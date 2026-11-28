# Freight: plans

Unbuilt work for Freight; what's built is in [AGENTS.md](AGENTS.md).

In [freight](root.zig), shared by the apps, on Ferry's API alone. To come:

* **Out of Ferry** (proposed): Freight whole, both ends of its protocol (serving, `INDEX`, crawling, racing, downloads), into a package of its own the apps share, its keys unchanged; Ferry then names no file at all. Where it lives (its own repository, or an app's) is open.
* **A device's address, Freight's alone:** once a release has moved every device's to `servers/<device>/`, Ferry's `devices/<device>` `served`, [names.zig](../ferry/library/names.zig)'s `recordServed`, and Freight's reading of them go; the app's `device_scheme` string moves to Freight's options.
* **Listings in JSON only,** from [folders.zig](folders.zig), dropping HTML, once no app's browser reads them.
* **Downloads** reconciling on their own as an app's wanted list changes, not only as the app plans them.
* **Reading by range,** for describing and playing, through `Io`, held to deadlines and cancelable.
* **Safety:** source URLs come from what any member may write, so every fetch is checked here, once, for all the apps.
* **Listings:** WebDAV `PROPFIND`, and Apache's and nginx's HTML dates, so re-crawls skip unchanged directories.
* **Moved files:** matched by size and modification time, else by hashes of the first and last 64 KiB, so progress and lists follow them.
* **Crawl intervals:** per source, and at a time of day (overnight).
* **Range probe:** flag sources not answering `Range: bytes=0-0` with 206 (as Python's `http.server`), which players can't stream from.
* **Discovery:** suggest static servers advertising `_http._tcp` or `_webdav._tcp`; sources with an HTTP user name and password.
* **Management:** by desktop devices with access to a source's files: renaming, checksums, subtitles, cover art, and text. A static server is otherwise read-only.
* **Watching folders:** a device's own folders crawled as they change. On the Mac, FSEvents on its folders and downloads, crawling that source once changes settle, regardless of the interval; network volumes (`volumeIsLocalKey` false) aren't watched, as FSEvents misses other machines' changes. On Linux, `serve --media` likewise by inotify through `Io`.
