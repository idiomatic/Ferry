# Development

Unbuilt work, open questions, and known issues (accepted limits are [AGENTS.md](AGENTS.md)'s `Limit:` lines), in the terms [AGENTS.md](AGENTS.md) defines; each item moves there when it ships, and how work is done is its Practice. Measurements cited are in [ARCHITECTURE.md](ARCHITECTURE.md#measurements); Ferry's plans are in [its DEVELOPMENT.md](../ferry/DEVELOPMENT.md), Freight's in [its own](../freight/DEVELOPMENT.md).

## Routine

In [the monorepo's Routine table](../DEVELOPMENT.md#routine).

## Findings

From the code review of 2026-12-03 since `62d8453` (the moves of what the apps shared into Ferry and Freight), by severity; each to fix, or to accept as a `Limit:` where it applies.

* **Medium: closing during a load marks every remaining copy lost:** [PlaybackSession.swift:148](apple/Cinematheque/Shared/Playback/PlaybackSession.swift:148): after `close`, `ready` returns false at once, and `Failover.start` keeps going because only cancellation stops it, and the Mac's `begin` runs in a Task nobody cancels ([PlayerView.swift:363](apple/Cinematheque/macOS/PlayerView.swift:363)). For each remaining copy it calls `replace` on the closed player and `note(.lost)`, which calls `library.raceLost`, so copy racing puts healthy servers last "a while". The old loop returned at `closed`. Fix: have `load` return a value that means "stop" (or check `closed` before `replace` and skip the note), or cancel the task running `prepare` in `close`.
* **Medium: a kept item with no fetchable copy now fails every reconcile:** [keep.zig:447](core/src/keep/keep.zig:447) `planNow` goes through Freight's planner, which counts such a file `missing`, and `download.reconcile` reports it as failed (`NoSuchKey`); [Library+Downloads.swift:436](apple/Cinematheque/Shared/Library/Library+Downloads.swift:436) then says "Downloading failed: …" after every pass, and it stays in Settings, while before the move such a file was skipped silently (`path orelse continue`). AGENTS.md's What a device keeps doesn't say a wanted item or a next episode with no copy fails, nor what the person can do; Freight's Files bullet does. Either say so in AGENTS.md (and give the players words for `NoSuchKey` here: "a video wanted has no copy left to download"), or leave next episodes' missing files out of the failure count.
* **Low: the explainer chain is written twice:** [main.zig:88](cli/src/main.zig:88) `explain` repeats the frame's private `explainBy` (the app's, then Freight's, then Ferry's, else the name) for [setup.zig:79](cli/src/web/setup.zig:79). If the chain changes in one place, the other falls out of step. Fix: make the frame's function public (`fcli.explain(&app, err)`) and call it.
* **Low: a repeated `--skip` silently keeps the last one:** [commands.zig:216](cli/src/commands.zig:216) reads `--skip` with `get`, now that the frame keeps repeated options. Phonotheque's takes every one. Fix: refuse a repeated single-valued option (`Usage`), or say in usage that only one is taken.
* **Low: A failed read of the cover's shape now throws away the whole description:** In [mp4.zig:87](core/src/art/mp4.zig:87), `jpeg.size(try w.bytes(...)) catch null` puts the `try` on the range read, so any failure fetching the cover's first MiB fails `keep`, and every item already read is lost along with the shape. Failures include a network error, `ServerUnavailable`, or `Malformed` once the window's 16 MiB is spent. Before the move, the shape came from bytes already in memory and could only come out null. A network failure is retried at the next crawl, but `Malformed` records the file as unreadable. **Fix:** `if (w.bytes(...)) |b| jpeg.size(b) catch null else |_| null`, and test a cover whose range fails.
* **Low: `recovering` is overwritten without a cancel:** [PlaybackSession.swift:290](apple/Cinematheque/Shared/Playback/PlaybackSession.swift:290): troubles on two different items (the current one and one the player dropped as failed) each start a Task, and the second replaces the first's handle. `close` then can't cancel the first, and `Failover.failOver`, which no longer checks `closed`, could wait in its 5-second loop forever, holding the session (inferred, needs the race). Fix: `recovering?.cancel()` before assigning, or check `closed` in `load`.
* **Low: `Reach` hears this device's sources only when the source list changes:** [Library.swift:322](apple/Cinematheque/Shared/Library/Library.swift:322) updates `Reach` inside `if repos != sources`, so if `status?.device` is nil the first time (before the suite says it) and the sources then don't change, this device's own folders stay refused for covers (inferred). Fix: update `Reach` on every apply, or whenever `status` changes too.
* **Low: downloads now come from other devices' downloads, unrecorded here:** [keep.zig:58](core/src/keep/keep.zig:58) plans through Freight's `Resolver`, which includes every source but this device's downloads; the planner before the move left out every device's downloads (and devices away) on purpose, "which a player knows it has (and another can't be sure is awake)". The iPhone and Apple TV serve only while at the front, so their copies are often dead URLs tried in record order beside a NAS's. Freight's AGENTS.md says it; Cinematheque's What a device keeps doesn't, and no Cinematheque test covers it. Record the choice in AGENTS.md (or a `Limit:`), and order servers' URLs before devices' downloads (in Freight's `fileOf`).
* **Low: a declined source comes back from `cq_crawl` as failed:** [art.zig:969](core/src/art/art.zig:969) maps every outcome but away to `.failed`, so `cq_crawled` has no way to say declined; the Mac's [Library.swift:751](apple/Cinematheque/Shared/Library/Library.swift:751) then says Refresh Library failed each time, while Sources says "Not looked through" and the count leaves it out (the Mac's wording inferred). [include/README.md](core/include/README.md)'s `cq_crawl` row doesn't say which outcome a declined source gets. Give it its own (`CQ_SKIP_DECLINED`, or an outcome), or document `FAILED` with `UnknownQualitySetting` and have players leave it out of a refresh's failure.
* **Low: `Video` recovered by casting the planner's context:** [keep.zig:251](core/src/keep/keep.zig:251) and [:453](core/src/keep/keep.zig:453) `@ptrCast(@alignCast(p.items.context))` to reach the `Video` that `planner` hid; a change to what `planner` passes breaks it silently. Have `planner` return the `*Video` beside the `Planner` (or keep both in one struct).
* **Low: a declined cause this build doesn't know is shown as its identifier:** [views.zig:153](core/src/views/views.zig:153) `causeReason(d.cause) orelse d.cause` puts another build's error name ("SomeNewSetting") in front of people, though Freight's AGENTS.md says the app says it in words. Fall back to words ("a newer device set something this one can't read: update it").
* **Low: the keep move's behavior changes are untested here:** [keep_tests.zig](core/src/keep/keep_tests.zig) and [keep.zig](core/src/keep/keep.zig)'s tests cover none of: an item held here alone kept, an item with no copy counted missing, another device's downloads planned from, or a size's `needed` judged by this device's own records (equal size); Freight's fake-app test covers some, not through video's items.

From the code review (since `e287964`) and the security audit (since `32ae7c0`) of 2026-12-03, by severity; each to fix, or to accept as a `Limit:` where it applies.

* **Medium: a failed move can remove another source:** [Library+Sources.swift:51](apple/Cinematheque/Shared/Library/Library+Sources.swift:51) removes the new URL's source even if it existed before the move.
* **Medium: a move's crawl can run before its add is written:** [Library+Sources.swift:42](apple/Cinematheque/Shared/Library/Library+Sources.swift:42): `write` queues while the writer's busy, so the crawl finds no source and the move fails during a refresh (inferred).
* **Medium: a long stall reloads every 10 seconds without end:** [Failover.swift:212](../freight/apple/FreightKit/Sources/FreightKit/Failover.swift:212): `CopyWatch` counts a stall's checks only while it lasts, and a reload ends it, so a copy that answers but never plays is reloaded again and again (inferred).
* **Medium: a pause during failover is ignored:** [PlaybackSession.swift:253](apple/Cinematheque/Shared/Playback/PlaybackSession.swift:253): nothing's saved, and playback resumes against it.
* **Medium: the inspector stats folders on the main thread:** [Library+Sources.swift:245](apple/Cinematheque/Shared/Library/Library+Sources.swift:245)'s `onDisk`, from [InspectorView.swift:644](apple/Cinematheque/macOS/InspectorView.swift:644), per copy per quality each redraw; a hung share blocks it. Cache volume locality off the main thread (or use Freight's, its findings).
* **Medium: copies' URLs aren't held to http(s):** [Playback.swift:71](apple/Cinematheque/Shared/Playback/Playback.swift:71); FreightKit's [Failover.swift:147](../freight/apple/FreightKit/Sources/FreightKit/Failover.swift:147) plays http(s) only where `Reach` allows, but any file as a download, so a member's `file://` copy would be read and probed, against Trust (whether the core filters schemes inferred).
* **Medium: episode details stop at the text budget, looking done:** [long.zig:199](core/src/capi/long.zig:199): `cq_describe_all` runs under 16 MiB a source and reports no `waiting`, and nothing resumes it (the effect on the Mac inferred). Report what's waiting, and resume at the next sweep.
* **Medium: no test that a change without Ferry's request header is refused:** [web.zig:414](cli/src/web/web.zig:414).
* **Medium: no tests of the changed Swift:** `moveServer`, `ByteColumn`, `downloadKeys`, `DownloadRow.all`; the pure parts at least could be.
* **Low: the text budget can be passed:** [art.zig:606](core/src/art/art.zig:606) checks at pick and charges at finish, so 16 jobs may add some 1.5 MiB past "at most" (inferred); [art.zig:389](core/src/art/art.zig:389) charges another file's texts to the job's source.
* **Low: an import can fail after it has written:** [carry.zig:94](core/src/carry/carry.zig:94): Ferry's batch and Freight's URL checks run as it writes, though SECURITY.md says a bad export's refused before anything's written (inferred); and sources' settings aren't in base64 as AGENTS.md says ([carry.zig:62](core/src/carry/carry.zig:62)).
* **Low: `cq_quality_short_names` untested in C and unspecified:** [browsing.zig:60](core/src/capi/browsing.zig:60).
* **Low: past 256 unreachable devices none is logged:** [web.zig:320](cli/src/web/web.zig:320), with no Limit.
* **Low: `stopServing`'s background task has no expiration handler:** [Library+Sources.swift:426](apple/Cinematheque/Shared/Library/Library+Sources.swift:426).
* **Low: revealing a download can land on a tile a search hides:** [Browser+macOS.swift:252](apple/Cinematheque/macOS/Browser+macOS.swift:252).
* **Low: disabled without saying why:** New List from Downloads ([Browser+macOS.swift:311](apple/Cinematheque/macOS/Browser+macOS.swift:311)) and the source sheet's Save (FreightKit's [SourcesPane.swift:213](../freight/apple/FreightKit/Sources/FreightKit/Mac/SourcesPane.swift:213)).
* **Low: the season key's format written twice:** [Library+Downloads.swift:210](apple/Cinematheque/Shared/Library/Library+Downloads.swift:210) and [DownloadsPane.swift:152](apple/Cinematheque/macOS/Settings/DownloadsPane.swift:152).
* **Low: `DownloadRow.all` recomputed each redraw:** [DownloadsPane.swift:15](apple/Cinematheque/macOS/Settings/DownloadsPane.swift:15), C calls on the main thread.
* **Low: a misleading comment:** [SettingsList.swift:282](apple/Cinematheque/macOS/Settings/SettingsList.swift:282).
* **Docs: the collaborative-playlists plan predates Ferry's design:** [its plan](#next) admits `lists/<owner>/<id>` writes by a `mode:` log; Ferry shipped `lists/<member>/c/<owner>/<id>`. Rewrite it as the apps' UI for Ferry's collaborative lists.
* **Docs: the design sketches are unreadable in dark mode:** [docs/design](docs/design/home.svg)'s `home.svg`, `tiles.svg`, and `flow-*.svg` draw dark text with no background or `prefers-color-scheme` rules.
* **Docs: Mac Settings' changes lack changelog lines:** some 30 commits since `32ae7c0` (Login Items' lists, Finder-style renaming, Leave moved to Devices, a server's address in its sheet, downloads in Settings).

