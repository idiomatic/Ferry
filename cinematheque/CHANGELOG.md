# Changelog

All notable changes to Cinematheque are recorded here.

## Unreleased

* The Mac's status bar is fixed below the grid, as Finder's, never over it nor fading: the counts centered, in Finder's small type, what runs at its right; hidden until View › Show Status Bar (⌘/) shows it, sliding up from the window's foot as the grid shrinks, kept across launches.
* The Mac's inspector always shows, with no toggle, not even collapsed by dragging its divider past its least, 331 points wide at first (two grid columns), resizable from 200 to 520, its lines shortened with "…" where it's narrow (the whole as their help) rather than wrapped, and Play its symbol alone where its words don't fit; the library window is at least 1033 points wide, room for the sidebar, the grid's three whole columns, and the inspector.
* The Mac's About window says who holds its copyright, links the app's storefront, and names its license.
* Fixed: the Mac's inspector couldn't be dragged narrower while it showed a series or a season, whose square cover held it at its width (FerryKit's fix).
* Playing in the Mac's library window keeps its toolbar, over the picture and shown with the player's controls, holding only Back, a chevron in the system's glass as Finder's back button, and what's playing as the window's title, so the Window menu names it; the toolbar fades out with the fade to black and its items change only under the black, so the library never moves in sight (it had jumped as the toolbar hid and came back), and leaving fades from black to the library rather than cutting to it.
* `zig build run-mac` and `zig build run-sim` build and run the Apple apps from the command line, on the Mac or in a simulator.
* [tools/screenshots.sh](tools/screenshots.sh) grabs a window's corner 1 point in, not 8, so it can't land on a scroller at the window's foot and scroll instead of resizing.

## 0.1

* The web client plays on through the series, as the apps do: past a season's last episode into the next season's, to the series' last (not into specials, nor from one movie's version to another), passing over an episode none of whose copies loads; the page it leaves to is the season it stopped in.
* Fixed: a source moved to another address left its titles without covers until the next look for new videos; they show at once now, and that look carries them to the new address without reading them again.
* Fixed: a cover was fetched from one copy alone, so a title showed none where that copy was out of reach (another device's source at this device's own network, say) though another source held the same file; the apps and the web client try up to 3 others in turn.
* Fixed: `sync` to a port that isn't a device's (the web client's, say) waited for good; it says within seconds that nothing answered in time, or at once that what answered isn't a device's (Ferry's fix).
* [tools/screenshots.sh](tools/screenshots.sh) records the loop again: it clicks Movies, not Watching, syncs the paired device at the port `serve` prints for syncs, and gives both devices the mock's media at an address both may reach; it runs the Mac from the developer's `ferry-macos` layer when there is one, and takes a ready mock library from `CINEMATHEQUE_MOCK`.
* Releases name the commit they're built from, and each file carries signed build provenance, which `gh attestation verify` checks (the storefront's README says how).
* Security: Play in VLC hands VLC only a copy Apple's players would be given, the first another device's source doesn't put at this device's own network (loopback, link-local); with none, VLC isn't opened.
* Security: the command-line app's `serve` without `--port` stops if port 8008 is taken (`error: port 8008 is in use…`, exiting 1), rather than serving on another port, as a bookmarked `localhost:8008` would reach whatever holds it, perhaps another user's look-alike page; give `--port` to serve elsewhere.
* The Mac's sharing switch moved to Settings › Sources, where it shares only this Mac's folders and downloads on your network (Share this Mac's folders and downloads on your network, on by default); off, only this Mac plays them, and other devices show them away. Catching up with your other devices no longer has a switch: every device serves it while Cinematheque is open, so the Mac's Devices section and the iPhone's and Apple TV's Share While Open are gone. If you'd turned sharing off, your folders stay unshared.
* A device's shared folders and downloads are read without a token, as a NAS's are: anyone on the network who reaches their port can read them, as can the command-line app's `serve --media`, refused only by a host another site could take; VLC is handed a copy's plain URL. A device on this version reading folders served by an earlier one, which still demands a token, can't until that device updates too.
* Fixed: the command-line app's logs showed what they quoted (a path, an address, a title) as given; they're shown as its output is, by Ferry's `ferry.cli.logFn`.
* Fixed: on the Mac's Downloaded shelf, a coming season's ring deleted its episodes already here; it now stops only what's coming (the series' choice becoming Nothing, as choosing Nothing does), leaving what's here.
* The Mac no longer stalls for a moment each second while downloading a long series: what's downloaded and coming is read off the main thread.
* Watching is first in the Mac's sidebar, and the web client's, above Movies and Series, as it's where watching resumes.
* The Apple TV opens with focus on Continue Watching's first title, as Apple's TV app opens on Up Next, rather than on Movies; with nothing to continue, it opens on Movies, and once moved, it's left where it is.
* Playing on no longer stops one season past where it began: it goes on through every later season to the series' last episode (not into specials), then the player leaves. Each next episode is chosen as the one before starts and handed to the player ahead, alone, so it begins without a gap; one with no copy this device may play from is passed over. The Apple TV's info panel shows each episode's own season's cover.
* Fixed: on Linux, a second `serve` started with another, both wanting the web client's port 8008, could fail ("error: Unexpected") rather than taking a free port (Ferry's fix).
* The Mac's ⋯ on a movie's or season's details, and an item's or tile's context menu, show what's downloaded in Finder again, at once as it comes, and a folder of this Mac's too: a file was looked for with its copy's token in its name, so never found.
* The Mac's Downloaded shelf shows what's coming from the moment it's asked for (waiting its turn or for room, or under way), not only what's here: its cover dimmed, as the Home Screen dims an app downloading, with its download's ring over it, spinning while it waits and filling as it comes; clicking the ring stops it, taking it off the shelf. It brightens once it's all here.
* Fixed: playing on past a season's last episode went nowhere, the Apple TV and iPhone players left spinning over nothing; it now goes on into the next season's episodes, and once there's nothing next, the Apple TV's and iPhone's players leave, as the Mac's did.
* The Mac's inspector's season download is a round control by its Lists star and watched circle, as a movie's: clicking it opens the series' choice (Nothing, Next, Next 3, Next 10, All, with sizes, one that wouldn't fit warned of, then Delete Season's Downloads, or Cancel while none's here, then the space available); a ring spins while chosen episodes wait and fills as they come, a filled arrow once they're here. The details line says the choice and its size ("Next 3 · 4.2 GB", Nothing unsaid), an orange line beneath if it won't fit, and the ⋯ at its end holds Show in Finder (or Open in Browser), in place of the pop-up, gauge, and buttons.
* The Mac's inspector shares its layout with Phonotheque's book page: the name in Title bold; a movie's download is a round control by its Lists star and watched circle: an arrow to download, a ring filling as it comes (clicking it stops it), a filled arrow once it's here, clicking it opening Delete Download; its size ends the details line, and a ⋯ at that line's end holds Show in Finder (or Open in Browser).
* The Mac's status bar is FerryKit's, shared with Phonotheque, as it was; what it says of what runs shows whole in its tooltip when it's cut short.
* The Mac's context menus leave out what can't act, rather than dimming it: a list's Download All and Delete Downloads, Downloaded's New List from Downloads, a quality already on this Mac in a download's menu, and Settings' Show in Finder and Open in Browser where they can't.
* The Mac's Settings › Downloads says Delete Download for a movie, Delete Downloads for a season of several episodes.
* An episode whose file's name ends "(Part 2)", the second of a story told in two episodes, is "Episode 13" to players ("Play Episode 13"), not "Episode 13, Part 2": a part is named as such only beside another of its episode or version.
* Removing one of your devices asks first, on every platform, saying it comes back only by joining again, as removing someone does.
* Fixed: this device's own folders' covers could stay refused until the source list next changed, if its sources were read before it knew its own ID.
* Saving a server's address adds a trailing `/`, as Phonotheque does; context menus' Show in Finder and Open in Browser say why where they're off.
* Fixed: a copy that failed while its server was being checked after an error or stall stayed failed, playback silent, if the server answered.
* A source declined (its quality a newer device's) is no longer reported as a failure by Refresh Library on the Mac, iPhone, and Apple TV, nor by `crawl` (it says why on stdout, exiting 0) or the web client's refresh: `cq_crawl` gives it as `CQ_CRAWL_DECLINED`, its reason's name in `error`; a reason another build gave that this one doesn't know is said in words ("a newer device set something this one can't read"), not by its name.
* A cover whose first bytes fail to come while describing no longer loses what was read of its file: its shape is left unknown.
* `sync` says a device that failed in words on stderr, not by its error's name on stdout, and exits 1 if `sync URL`'s device failed, or every device.
* A video asked to download on the Mac with no copy left on any source says so under Downloads, and what to do (delete its download, or wait for its source to come back), not "Downloading failed: no such key".
* Covers and copies' checks no longer follow a server's redirect to another address.
* Saving a server's sheet in Settings › Sources with its address typed differently no longer removes the source; moving a server to an address another source has is refused, saying so, rather than overwriting that source's settings and, if the new address couldn't be reached, removing it.
* Closing the player while it loads stops loading there, so copy racing no longer puts the item's remaining copies' servers last; and closing cancels every copy's failing over under way, not only the last begun.
* Playing checks every queued item's copies before the player's handed any, so a copy at another device's source at this device's own network is never loaded, even as an item's only copy or the next in a season.
* The command line's commands about libraries, devices, sources, crawling, and syncing are Ferry's and Freight's, shared with Phonotheque. With them: a command line that isn't one prints its synopsis on stderr, not stdout (still exiting 2), and stderr shows control characters as `?` too; `library create [NAME]` names the library; `member list` shows each member's name; `source list` shows each source's copies and last crawl here; `source show` its name, if it has one; `source move SOURCE URL` moves a source, crawling the new address before the old goes; `download list`, `download folder DIR`, `download want TITLE [--quality QUALITY]`, and `download remove TITLE` keep titles, seasons, and episodes on this device; an ID that isn't one says "that isn't an ID (64 hex digits)"; `source add` and `source set` refuse `--quality` or `--skip` given twice (exit 2); output shows C1 control characters and bytes that aren't UTF-8 as `?` too. [usage.txt](cli/src/usage.txt) is help's head, each command's usage beside it in code.
* Downloads are planned by Freight's planner, video giving only which quality's copy each item's file is and which it keeps: an item's file now comes from any source but this device's downloads (another device's downloads too, tried after servers', as a phone's or an Apple TV's serve only while their app is at the front) and races only copies of its size; an item whose copies are all away is wanted and counted in sizes (waiting, unsaid, as before), and one wanted by hand with no copy anywhere fails saying so, a next episode with none passed over; what's still needed is judged by this device's own records of its downloads.
* Describing reads MP4s by Freight's reader, shared with Phonotheque: about 2 range requests a file where it took 7 (each fetching 64 KiB, a cover's shape from its first MiB), a file's fetches 16 MiB at most, its atoms 256 a level and 1,024 in all; a `meta` in QuickTime's form (no version and flags) and a 20-byte `mvhd` are read too. Titles, covers, and durations are as before.
* Playing tries no copy at another device's source at this device's own network (loopback, link-local), as it starts or as a copy fails over, so the player is never handed one; failing over across copies is FreightKit's, shared with Phonotheque.
* Settings › Sources shows a source this device declined to crawl, as its quality is a newer device's, with a warning and "Not looked through" (why, "a newer device set its quality: update this one", in its help and on its page), on the Mac, iPhone, and Apple TV, not counted among those that couldn't be reached.
* Settings' panes, pairing, confirmations, and covers' fetching are FerryKit's and FreightKit's, shared with Phonotheque. With them: a cover isn't fetched from another device's source at this device's own network (loopback, link-local), nor kept if it came short; a code pasted on the iPhone or Apple TV adds its device once; and sizes show zero as "0 KB" (the inspector's, Downloads' total, and the space kept free), never "Zero KB" or "0 bytes".
* Each source's last crawl is noted by Freight's crawl itself, as its listing ends, no longer by Cinematheque's: a failure filing what it found (this device's storage) no longer shows the source as failed; a source whose quality a newer device set isn't crawled, its last crawl noted as declined (Freight's `declineSource`), so Sources still says to update this device. `crawl` says each source that failed on stderr, by its address and why, the rest crawled still, then fails; `source show` says how this device's last crawl of it went (`last       failed (Unreachable: ConnectionRefused)`, `last       declined (UnknownQualitySetting)`).
* On the Mac, search stays over the grid as the inspector opens and closes, no longer flashing into the inspector's toolbar; toggling the inspector gives the keys to the covers, and ⌘F returns them to search.
* A device that can't save its name and model says so in those words, not "Couldn't describe this Mac".
* Describing a source's files writes at most 16 KiB a text and 16 MiB in one crawl, its other titles described on its next, as `crawl`'s summary counts; and it holds each file's tags only until they're read, not until the title's done.
* Search sits by what it filters: the Mac's field floats at the grid's top, not in the window's toolbar; the iPhone's Search tab shows its field atop the covers, always.

