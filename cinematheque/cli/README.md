# Command-line app

The command-line app, `cinematheque`, for macOS and Linux, built on the [core](../core/README.md). It does everything a player does but play: it creates or joins a library, pairs devices, crawls sources, records progress, and serves and syncs with other devices. Run in the background, it's a library's always-on hub.

## Building

It needs [Zig](https://ziglang.org) 0.17 or later and SQLite (built into macOS; on Linux, your distribution's package). On Linux, finding other devices needs Avahi and its Bonjour compatibility library (`libdns_sd`; e.g., `avahi` and `avahi-compat-libdns_sd` on Alpine), and reaching them by their `.local` names needs nss-mdns (`libnss-mdns` on Debian, `nss-mdns` on Fedora); musl, Alpine's, has none, so there, add devices by address (`device add`).

From `cinematheque/`, whose [build.zig](../build.zig) builds the app with the core:

```sh
zig build cli --release=safe
cp zig-out/bin/cinematheque ~/bin/   # or anywhere on your PATH
cli/test.sh     # devices, a generated source, sync, and every command
```

`zig build gen` builds the test source's generator, and `zig build test` runs the app's tests with the core's, `title show`'s lines among them (a value's control characters, bidirectional override, bytes not UTF-8, newline, and tab filtered, on its line; a list of names on one). `cinematheque --version` prints the version [build.zig.zon](../build.zig.zon) sets (`0.1.0` as `0.1`), then what it was built from (`git describe`), its optimizing, and its Zig.

## Getting started

Create a library, add a source, and see what's in it:

```sh
cinematheque library create
cinematheque source add http://mediaunit.local/Video/Movies/
cinematheque crawl
cinematheque ls "All Systems Red"
cinematheque show t/m/all-systems-red/2017
```

`ls` prints each title's key; `show` prints everything about one: its versions or episodes, and where each copy is. What a source needs, and how to name files so titles are recognized, are in the [guide](../docs/guide.md#adding-videos).

## Data directory

Created on first use, at the [default](../core/README.md#identity-and-membership) unless `--data DIR` or `CINEMATHEQUE_DATA` names another, so one computer can run several devices, as [test.sh](test.sh) does. On macOS it's the Mac app's too, so both act as one device. It holds Ferry's files ([its library's README](../../ferry/src/library/README.md#libraries-and-collections)): this device's and its person's seeds (`identity`, `user`; on Linux, the default's in the suite's common directory), the library's creator (`library`), its membership (`membership.db`), and Cinematheque's collection of it (`collection.db`, with this device's own state in its `local` table). The seeds are secrets: anyone with the person's seed can act as the person. Don't copy a data directory to another device; pair it instead.

## Commands

`cinematheque -h` is the full help, built into the binary from [usage.txt](src/usage.txt) (its head) and each command's usage (`cinematheque source -h` for one noun's). The commands about people, devices, the library, sources, crawling, downloads, and syncing are [Ferry's](../../ferry/src/cli/README.md#command-line) and [Freight's](../../freight/src/cli/README.md#command-line), shared with Phonotheque's command-line app; titles, progress, placeholders, serving, and carrying are Cinematheque's. Options are named and may come anywhere. IDs are 64 hexadecimal digits; titles and items are keys as `ls` and `show` print them (`t/s/firefly/-/e/s01e01`); a source is its ID or URL. A failure prints `error:` and what to do on stderr, exiting 1, e.g., `error: this device has no library: create one (library create), or join one (library join)`; a command line that isn't one prints its command's usage on stderr, exiting 2.

### People, members, and devices

```sh
cinematheque person show                 # this person's ID
cinematheque person set --name Avery
cinematheque device set --name hal
cinematheque member list
cinematheque device remove DEVICE        # it's told so at its next sync
cinematheque library leave               # remove this device, sync, forget
cinematheque export ~/cinematheque.json  # progress, marks, lists, sources
cinematheque import ~/cinematheque.json  # into another library
```

`library show` prints the library's digest, a hash of every field's winning value, the same on two devices that have synced fully. Pairing is under [Sharing a library](#sharing-a-library).

### Sources and crawling

```sh
cinematheque source add http://mediaunit.local/Video/ --skip ,
cinematheque source add http://mediaunit.local/HQ/ --quality "HQ 1080p30 Surround"
cinematheque source show SOURCE
cinematheque crawl
```

Without `--quality`, each file's quality is read from its name and folders: `Video/TV Shows/1080p/30 Rock/30 Rock 101 Pilot.mkv` is `1080p`. `crawl`, run by hand, lists every directory afresh, as a file retagged in place doesn't change its directory's time; `refresh`, run unattended, reuses unchanged directories' listings, so a NAS isn't listed whole each hour. `crawl` prints a line per source (requests, files, titles added, copies changed, and duplicates), then one of describing's totals; a source that failed is said on stderr (`error: http://mediaunit.local/Movies/: nothing answered there (is it running?)`), the rest crawled still, and it exits 1. `source show` says how this device's last crawl of it went (`last       crawled`, `away`, `failed (Unreachable: ConnectionRefused)`, or `declined (UnknownQualitySetting)`, a quality setting this build can't read keeping it uncrawled).

`source show` lists unavailable folders (`unavailable     /archive0001, since 3 days ago`); `source remove SOURCE --unavailable DIR` drops their copies at once.

`source list` prints each source's ID, URL, settings, copies, and last crawl here. `source move SOURCE URL` moves a server: the new address is crawled, and the old removed only once that reached it.

### Titles and progress

```sh
cinematheque ls alien
cinematheque progress set t/m/alien/1979 3600 7020   # seconds
cinematheque progress set t/s/firefly/-/e/s01e01 --watched
cinematheque progress list t/s/firefly/-
```

### Placeholders

A placeholder puts a title not in the library yet on one of your lists; its file's tile takes its place when it comes, if named as the placeholder is (see [the guide](../docs/guide.md#naming-your-files-and-folders)). A list is named, ignoring case, or given by ID.

```sh
cinematheque want add "Coming Soon" "Pendulum" --year 2027
cinematheque want add "Coming Soon" "Silo" --season 3 --note "Apple TV"
```

`want list` prints them tab-separated (list, key, name, note); `want remove LIST KEY` takes one off by key (`t/s/silo/-#3`).

### Downloads

A title, a season, or an episode kept on this device, in a quality or as players choose:

```sh
cinematheque download folder ~/Movies/Cinematheque
cinematheque download want t/s/firefly/-/e/s01 --quality 1080p
cinematheque download list
cinematheque download remove t/s/firefly/-/e/s01
```

`download list` prints the folder, free space, what's wanted, and what's held (each an only copy or not). The command line records what's wanted but doesn't fetch it yet ([Freight's DEVELOPMENT.md](../../freight/DEVELOPMENT.md)).

### Syncing and serving

```sh
cinematheque serve --media ~/Movies     # until stopped
cinematheque sync                        # every device found or added
cinematheque sync http://hal.local:51234 # one, at its syncing port
cinematheque refresh --jitter 600
cinematheque library set --crawl 3       # hours, for every device
```

`sync` prints a line per device: operations pulled, new, lost (older than what's held), known, rejected (from a device not yet admitted), and refused (past a cutoff); then batches, size, how many were pushed, and time. A device that failed is said in words on stderr and the rest go on; `sync` exits 1 if the device its URL named failed, or every device did.

`serve` answers other devices' syncs on Ferry's port, any free one, which it prints (`syncing library … on port …`) and advertises, so devices nearby find it; a device it can't be found by syncs at that port. The web client and the media are on a port of their own (`--port`, else 8008). If 8008 is taken, `serve` without `--port` stops (`error: port 8008 is in use…`, exiting 1) rather than serving on another port: a bookmarked `http://localhost:8008/` would then reach whatever holds 8008, perhaps another user's look-alike page. Stop what holds it, or give `--port`. `serve --media DIR` makes this device a source; the web client's Settings adds it as `cqdevice://<device ID>/media/`.

### In a browser

`serve` serves a web client at `http://<host>:8008/`. On a device with no library, it starts anyway and the web client sets one up, so `serve --media DIR` and a browser on the same computer make a working library with no other device: create it, add the served folder as a source, and Refresh Library.

It browses, plays (MP4, M4V, and MOV, straight from the sources, the server racing copies), downloads to the browser's computer through the server, and has the apps' Settings. Covers come through the server, as a source's server won't let another site's page read its files.

A browser has no keys, so it acts as this device's person, and only one on this computer may: `localhost`, or an SSH tunnel's end (`ssh -L 8008:localhost:8008 hal`). `serve --permissive` is for a network where everyone reaching the port may. A proxy on the same computer would be taken for a local browser, so put none in front of it.

On macOS, Local Network privacy is asked of the app that started `cinematheque`, so start it from one allowed in System Settings › Privacy & Security › Local Network, as Terminal can be. Some apps' built-in terminals (OpenCode's, say) run it under a helper that isn't allowed even when the app is; every connection to another device then fails at once (`HostUnreachable`).

### In the background

Run `serve` with systemd on Linux (or however you like), and `refresh --jitter 600` hourly by a timer or cron: each refresh waits up to 10 minutes, so devices don't refresh together, syncs every time, and crawls as often as the library says. On macOS, a launch agent can't reach the local network (see [DEVELOPMENT.md](../DEVELOPMENT.md)), so run them in Terminal.

On Linux, as the [guide's always-on device](../docs/guide.md#an-always-on-device) is set up:

* **User:** one of its own, `media`, its home `/var/lib/media`, and the default data directory under it (`~/.local/share/cinematheque`), not `--data`: a directory named is a device apart, so Phonotheque's `serve` under the same user is the same device, paired once.

  ```sh
  useradd --system --create-home --home-dir /var/lib/media media
  sudo -u media -H cinematheque person pair   # prints a code; enter it on a device of yours
  ```

* **`/etc/systemd/system/cinematheque.service`:** `serve`, restarted 30 seconds after a failure; its port shows in its log (`journalctl -u cinematheque`: `syncing library … on port …`). Drop `--media` to share no folder.

  ```ini
  [Unit]
  Description=Cinematheque's library, served to your devices
  Wants=network-online.target
  After=network-online.target avahi-daemon.service

  [Service]
  User=media
  ExecStart=/usr/local/bin/cinematheque serve --media /srv/videos
  Restart=on-failure
  RestartSec=30

  [Install]
  WantedBy=multi-user.target
  ```

* **`/etc/systemd/system/cinematheque-refresh.service`** and **`cinematheque-refresh.timer`:** `refresh --jitter 600` hourly, and at boot if an hour was missed; a oneshot, so no timeout cuts a long crawl short.

  ```ini
  [Unit]
  Description=Cinematheque's library, synced and looked through when due

  [Service]
  Type=oneshot
  User=media
  ExecStart=/usr/local/bin/cinematheque refresh --jitter 600
  ```

  ```ini
  [Unit]
  Description=Cinematheque's library, refreshed hourly

  [Timer]
  OnCalendar=hourly
  Persistent=true

  [Install]
  WantedBy=timers.target
  ```

* **Starting them:** `systemctl enable --now cinematheque.service cinematheque-refresh.timer`; then `sudo -u media -H cinematheque sync` prints a line per device it reached.
* **Checked:** by `systemd-analyze verify` (systemd 257, Debian 13), each passing; not yet run on a real host.

## Sharing a library

```sh
# on hal: found a library, and fill it
cinematheque library create
cinematheque source add http://mediaunit.local/Video/
cinematheque crawl
cinematheque serve &              # share it while it runs

# on perihelion, another of your devices
cinematheque person pair            # prints a code, waits
# on hal
cinematheque person pair CODE

# on art, someone else's device
cinematheque library join         # prints a code, waits
# on hal
cinematheque member pair CODE

# on perihelion or art
cinematheque sync
```

Without DNS-SD between them (across networks), pass the new device's pairing URL after the code: the port it prints, at `/pair`, on an address the sender can reach.

```sh
# on art: prints a code, and "listening for it on port 49152"
cinematheque library join
# on hal
cinematheque member pair CODE http://art.example.net:49152/pair
```

Then sync from a device by URL, and add it, so later syncs and refreshes reach it too:

```sh
cinematheque sync http://hal.example.net:51234
cinematheque device add http://hal.example.net:51234
```

(Its syncing port, as its `serve` printed it.)

## What it does

* **Commands:** Ferry's and Freight's ([Ferry's](../../ferry/src/cli/README.md#command-line), [Freight's](../../freight/src/cli/README.md#command-line)), and Cinematheque's beside them, as [main.zig](src/main.zig) registers them (`cinematheque -h` lists them all; [usage.txt](src/usage.txt) is help's head): `title`, `progress`, `want` (placeholders), `serve` (its own, for the web client), `export`, and `import`; `ls` and `show` stand for `title list` and `title show`; `download` takes a title's, season's, or item's key, `--quality` its variant. `source` takes each option once. `export FILE` and `import FILE` carry what a person keeps to another library ([carry.zig](../core/src/carry/carry.zig), JSON): their private fields on every title but each device's own place, their lists (the first to the first, others by name, with modes and entries), and the library's sources on servers with their settings, values in base64.
* **Usage:** placeholders in capitals, named for meaning; help, exit statuses (2 for a bad command line, its synopsis on stderr; 1 for a failure, in words), and output as Ferry's frame has them, each value on its line; `title show`'s credits (`artist`, `directors`, `cast`, `producers`, `screenwriters`, a name a line) on one, joined by `, `.
* **Version:** `--version` and a session's version answer `app` as `command-line app`.

## Web client

* **Web client:** `serve` serves one at the root (plain HTML, CSS, JavaScript, and the app's icon) unless `--no-web`. A browser acts as this device's person, so only one on this computer may (a loopback request, or an SSH tunnel's), unless `--permissive`. How it's built is in [The web client in detail](#the-web-client-in-detail).
  * **Setup:** with no library it serves anyway, syncing off, offering Create a Library or Join a Library by code (offered at `/pair` on its port), Copy Code below it. Once it has one, it names itself by the computer's name, advertises, and syncs.
  * **Settings** on one page, as the apps': names, each renamed in place by its pencil (Return or leaving the field saves, Escape keeps the old); people (removed, or added by code); this person's devices (last seen, renamed, removed but this one, added by code, those nearby listed as found, or by address); sources (but devices' downloads), with counts, a ⚠︎ (its reason its tooltip) by one unreached or declined, or "Away" dimmed, opening, and removing; a server's address, or the one folder `--media` serves (dimmed once added), added; unavailable folders' videos removed; the crawl interval; Refresh Library, when it last did under it; and Leave This Library, as the apps leave. Actions are symbols at a row's end, words for what starts a flow. Setup's changes take a lock before the writer, never after; the library and identity have a lock of their own.
  * **Layouts** by window width: wide, the Mac's sidebar (Watching, Movies, Series, Watched, then Lists, collapsible, and each list, none with a pencil), search atop the grid; narrow, the iPhone's tab bar (Home, Movies, Series, Lists, Search), Home being a link to Watched, Continue Watching, and a row per list.
  * **Pages** have addresses (`#movies`, `#lists/<id>`, `#title/…`...), so Back retraces them and a title is a real link. Rows give covers one height, each its shape's width (snapped to 2:3, square, 4:3, or 16:9); grids give cells the column's width. Shelves are the Mac's, with Group by Series opening a series' seasons on a band below its row; a list's page has its name renamed in place by its pencil (as Settings' names), Share, and Delete on one's own; a list made anywhere (the Lists page, a title's Lists menu) is named in place where it was asked for, never in a dialog. Orders are kept per browser. A shelf keeps its place when shown again, redrawing only changed tiles where its makeup is the same.
  * **Title pages and playing** as the apps', of what browsers play (MP4, M4V, MOV; HEVC where supported), with the browser's own controls. **Download** brings an item's file to the browser's computer through the server, resuming by range.
  * **API** under `/api/`: the apps' JSON, covers fetched by the server. Only URLs within the library's sources are fetched, raced, or noted lost, covers without redirects, and none of another device's sources at this device's own network (Freight's reach, as describing reads too). It answers only by a host no other site can take (Ferry's web checks), only its own page, changes as same-origin JSON carrying Ferry's request header (`x-ferry-request: 1`, which [app.js](src/web/page/app.js) sends on every change, a test checking it's Ferry's, as JavaScript can't read [ferry.h](../../ferry/include/ferry.h)), nothing framed or sniffed.
    * **Override:** (of the agentic rules' loopback by default for local servers) `serve` listens on every interface, not loopback alone, by design: the library's devices sync with it and read its media across the LAN, as anyone there may; browsers are held off instead by the web checks above, and act as this device's person only from this computer unless `--permissive`. A second after a browser's last change it syncs, one device at a time; an unreachable device is said once until it answers. A relayed file failing once begun drops the connection.

## The web client in detail

Plain HTML, CSS, and JavaScript embedded in the app, no framework; what it must do is in [Web client](#web-client), and how a browser is let in is [In a browser](#in-a-browser).

* **Layouts** switch at 768 pixels, by a media query and `wide` in [app.js](src/web/page/app.js); crossing it shows the page again, as search then applies or doesn't. Wide has no Home (an empty address shows Movies); search filters the shelf shown, and typed on a title's page goes back to its shelf. Narrow, Search shows movies, then a tile per series, as the Apple TV's. `#in-progress` redirects to `#watching`.
* **Carousels:** every cover one height, its width by `--shape`: the tile's `aspect` (so rows lay out before covers load), else 2:3 or square, then the loaded cover's own if different, snapped to 2:3, square, 4:3, or 16:9. A season's cover of another shape fits whole in its grid cell.
* **Lists:** Rename, Share, and Delete use the browser's own prompt and confirm. The shared mark is an SVG in the text's color, as an emoji would keep its own.
* **Order:** a menu beside search, sized to the order shown (`field-sizing`), kept per shelf and list in `localStorage`.
* **Group by Series:** a checkbox on the Series shelf, kept in the browser (the Search tab's always grouped). A series' tile shows its season to watch's cover (the first not watched through, else the first); its year wraps by `flex-wrap`, without measuring. Its band (`toggleBand`) follows the last tile of its row, its point placed again as the window resizes, and grows by `grid-template-rows` from `0fr` to `1fr`, none under Reduce Motion.
* **Place:** a shelf left is kept (`kept`) whole, with its scroll and open series. Shown again, a trial run of its builder that draws no tiles (`makeup`, `fill` noting its items) finds its makeup: its headings, and its tiles' identities in order. If it matches, the kept page is put back and only tiles whose data changed are drawn again (`patch`: each tile keeps the identity and look it was drawn from), as React or SwiftUI diffs a view; covers still loading load again as they near the screen. Else it's built anew and put back where it was (`places`: the series reopened without growing, and scrolled there once enough is built, a slice a frame). A page's late `route()` landing on a shelf patches it rather than resetting it. `history.scrollRestoration` is off, as the browser scrolled before a shelf was rebuilt. A new search, order, or grouping calls `route({ fromTop: true })`.
* **Loading:** a screenful first, the rest a slice a frame. Covers are fetched as tiles near the screen, three at a time, nearest first; a tile leaving before its turn gives it up, and a page left stops its covers, as a source's disks waking can hold covers for seconds, and they mustn't take the browser's six connections to the server, which pages and playing need.
* **Tiles:** `marksView` draws the marks, `watchedMark` the check in an item's row.
* **Status line:** the shelf's counts (a series shelf's seasons and episodes too), fading 3 seconds after changing and back as the pointer nears; a problem stays until replaced, but a refresh's failing whole, said as it ends, fades as counts do. A source's failure is its row's in Settings (its last crawl, `last` in the settings JSON: `outcome` by name, and a failure's or a decline's `reason` in words, made by the core's `views`; a declined one shows its warning too, uncounted), and Refresh Library says when this device last did (`refreshed`).
* **Title page:** laid out as the Mac's inspector. The quality pop-up lists what the browser plays, best first, and is text for one. The cover's column narrows before Play's row would wrap. A season's episodes are described as it's shown, each once a page load.
* **Playing:** a history entry, so Back or Escape leaves it; the window's title names what's playing. It plays on by each item's `after` (the title's JSON holds every season's items), in the page's quality, passing over one none of whose copies loads; left in another season than the page's, that season's page replaces the page's address, so the page shows where playing stopped and Back goes where the page's would.
* **API,** under `/api/`:
  * the apps' tile and title JSON (shared with the C interface, in [views.zig](../core/src/views/views.zig));
  * covers (a source's byte range, fetched by the server and cached for good);
  * copy racing (`race`, `lost`), and describing an episode (`describe`);
  * this person's writes (`progress`, `watched`, `listed`, `list-create`, `list-rename`, `list-remove`, and `list-share`);
  * a copy's file to save (`file`, streamed from its source as an attachment named as there, passing a `Range` on, under the core's download deadlines). Download says nothing of space, the browser's computer's business.
* **Its own page alone:** the host check (Ferry's) refuses a site rebinding its name to this device; changes must be same-origin JSON carrying Ferry's request header (`x-ferry-request: 1`, sent by `api()` in [app.js](src/web/page/app.js)), neither of which another site's page can send without asking first. Open it by address or `.local` name.

## Code

* [main.zig](src/main.zig): the command line, on Ferry's frame (`ferry.cli`): its commands in usage's order, Ferry's, Freight's (made by `freight.cli.Commands` with video's words, sources' settings, crawl, and downloads), and its own; the `ls` and `show` aliases; its version; and its errors' words.
* [commands.zig](src/commands.zig): Cinematheque's nouns (`title`, `progress`, `want`) and `export` and `import`, a function each with its usage; and what Freight's commands ask of it: sources' quality and skip (`sourceAdding`, `sourceSetting`, `sourceShown`), crawling and describing (`crawl`, `refreshed`), and downloads (`downloadWant`, `downloadRemove`).
* [network.zig](src/network.zig): `serve`, the web client and media on their port and the library to devices on Ferry's.
* [web/web.zig](src/web/web.zig): the web client's server: its embedded page; which browser acts as this device (`local`); Ferry's suite opened per request (`ferry`), and the one serving devices (`reserve`); syncing a second after a change; and the API.
* [web/setup.zig](src/web/setup.zig): setup (creating, or offering to join through Ferry's suite), Settings' API, leaving, and `keepRefreshed`, running Refresh Library on a task of its own.
* [web/page/](src/web/page): the page (its `favicon.ico` drawn by [draw-icons.swift](../apple/draw-icons.swift)), as classic scripts sharing one scope: [settings.js](src/web/page/settings.js) (setup, the refusal of a browser elsewhere, and Settings), [app.js](src/web/page/app.js) (shelves, title pages, downloads, and playing), and [route.js](src/web/page/route.js) (addresses, and starting the app past setup).
* [test.sh](test.sh): the end-to-end test. Devices on one computer, each with its own data directory, found a library and serve a generated source as media; they crawl, pair at the ports their offers print, and sync until their digests match. It checks that a removed member is refused and that progress travels only between the person's devices. Where this computer's own `.local` name doesn't resolve (on a Mac, when mDNS isn't answering for it; on Linux, by the system's resolver, without nss-mdns, as on Alpine), it skips discovery, saying why, and syncs by address.
* [test/gen.zig](test/gen.zig): the test source's generator (`gen DIR [DIVISOR]`): a media tree at the library's full scale, or a fraction, named as Plex and Jellyfin expect, of sparse files.

The library itself is the [core](../core/README.md)'s, on [Ferry](../../ferry/README.md) and [Freight](../../freight/README.md); what it stores and serves is in [ARCHITECTURE.md](../ARCHITECTURE.md).
