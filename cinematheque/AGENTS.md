# Cinematheque

Local-first video libraries. Players on Apple devices, macOS, Linux, and Windows browse shared libraries and play each video from any source that holds it. There is no central server: each library's titles, metadata, and people's data replicate among devices, so every device works offline and catches up when it reconnects.

This file is a guide: what Cinematheque is, its words, where each part is specified, and how it's built and tested. It's on [Ferry](../ferry/AGENTS.md) (libraries, membership, replication, sync, pairing, discovery, the web's checks, C conventions, implementation rules) and [Freight](../freight/AGENTS.md) (sources, copies, crawls, listings, racing, downloads, folders served), whose docs aren't restated: Cinematheque's say what it adds or chooses. Plans are in [DEVELOPMENT.md](DEVELOPMENT.md); outside specifications in [docs/specifications](docs/specifications/README.md); rules common to the monorepo in its [AGENTS.md](../AGENTS.md).

## Lexicon

Ferry's [Lexicon](../ferry/AGENTS.md#lexicon) and Freight's ([its](../freight/AGENTS.md#lexicon)) hold here; these are video's words, and how the apps show theirs. Stored keys and fields keep their names as data. The apps show people only the words marked †.

* **Source†:** anything serving videos over HTTP (a NAS, a web server, a folder a device shares); a device's downloads are one, though not listed.
* **Copy†:** a file of an item, in one quality, that a source holds. Not "holding."
* **Device†:** a running Cinematheque; the one it syncs with is the other device.
* **Person** (shown as people†): a member† once admitted. Not "user" (but in what's stored: the `user` seed and fields).
* **Title:** a movie or a series, video's item at the top (`t/…`); an episode, a version, and a part are items below it.
* **Progress:** Ferry's; finished is shown as watched† (stored `finished`). How far a long operation has come is its steps.
* **Unavailable†:** shown for a folder that held files and lists none (`absent:`). Not "absent" or "missing."
* **Join†:** a new device coming into a library by a code it shows (Ferry's pairing); a member's device adds† it, as its person's (pairing†) or someone new's. Not "link," Ferry's word for a session kept open.
* **Data directory:** a device's own directory of seeds and replicas. Not "home" (but in the Keychain's `com.rbrian.cinematheque.home` items).
* **Share†:** Ferry's, of a list; and the Mac's serving its folders and downloads on its network (Settings › Sources).
* **Delete†** takes files off a disk; **remove†** takes something out of a list or the library; **forget†** discards only what's known.
* **Download†:** Ferry's; in the web client, a file to the browser's computer. **Download next†:** a series' next episodes, as it's watched.
* **Quality†:** one encoding of an item (stored as `rendition`). **Version†:** an edition; **origin:** a quality's Blu-ray, web, DVD, or HDTV token.
* **Sync**, **crawl**, and **describe:** shown as catching up†, looking for new videos†, and getting episode details†; Refresh Library† syncs, then crawls.

## Components

* **One package** ([build.zig](build.zig)): the core and the command-line app, each its sources in a directory of its own; `zig build core` the core's library alone (the Apple apps' build phase), `zig build cli` the app alone; the Apple app, tools, and storefront beside it, as the map below says.

## Where it's specified

Each part's spec is beside its code; a change updates the doc here that specifies it.

* **[core/README.md](core/README.md):** the core's layers; as Ferry's app; devices, refreshing, and failures; identity and membership; the library (keys, naming, qualities, progress, describing, covers, tiles, lists, views); sources, what a device keeps, serving, and discovery.
* **[core/include/README.md](core/include/README.md):** the core's C interface: its promises, conventions, and every call.
* **[cli/README.md](cli/README.md):** the command-line app, `cinematheque`, for macOS and Linux: its commands, usage, and version, and its web client.
* **[apple/README.md](apple/README.md):** one SwiftUI app, `com.rbrian.cinematheque`, for macOS 15+, tvOS 18+, and iOS 18+ on iPhone and iPad (in all four orientations, for its multitasking; the iPad running the iPhone's interface, as what's said of the iPhone is said of it), on [FerryKit](../ferry/apple/FerryKit/README.md) and [FreightKit](../freight/apple/FreightKit/README.md), path dependencies: what every Apple player does (structure, titles, tiles, shelves, setup, playing, copies, VLC, sharing, Settings), building, sources, and Debugging; each platform's in its own: [macOS](apple/macOS/README.md), [iPhone](apple/iOS/README.md), [Apple TV](apple/tvOS/README.md).
* **[docs/guide.md](docs/guide.md):** the user's guide, each section a Help menu topic ([HelpTopics.swift](apple/Cinematheque/macOS/HelpTopics.swift), checked against it by the root's `zig build check`); agrees with the specs above, which win.
* **[SECURITY.md](SECURITY.md):** who's trusted, each parser's bounds and fuzz target, and what others can grow.
* **[ARCHITECTURE.md](ARCHITECTURE.md):** keys and fields, the network, building, versions, platforms, releases, CI, and measurements.
* **[storefront/README.md](storefront/README.md)**, **[tools/README.md](tools/README.md):** what's published at `idiomatic/Cinematheque`; scripts beside the apps: code debt, the mock library, and screenshots.

## Trust

Ferry's and Freight's hold; Cinematheque's additions are [SECURITY.md](SECURITY.md#whos-trusted)'s; in brief:

* **Untrusted:** MP4s and images read from sources, URLs and text other devices write, and browsers other than this computer's.
* **Served:** folders and media, to anyone reaching their port, by a host no other site can take.
* **Parsers:** each with a fuzz target and a row in [SECURITY.md](SECURITY.md#parsers).

## Implementation

Ferry's rules ([its AGENTS.md](../ferry/AGENTS.md#implementation)) hold for the core and command-line app. Cinematheque's:
* **Blocking:** only SQLite's disk I/O and the system's name lookup block outside `Io` (copy racing looks names up through DNS-SD on Apple platforms).
* **Debug builds:** Xcode's Debug configuration compiles the core in Zig's Debug mode, which works only as Ferry's connecting avoids Zig 0.17.1's Debug-only panic on an interrupted connect ([connecting.zig](../ferry/src/net/connecting.zig)).
* **Tests:** the package's (`zig build test` here), the app's logic's ([Shared/Logic](apple/Cinematheque/Shared/Logic/PlayOn.swift), by [CinemathequeTests](apple/CinemathequeTests/Package.swift)), [cli/test.sh](cli/test.sh) (devices end to end), and screenshots on the mock library ([screenshots.sh](tools/screenshots.sh); [fast loop](tools/README.md#options-for-a-fast-loop)). Scripts use only `Mockup …` simulators, which run the mock library; `Production …` ones and real devices are the developer's ([Agent hazards](../AGENTS.md#agent-hazards)).

## Practice

How work keeps the code from growing faster than it earns; soften these where they chafe.

* **One in, one out:** a feature's commit also simplifies something near it, and each change's net change in lines is reported to the developer, never in its commit message; a split is exempt, as each part repeats its imports, but its count is still reported.
* **Checks:** [tools/debt.py](tools/debt.py), run before each push, failing on an unused declaration or a spec over its budget (this file 1,300 words, and each doc holding the spec its own, as debt.py's `BUDGETS` lists them), so the specs stay terse: a requirement once, rationale in a clause, history in commits.
* **Splits:** a file past 1,600 lines is split by what its parts do, nothing else changed, never cutting a type in two.
* **The system's own:** controls and containers are the platform's (forms, rows, pickers, lockups, players); one is built by hand only where none exists or it can't do what's needed, with a comment saying why.
* **One copy:** what every player decides alike (names, what plays next, how qualities rank) is the core's.
* **Pruning:** before a push, remove what the work since the last push left unreached.
* **Workarounds:** one needing more than a line to justify is a design to fix; an outside bug's gets one line and a Known issues entry in [DEVELOPMENT.md](DEVELOPMENT.md), removed with the bug.

## Scale

100,000+ video files: 4,000+ movies, and 500+ series of up to 30 seasons of up to 50 episodes.

## Risks

* App Review may resist a library that encroaches on Apple's own, more so one that serves media.
* Outside metadata providers' sources' terms (TMDB's commercial charge, IMDb's personal-use datasets) bind them, not Cinematheque.
* GPL tools (`HandBrakeCLI`, GPL FFmpeg) must run as separate processes, never linked.