The first release: local-first video libraries, shared among a person's devices and the people they admit, with no central server.

### Library and sync

* A library's titles, descriptions, and each person's progress and lists replicate among its devices through [Ferry](../ferry/AGENTS.md), so every device works offline and catches up when it reconnects; running devices keep links open, so a change shows on the others in a second or two. The iPhone, iPad, and Apple TV share only while at the front, stopping as they go to the background, before the system suspends them.
* Refresh Library syncs first, then crawls, so what others found arrives described; a refresh not asked for skips a source any device crawled within the library's interval (Manually, every hour, 3 hours, day by default, or week), sparing a NAS's disks. Refresh Library Fully (`crawl --full`) lists every folder afresh, for files retagged in place.
* Names are read the way Plex, Jellyfin, and Kodi lay them out, and as downloads name them: years, editions, parts, `S01E02`, `1x02`, air dates (a season a year, named by its year), season folders, specials, and yt-dlp's IDs; hidden files are never videos.
* Describing reads covers (sidecar images, else an MP4's own, by range requests) and MP4 metadata (descriptions, genres, release dates, sort names, episodes' titles and lengths), across sources, titles on screen first; the Mac's File › Get Episode Details names every episode ahead of time.
* `export FILE` and `import FILE` carry a person's progress, watched marks, lists, and the library's sources to another library.

