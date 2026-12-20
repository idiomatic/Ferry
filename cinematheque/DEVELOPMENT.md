# Development

Unbuilt work, open questions, and known issues (accepted limits are the `Limit:` lines in the docs [AGENTS.md](AGENTS.md) maps), in the terms its [Lexicon](AGENTS.md#lexicon) defines; each item moves into those docs when it ships, and how work is done is its [Practice](AGENTS.md#practice). Measurements cited are in [ARCHITECTURE.md](ARCHITECTURE.md#measurements); Ferry's plans are in [its DEVELOPMENT.md](../ferry/DEVELOPMENT.md), Freight's in [its own](../freight/DEVELOPMENT.md).

## Routine

In [the monorepo's Routine table](../DEVELOPMENT.md#routine).

## Findings

From the code review (since `e287964`) and the security audit (since `32ae7c0`) of 2026-12-03, and later reviews, audits, and screenshots, by severity; each to fix, or to accept as a `Limit:` where it applies.

* **Medium: a long stall reloads every 10 seconds without end:** [Failover.swift:269](../freight/apple/FreightKit/Sources/FreightKit/Failover.swift:269): `CopyWatch` counts a stall's checks only while it lasts, and a reload ends it, so a copy that answers but never plays is reloaded again and again (inferred).
* **Medium: a pause during failover is ignored:** [PlaybackSession.swift:399](apple/Cinematheque/Shared/Playback/PlaybackSession.swift:399): nothing's saved, and playback resumes against it.
* **Medium: the inspector stats folders on the main thread:** [Library+Sources.swift:236](apple/Cinematheque/Shared/Library/Library+Sources.swift:236)'s `onDisk`, from [InspectorView.swift:389](apple/Cinematheque/macOS/InspectorView.swift:389), per copy per quality each redraw; a hung share blocks it. Cache volume locality off the main thread (or use Freight's, its findings).
* **Medium: copies' URLs aren't held to http(s):** [Playback.swift:95](apple/Cinematheque/Shared/Playback/Playback.swift:95); FreightKit's [Failover.swift:183](../freight/apple/FreightKit/Sources/FreightKit/Failover.swift:183) plays http(s) only where `Reach` allows, but any file as a download, so a member's `file://` copy would be read and probed, against Trust (whether the core filters schemes inferred).
* **Medium: episode details stop at the text budget, looking done:** [long.zig:188](core/src/capi/long.zig:188): `cq_describe_all` runs under 16 MiB a source and reports no `waiting`, and nothing resumes it (the effect on the Mac inferred). Report what's waiting, and resume at the next sweep.
* **Medium: no test that a change without Ferry's request header is refused:** [web.zig:390](cli/src/web/web.zig:390).
* **Medium: no tests of the changed Swift:** `moveServer`, `ByteColumn`, `downloadKeys`, `DownloadRow.all`; the pure parts at least could be.
* **Low: the text budget can be passed:** [art.zig:606](core/src/art/art.zig:606) checks at pick and charges at finish, so 16 jobs may add some 1.5 MiB past "at most" (inferred); [art.zig:389](core/src/art/art.zig:389) charges another file's texts to the job's source.
* **Low: an import can fail after it has written:** [carry.zig:94](core/src/carry/carry.zig:94): Ferry's batch and Freight's URL checks run as it writes, though SECURITY.md says a bad export's refused before anything's written (inferred); and sources' settings aren't in base64 as [the command line's](cli/README.md#what-it-does) says ([carry.zig:62](core/src/carry/carry.zig:62)).
* **Low: Return after leaving playback beeps:** [PlayerView.swift](apple/Cinematheque/macOS/PlayerView.swift)'s `KeyedPlayerView` takes the keyboard, and nothing gives it back to the grid when it's gone, so Return doesn't play again until the grid's clicked (seen in a VM, 2026-12-10, before and after the toolbar's fade).
* **Low: the loop's Apple TV half doesn't resume:** [screenshots.sh](tools/screenshots.sh)'s `video`: `simctl openurl` of the Top Shelf link stops at tvOS's "Open in “Cinematheque”?" in the `Mockup Apple TV 4K` simulator, so its half shows Home alone (seen twice, 2026-12-16; the Mac's half plays).
* **Low: `cq_quality_short_names` untested in C and unspecified:** [browsing.zig:60](core/src/capi/browsing.zig:60).
* **Low: past 256 unreachable devices none is logged:** [web.zig:319](cli/src/web/web.zig:319), with no Limit.
* **Low: `stopServing`'s background task has no expiration handler:** [Library+Sources.swift:424](apple/Cinematheque/Shared/Library/Library+Sources.swift:424).
* **Low: revealing a download can land on a tile a search hides:** [Browser+macOS.swift:245](apple/Cinematheque/macOS/Browser+macOS.swift:245).
* **Low: disabled without saying why:** New List from Downloads ([Browser+macOS.swift:311](apple/Cinematheque/macOS/Browser+macOS.swift:311)) and the source sheet's Save (FreightKit's [SourcesPane.swift:222](../freight/apple/FreightKit/Sources/FreightKit/Mac/SourcesPane.swift:222)).
* **Low: `DownloadRow.all` recomputed each redraw:** [DownloadsPane.swift:17](apple/Cinematheque/macOS/Settings/DownloadsPane.swift:17), C calls on the main thread.
* **Low: a movie just downloaded isn't shown in Finder:** the inspector's detail lists its download's copy only once it's read again, so its ⋯ offers Open in Browser alone for a while after (seen in a VM, 2026-12-04; the Show in Finder button before it did the same, from the same copies).
* **Low: a misleading comment:** FerryKit's [SettingsList.swift:331](../ferry/apple/FerryKit/Sources/FerryKit/Mac/SettingsList.swift:331) (moved there from the app) says a footer button is as wide as its glyph, but its frame sets only its height.
* **Docs: the collaborative-playlists plan predates Ferry's design:** [its plan](#next) admits `lists/<owner>/<id>` writes by a `mode:` log; Ferry shipped `lists/<member>/c/<owner>/<id>`. Rewrite it as the apps' UI for Ferry's collaborative lists.
* **Docs: the design sketches are unreadable in dark mode:** [docs/design](docs/design/home.svg)'s `home.svg`, `tiles.svg`, and `flow-*.svg` draw dark text with no background or `prefers-color-scheme` rules.
* **Docs: Mac Settings' changes lack changelog lines:** some 30 commits since `32ae7c0` (Login Items' lists, Finder-style renaming, Leave moved to Devices, a server's address in its sheet, downloads in Settings).

## Next

* **C prefix `cq_` to `ciq_`,** with Phonotheque's `pq_` to `phq_` in the same commit, once a search of C libraries an app may link (system SDKs, Homebrew, Debian's and Alpine's packages) finds neither taken; `cq_` and `pq_` (libpq's, PostgreSQL) are. Only the C interface's names (functions, types, the header's), never stored data or the device scheme `cqdevice`.

* **macOS:** serving and refreshing in the background while the app isn't running (blocked by Local Network privacy; see Known issues), and signing for distribution. Icon under [Apple TV player](#apple-tv-player).
* **Choosing the external player** (VLC is built): per device, in Settings (kept in `local`). On the Mac, any app opening the copy's type (`NSWorkspace`, by bundle ID); on the iPhone and Apple TV, known link schemes declared in `LSApplicationQueriesSchemes`, shown if `canOpenURL` finds them, the first installed the default. Infuse's (`infuse://x-callback-url/play?url=`) and IINA's (`iina://weblink?url=`) are from memory, to check.
* **A person's own sources:** seen only by its person, so others in the library don't learn what someone watches. Everything crawling it writes (source, titles, items, copies, descriptions, covers' ranges, placeholders; a title's key alone says what it is) travels only on the private stream, so crawling, describing, views, and racing read a private overlay beside the shared catalog, merging a title held both ways. Other members' devices never crawl it. To decide: whether its server, reachable by anyone on the network, needs credentials; whether it can be shared with chosen members, as lists are; and that it's added only from one of its person's devices, as private streams sync only directly.
* **Playlists** (lists and Shared are built): a list's own order by hand, played through in order from where each entry was left. Each entry's place is a fractional index between its neighbors', merged last-writer-wins without a sequence CRDT.
  * **Collaborative:** every member sees and changes the list and its mode. Admission takes any member's write to `lists/<owner>/<id>` if the list was collaborative as of the write's clock, by the latest entry at or before it in the existing `mode:<random>` log, so devices agree however changes arrive. A write arriving before the change allowing it is turned away unclaimed, to come again next sync. A collaborator making it private hands it back to its owner and loses sight of it, so the menu says so first.
* **Companions** (after collaborative lists): outside programs working a list's placeholders (fetching a channel's videos, a library hold). Each is a member of its own, never a person's device (which would get the person's seed), working a list shared with it collaboratively; it syncs, reads `ferry_lists`' wanted entries (C interface or web API), and polls. Placeholders gain, beside the note:
  * **What's wanted:** a title, or an upgrade to a quality, met once a copy of it is crawled.
  * **Where from:** an address to fetch.
  * **Status:** the companion's last word ("On hold, 3rd in line"), in its own field, shown under Not in library.
  * **Matching:** a companion making the file names it from the placeholder's key (see [the guide](docs/guide.md#naming-your-files-and-folders)); one that only watches relies on the usual match.
