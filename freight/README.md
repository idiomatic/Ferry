# Freight

Freight carries what Ferry's libraries point at: sources (servers and devices' folders), their copies, crawls, copy racing, downloads, and a device's folders served. An app calls it beside Ferry, on Ferry's API alone; it ships in Ferry's package (module `ferry_freight`, `libferry_freight.a`, [ferry_freight.h](../include/ferry_freight.h)).

* [AGENTS.md](AGENTS.md) specifies what's built; [DEVELOPMENT.md](DEVELOPMENT.md) holds the plans; Ferry's [CHANGELOG.md](../ferry/CHANGELOG.md) records both modules' changes.

## Modules

| Module | What it does |
|---|---|
| **[sources](sources.zig)** | Sources and their copies, filed from a crawl's listing; unavailable directories; a device's own sources and downloads source; which sources are due |
| [crawl](crawl.zig) | Listings, detected per source (`INDEX`, Caddy's or nginx's JSON, HTML), and re-crawls that reuse unchanged directories |
| [race](race.zig) | Copy racing: an item's copies in the order to try them, each one's server asked at once, briefly, and those lately unanswered last |
| [download](download.zig) | Downloads' mechanics: files fetched resumably into a directory under their sources' paths, recorded as a device's downloads source, with 20 GB kept free |
| [api](api.zig), [capi](capi.zig) | Freight's API (copies, crawls, the `Fetcher`) and its C interface ([ferry_freight.h](../include/ferry_freight.h)) |
| [server](server.zig), [folders](folders.zig), [access](access.zig) | A device's folders served: a server of their own; files with ranges and ETags, listings, and any directory's `INDEX` made as it's asked for; who may read, by an app's policy or a folder's token |
| [volumes](volumes.zig) | Whether the computer's volumes have changed (a drive plugged in or out), for crawls |
| [testkit](testkit.zig) | What Freight's tests share: a folder served over HTTP, with an `INDEX` or without |