### Sources and copies

* A source is anything serving videos over HTTP: a NAS or web server, a Mac's folders and downloads, or the command-line app's `--media` folder. Static servers run no Cinematheque code.
* A file's quality is its source's, if named, else the nearest its name or folders say (`Video/TV Shows/1080p/30 Rock/…`), shown by short names ("4K HDR"); a source can skip names with a prefix.
* Playing races the chosen quality's copies, the first to answer winning, and falls back to its others, then the nearest lower quality, mid-play too, from where it was (a download deleted from the Mac serving it), waiting while no copy answers (a Mac not sharing) and playing on once one does, but leaving, saying so, at a next episode none of whose copies answers; a folder that's gone (a drive unplugged) is marked unavailable at once, its titles dimmed, and comes back as it does.
* An MKV or ISO, which Apple's players can't play, opens in VLC if it's installed ("Play in VLC"), on the Mac, iPhone, and Apple TV.

### Browsing and playing

* Every player shows the core's shelves (Home or Watching, Movies, Series, Lists, Watched, and Search), sortable by title, release, date added, date modified, or last watched, kept per shelf; tiles show covers in their own shapes, a series by its season to watch, with progress and marks (a blue download arrow, a yellow star, a green check) alike everywhere.
* Play picks the same item on every device (the latest in progress, else the first unwatched after the last watched); Start Over, before Resume, starts over; playing fades in and out, resumes 4 seconds early, saves progress every 10 seconds, and goes on to the next item.
* **Mac:** a sidebar of shelves and lists, a grid whose Series shelf opens a series' seasons on a band below its row, an inspector to play and download from, full keyboard control, playing in the window or one of its own with QuickTime Player's keys, and a status bar in place of alerts.
* **Apple TV:** a home page of sections, Continue Watching, and a row per list; title pages over a blurred backdrop; Play/Pause on a tile plays it; the display switched to each video's frame rate and range; and a Top Shelf of Continue Watching and lists.
* The Apple TV's main thread is left to the interface: serving starts and stops, title pages' details (`cq_title`, any thread now) and their comparing, and the Top Shelf's drawing and writing (once a change) are off it; Settings' Refresh Library leaves its list in place, its progress in the corner's status.
* **iPhone and iPad:** a tab bar of Home, Movies, Series, Lists, and Search, title pages, and full-screen playing; the iPad runs the iPhone's interface, in every orientation.