* **Date Added by creation time:** files' creation times from this app's own server (in its `INDEX` and listings), better than modification times on a first crawl.
* **Showing it in the README** (hero, row of four, and loop built; see [tools/README.md](tools/README.md#screenshots)), always on the mock library, never anyone's own; to come, the hero scripted at a person's pace, so it looks used, not staged.
* **Heuristics review:** find rules fitted to one library's or the test data's quirks. Parser: Kodi compact codes from the enclosing folder, numberless files extending a series' name as specials, dots between digits. Short names: options only to tell two apart. Apps: a season of 1000+ as a year, nothing said of a lone first season, a series' year from its folder. Each stays only if it serves a deliberate convention ([the guide](docs/guide.md#naming-your-files-and-folders)).
* **Timers review:** every sleep, delay, poll, and debounce in the core, command-line app, web client, and apps either becomes the event it waits on (an `Io` future, a notification, an observation, a callback) or gets a comment saying why time is the right signal.
* **One structure, each platform's chrome** (mostly built): sketches, interpretations rather than mockups, are [the four](docs/design/home.svg), flows for [Apple TV](docs/design/flow-tvos.svg), [Mac](docs/design/flow-mac.svg), [web](docs/design/flow-web.svg), and [iPhone](docs/design/flow-iphone.svg), and [covers' shapes](docs/design/tiles.svg); their worded buttons become symbols with tooltips, but Settings'. Left:
  * **Apple TV:** an episode's (or a version's) row on a title page, pressed and held, showing a menu to mark it watched or unwatched, as a tile's does for a movie or season; a Top Shelf title pushed like any page rather than presented over the app (to try on a device).
  * **Mac:** Open in New Window for a title (context menu, Option-click); every action reachable by a button or the menu bar (to check). An idea: forgetting each finished title a week after it's watched, in place of Forget Watched…, if bulk forgetting proves its only use.
  * **iPhone:** its own setup (by code, as the Apple TV's), and checking downloading on a device (built and checked in simulators, 2026-12-18).
  * **Open:** acting on several titles at once (see [Bulk actions](#players)).
* **Nothing only in a context menu:** review the Mac, Apple TV, and web client so every feature (a list's renaming, sharing, and deleting; Lists on a tile; marking watched; downloads) has another way in; context menus stay as shortcuts.
* **Quality from the file itself:** a file whose name, folders, and source say nothing is Other; describing already reads `moov`, whose video track gives resolution, codec, and color. As quality is part of a copy's key, learning it on describing means re-keying the copy (or a range read per file at crawl time), and every device must name it alike from the same bytes.
* **Channels' playlists apart from their channels:**
  * **As a list** (preferred): each playlist a list of the channel's episodes in its order, nothing fetched twice. Needs lists of episodes, a list's own order (under Playlists), and the tool saying what each playlist holds: a sidecar file a crawl reads, or a list written through the C interface, as a companion would.
  * **As a series of its own:** a folder per playlist, numbered by place, but a video in two playlists needs a link or fetching twice.
* **Full crawls by themselves** (postponed, as Refresh Library lists every folder): an unasked refresh fully crawls a source not fully crawled in a week, catching files retagged in place without one asked for.
* **Linux:** running the command-line app there for real; release builds for Alpine (musl) and Fedora, as each links its own SQLite and Avahi.
* **Releases:** the Mac app notarized under a Developer ID; the others through TestFlight.
* **Next major release:** remove `CINEMATHEQUE_DNSSD` and `_cinemock._tcp` from `NSBonjourServices`, a stopgap for testing beside a live library.
* **Known issues:**
  * On the Mac, AVKit's floating controls sometimes stay shown after the pointer leaves the picture, also in QuickTime Player, whatever the pointer does after: to report to Apple; the [macOS README](apple/macOS/README.md)'s Limit goes when it's fixed.
  * Tests reaching this Mac by its `.local` name (Freight's copy racing, [cli/test.sh](cli/test.sh)'s discovery) skip, saying why, while mDNS doesn't answer for it, as after VMs come and go; on Linux, test.sh's discovery skips likewise where the system's resolver can't resolve it (no nss-mdns; musl, so CI's Alpine, always).
  * Local Network privacy blocks the command-line app as a launch agent or when started by another app (`HostUnreachable`); Terminal, SSH, and system daemons are exempt (TN3179). The fix is a signed helper app (a bundle whose `Info.plist` says why) running `serve` as a background service (`SMAppService`), Phonotheque's too, so a Mac without the app open is an [always-on device](docs/guide.md#an-always-on-device) past a login; until then, `serve` and test devices run in Terminal.
  * The Mac app, after its Bonjour types changed (`_cinematheque._tcp` to `_ferry._tcp`), was refused advertising at its usual DerivedData path (DNS-SD -65555, `NoAuth`, now logged), though the same build anywhere else advertised; restarting, re-registering with Launch Services, and removing and re-allowing its Local Network row didn't help. What did: remove the row, build and run with [Info.plist](apple/Cinematheque/Info.plist)'s `#if TVOS` block taken out, allow Local Network, restore the block, and run again. Which step mattered is unknown.

## Sync and sources

Plans for syncing and devices' protocol are [Ferry's](../ferry/DEVELOPMENT.md), for sources [Freight's](../freight/DEVELOPMENT.md). Cinematheque's own:

* **Pairing:** by address in the apps, for a device off the network; a QR code for a phone.
* **Reading back only what changed:** a reread computes every tile (`cq_tiles`: 6,050 tiles of 4,000 movies and 28,500 episodes take 0.9 s and some 50 MB in Zig's Debug, 0.13 s in ReleaseSafe, on a Mac), so `ReadPacing` spaces rereads during another device's crawl; Ferry's `changes` (keys changed since a version) could give the titles to recompute, the app merging their tiles, so a stream costs what it brings.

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
* **Matroska's metadata,** as the developer asked: an MKV's `Tags` (title, description, credits), `Tracks` (each's `Name` and `Language`/`LanguageBCP47`, for audio and subtitles as an MP4's), and attached cover art (`Attachments`), read by range as Freight's MP4 reader reads (EBML's element headers, the `SeekHead` to find them, `Cues` and `Cluster`s never read), with its own fuzz target; describing's version bumped so MKVs are read again once.
* **Who's watching:** a shared set-top player holds each of its people's private data, hidden while several watch.
* **Watching together:** together, titles all accept; apart, what others would avoid.
* **A series' summary elsewhere:** the Mac's inspector and the iPhone's pages end with Information, Size, Gaps, and Cast & Crew (`SummaryRows`); the Apple TV's (see [Apple TV player](#apple-tv-player)) and the web client's (which has it in its title JSON) don't show it yet.
* **Describing every episode** (deferred; unresolved): describing reads about one file a season, so a summary's counts and total running time show only where every episode was read ("From 39 of 211 episodes"); reading every episode's would give true counts and lengths, at the cost of some 15,000 more files read from a NAS once (the developer's library: about 21,000 episodes, 6,300 described) and a range request for each new episode after.
* **Bulk actions:** selecting several tiles in the Mac's grid (⌘-click, ⇧-click, ⌘A) and episodes in the inspector, for Delete Download, Mark as Watched or Unwatched, and Lists; and clearing watched marks of a selection, series, or season. Deleting only copies is confirmed.
* **Downloads** (built on the Mac, iPhone, and iPad), to come: Linux and Windows (Freight reads free space on macOS and Linux alone); moving files when the folder changes; downloading while the app is closed or in the background (`URLSession`'s background transfers, iOS's, handing Freight's plan to the system); a series' own quality rather than a device's; on the Mac, free space as iOS reads it (`volumeAvailableCapacityForImportantUsage`, counting purgeable space; FreightKit's `FreeSpace`) in place of `f_bavail`; the iPad's own layout of them, as it runs the iPhone's.

Open:

* **Linux and Windows players:** UI toolkit and playback engine. Explored in other projects.

## Apple TV player

To come:

* **Lists as a grid,** if a row per list proves unwieldy: square tiles as Music's playlists, each a 2×2 mosaic of its first four covers, held to rename or delete, New List last; the focused tile may cycle its covers, stopping under Reduce Motion.
* **Movies:** an alphabetical jump, filters by decade and genre, and Home's recently added.
* **Credits and summaries** on a title's page, as the Mac's and iPhone's (`CreditRows`, `SummaryRows`), not shared as they are: tvOS scrolls by focus, so text under the last focusable row is never reached, and a link a name makes each name a stop, a cast's dozen passed through to reach what's below. Likely the TV app's way: Cast & Crew a row of focusable people, each searching, and Information's blocks in one focusable row of columns, at the page's foot.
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
* **Other media:** apps of their own on [Ferry](../ferry/README.md), the core split from this one, on the terms in [its CONTRACT.md](../ferry/CONTRACT.md); video, its content type, stays here. Audiobooks first, as [Phonotheque](../phonotheque/README.md), in a suite of its own, `com.rbrian.phonotheque`, each app a device of its own on its own service and pairing types, its content type's prefixes clear of video's `t/` and `u/`.
  * **The split** of Ferry from Cinematheque (built, in the docs [AGENTS.md](AGENTS.md) maps and Ferry's), to come:
    * **Names suggested by the apps:** a device's name, which each app now describes to Ferry (`ferry_describe_device`), chosen in the apps (FerryKit, and the web and command-line apps' setup).
    * **The migration's code** going in the release after the one that migrates (Ferry's), and tvOS's Keychain item `com.rbrian.cinematheque.home` kept, should setup move into FerryKit.
  * **Music later,** as Discotheque, keyed `m/<album artist>/<album>/<year or ->/d1t03`: play counts and when last played per person (private, as progress), shuffle, queues, gapless playback; tens of thousands of tracks, each an item and copy, its first crawl writing as a TV library's does. **Books,** as Bibliotheque: progress as a locator in the text, not a time.
  * Ordered collaborative playlists by a sequence CRDT (Fugue, in [Ferry's specifications](../ferry/docs/specifications/README.md)).
