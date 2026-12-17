# Freight

Freight carries what Ferry's libraries point at: sources (servers and devices' folders), their copies, crawls, copy racing, downloads, and a device's folders served. An app calls it beside Ferry, on Ferry's API alone; a package of its own beside Ferry's ([build.zig](build.zig): module `freight`, `libfreight.a`, [freight.h](include/freight.h)).

* [AGENTS.md](AGENTS.md) is the guide, mapping where each part is specified (beside its code, [ARCHITECTURE.md](ARCHITECTURE.md) the whole's), in [Ferry's words](../ferry/AGENTS.md#lexicon) and [its own](AGENTS.md#lexicon) and on [Ferry's terms](../ferry/CONTRACT.md) with apps; [DEVELOPMENT.md](DEVELOPMENT.md) holds the plans; [CHANGELOG.md](CHANGELOG.md) records its changes; [SECURITY.md](SECURITY.md) lists what it parses from others, within what bounds, each parser's fuzz target, and how to report a vulnerability; [docs/specifications](docs/specifications/README.md) indexes what it relies on.

* [apple/FreightKit](apple/FreightKit/README.md) holds what Apple apps on Freight share (Settings' Sources and Downloads, and fetching covers and files), on [FerryKit](../ferry/apple/FerryKit/README.md).

```sh
zig build test
(cd apple/FreightKit && swift test)
```

## Modules

Freight, module `freight` ([root.zig](src/root.zig)), its files and what each does; their order, by layer, is [ARCHITECTURE.md](ARCHITECTURE.md#package)'s.

| Module | What it does |
|---|---|
| [app](src/app.zig) | What an app gives Freight (its device scheme, which sources' IDs hash), and `Freight`, a collection with it, which what resolves or adds sources takes (in C, `freight_attach`) |
| **[sources](src/sources.zig)** | Sources and their copies, filed from a crawl's listing; unavailable directories; a device's own sources and downloads source; which sources are due; each one's last crawl on this device, as Mail keeps an account's last check, so an app shows a failure by its source rather than broadcasting it |
| [crawl](src/crawl.zig) | Listings, detected per source (`INDEX`, Caddy's or nginx's JSON, HTML), and re-crawls that reuse unchanged directories; each source's crawl noting its last crawl as it ends, so every app's crawls note it alike |
| [race](src/race.zig) | Copy racing: an item's copies in the order to try them, each one's server asked at once, briefly, and those lately unanswered last |
| [reach](src/reach.zig) | Where fetches may connect: another device's source at this device's own network (loopback, link-local) refused, by the address connected to |
| [download](src/download.zig) | Downloads' mechanics: files fetched resumably into a directory under their sources' paths, recorded as a device's downloads source, with 20 GB kept free |
| [window](src/window.zig), [mp4](src/mp4.zig) | A file read by ranges through a window, a chunk at a time, so what's skipped costs nothing; an MP4's atoms walked to its length, tracks, `ilst` items, cover's place, and chapters, as HandBrake and iTunes write them, each app reading the items it wants (video's titles, audiobooks' authors) |
| [keep](src/keep.zig) | What an app keeps downloaded, planned alike for every app from how its items map to files: what's wanted, the files to fetch (what's on this device's own disks aside), their sizes, which download is an only copy, and removing them; the app keeps only its own choices (a series' next episodes, what it's done with) |
| [api](src/api.zig), [capi](src/capi.zig) | Freight's API (copies, crawls, the `Fetcher`) and its C interface ([freight.h](include/freight.h)) |
| [server](src/server.zig), [folders](src/folders.zig), [access](src/access.zig) | A device's folders served: a server of their own; files with ranges and ETags, listings, and any directory's `INDEX` made as it's asked for; who may read: anyone, by a host no other site can take, then an app's policy |
| [url](src/url.zig) | A source's address: an http or https URL, or a device's own by its ID, and where that's reached |
| [volumes](src/volumes.zig) | Whether the computer's volumes have changed (a drive plugged in or out), for crawls |
| [cli](src/cli/commands.zig) (`freight.cli`) | Freight's commands on Ferry's command-line frame, every app's: sources, crawling and refreshing, downloads, and serving folders, made from an app's words and hooks |
| [testkit](src/testkit.zig) | What Freight's tests share: a folder served over HTTP, with an `INDEX` or without |

## How it was made

Freight was written with [Claude](https://claude.com).

## License

Freight is licensed under the BSD 3-Clause License; see [LICENSE](../LICENSE).
