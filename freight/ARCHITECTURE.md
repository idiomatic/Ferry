# Architecture

How Freight is put together: what its app gives it, the keys it keeps, the failures it names, its package and layers, and the platforms it runs on. [AGENTS.md](AGENTS.md) is the guide; each part's spec is beside its code, as its map says.

## Its app

* **An app** ([app.zig](src/app.zig); `FreightApp` in C) gives Freight its device scheme (`device_scheme`, as Cinematheque's `cqdevice`), never changed once released, as sources' IDs hash it; `App.check` refuses one but a lowercase letter, then lowercase letters, digits, `+`, `-`, and `.`, or `http` or `https`.
* **Freight over a collection** (`Freight`: a collection or reader and the app; in C a handle, `freight_attach`, the app checked and copied, detached before its collection closes) is what resolves or adds sources takes: sources, copies, crawls, filing, downloads, and the `Fetcher` (which keeps its own copy); the crawl interval and folders served take the collection.

## Keys

Its content type's (`freight.content_type`, which an app gathers beside its own), each written only by its owner, as Ferry's [owned keys](../ferry/ARCHITECTURE.md#apps-and-content-types) are:

* `sources/<id>`, a source (`url` claimed, with `managed`);
* `sources/crawl`, the crawl interval;
* `servers/<device>/`, where a device serves its own (that device's);
* and the app's copies, at keys it names (video's `<item>/r/<quality>`), each in its copy field (stored as `held:<source>`) holding `<path>\t<size>\t<time>`, empty once gone, which an app scanning its own fields beside them asks for and reads by Freight's `copy_field` and `copyIn`, never by their spelling.

Reads go through a collection or a reader, writes through a collection ([sources.zig](src/sources.zig)).

## Failures

As Ferry's API names them (`api.wrap`; named a layer below, by [sources.zig](src/sources.zig)'s `wrap` and `crawlFailure`, which [api.zig](src/api.zig) gives): its own; a server not reached `Unreachable`; a source's answer that isn't one (a status, a listing, a file of another size) `Refused`, as is any of a crawl's not otherwise named (a Zig app given the crawl's own cause, `NotFound` say, to tell); another device's source at this device's own network `Refused` (its cause `OwnNetwork`); a source or downloads folder unknown `NoSuchKey`; a path unfit to fetch to `InvalidArgument`; else `Storage`.

## Package

* **Its own** ([build.zig](build.zig)), depending on Ferry's (`../ferry`) as an app does: module `freight` (linking nothing, as Ferry's), `libfreight.a` and its header and [module map](include/module.modulemap) (its header includes Ferry's, on an include path a dependent gives), the C interface as a module too (`freight_c`), and `addLibrary` for an app's build. Its C interface is checked against its header as Ferry's is.
* **Layers:** of the files [README.md](README.md#modules) lists, saying what each does, a file imports its own and lower levels' only: [access](src/access.zig), [app](src/app.zig), [folders](src/folders.zig), [url](src/url.zig), and [volumes](src/volumes.zig); then [sources](src/sources.zig); [reach](src/reach.zig); [crawl](src/crawl.zig), [race](src/race.zig), and [window](src/window.zig); [download](src/download.zig) and [mp4](src/mp4.zig); [keep](src/keep.zig); [api](src/api.zig); [server](src/server.zig); [capi](src/capi.zig); [cli](src/cli/commands.zig); [root.zig](src/root.zig) and [testkit.zig](src/testkit.zig) outside them, as [tools/layers.zig](../tools/layers.zig) declares and `zig build check` enforces, with no exception.

## Platforms

* **Platforms:** Ferry's ([its ARCHITECTURE.md](../ferry/ARCHITECTURE.md#platforms)): macOS, iOS, tvOS, and Linux (glibc's and musl's), on aarch64 and x86_64. CI ([freight.yml](../.github/workflows/freight.yml)) runs the tests on macOS (aarch64), Ubuntu 24.04 (aarch64 and x86_64), and Alpine, Fedora, and Debian (x86_64, as containers), and FreightKit's on macOS; iOS and tvOS are built by the apps.
* **Unsupported:** Windows and Android, as Ferry is, and on Windows, too, free space is read by POSIX's `statvfs` ([volumes.zig](src/volumes.zig)) unless the app gives a reader (`freight_read_free_space`, as iOS's apps do) and copy racing connects by POSIX sockets ([race.zig](src/race.zig)).
