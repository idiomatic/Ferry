# Development

Unbuilt work and open design questions, in the terms [AGENTS.md](AGENTS.md) defines; each item moves there when it ships. Measurements cited are in [ARCHITECTURE.md](ARCHITECTURE.md#measurements); Ferry's plans are in [its DEVELOPMENT.md](../ferry/DEVELOPMENT.md).

## Routine

Commits marked legacy are in this part's history before the monorepo (kept privately on GitHub, `idiomatic/Cinematheque-legacy`); the next of each covers from the monorepo's first commit, which also holds what came after them.

When each routine task was last done, and the commit it looked at (or made), so the next covers what came after.

| Task | Done | Commit | Notes |
| --- | --- | --- | --- |
| Security audit | 2026-11-28 | legacy `084f9f2` | The whole codebase, to genesis. Fixed in `b49b596` and `ce28b3c`: media open to any private host (now only this computer's names), closing's races, a canceled describe recorded as unreadable, describing's memory, progress overflow, leaving gated, a token passed to Safari. Ferry's own under [its limits](../ferry/DEVELOPMENT.md#open); Cinematheque's under Sync and sources. |
| Documentation audit | 2026-11-28 | legacy `084f9f2` | The whole of it, to genesis; fixed in `db3a3de`. |
| Code review | 2026-11-28 | legacy `084f9f2` | The whole codebase, to genesis: the core, the command line, and the apps. Fixed through `a7e72cd`: devices out of reach reported as failures, leaving still calling the suite, sharing ignored, a crawl skipped silently, the Apple TV presenting a failed start, marks written one by one, a reader per reread, Ferry's errors and download choices as strings, a leaked library per refresh. |
| Screenshots | 2026-11-24 | legacy `bc0fcd4` | [tools/screenshots.sh](tools/screenshots.sh): every player and the hero, on the mock library's 28 seasons; the loop (`video`) as of `773bebf` |

## Practice

How work keeps the code from growing faster than it earns; soften these where they chafe.

* **One in, one out:** a feature's commit also simplifies something near it, and each commit reports its net change in lines; a split is exempt, as each part repeats its imports, but still reports its count.
* **Checks:** [tools/debt.py](tools/debt.py), run before each push, reports declarations nothing uses, files over 1,600 lines, and the specs' lengths, failing on an unused declaration or a spec over its budget ([AGENTS.md](AGENTS.md) 8,000 words, [ARCHITECTURE.md](ARCHITECTURE.md) 1,200), so the specs stay terse: a requirement once, rationale in a clause, history in commits.
* **Splits:** a file past 1,600 lines is split by what its parts do, nothing else changed, never cutting a type in two.
* **The system's own:** controls and containers are the platform's (forms, rows, pickers, lockups, players); one is built by hand only where none exists or it can't do what's needed, with a comment saying why.
* **One copy:** what every player decides alike (names, what plays next, how qualities rank) is the core's.
* **Pruning:** before a push, remove what the work since the last push left unreached.
* **Workarounds:** one needing more than a line to justify is a design to fix; an outside bug's gets one line and a Known issues entry, removed with the bug.

## Next

* **macOS:** serving and refreshing in the background while the app isn't running (blocked by Local Network privacy; see Known issues), and signing for distribution. Icon under [Apple TV player](#apple-tv-player).
* **Choosing the external player** (VLC is built): per device, in Settings (kept in `local`). On the Mac, any app opening the copy's type (`NSWorkspace`, by bundle ID); on the iPhone and Apple TV, known link schemes declared in `LSApplicationQueriesSchemes`, shown if `canOpenURL` finds them, the first installed the default. Infuse's (`infuse://x-callback-url/play?url=`) and IINA's (`iina://weblink?url=`) are from memory, to check.
* **A person's own sources:** seen only by its person, so housemates don't learn what someone watches. Everything crawling it writes (source, titles, items, copies, descriptions, covers' ranges, placeholders; a title's key alone says what it is) travels only on the private stream, so crawling, describing, views, and racing read a private overlay beside the shared catalog, merging a title held both ways. Other members' devices never crawl it. To decide: whether its server, reachable by anyone on the network, needs credentials; whether it can be shared with chosen members, as lists are; and that it's added only from one of its person's devices, as private streams sync only directly.
* **Playlists** (lists and Shared are built): a list's own order by hand, played through in order from where each entry was left. Each entry's place is a fractional index between its neighbors', merged last-writer-wins without a sequence CRDT.
  * **Collaborative:** every member sees and changes the list and its mode. Admission takes any member's write to `lists/<owner>/<id>` if the list was collaborative as of the write's clock, by the latest entry at or before it in the existing `mode:<random>` log, so devices agree however changes arrive. A write arriving before the change allowing it is turned away unclaimed, to come again next sync. A collaborator making it private hands it back to its owner and loses sight of it, so the menu says so first.
* **Companions** (after collaborative lists): outside programs working a list's placeholders (fetching a channel's videos, a library hold). Each is a member of its own, never a person's device (which would get the person's seed), working a list shared with it collaboratively; it syncs, reads `ferry_lists`' wanted entries (C interface or web API), and polls. Placeholders gain, beside the note:
  * **What's wanted:** a title, or an upgrade to a quality, met once a copy of it is crawled.
  * **Where from:** an address to fetch.
  * **Status:** the companion's last word ("On hold, 3rd in line"), in its own field, shown under Not in library.
  * **Matching:** a companion making the file names it from the placeholder's key (see [the guide](docs/guide.md#naming)); one that only watches relies on the usual match.
* **Date Added by creation time:** files' creation times from this app's own server (in its `INDEX` and listings), better than modification times on a first crawl.
* **Showing it in the README** (hero, row of four, and loop built; see [tools/README.md](tools/README.md#screenshots)), always on the mock library, never anyone's own; to come, the hero scripted at a person's pace, so it looks used, not staged.
* **Heuristics review:** find rules fitted to one library's or the test data's quirks. Parser: Kodi compact codes from the enclosing folder, numberless files extending a series' name as specials, dots between digits. Short names: options only to tell two apart. Apps: a season of 1000+ as a year, nothing said of a lone first season, a series' year from its folder. Each stays only if it serves a deliberate convention ([the guide](docs/guide.md#naming)).
* **Timers review:** every sleep, delay, poll, and debounce in the core, command-line app, web client, and apps either becomes the event it waits on (an `Io` future, a notification, an observation, a callback) or gets a comment saying why time is the right signal.
* **One structure, each platform's chrome** (mostly built): sketches, interpretations rather than mockups, are [the four](docs/design/home.svg), flows for [Apple TV](docs/design/flow-tvos.svg), [Mac](docs/design/flow-mac.svg), [web](docs/design/flow-web.svg), and [iPhone](docs/design/flow-iphone.svg), and [covers' shapes](docs/design/tiles.svg); their worded buttons become symbols with tooltips, but Settings'. Left:
  * **Apple TV:** an episode's (or a version's) row on a title page, pressed and held, showing a menu to mark it watched or unwatched, as a tile's does for a movie or season; a Top Shelf title pushed like any page rather than presented over the app (to try on a device); focus starting on Continue Watching's first cover (in the simulator, `defaultFocus` and `prefersDefaultFocus` were passed over).
  * **Mac:** Open in New Window for a title (context menu, Option-click); every action reachable by a button or the menu bar (to check). An idea: forgetting each finished title a week after it's watched, in place of Forget Watched…, if bulk forgetting proves its only use.
  * **iPhone:** its own setup (by code, as the Apple TV's), downloading, and checking on a device.
  * **Open:** acting on several titles at once (see [Bulk actions](#players)).
* **Nothing only in a context menu:** review the Mac, Apple TV, and web client so every feature (a list's renaming, sharing, and deleting; Lists on a tile; marking watched; downloads) has another way in; context menus stay as shortcuts.
* **Quality from the file itself:** a file whose name, folders, and source say nothing is Other; describing already reads `moov`, whose video track gives resolution, codec, and color. As quality is part of a copy's key, learning it on describing means re-keying the copy (or a range read per file at crawl time), and every device must name it alike from the same bytes.
* **Channels' playlists apart from their channels:**
  * **As a list** (preferred): each playlist a list of the channel's episodes in its order, nothing fetched twice. Needs lists of episodes, a list's own order (under Playlists), and the tool saying what each playlist holds: a sidecar file a crawl reads, or a list written through the C interface, as a companion would.
  * **As a series of its own:** a folder per playlist, numbered by place, but a video in two playlists needs a link or fetching twice.
* **Full crawls by themselves** (postponed until Refresh Library Fully shows a need): an unasked refresh fully crawls a source not fully crawled in a week, catching files retagged in place.
* **Linux:** running the command-line app there for real; release builds for Alpine (musl) and Fedora, as each links its own SQLite and Avahi.
* **Releases:** the Mac app notarized under a Developer ID; the others through TestFlight.
* **Next major release:** remove `CINEMATHEQUE_DNSSD` and `_cinemock._tcp` from `NSBonjourServices`, a stopgap for testing beside a live library.
* **Known issues:**
  * Tests reaching this Mac by its `.local` name (copy racing's, [cli/test.sh](cli/test.sh)'s discovery) fail while mDNS doesn't answer for it, as after VMs come and go.
  * On the Mac, search collapses to a button for a moment as the inspector opens: SwiftUI moves it into the inspector's narrow, animating toolbar section, and `DefaultToolbarItem(kind: .search)` doesn't keep it.
  * Local Network privacy blocks the command-line app as a launch agent or when started by another app (`HostUnreachable`); Terminal, SSH, and system daemons are exempt (TN3179). The fix is a signed app bundle whose `Info.plist` says why; until then, test devices run in Terminal.
  * The Mac app, after its Bonjour types changed (`_cinematheque._tcp` to `_ferry._tcp`), was refused advertising at its usual DerivedData path (DNS-SD -65555, `NoAuth`, now logged), though the same build anywhere else advertised; restarting, re-registering with Launch Services, and removing and re-allowing its Local Network row didn't help. What did: remove the row, build and run with [Info.plist](apple/Cinematheque/Info.plist)'s `#if TVOS` block taken out, allow Local Network, restore the block, and run again. Which step mattered is unknown.

## Sync and sources

Ferry's plans for syncing, devices' protocol, and sources are [its DEVELOPMENT.md](../ferry/DEVELOPMENT.md)'s. Cinematheque's own:

* **Pairing:** by address in the apps, for a device off the network; a QR code for a phone.
* **Limits accepted:**
  * VLC is handed a copy's URL with its token (`?ferry=`), which it may keep in its history: good for a day, for that folder, and VLC can't be given a header instead.
  * A crawl's titles and its copies are two writes ([video.zig](core/src/video/video.zig)'s `ingest`), so a crash between leaves titles without copies until the next crawl, which files them (the source's crawl noted only with its copies).

## Players

* **Platforms:** iPadOS, Linux, Windows; later Wayland.
* **Web client** (built for a browser on the server's computer), to come:
  * **Browsers elsewhere as devices:** one shows a code, a member's device adds it as Yours or Someone New, and it's a device with keys, a stream, and progress, known by an `HttpOnly`, `SameSite=Strict` cookie. Its keys stay on the server (simple, but a sniffed cookie acts as it until removed) or in the browser (requests signed, but 1,000 to 2,000 lines of JavaScript Ed25519 and CPace, and the person's seed in browser storage). Either way, one replica must host several people's private streams.
  * **Passkeys** in place of the cookie, where the server has HTTPS (WebAuthn needs a secure context).
  * **Its own player controls** in one row over the video, shown as the pointer moves, as the Mac's.
* **Browsing by facets** (new releases, thrillers, English audio) intersected, as remotes make typing slow: SQLite queries on full devices, bitmaps per value on thin players.
* **Cover art:**
  * **PNG shapes** from `IHDR`.
  * **Thumbnails from devices** (about 300×450, 20 KB) served by hash (`/art/<hash>/<size>`), originals scaled only as a fallback; prefetching two screens ahead.
  * **Scale:** at 6,000 movies, or on iOS and tvOS, collection views if SwiftUI's lazy grids drop frames.
  * **Caches** (open): size per platform (all on a Mac, about 120 MB; a budget on iPhone; purgeable on tvOS), and decoding on Linux and Windows.
  * **Other sources:** a metadata provider's art; Matroska's covers.
* **Who's watching:** a shared set-top player holds each of its people's private data, hidden while several watch.
* **Watching together:** together, titles all accept; apart, what others would avoid.
* **Bulk actions:** selecting several tiles in the Mac's grid (⌘-click, ⇧-click, ⌘A) and episodes in the inspector, for Delete Download, Mark as Watched or Unwatched, and Lists; and clearing watched marks of a selection, series, or season. Deleting only copies is confirmed.
* **Downloads** (built on the Mac), to come: iOS, Linux, and Windows (Freight reads free space on macOS and Linux alone); moving files when the folder changes; downloading while the app is closed; a series' own quality rather than the commonest; on Apple platforms, Finder's free space (`volumeAvailableCapacityForImportantUsage`, counting purgeable space) in place of `f_bavail`.

Open:

* **Linux and Windows players:** UI toolkit and playback engine. Explored in other projects.

## Apple TV player

To come:

* **Lists as a grid,** if a row per list proves unwieldy: square tiles as Music's playlists, each a 2×2 mosaic of its first four covers, held to rename or delete, New List last; the focused tile may cycle its covers, stopping under Reduce Motion.
* **Movies:** an alphabetical jump, filters by decade and genre, and Home's recently added.
* **People:** tvOS profiles as people (`runs-as-current-user`), each a device of its own person, joining as Someone New by another member's device entering its code, as one profile's app is terminated while another's runs; they catch up through other devices. To check: whether the app group container is per profile, and whether the simulator switches profiles. Without profiles, see Who's watching under [Players](#players).
* **Icon:** real artwork for the placeholders (the Mac's too, and tvOS's layered assets and Top Shelf), from [draw-icons.swift](apple/draw-icons.swift).

## Someday

* **Libraries:** a hierarchy (library → kind → title → season → episode → version → part → quality) whose single-child levels the UI may skip; lists typed as watchlist, smart playlist, or transcode queue, any of them private, shared, or collaborative; several people on a shared player. Private data is masked from other people, not hardened: anyone with a player holding it may recover it.
* **Outside metadata** (plots, images, cast, ratings, IDs) is provided, never fetched: as JSON, or by a command given a title's identity (format to specify). Files map to outside titles by an ID tag, then an NFO's `<uniqueid>`, then the provider's guess, doubtful ones asked; titles with matching IDs merge. IDs replicate freely; provided data only among its person's devices, as its sources' terms may bind it.
* **Trust overlay:** a source is its metadata's canonical store, each library's edits an overlay it adopts or ignores per library; a transcoder likewise chooses whose queues it takes. Open: read-only members (children) by a per-library flag.
* **Transcoder:** a desktop device and source, making MP4s of what Apple's players can't play, lazily from transcode queues. Remux first with `ffmpeg` (copying streams that play, converting DTS, TrueHD, and image subtitles; `+faststart`); only video re-encodes and disc images go to `HandBrakeCLI`, by JSON jobs, a process each. Both run as separate processes, never linked, as GPL would bind the BSD core and App Store players. Input is copied from any source by resumable ranges to a cache; MP4 fixes in place (`hev1` to `hvc1`, index first) come from a separate project.
* **Other media:** apps of their own on [Ferry](../ferry/README.md), the core split from this one, on the terms in [its CONTRACT.md](../ferry/CONTRACT.md); video, its content type, stays here. Audiobooks first, as [Phonotheque](../phonotheque/README.md), in the suite `com.rbrian.media` (its Keychain access group, identity directory, and app group `group.com.rbrian.media`; chosen for good, as a suite's strings never change once released) with Cinematheque, its content type's prefixes clear of video's `t/` and `u/`.
  * **The split** of Ferry from Cinematheque (built, in [AGENTS.md](AGENTS.md) and Ferry's), to come:
    * **Names suggested by the apps:** a device's name, which each app now describes to Ferry (`ferry_describe_device`), chosen in the apps (FerryKit, and the web and command-line apps' setup).
    * **The migration's code** going in the release after the one that migrates (Ferry's), and tvOS's Keychain item `com.rbrian.cinematheque.home` kept, should setup move into FerryKit.
  * **Music later,** as Discotheque, keyed `m/<album artist>/<album>/<year or ->/d1t03`: play counts and when last played per person (private, as progress), shuffle, queues, gapless playback; tens of thousands of tracks, each an item and copy, its first crawl writing as a TV library's does. **Books,** as Bibliotheque: progress as a locator in the text, not a time.
  * Ordered collaborative playlists by a sequence CRDT (Fugue, in [specifications](docs/specifications/README.md)).
