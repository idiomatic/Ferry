# The C interface

The core's interface for apps in other languages: [cinematheque.h](cinematheque.h), exported by [capi.zig](../src/capi.zig) and its parts in [capi/](../src/capi), built into `libcinematheque.a` by `zig build`, which an app links with `stamp.o` beside it (the build's version and revision, apart so a commit recompiles nothing else), and exporting Ferry's and Freight's interfaces beside it. Swift imports it as `CCinematheque`, by its [module map](module.modulemap). [Core interface](#core-interface) specifies what it does; this is how to call it.

## Core interface

Ferry's C conventions hold ([Conventions](#conventions)). Cinematheque's:

* **One handle** (`cq_open`) opens Ferry's suite and its collection (`cq_ferry_suite`, `cq_ferry_collection`), reopened as pairing or leaving changes the identity, so an app calls Ferry's and Freight's interfaces on them (Freight's attached with `cq_freight_app`) for what the header doesn't list (serving, pairing, names, lists, sources).
* **Arguments:** strings passed in are copied if kept; strings out are as stored, a player reading bad UTF-8 as U+FFFD. A few small results are by value.
* **Threads:** functions belong to one thread, but long ones (crawling, syncing, describing, downloads' configuring, deleting, and reconciling) and reading the catalog, a title, or downloads (`cq_tiles`, `cq_title`, `cq_downloads`), each on a connection of its own. One connection writes as the device at a time; the main one catches up before acting. `cq_leave` refuses as `Busy` while another connection is open, and none opens while it leaves.
* **Long operations** commit as they go: `ferry_data_version` changes when they or a device's push have, `cq_steps` tells how far one has come, and `cq_prioritize` names titles for a crawl to describe first. `cq_crawl_due` crawls only sources no device crawled within the library's interval.
* **Syncing** is Ferry's (`ferry_sync`, `ferry_sync_with`, `ferry_sync_recent`), off the main thread; its sessions answer a version with `cq_version`'s.

## Conventions

Ferry's ([its C interface](../../../ferry/include/README.md#c-interface)): C's own types, one function per action, results freed whole by `ferry_free` (which takes NULL), failures said by `ferry_error` and `ferry_error_name`. This interface's:

* **The handle:** `cq_open` returns a `cq_library *` (or NULL); `cq_close` stops serving and pairing and frees it. Until there is a library (created or joined through Ferry) and `cq_open_collection` opens it, `cq_ferry_collection` is NULL; status is Ferry's (`ferry_suite_status`, `ferry_collection_status`).
* **In:** strings copied if kept; IDs lowercase hex; an array a pointer and a count (NULL and 0 for none); a record a struct in [cinematheque.h](cinematheque.h), by pointer; a kind a C enum, an unnamed value failing with `InvalidArgument`; an absent pointer NULL, an absent integer -1.
* **Out:** structs in [cinematheque.h](cinematheque.h), or strings, or by value where small (`cq_steps_state`); static ones (`cq_version`) aren't freed. Strings are as stored: a name from a file may not be valid UTF-8, which Swift's `String(cString:)` reads with U+FFFD.
* **Failure:** `char *` functions return NULL, `int` ones -1 (else 0, or a count or port); read `ferry_error` on the failing thread before its next call. `void` functions can't fail, or fail silently where nothing hangs on them.
* **Threads:** functions belong to the app's main thread, on the library's own connection, unless marked:
  * *Any:* any thread.
  * *Long:* blocks until done, so call it off the main thread; on a connection of its own. The main connection catches up with others' writes before acting.
  * *Own:* any thread, on a connection of its own, but brief.
* **Writing:** one connection writes as this device at a time. While a long one writes, most changes fail with `Busy`; retry once it's done. Progress and a private list's changes neither wait nor fail (but this device's first private write, certifying its private stream). `cq_downloads_configure`, `cq_download_remove`, and `cq_describe` wait their turn.
* **Reloading:** long operations commit as they go; poll Ferry's `ferry_data_version` on the collection and reload (`cq_tiles`, `cq_title`) when it changes, as it does on another connection's commit or a device's push. `cq_steps` tells how far one has come.
* **Leaving:** `cq_leave` refuses with `Busy` while another connection is open, and none opens while it leaves, so stop reconciling (`cq_reconcile_stop`) and wait out long operations first.

## Errors

Ferry's `FerryError`s ([ferry.h](../../../ferry/include/ferry.h)); those a caller acts on here:

| Error | Meaning |
|---|---|
| `Busy` | Another connection writes as this device or outlasts the wait, or one is open while leaving |
| `NoLibrary` | No library yet |
| `Removed` | Sync: this device was removed; call `cq_leave` |

Cinematheque's own come as `FERRY_ERROR_OTHER`, `ferry_error_name` naming them:

| Error | Meaning |
|---|---|
| `NoSuchTitle` | `cq_title`: no such key |
| `UnknownQualitySetting` | Crawling: a newer device set a source's quality in a way this one can't read |

## Opening and the build

| Function | |
|---|---|
| `cq_open(data_dir)` | Opens `data_dir`, else `$CINEMATHEQUE_DATA`, else the [default](../README.md#identity-and-membership) |
| `cq_ferry_suite(library)`, `cq_ferry_collection(library)` | The suite and its collection of the library (NULL until there's one) as [Ferry's interface](../../../ferry/include/ferry.h) opens them, for calling it directly; this library's, closed with it, its store theirs, so both act as one device. Any thread |
| `cq_freight_app()` | Cinematheque as [Freight's interface](../../../freight/include/freight.h) takes an app (its device scheme, `cqdevice`), to attach Freight to the collection or a reader (`freight_attach`) for calling it directly. Any thread |
| `cq_close(library)` | Stops serving and pairing; frees the handle |
| `cq_version()` | *Any.* A `cq_build`, static: `app` (`command-line app`, or `macOS app`, `tvOS app`, or `iOS app` for the Apple app), `version` from its builder ([build.zig.zon](../../build.zig.zon)'s, through [Version.xcconfig](../../apple/Version.xcconfig) for the Apple app), `revision` by `git describe --tags` of Cinematheque's own tags (`cinematheque-v…`), `mode` (its optimizing), and `zig` |

## Identity and membership

| Function | |
|---|---|
| `cq_close_collection(library)` | Closes the collection and its fetcher on the thread that uses it (the main one), before leaving off it, as a connection is one thread's at a time; `Busy` while another thread has one open (the fetcher's calls among them), none opening meanwhile |
| `cq_open_collection(library)` | Opens the collection and its fetcher on that thread: once there's a library (created or joined through Ferry), as the library opens, and again after leaving fails |
| `cq_leave(library)` | *Long.* Leaves the library and forgets this device's identity, through Ferry's suite (removed and synced so another device takes it, `NoOneReached`, keeping it all, if none did; or only forgotten alone or once removed). The caller first closes the collection with `cq_close_collection` on its own thread; else `cq_leave` closes it itself and opens it again only if leaving fails. On tvOS, the app forgets the Keychain's seeds too |

## Crawling, syncing, and describing

| Function | |
|---|---|
| `cq_crawl(library)` | *Long.* Crawls every source but downloads, as asked for (Refresh Library), every directory listed afresh, so a file retagged in place is seen, committing as it goes, then describes, prioritized titles first. Returns a `cq_crawls`, a `cq_crawled` per source: its `outcome` (`CQ_CRAWL_CRAWLED`, `FAILED` with its `error`'s name, `SKIPPED` with why, `CQ_SKIP_LATELY`, `MANUAL`, `DOWNLOADS`, or `AWAY`, its device not having said where it serves or not answering, no failure, or `DECLINED`, its `error` the reason's name, `UnknownQualitySetting`, a newer device having set its quality, no failure either, so a player leaves it out of a refresh's failures); files and titles added; listing and total times; listings read and reused; copies changed. Each crawled, away, or failed is noted as the source's last crawl here, and one declined as such (`FREIGHT_LAST_DECLINED`, its `last_cause` that name), which `freight_sources` gives (`FreightSource`'s `last`) |
| `cq_crawl_source(library, source)` | *Long.* As `cq_crawl`, one source (ID or URL), as a volume comes or goes or a source is added, reusing unchanged directories' listings as `cq_crawl_due` does |
| `cq_describe_all(library)` | *Long,* on a connection of its own, beside other long operations. Describes every item no describing has read (an episode's title, description, and duration), each from an MP4 copy (a server's first, none unavailable): titles this person has begun first, those `cq_prioritize` names before all; 4 workers, none beginning while downloads are held (a stream playing); committing as it goes. Returns a `cq_described`, how many were described and how many failed; one out of reach is tried at the next sweep |
| `cq_describe_steps(library)` | *Any thread.* How far the sweep has come, as `cq_steps` tells other operations (`CQ_PHASE_EPISODES`, else `CQ_PHASE_IDLE`) |
| `cq_describe_stop(library)` | *Any thread.* Stops the sweep: no more items begin, and it returns once those under way are done (before leaving); asked with none running, the next stops as it starts |
| `cq_crawl_due(library)` | *Long.* As `cq_crawl`, for a refresh not asked for, reusing the last crawl's listings of directories whose files' times are unchanged: skips sources crawled within the interval (`CQ_SKIP_LATELY`), or all if Manually (`CQ_SKIP_MANUAL`) |
| `cq_describe(library, item_key)` | *Long.* Reads an item's metadata from its first copy, if an MP4 |
| `cq_prioritize(library, title_keys, count)` | *Any.* Titles a crawl describes first (those on screen) |
| `cq_note_refreshed(library)`, `cq_refreshed(library)` | This device's last refresh (synced, then crawled), kept on it alone: noted as one finishes; when, in wall-clock ms, -1 if never, for "Updated 5 minutes ago" |
| `cq_steps(library)` | *Any.* A `cq_steps_state`, by value: its `phase` (`CQ_PHASE_IDLE`, `CRAWLING`, `DESCRIBING`, or `SYNCING`), and `done` and `total` steps of it |

## Browsing

| Function | |
|---|---|
| `cq_tiles(library)` | *Own* (reads the whole catalog). A `cq_tile_list` of `cq_tile`s |
| `cq_title(library, key)` | *Own* (a long series' every episode and copy). One title, a `cq_title_detail`; NULL, `NoSuchTitle`, if there's none |
| `cq_quality_short_names(library, labels, count)` | Any. Each quality's short name by its label alone ("4K HDR", "1080p", "Other"), in order, a `cq_strings`, for a list of what's downloaded, where no title's other qualities tell them apart |
| `cq_play_rank(lines, height, plays, present)` | Any. Play's rank of a `cq_quality` showing `lines`, the most first |

A **tile** (`cq_tile`), a movie or season with this person's progress ([views.zig](../src/views/views.zig)):

| Field | |
|---|---|
| `key`, `name`, `year` | The title's; `year` -1 if none |
| `kind`, `season` | `CQ_MOVIE` or `CQ_SERIES`; a season's number, else -1 |
| `cover` | NULL or a `cq_cover` (`url`, `others` and `other_count`, `offset`, `length`, `stamp`): a byte range, the same range at other sources holding the same file (to try in order where `url` can't be had), and what changes with it |
| `aspect` | The cover's width over height, 0 if unknown |
| `watched`, `progress`, `elapsed`, `runtime`, `started` | All watched; share played (0 to 1); ms played, of how many; any item begun |
| `items`, `unavailable` | Item count; every copy unavailable |
| `order` | A `cq_order`: places from each order's start (`title`, `released`, `added`, `modified`, `watched`), -1 for none ([orders](../README.md#library)) |
| `details` | What a search finds it by beside its name, a line each, `<field> TAB <value>` ([tiles](../README.md#library)) |

A **title** (`cq_title_detail`): `key`, `name`, `year`, `fields` (`cq_field`s: `description`, `genre`, `released`, `rating`, a movie's credits, `cast` and the like, names a line each, its `audio` and `subtitles`, a track a line (`<language> TAB <name>`), ...), `covers` (`cq_field_cover`s, by field, `art`, `art:s01`...), `seasons` (in order, specials, 0, last), and `items` in order, each a `cq_item`:

| Field | |
|---|---|
| `key` | The item's |
| `season`, `number`, `aired` | An episode's (-1 for none: a special's `number`; a dated one's season its year, number its month and day, `aired` `YYYY-MM-DD`, else NULL) |
| `label`, `name`, `version` | "Episode 3", "Special", "March 12", or a version's name; "3. Title"; a movie's version ("Extended"), empty for an episode |
| `fields` | `title`, `description`, `duration`; an episode's credits and tracks, as a title's |
| `position`, `duration`, `watched` | This person's progress, in ms |
| `next` | Play plays it |
| `described` | Described from its file as it is now; else `cq_describe` it when shown |
| `after` | The key of the item that plays on after it: its season's next episode, else the next season's first; NULL after the series' last, a special, or a movie's |
| `qualities` | `cq_quality`s: `label` as keyed, `name` as named, `short_name` ("4K HDR"), `height` in lines or -1; `plays`, `present` (as ranked); `copies`, `cq_copy`s (`url`, `size`, `mtime`, `source`, `unavailable`) |

A series' `summary` (`cq_series_summary`, NULL for a movie; [its rules](../README.md#library)), and `season_summaries`, each of its `seasons`' alike, in their order, summed from its items alone:

| Field | |
|---|---|
| `first_year`, `last_year` | The years its seasons span, -1 if none says |
| `seasons`, `specials`, `episodes` | Numbered seasons held; specials; episodes, specials aside |
| `typical_ms`, `total_ms`, `timed` | Its episodes' median length, the known ones' in all (0 if none's known), and how many are known |
| `credited` | Episodes crediting anyone (cast, directors, or writers) |
| `sizes` | `cq_quality_size`s, highest resolution first: `label`, `short_name`, `height` (-1), `size` in bytes, `episodes` holding it |
| `gaps`, `more_gaps` | `cq_gap`s, the first 10 episodes missing by number (`season`, `first`, `last`; -1 and -1, the whole season), and how many more |
| `starring`, `directors`, `writers` | `cq_credited`s (`name`, `episodes`), most credited first |

## Copy racing

| Function | |
|---|---|
| `cq_race(library, urls, count)` | *Long* (up to 1.5 seconds), *any.* An item's copies' URLs (`cq_strings`) in order to try: fastest servers first, lately failed last |
| `cq_race_lost(library, url)` | *Any.* A copy didn't load; its server goes last for a while |
| `cq_race_warm(library, urls, count)` | *Long, any.* Looks up the sources' servers' names ahead |

## Downloads

This device's own, served as a source no device crawls.

| Function | |
|---|---|
| `cq_downloads_configure(library, dir, served_at)` | *Long.* Sets the folder and its URL |
| `cq_download(library, key, quality)` | Wants a title's, season's (`<title key>/e/s01`), or item's files, items as of now, in `quality` (NULL or empty: most items'), until deleted |
| `cq_download_next(library, title_key, choice)` | A series' choice, a `cq_download_choice`: `CQ_DOWNLOAD_NEXT` with `count`, the next N, their watched ones going as their space is needed (if another source holds them), or `CQ_DOWNLOAD_ALL`, kept however watched; a next of 0 stops |
| `cq_download_remove(library, key)` | *Long.* Deletes a title's, season's, or item's files here and stops wanting them |
| `cq_download_stop(library, key)` | Stops what's coming of a title's, season's, or item's files, leaving what's here: stops wanting each item not here whole, and sets its series' choice to none if it asks for any such |
| `cq_download_prefer(library, prefs)` | This device's `cq_download_prefs`, written if changed: a `cq_quality_rule` (with `lines`) for what's wanted with no quality, and `delete_watched` ([core/README.md](../README.md#sources)) |
| `cq_download_sizes(library, key, choices, count, quality)` | Per `cq_download_choice` (`CQ_DOWNLOAD_NEXT` with `count` ≥ 1, `CQ_DOWNLOAD_ALL`, or `CQ_DOWNLOAD_OWN`, `key`'s own in `quality`): a `cq_sizes`, a `cq_download_size` per choice in order, `size` and `needed` (not here yet) in bytes |
| `cq_downloads(library)` | *Own.* A `cq_downloads_report`: folder and source ID (NULL if unset); files `held` (`cq_held`: item, size, whether the only copy); `wanted` (`cq_wanted`: key, quality); `next` (`cq_next`: a series and its `cq_download_choice`); `ahead`, items the choices come to; free bytes (-1 if unknown) and floor; reconciling, MB done of total, and files left for want of room; `fetching` (NULL if none); `files`, its downloads by its own records; `kept_watched`, watched only copies kept; and `shelf`, the Downloaded shelf's tiles (`cq_shelf_tile`: tile ID, `CQ_SHELF_HELD` or `CQ_SHELF_COMING`, and a coming one's bytes, all told and here) |
| `cq_reconcile(library)` | *Long.* Fetches, records, and deletes to match what's kept: a `cq_reconciled` (files fetched, kept, deleted, failed with the last `error`'s name and its file's item and path in the folder, for `PathTaken` the file in the way, left to keep the floor, waiting on a hold). If one runs, asks it to rerun and returns `busy` |
| `cq_reconcile_stop(library)` | *Any.* Stops reconciling: the file under way at its next mebibyte (`.part` kept), none after |
| `cq_downloads_hold(library)` | *Any.* Holds new downloads while a stream plays |
| `cq_downloads_resume(library)` | *Any.* Releases them for `cq_reconcile` |

## Progress and lists

This person's, on this device's [private stream](../README.md#library).

| Function | |
|---|---|
| `cq_set_progress(library, item_key, position_ms, duration_ms)` | Records where this person stopped; the first 10 seconds empties it |
| `cq_mark_watched(library, item_key)` | Marks watched |
| `cq_mark_unwatched(library, item_key)` | Marks unwatched, emptying the position |
| `cq_remove_progress(library, item_key)` | Removes position and mark |
