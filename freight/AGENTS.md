# Freight

Freight ([root.zig](src/root.zig)), for apps on Ferry: module `freight`, on `ferry`'s API alone, which apps call beside Ferry. Its C interface, `libfreight.a` ([freight.h](include/freight.h), `freight_` its prefix, the Clang module `Freight`), sits beside `libferry.a`, which frees its results (`ferry_free`) and says why one failed (`ferry_error`, through `ferry_set_error`).

This file is a guide: what Freight is, its words, where each part is specified, and how it's built and tested. Ferry's [AGENTS.md](../ferry/AGENTS.md) binds it (its [Lexicon](../ferry/AGENTS.md#lexicon) Freight's words too, beside Freight's own below, its [C interface](../ferry/include/README.md#c-interface)'s conventions and [implementation](../ferry/AGENTS.md#implementation) rules Freight's), and Ferry's [CONTRACT.md](../ferry/CONTRACT.md) its terms with apps. Each part's spec is beside its code; [README.md](README.md) elaborates it, plans are in [DEVELOPMENT.md](DEVELOPMENT.md), and outside specifications in [docs/specifications](docs/specifications/README.md).

## Lexicon

Freight's words, every app's, as Ferry's are; an app adds its own and redefines none.

* **Source:** where copies are fetched from: a server, a device's folder, or a device's downloads, its ID a hash of its URL. Not repo, share, or volume.
* **Copy:** a file at a source holding an item, recorded in its copy field (stored as `held:<source>`). Not replica, instance, version, or holding.
* **Unavailable:** a source's directory or copy out of reach for now (a volume ejected), kept until it returns or is removed. Not missing, offline, or deleted.
* **Away:** a device's source whose device hasn't said where it serves, or doesn't answer. Not unavailable or offline.
* **Download:** a copy in this device's downloads source. Not cache, offline copy, or sync.

## Where it's specified

Each part's spec is beside its code; a change updates the doc here that specifies it.

* **[ARCHITECTURE.md](ARCHITECTURE.md):** its app, its keys, the failures it names, its package and layers, and platforms.
* **[src](src/README.md):** sources and copies, crawls, downloads, files read, and folders served.
* **[src/cli](src/cli/README.md):** Freight's commands on Ferry's command line.
* **[apple/FreightKit](apple/FreightKit/README.md):** the Swift package Apple apps share: a page's download, a cover coming, the Mac's Sources and Downloads, fetching, covers, playing from copies, and files.
* **[SECURITY.md](SECURITY.md):** who's trusted, each parser's bounds and fuzz target, and reporting a vulnerability.

## Trust

Ferry's holds; Freight's additions, and their bounds, are [SECURITY.md](SECURITY.md#whos-trusted)'s; in brief:

* **Trusted:** this device's own sources and folders, and its own writes, so only it reaches its own network.
* **Bounded:** URLs other devices write, sources' listings and files, and requests to folders served.
* **Parsers:** each with a fuzz target and a row in [SECURITY.md](SECURITY.md#parsers).

## Building and testing

* **Tests:** `zig build test` here (Freight's and its C interface's, linking Ferry's library), and `zig build check`, both compiled, with their tests, for every target Ferry's `checked` names; `swift test` in [apple/FreightKit](apple/FreightKit/README.md); CI runs them, as the monorepo's [AGENTS.md](../AGENTS.md) says.
* **Untrusted input:** each parser of it has a fuzz target, a test beside it, and a row in [SECURITY.md](SECURITY.md) (what it parses, from whom, its bounds); `zig build test` runs each on its seeds, and `-Dtest-filter=<name> --fuzz=<runs>` fuzzes one.
