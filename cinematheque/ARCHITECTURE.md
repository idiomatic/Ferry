# Architecture

What Cinematheque keeps in a library, what its devices answer on the network, and how it's built. How a library is made of operations, how devices sign, merge, and sync them, and how they pair and serve are [Ferry](../ferry/AGENTS.md)'s (and its [CONTRACT.md](../ferry/CONTRACT.md)); sources, copies, crawls, and folders served are [Freight](../freight/AGENTS.md)'s. The docs [AGENTS.md](AGENTS.md) maps state Cinematheque's requirements; the code has the final word.

## Keys and fields

Video's, under its content type's prefixes (`t/` and `u/`), written by [video.zig](core/src/video/video.zig), [titles.zig](core/src/video/titles.zig), and [art.zig](core/src/art/art.zig); beside them, Freight's ([sources.zig](../freight/src/sources.zig)) and Ferry's ([keys.zig](../ferry/src/library/keys.zig), [lists.zig](../ferry/src/library/lists.zig), [names.zig](../ferry/src/library/names.zig)) as video uses them. Values are UTF-8: numbers in decimal, flags `1` and `0`, records tab-separated; a field is emptied, never deleted. Hex is a 32-byte ID's.

| Key | Fields | Whose |
|---|---|---|
| `t/<m\|s>/<title>/<year or ->` | `name`, `year`, `description`, `genre`, `released` (a season's `released:s01`), `network`, `rating`, `sort`, `added`; a movie's `artist`, `directors`, `cast`, `screenwriters`, `producers` (names, a line each), `audio` and `subtitles` (tracks, a line each, language TAB name); `art`, `art:s01`... (source, path, offset, length, stamp, tab-separated; the stamp ending `unread` if the file couldn't be read); `shape`, `shape:s01`... (`667x1000` or `-`) | Video |
| `.../v/<edition>`, `.../e/s03e17`, `.../e/s00-<title>`, `.../p/<n>` | `edition`, `season`, `episode`, `title`, `description`, `duration` (ms), `read`; an episode's `artist`, credits, and tracks, as a movie's | Video |
| `.../r/<quality>`, `u/<path>` (unparsed) | `held:<source>`: path, size, time, tab-separated; empty once gone | Freight, keyed by video |
| `sources/<source>` | `url`, `name`, `managed`, `crawled` (ms), `absent:<dir>` (ms; empty once back); video's settings `skip`, `quality-by` (`path`, or empty with `rendition`), and `rendition` | Freight |
| `sources/crawl` | `every`: hours (`1`, `3`, `24`, `168`; empty, 24) or `0`, only when asked | Freight |
| `servers/<device hex>/` | `address`, where it serves its own folders | Freight |
| `names/<hex>` | `name`; a device's `user` (person hex), `model` | Ferry |
| `private/<person hex>/<item key>` | `position`, `duration` (ms), `finished` | Video, on Ferry's private streams |
| `private/<person hex>/lists` | per list ID its name, empty once deleted | Ferry |
| `private/<person hex>/watchlist`, `.../list/<ID>` | per `<title key>` or `<title key>#<season>`: `1`, a placeholder (`w`, name, note, tab-separated), or empty | Ferry, entries video's |
| `lists/<owner hex>/<ID>` | `name`; `mode:<16 hex>` (`shared` or `private`); titles, as a list's | Ferry |

Ferry's own (`members`, `revoked`, `certificates/`) are in its [library's README](../ferry/src/library/README.md#libraries-and-collections). A device's own state, never replicated (`local`), holds crawl listings and each source's last crawl there (Freight's), when it last finished a refresh (`refreshed`), addresses added, what it keeps downloaded, and Freight's downloads records.

A cover is a byte range of a file in a source, its stamp what describing read it from (the cover's file's size and time, the video's beside a poster, and describing's version), so a title is described again only when that changes; images never replicate.

## On the network

| Where | Answered by | For |
|---|---|---|
| Ferry's port ([session.zig](../ferry/src/net/session.zig)) | Every device serving, on `_cinematheque._tcp` | Syncs, libraries in common, the app's version |
| `/pair` ([pair.zig](../ferry/src/net/pair.zig)) | A new device offering to pair, on `_cqpair._tcp` | Pairing by code |
| Folders ([folders.zig](../freight/src/folders.zig)), on a port of their own | The Mac's folders (each at its name) and downloads (`/downloads/`); the command-line app's `--media` (`/media/`), beside its web client | Files, listings, `INDEX` |
| `/api/` and the page ([web.zig](cli/src/web/web.zig)) | The command-line app's web client | Browsers |

The version a session answers is Ferry's build JSON, its `app` Cinematheque's: `command-line app`, `macOS app`, `tvOS app`, or `iOS app` ([version.zig](core/src/app/version.zig)).

Who may read media: anyone reaching its port, as a NAS's shares are, by a host no other site can take, so a site rebinding its name to this device can't read it through a browser; the Mac's folders and the command-line app's media alike, but the Mac's unshared, answered at loopback alone.

## Building

How the pieces are built and joined, a pattern for any app on Ferry with a Zig core, a command-line app, and Apple apps. The files: [build.zig](build.zig), [build.zig.zon](build.zig.zon), Ferry's [build.zig](../ferry/build.zig) and [stamp.zig](../ferry/tools/stamp.zig), the monorepo's [build.zig](../build.zig), and the Xcode project's "Build the core" phase ([project.xcproj](apple/Cinematheque.xcodeproj/project.xcproj)).

### Packages

* **One package for the app** (`cinematheque/`): its artifacts' sources in a directory each (`core/src`, `core/include`, `cli/src`), one [build.zig.zon](build.zig.zon) depending on Ferry's and Freight's by path (`../ferry`, `../freight`). Freight depends on Ferry too; Zig gives a package one instance per set of options, so the app, given both with the same target and mode, compiles one Ferry, and Freight's types and the core's agree.
* **Modules, not libraries, between Zig packages:** the core imports `ferry` and `freight` as modules, and links SQLite (and, on Linux, Avahi's `dns_sd`) itself, as the packages' modules link nothing; a static library for iOS can't find the system's.
* **Steps** ([build.zig](build.zig)): `core` (the library alone), `cli` (the command-line app alone), the default both, `test` (the core's, its C interface's, and the app's), `run`, `gen` (a test tool), `check` (below), and `xcode` (below). A platform that can't build an artifact (the command-line app on tvOS) never asks for it, as each has its own step.

### Version and revision, a stamp apart

* **One version, one source:** [build.zig.zon](build.zig.zon)'s `.version`, which [build.zig](build.zig) imports (`@import("build.zig.zon")`), the manifest being read as it configures, given as released with a zero patch dropped (`0.1.0` as `0.1`). Xcode reads its copy, [Version.xcconfig](apple/Version.xcconfig)'s `MARKETING_VERSION`, and passes it (`-Dversion`); `zig build check` fails if the two differ.
* **The stamp object** (Ferry's `stamp`): Ferry's [stamp.zig](../ferry/tools/stamp.zig), a tool run on every build, prints a Zig source exporting the version and `git describe --tags --match 'cinematheque-v*'` (Cinematheque's own tags alone, the repository holding every part's; `-dirty` but for changelogs) as C strings, compiled to an object of its own. A commit changes the object alone, so nothing else recompiles; the library installs it beside itself (`lib/stamp.o`) rather than in, and Ferry's `ferry.build` reads it.

### The C interface

* **Types from the header:** `cinematheque.h` is translated (`addTranslateC`) and the C interface takes its types from it, so a struct is never copied by hand and a mismatch fails to compile; Ferry's and Freight's do the same, and check their enums against their headers.
* **Ferry's and Freight's exported too:** the library imports their C interfaces as modules (`ferry_c`, `freight_c`, referenced in [capi.zig](core/src/capi.zig)), so one `libcinematheque.a` exports `cq_*`, `ferry_*`, and `freight_*` on one copy of each, and handles pass between them. `bundle_compiler_rt` puts Zig's compiler runtime in it.
* **Swift:** the module map in [core/include](core/include/module.modulemap) names two modules, `CCinematheque` (the app's header) and `CFerry` (Ferry's and Freight's headers, by path into their packages); the target's `SWIFT_INCLUDE_PATHS` lists `core/include` and `ferry/include`, the latter for Freight's header's `#include "ferry.h"`, which exposes Ferry's own module map too (`Ferry`, linking `ferry`), so Swift imports `CFerry`, never `Ferry`.

### Xcode

* **The phase** ("Build the core", before compiling Swift, `run-on-every-build`, its output `$(DERIVED_FILE_DIR)/core/lib/libcinematheque.a`): a few lines in the project, adding Homebrew's and `/usr/local`'s `bin` to `PATH` (Xcode gives build phases its own), choosing Zig's Debug for Xcode's Debug configuration (several times faster to compile) and ReleaseSafe for any other, and running `zig build xcode` from the package with Xcode's settings as options: `-Dplatform=$PLATFORM_NAME`, `-Darchs="$ARCHS"`, each platform's deployment target (`-Dmacos`, `-Dtvos`, `-Dios`, as Xcode sets only the one it's building for, and Zig refuses an option a build doesn't declare), `-Dversion`, `--sysroot "$SDKROOT"`, and `--prefix "$DERIVED_FILE_DIR/core"`. Options, not the environment, so Zig's configure cache holds.
* **`zig build xcode`:** the platform and architectures parsed as enums (an unknown one fails, saying so); for each architecture at once, the core's library for its target (`aarch64-tvos.18.0-simulator`, say), linked with its stamp by `ld -r -exported_symbol '_cq_*' -exported_symbol '_ferry_*' -exported_symbol '_freight_*' -all_load` into one object exporting only the C interfaces (so the compiler runtime it bundles stays private and can't clash with Xcode's), archived (`libtool -static`); the architectures combined (`lipo -create`), so a Release build is universal.
* **The target's settings:** `LIBRARY_SEARCH_PATHS` the phase's output, `OTHER_LDFLAGS` `-lsqlite3` (DNS-SD is the system's); `ENABLE_USER_SCRIPT_SANDBOXING` off, as the phase reads the package beside the project and Zig's caches; `TARGETED_DEVICE_FAMILY` `1,2,3` with each SDK keeping its own; the designed-for-iPad modes off, beside a native Mac app.

### From the monorepo's root

* [build.zig](../build.zig) runs each part's `zig build` in its directory (`test`, `release`, `check`, `test-<part>`), at once (each step's output captured, as a step sharing the terminal runs alone), finding the parts by their build.zig (its configuring uncached, `poisonCache`, so a new part is seen); with `-Dapple`, Swift packages' tests and each Xcode project built for the platforms it supports, each with derived data of its own, the Mac's app unregistered from Launch Services after.

### Modes

Debug while developing (Zig's default, and the Xcode phase's for Debug); ReleaseSafe for whatever ships or is built as it ships (the command-line app's releases, the apps' Release builds, CI's release builds), never ReleaseFast, as Ferry parses what others send.

### Copying it

For another app on Ferry: one package with Ferry and Freight by path; a `core` step and an `xcode` step as here (the latter's `Platform` and `Arch` enums and `ld`, `libtool`, and `lipo` steps carry over as they are); Ferry's `stamp` fed a version file; a module map naming the app's header and `CFerry`; and an Xcode target with the phase's few lines, its output path, the library search path, `-lsqlite3`, the Swift include paths, and script sandboxing off.

### Versions, platforms, releases, and CI

* **Versions:** one, [build.zig.zon](build.zig.zon)'s `.version` (semantic, `0.1.0`), as released, a zero patch dropped (`0.1`, by [build.zig](build.zig)'s `released`), for the command-line and Apple apps; [Version.xcconfig](apple/Version.xcconfig)'s `MARKETING_VERSION` is Xcode's copy, kept by hand, which `zig build check` holds to it; the core takes it from its builder (`-Dversion`, Xcode's `MARKETING_VERSION`), else the `.zon`'s, its revision stamped as Ferry's `stamp` does, by its own tags alone (`cinematheque-v`), as the Mac's About shows (FerryKit's `AboutCommand`). A release is a tag `cinematheque-v<version>`, its commit renaming [CHANGELOG.md](CHANGELOG.md)'s Unreleased, released at the [storefront](storefront/README.md) as `v<version>`: a GitHub release, its notes the changelog's section (the monorepo's [release-check.sh](../tools/release-check.sh), which also holds the tag to build.zig.zon and Version.xcconfig, refusing a version but digits and dots), with the command-line app for macOS and Linux on aarch64 and x86_64 (`.tar.gz`, SHA-256 checksums) and the Mac app, signed ad hoc, zipped.
* **Platforms:** the Apple app on macOS, iOS, and tvOS; the core and command-line app on macOS and Linux (glibc's and musl's), on aarch64 and x86_64, as Ferry's ([its ARCHITECTURE.md](../ferry/ARCHITECTURE.md#platforms)). Windows and Android are unsupported, as Ferry and Freight are, for the reasons theirs give; their players are planned ([DEVELOPMENT.md](DEVELOPMENT.md)).
* **CI** ([cinematheque.yml](../.github/workflows/cinematheque.yml)): on macOS (aarch64), Ubuntu 24.04 (aarch64 and x86_64), and Alpine, Fedora, and Debian (x86_64, as containers), the storefronts' README maker's tests ([storefront-readme.zig](../tools/storefront-readme.zig)), the package's tests (the core's, its C interface's, and the command-line app's), the command-line app ReleaseSafe, and [cli/test.sh](cli/test.sh) (allowed to fail on macOS, for Local Network privacy); the Apple app (macOS, the tvOS and iOS simulators) and its logic's tests.

## Measurements

The prototypes the core grew from (on an Apple M2; retired after commit `436e5ea` of the legacy history (`idiomatic/Cinematheque-legacy`, private), restored there by `git checkout 436e5ea -- experiments`) found: 409,500 operations (100,000 copies) built and synced cold in 1.1 s each, 4.0 MB gzipped on the wire, 56 MB on disk, where signing each operation took 17 s; 100,000 files listed by one `INDEX` request in 8 ms, or 8,503 listings in 0.2 s, 0.9 s with 32 workers at a 4 ms round trip, and an unchanged re-crawl in 503 requests; 100,000 paths parsed in 80 ms; Bonjour and Avahi finding each other; a four-facet query over 4,500 titles in 13 ms in SQLite, 43 µs with bitmaps; and remuxes of a minute's video in 0.1–0.4 s, which AVFoundation plays (not MKV, nor HEVC tagged `hev1`).

Later, on a Caddy server on a NAS over Wi-Fi, with a folder per quality and tens of thousands of files: a crawl took under a second with 32 workers, a second crawl with nothing changed about 1% of the first's requests, and a second device synced the library (about 100,000 operations) in under half a second.

A series' summary ([series.zig](core/src/views/series.zig)) of 30 seasons of 50 episodes, each with credits and a length, takes about 1.5 ms (ReleaseSafe; 22 to 37 ms Debug) on the development Mac, and its 30 seasons' as long again (0.8 to 1.8 ms; 11 to 19 ms Debug), with the title's detail, off the main thread.