## Next

* **C prefix `cq_` to `ciq_`,** with Phonotheque's `pq_` to `phq_` in the same commit, once a search of C libraries an app may link (system SDKs, Homebrew, Debian's and Alpine's packages) finds neither taken; `cq_` and `pq_` (libpq's, PostgreSQL) are. Only the C interface's names (functions, types, the header's), never stored data or the device scheme `cqdevice`.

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
  * Tests reaching this Mac by its `.local` name (Freight's copy racing, [cli/test.sh](cli/test.sh)'s discovery) skip, saying why, while mDNS doesn't answer for it, as after VMs come and go.
  * Local Network privacy blocks the command-line app as a launch agent or when started by another app (`HostUnreachable`); Terminal, SSH, and system daemons are exempt (TN3179). The fix is a signed app bundle whose `Info.plist` says why; until then, test devices run in Terminal.
  * The Mac app, after its Bonjour types changed (`_cinematheque._tcp` to `_ferry._tcp`), was refused advertising at its usual DerivedData path (DNS-SD -65555, `NoAuth`, now logged), though the same build anywhere else advertised; restarting, re-registering with Launch Services, and removing and re-allowing its Local Network row didn't help. What did: remove the row, build and run with [Info.plist](apple/Cinematheque/Info.plist)'s `#if TVOS` block taken out, allow Local Network, restore the block, and run again. Which step mattered is unknown.