### Lists and progress

* Progress is per person and item, private to them; watched is set in the last 5% or by hand, and Mark as Unwatched forgets where one stopped.
* Lists: a Watchlist, and any others, made, renamed, and deleted on every player; a list holds movies and seasons, and can be shared, read-only, with everyone in the library.
* A list can hold a title not in the library yet (`want add`), shown dimmed as "Not in library" until a file named alike arrives.

### Downloads

* The Mac downloads a movie, a season, or a series' next 1, 3, or 10 episodes (or all), as they're watched, into `~/Movies/Cinematheque` or a folder chosen, plays them first, and serves them to the library's other devices; sizes, and whether they'd fit, show before downloading.
* What one downloads stays until deleted; a series' watched episodes go once another source holds them alike, never the only copy; a download whose copies are away waits for them to come back. On the Mac, what's already in its folders on its own disks isn't downloaded again, its Download dimmed (a NAS's share mounted there still is). A list's context menu downloads all of it, or deletes its downloads, and Downloaded's makes a list of what's downloaded ("Downloads on firefly"), to download again should the app be deleted.
* The web client's Download brings a file to the browser's computer, through the server.

### Settings, pairing, and people

* A new device joins by a 6-digit code it shows, with Copy Code below it (but on the Apple TV); the member's device enters it in Devices as theirs, or in People as someone new's. No app shows or takes keys.
* Settings, on every player and the web client: names in place (on the iPhone, iPad, and Apple TV, yours on your page in People, this device's on its page in Your Devices), people, your devices (by kind's symbol and model, with when each was last seen), sharing, sources with their settings, the crawl interval, Refresh Library, and Leave This Library….
* Failures show as Mail shows them: a source that couldn't be reached says so in its row in Sources (a yellow warning and "Couldn't be reached", its reason on hover, a tap, or focus), one whose device is away says "Away", dimmed, each as this device last looked (kept on it across launches); Refresh Library says when this device last updated ("Updated 5 minutes ago · 1 source couldn't be reached"). The status line shows progress, and briefly a refresh you started that failed; nothing global to dismiss, and the Apple TV no longer shows a failure on every screen.
* A control that can't act now but may later stays in place, dimmed, saying why (Forget Watched with nothing watched, the web client's Add This Server's Folder once added, the Mac's File menu's list changes on another member's list); one that never acts there (removing yourself or this device, changing another's list in its menus) is left out, as before.
* Every member is equal: anyone may remove anyone, confirmed; a device removed learns so at its next sync, forgets the library, and returns to setup, saying why.

### Command-line app and web client

* `cinematheque`, for macOS and Linux: `NOUN VERB` commands over people, the library, members, devices, sources, titles, progress, and placeholders, and actions (`crawl`, `sync`, `serve`, `refresh`, `export`, `import`), [usage.txt](cli/src/usage.txt) its help; failures are said in words.
* `serve` shares the library and its `--media` folder, syncs, and follows volumes coming and going, leaving a library that removed it.
* The web client (`serve`, unless `--no-web`) sets up a library, browses and plays what browsers play, as the Mac's shelves on a wide window and the iPhone's tabs on a narrow one, each page at an address of its own, with Settings as the apps', names renamed in place by their pencils, lists named and renamed in place too (no dialog). Only a browser on the server's own computer (or through an SSH tunnel) acts as its person, unless `--permissive`.

### Privacy and security

* Devices sync in encrypted, signed sessions, advertise nothing of the library or its people on the network, and tell nothing to devices outside it; a member can't read another's private progress and lists, or take over their sources or downloads.
* Folders and downloads are served to the library's devices alone, by tokens only they can make; the web client and media answer only by a host no other site can take, so a site rebinding its name can't read them.
* The web client's every change carries Ferry's request header (`x-ferry-request`), and the server refuses one without it, so another site's page or form can't change the library through a visitor's browser.
* Another device's source at this device's own network (loopback, link-local) is neither crawled, raced, described, downloaded, nor relayed to a browser (files and covers), its row in Sources saying why; one this device added, or at a LAN's address, is.
* What servers and other devices send is bounded and checked (listings, metadata, covers, syncs, slow or silent hosts, and pairing's wrong codes), and the core is built with Zig's safety checks on (ReleaseSafe) for release.
* Every parser of what others send has a fuzz target ([SECURITY.md](SECURITY.md)), which, with a review of their callers, found two crashes, fixed: a title whose copy another device filed with no item, or with an item named by one letter, no longer crashes the app showing it, nor does a title key of another shape given to `title show` or the web client; the web client remembers at most 256 unreachable devices, freeing each as it answers again.

### Building and platforms

* One SwiftUI app for macOS 15+, tvOS 18+, and iOS 18+ (iPhone and iPad), on a Zig core with a C interface ([core/include/README.md](core/include/README.md)); see [apple/README.md](apple/README.md) and [cli/README.md](cli/README.md).
* One version for the apps and the command-line app, set in [build.zig.zon](build.zig.zon) (`0.1.0`, released as `0.1`), [Version.xcconfig](apple/Version.xcconfig) Xcode's copy, held to it by `zig build check`; `--version`, `/version`, and the Mac's About give it and the revision built from, by Cinematheque's own tags.
* Releases are to be published at the [storefront](storefront/README.md), `idiomatic/Cinematheque`, from this repository's tags (`cinematheque-v<version>`): the command-line app for macOS and Linux on aarch64 and x86_64, and the Mac app.
* CI builds and tests the core, the command-line app, and devices end to end on Linux and macOS, and the Apple app for macOS, tvOS, and iOS.
* The core exports a source's address as Freight's (`source_url`: a device's own source's, and where it's reached), beside Ferry's URLs (`url`).
* The core gives its device scheme (`cqdevice`) to Freight, not Ferry (`app.freight_app`; `cq_freight_app` for the apps to attach Freight to a collection, `freight_attach`).
* [tools/mock-library.sh](tools/mock-library.sh) makes a mock library, the same every run, for screenshots ([tools/screenshots.sh](tools/screenshots.sh)) and demos; Debug builds log slow work to `perf.log`.
