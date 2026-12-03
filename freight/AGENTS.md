# Freight

Freight ([root.zig](src/root.zig)), for apps on Ferry: module `freight`, on `ferry`'s API alone, which apps call beside Ferry. Its C interface, `libfreight.a` ([freight.h](include/freight.h), `freight_` its prefix, the Clang module `Freight`), sits beside `libferry.a`, which frees its results (`ferry_free`) and says why one failed (`ferry_error`, through `ferry_set_error`).

Ferry's [AGENTS.md](../ferry/AGENTS.md) binds this file (its [Lexicon](../ferry/AGENTS.md#lexicon) Freight's words too, beside Freight's own below, its [C interface](../ferry/AGENTS.md#c-interface)'s conventions and [implementation](../ferry/AGENTS.md#implementation) rules Freight's), and Ferry's [CONTRACT.md](../ferry/CONTRACT.md) its terms with apps. This file specifies what's built; [README.md](README.md) elaborates it, plans are in [DEVELOPMENT.md](DEVELOPMENT.md), and outside specifications in [docs/specifications](docs/specifications/README.md).

## Lexicon

Freight's words, every app's, as Ferry's are; an app adds its own and redefines none.

* **Source:** where copies are fetched from: a server, a device's folder, or a device's downloads, its ID a hash of its URL. Not repo, share, or volume.
* **Copy:** a file at a source holding an item, recorded in its copy field (stored as `held:<source>`). Not replica, instance, version, or holding.
* **Unavailable:** a source's directory or copy out of reach for now (a volume ejected), kept until it returns or is removed. Not missing, offline, or deleted.
* **Away:** a device's source whose device hasn't said where it serves, or doesn't answer. Not unavailable or offline.
* **Download:** a copy in this device's downloads source. Not cache, offline copy, or sync.

## Its app

* **An app** ([app.zig](src/app.zig); `FreightApp` in C) gives Freight its device scheme (`device_scheme`, as Cinematheque's `cqdevice`), never changed once released, as sources' IDs hash it; `App.check` refuses one but a lowercase letter, then lowercase letters, digits, `+`, `-`, and `.`, or `http` or `https`.
* **Freight over a collection** (`Freight`: a collection or reader and the app; in C a handle, `freight_attach`, the app checked and copied, detached before its collection closes) is what resolves or adds sources takes: sources, copies, crawls, filing, downloads, and the `Fetcher` (which keeps its own copy); the crawl interval and folders served take the collection.

## Keys

Its content type's (`freight.content_type`, which an app gathers beside its own), each written only by its owner, as Ferry's [owned keys](../ferry/AGENTS.md#apps-and-content-types) are:

* `sources/<id>`, a source (`url` claimed, with `managed`);
* `sources/crawl`, the crawl interval;
* `servers/<device>/`, where a device serves its own (that device's);
* and the app's copies, at keys it names (video's `<item>/r/<quality>`), each in its copy field (stored as `held:<source>`) holding `<path>\t<size>\t<time>`, empty once gone, which an app scanning its own fields beside them asks for and reads by Freight's `copy_field` and `copyIn`, never by their spelling.

Reads go through a collection or a reader, writes through a collection ([sources.zig](src/sources.zig)).

## Sources and copies

What Freight does with them, for every app; an app's own settings and choices (what it keeps, how it shows a source) are its own.

* **A source** ([url.zig](src/url.zig)) is a URL (percent-encoded as typed; http or https with a host, no query or fragment, else taken for none), or a device's own folder's, port-free (`<device_scheme>://<its ID>/<path>`, the scheme its app's), taken only from that device and reached where it says it serves (`servers/<device>/`), so a new port is one field; a crawl skips one whose device hasn't said where, or doesn't answer (`away`). Its ID hashes its URL, which its `url` must match (or be empty), standing from the device that wrote it, the only one whose `managed` is taken. Removing it clears its settings, name, crawl, unavailable directories, and copies everywhere.
* **Reached** ([reach.zig](src/reach.zig)): as any member may write a source at any URL, which every device fetches from, one at this device's own network (loopback, link-local, unspecified, or multicast) is crawled, raced, and downloaded from (and relayed, `Relay`, and read by range for an app's describing, `reach.getRange`) only if this device wrote it (its `url`'s writer), else refused (`OwnNetwork`); checked at the address connected to, after its name resolved and before anything's sent, so DNS can't rebind past it, a copy's URL scoped by the source of this device's it's within (`Reach`). A private LAN's addresses stay open, as NASes live there.
  * **Limit:** another device's source at a private LAN address (192.168.0.0/16, 10.0.0.0/8, 172.16.0.0/12, fc00::/7) is crawled, raced, and downloaded from like any, as NASes live there, so a member can aim every device at a service on its LAN (a router's page) and see what it lists without credentials (a crawl sends none, and files only what a listing names).
* **Settings:** a source's name, as its owner calls it (`freight_name_source`, taken from its owner alone); a source's app's own (`FreightSetting`, fields Freight doesn't know, kept unread); the crawl interval (up to a year, one past it, as any member may write, read as the default), and noting a source crawled (`freight_mark_crawled`, as filing a crawl's copies does in the same batch), which crawls keep to.
* **Copies:** an app files the files a crawl listed (`FreightListing`: files, and directories, which tell an unavailable folder from one gone) as copies at keys it names, at once (`freight_file_copies`; two at one key in one source kept as `~2`, `~3`, and on), removing a source's copies it no longer files, but under its unavailable directories; a device's own sources are filed by it alone, any other's writes to them refused. The copies at a key and under it (`freight_copies`, on a reader from another thread): each one's key, source, resolved URL, path, size, time, and whether unavailable, Freight reading nothing of their keys.
* **Unavailable:** a directory still listed but holding none of the files it held is one field (`absent:<directory>`, the topmost), its copies kept, cleared once it lists files, once it's gone from its parent (its copies going), or a year on; its copies may be removed by hand.
* **A device's downloads:** this device's downloads folder (`freight_set_downloads_folder`) is a source of its own, `managed`, never crawled, marked again whenever configuring finds the mark no newer than its address, as a mark arriving first would be refused; filed a copy at a time, as each download is done or deleted (`freight_file_download`, `freight_unfile_download`). A device's downloads go as it's removed (`freight_forget_device`, beside `ferry_remove_device`).

## Crawls

* **Listings:** an `INDEX` if there is one (a path per line, optionally tab-separated size and time; a directory's ends in `/`), else JSON (Caddy's, nginx's), else HTML links. A directory answering a page in its listing's place (its index file, as Caddy serves one) lists nothing; an `INDEX` answered as a web page (HTML) is none; a listing begun but damaged fails the crawl. No name with an empty, `.`, or `..` segment, a segment over 255 bytes, a path over 4 KiB, or a control character, nor over 2²² entries or 64 directories deep.
* **Crawling:** breadth-first, 4 workers (their threads lowered as Ferry's tasks are), then the source's copies brought in line. A directory whose files' times are unchanged reuses its last listing, but in a full crawl; a source's last listing is kept on this device in pieces within a local value's limit (`snapshot:<source>`, its pieces `:<n>`), so a large source's crawl isn't refused as too large. Up to 3 redirects, within the source's origin; no other request follows one. Each listing within 2 minutes and at most 64 MiB, freed once parsed, and a crawl's 1 GiB; its listings in flight across its workers 64 MiB at once, read to parsed (`Budget`): one refused more as it grows drops what it read and waits to be listed afresh alone, new listings waiting meanwhile, so none waits holding any. A crawl that fails anywhere changes nothing.
* **Last crawl here:** each crawl of a source notes, on this device alone (`crawl:<source>`, local, so surviving relaunch and syncing nowhere), when and how it went (`LastCrawl`): crawled, away (`outcomeOf`; no failure), failed, with its error as the API names it and its cause's name for display, or declined, its app choosing not to crawl it (a setting this build can't read), with its reason's name, which the app says in words and Freight never reads; a crawl skipping it as due (lately, Manually, downloads), or canceled, leaves it as it was. The crawl itself notes it as it ends (`listSource`, `listSourceAfresh`, which Freight's own crawls and every app's driver call), crawled once listed, so no app can forget it, nor note it (its key, `lastCrawlKey`, written by no other), but declining it in a crawl's place (`declineSource`, given its reason as an error): what an app does with the listing after (filing it, describing it) isn't the source's crawl, its failure the app's to say; listed with each source (`Source.last`; `FreightSource`'s `last`, `FREIGHT_LAST_DECLINED` included, `last_ms`, `last_failure`, `last_cause`), one another build wrote that this one can't read refused as none; removing or adding the source here clears it.
* **Volumes** ([volumes.zig](src/volumes.zig)): whether the computer's mounted volumes changed, for an app to crawl again, and free space.
* **Copy racing** ([race.zig](src/race.zig)): an item's copies' URLs ordered, servers answering first, fastest first, one that didn't lately last, one its copies' scope refuses (above) asked nothing, last.
  * **Limit:** a player given a copy's URL (AVFoundation, a browser) connects on its own, unchecked: racing asks nothing of a copy its scope refuses and puts it last, but an app playing one after the others fail fetches it.

## Downloads

* **A `Fetcher`** (`FreightFetcher`, on a collection of its own, so on a thread of its own) brings files into this device's downloads folder (`downloads/dir`, `downloads/source`, as always kept, so a device's carry over) as the app plans it: its files to keep in order (`run`, a Zig app's own `Plan`) or its wanted copies' keys (`download`), and the copies it's done with, deleted and unfiled, a download in neither left as it is. What's kept changing as it runs (`recheck`) stops it before the next file to plan again (`replan`), an item no longer kept (`unwant`) at once; progress, hold, stop, recheck, and unwant from any thread.
* **Fetched** resumably, within the folder and the free-space floor (20 GB, else the environment's `DOWNLOAD_FLOOR`, in bytes), each within a minute to answer and a minute a mebibyte: under its source path, into `<path>.part` resumed by range, never past its size, with nothing hidden along the path (a file planned otherwise, or past a petabyte, failed), never replacing another size's file but its own; each from the copies of its size, a response for another size refused.
* **Recorded** in this device's `local` by its copy's key (its path, size, and when), which its app plays, marks, and deletes from first, and filed as a copy. It deletes, keeps, and forgets only copies it recorded; reconciling forgets copies whose files are gone, and keeps its floor free.
* **Held and stopped:** none begins while downloads are held; one whose copies are all away waits, unsaid, counted apart; one under way that stops being wanted stops at its next mebibyte, its `.part` deleted.

## Folders served

* **Served** ([server.zig](src/server.zig), `freight_serve`; [folders.zig](src/folders.zig), a handler of Ferry's server, which an app's own server may chain with its own): files with ranges, listings (HTML, or JSON asked for), and any directory's `INDEX` (its tree, each file's size and time), made as it's asked for, never stale; nothing hidden, nothing but files and directories, and no name a crawl wouldn't take (a control character, or not UTF-8); a refusal (403, 404) closing its connection, as Ferry's server's does; on a port of their own, the last one kept (this device's own, `folders/port`), those on network volumes noted (`folders/network`; a NAS's share mounted, by macOS's `MNT_LOCAL`), so `onDisk` gives this device's own sources on its own disks, whose copies an app needn't download, the address recorded at the host the app names (`hal.local`), and folders changed in place on it (`freight_set_folders`), requests under way finishing.
  * **Limit:** folders follow symlinks, out of the folder too: what's in a folder is its owner's to choose, and films are linked in from other drives.
* **Who may read** ([access.zig](src/access.zig)): each request as the app's policy says (`Policy`, `FreightPolicy`: given its mount and where it came from, `open`, `token`, or `refused`), else by a folder's token alone: signed by a member's device for this device and the folder's mount, within a day (`ferry_check_signed`'s longer form), as a header (`x-ferry-token`, crawls') or in the URL (`?ferry=`, copies' URLs, `Source.fileUrl`), each device's own source's token minted as it's read; an app's own server decides by the same (`decide`).
  * **Limit:** HTTP leaves folders' content readable on the wire, and a token seen there good for a day: accepted for now, on local networks.

## Trust

Ferry's ([its AGENTS.md](../ferry/AGENTS.md#trust)) holds; Freight adds:

* **Trusted:** this device's own sources and folders, and its own writes, so only it reaches its own network; members' devices, for tokens to its folders and sources' settings by their owners.
* **Not trusted, and bounded:**
  * **URLs written by other devices:** any member's source at this device's own network refused (`OwnNetwork`, at the address connected to); a device's own source filed by it alone, its `url` matching its ID, `managed` from its writer.
  * **Sources' listings and files:** names, entries, a listing's 2 minutes and 64 MiB, a crawl's 1 GiB, its listings in flight 64 MiB at once, and 3 redirects within the origin, as Crawls says; downloads never past their size, within their folder, of the size planned.
  * **Requests to folders served:** the app's policy, else a member's device's token, within a day; nothing hidden, nothing a crawl wouldn't take; a refusal closing its connection.
* **Unresolved:** none.

## Failures

As Ferry's API names them (`api.wrap`): its own; a server not reached `Unreachable`; a source's answer that isn't one (a status, a listing, a file of another size) `Refused`, as is any of a crawl's not otherwise named (a Zig app given the crawl's own cause, `NotFound` say, to tell); another device's source at this device's own network `Refused` (its cause `OwnNetwork`); a source or downloads folder unknown `NoSuchKey`; a path unfit to fetch to `InvalidArgument`; else `Storage`.

## Package

* **Its own** ([build.zig](build.zig)), depending on Ferry's (`../ferry`) as an app does: module `freight` (linking nothing, as Ferry's), `libfreight.a` and its header and [module map](include/module.modulemap) (its header includes Ferry's, on an include path a dependent gives), the C interface as a module too (`freight_c`), and `addLibrary` for an app's build. Its C interface is checked against its header as Ferry's is.
* **Layers:** a file imports its own and lower levels' only: [access](src/access.zig), [app](src/app.zig), [folders](src/folders.zig), [url](src/url.zig), and [volumes](src/volumes.zig); then [sources](src/sources.zig) (which names failures as the API does, `wrap` and `crawlFailure`, [api.zig](src/api.zig) giving them); [reach](src/reach.zig); [crawl](src/crawl.zig) and [race](src/race.zig); [download](src/download.zig); [api](src/api.zig); [server](src/server.zig); [capi](src/capi.zig); [root.zig](src/root.zig) and [testkit.zig](src/testkit.zig) outside them, as [tools/layers.zig](../tools/layers.zig) declares and `zig build check` enforces, with no exception.
* **Tests:** `zig build test` here (Freight's and its C interface's, linking Ferry's library), and `zig build check`, both compiled, with their tests, for every target Ferry's `checked` names; CI runs them, as the monorepo's [AGENTS.md](../AGENTS.md) says.
* **Untrusted input:** each parser of it has a fuzz target, a test beside it, and a row in [SECURITY.md](SECURITY.md) (what it parses, from whom, its bounds); `zig build test` runs each on its seeds, and `-Dtest-filter=<name> --fuzz=<runs>` fuzzes one.
* **Platforms:** Ferry's ([its AGENTS.md](../ferry/AGENTS.md#implementation)): macOS, iOS, tvOS, and Linux (glibc's and musl's), on aarch64 and x86_64. CI ([freight.yml](../.github/workflows/freight.yml)) runs the tests on macOS (aarch64), Ubuntu 24.04 (aarch64 and x86_64), and Alpine, Fedora, and Debian (x86_64, as containers).
* **Unsupported:** Windows and Android, as Ferry is, and on Windows, too, free space is read by POSIX's `statvfs` ([volumes.zig](src/volumes.zig)) and copy racing connects by POSIX sockets ([race.zig](src/race.zig)).