## Sync and sources

Plans for syncing and devices' protocol are [Ferry's](../ferry/DEVELOPMENT.md), for sources [Freight's](../freight/DEVELOPMENT.md). Cinematheque's own:

* **Pairing:** by address in the apps, for a device off the network; a QR code for a phone.

## Players

* **Chapters:** Freight's MP4 reader gives a file's Nero chapters (`chpl`, which FFmpeg writes), read and dropped as describing runs. Kept as an item's `chapters` (`<ms>\t<title>` a line, as Phonotheque keeps a track's `markers`; a new field, synced, so a design to settle first), players would show them as the system's players do: the Apple TV's and iPhone's `AVPlayerViewController` by `AVNavigationMarkersGroup`s (`navigationMarkerGroups`, its info panel's Chapters), the Mac's as a chapter menu beside the quality picker and its ⌥⌘← and ⌥⌘→, and the web client by a `<track kind="chapters">` of WebVTT the server makes.
* **Platforms:** Linux, Windows; later Wayland. The iPad, a layout of its own (a sidebar, as the Mac's), as it runs the iPhone's.
* **Web client** (built for a browser on the server's computer), to come:
  * **Browsers elsewhere as devices:** one shows a code, a member's device adds it as its person's or someone new's, and it's a device with keys, a stream, and progress, known by an `HttpOnly`, `SameSite=Strict` cookie. Its keys stay on the server (simple, but a sniffed cookie acts as it until removed) or in the browser (requests signed, but 1,000 to 2,000 lines of JavaScript Ed25519 and CPace, and the person's seed in browser storage). Either way, one replica must host several people's private streams.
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
* **People:** tvOS profiles as people (`runs-as-current-user`), each a device of its own person, joining as someone new's by another member's device entering its code in People, as one profile's app is terminated while another's runs; they catch up through other devices. To check: whether the app group container is per profile, and whether the simulator switches profiles. Without profiles, see Who's watching under [Players](#players).
* **Icon:** real artwork for the placeholders (the Mac's too, and tvOS's layered assets and Top Shelf), from [draw-icons.swift](apple/draw-icons.swift).

## Storefront

For [the storefront](storefront/README.md):

* **Issue templates** (a bug's device, version, and steps; a request), kept in `storefront/templates/` and copied into the storefront's `.github/ISSUE_TEMPLATE/` by the storefront workflow, which a workflow's token may change.
* **Badges** under the title: this repository's build, and the storefront's latest release.
* **A page** (GitHub Pages, from the same README), once there's more to say than a README holds.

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
  * Ordered collaborative playlists by a sequence CRDT (Fugue, in [Ferry's specifications](../ferry/docs/specifications/README.md)).
