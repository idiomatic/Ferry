# Tools

Scripts that work alongside Cinematheque, outside the apps.

## Code debt

[debt.py](debt.py) reports declarations nothing uses (exiting 1 if any), files over 1,600 lines, and the specs' lengths in words (exiting 1 if one's over its budget), as [AGENTS.md](../AGENTS.md#practice)'s Practice asks before each push.

## Release notes

The monorepo's [release-check.sh](../../tools/release-check.sh), shared with Phonotheque, checks a version against [build.zig.zon](../build.zig.zon) and [Version.xcconfig](../apple/Version.xcconfig) and prints its section of [CHANGELOG.md](../CHANGELOG.md) (`tools/release-check.sh cinematheque 0.1`, from the monorepo's top), failing, saying why, if any disagrees or there's no section, for the [release workflow](../../.github/workflows/cinematheque-release.yml)'s notes.

## A mock library

[mock-library.sh](mock-library.sh) makes a library folder for screenshots and demos, the same every run. Its series are named for the serials in Martha Wells's [Murderbot Diaries](https://murderbot.fandom.com/wiki/Category:Serials), its movies made up; every episode title, description, and genre is the script's own.

```sh
tools/mock-library.sh /tmp/cq-mock
tools/mock-library.sh --data /tmp/cq-mock-data /tmp/cq-mock
```

It refuses a directory that isn't empty unless it made it (marked by a hidden `.cinematheque-mock`), and clears one it did. It needs FFmpeg, and Swift (a Mac's) to set the covers' titles, by [mock-covers.swift](mock-covers.swift) in CoreText, as Homebrew's FFmpeg lacks `drawtext`; without Swift, the covers are plain gradients.

* **Movies,** each in a folder of its own, as Plex lays them out (`Movies/Title (Year)/Title (Year) 1080p.mp4`, beside its `poster.jpg`): Hostile Survey (2021) and its Director's Cut; Wormhole Drift (2024) in `1080p` and `2160p HDR`; The Last Gate Station (2019), its cover embedded in the MP4 (`covr`); The Long Haul Contract (2025); Hold the Corridor (2020); and Quiet Orbit (2022).
* **Series:**
  * The Rise and Fall of Sanctuary Moon: 28 seasons of 419 weekly episodes from late 2018, and a special; a few episodes named, the rest by number. Its first twelve seasons have covers, the odd ones beside them (`season01-poster.jpg`), the even ones and the special in their folders; the rest take the series'.
  * Worldhoppers: two seasons of 12, with square covers.
  * Timestream Defenders Orion: a miniseries, its cover square.
  * Lineages of the Sun: two seasons, both with the series' cover.
  * Ring Station Tonight: a dated series, `Ring Station Tonight 2025-11-03 720p.mp4`, so a season a year, its cover square.
* **Videos:** silent H.264 MP4s, each one still for a believable length (a movie's 95 to 126 minutes, an episode's 22 to 55), so progress can stand partway: a movie's, a 720p band of its art; an episode's, its title's color. One frame a second at a constant quantizer (rate control would add detail to a still frame, ten times the bytes) keeps a movie's to about a megabyte. Each is tagged as describing reads MP4s (`©nam`, `desc`, `ldes`, `©gen`, `©day`, `tvsh`, `tvnn`; FFmpeg can't write `sonm` or `sosn`), and dated by its release or air date, so Date Added and Date Modified sort.
* **Covers:** the title set large over its art from [mock-art/](mock-art/prompts.md) (FLUX.1 [schnell], prompts and seeds recorded there), else a gradient; 2:3 or square JPEGs, named as Plex, Jellyfin, and Kodi name them.
* **`--data DATA`** also makes a data directory (building the command-line app if need be): it creates a library, serves the folder on `--port` (8642), adds and crawls it, sets some progress (titles watched, partway, and untouched), and makes the Watchlist (titles, a season, and two placeholders by `want add`) and Favorites through the web client's API, as the command-line app makes no lists. It prints how to serve it again.

Simulators named `Mockup …` run the mock library, and these scripts use only them; `Production …` ones are a developer's own (see [AGENTS.md](../AGENTS.md)). Everything on the mock library uses `_cinemock._tcp` (`CINEMATHEQUE_DNSSD`; `SIMCTL_CHILD_CINEMATHEQUE_DNSSD` for a simulator, `open --env` for the Mac app), so it and a person's own devices never see each other. For the simulators, it lives in `~/Library/Application Support/Cinematheque-mock/` (`media`, `data`, and a `serve` data directory with its own `bin/cinematheque`), served at `http://127.0.0.1:8642/media/`, the source its library names, while it runs:

```sh
M=~/Library/Application\ Support/Cinematheque-mock
CINEMATHEQUE_DNSSD=_cinemock._tcp "$M/bin/cinematheque" --data "$M/serve" serve --port 8642 --media "$M/media"
```

A debug build runs on a copy of its data, `SIMCTL_CHILD_CINEMATHEQUE_DATA=/tmp/cq-data xcrun simctl launch booted com.rbrian.cinematheque`, or a copy in the app's own data directory (`Library/Application Support/Cinematheque` in `xcrun simctl get_app_container booted com.rbrian.cinematheque data` on iOS; `Library/Caches/Cinematheque` on tvOS) runs on it at every launch.

## Screenshots

[screenshots.sh](screenshots.sh) takes the README's pictures of every player, in dark and light appearance, into [docs/screenshots](../docs/screenshots): `tools/screenshots.sh`, or some of `mac`, `tv`, `iphone`, `web`, and `settings`; `video` (only when named, as it takes longer) also records the loop. It makes a fresh mock library (above), or copies one from `CINEMATHEQUE_MOCK` (below), serves it on port 8649 (so a developer's 8642 is left alone), and builds the apps, Debug, for their launch options ([apple/README.md](../apple/README.md#debugging)), unless `PREBUILT` gives the Mac's.

* **The iPhone** (`Mockup iPhone 17`): Home, the Series tab, and a season's page, side by side by [side.swift](screenshots/side.swift), as one tall screen would stand far above the README's row; its status bar at 9:41.
* **The Apple TV** (the `Mockup Apple TV 4K` simulator, a 3rd generation one, scaled to 1080p): a season's page, opened by its Top Shelf link so Resume is focused.
* **The web client:** Movies, 960×720 points, rendered by [web.swift](screenshots/web.swift) in WebKit once every cover on screen has loaded, in a clear window on screen, as WebKit runs no animation frames off screen.
* **The Mac,** in an ephemeral terrarium VM (the developer's `ferry-macos` if there is one, else `macos-27.2-quiet`, 4 GB; the command is `$TERRARIUM`, else `terrarium`): the Series shelf, a band open, the inspector on that season. It runs the app with a free-space floor of 1 GB (`CINEMATHEQUE_DOWNLOAD_FLOOR`), as the VM's small disk (some 5 GB free) would have the inspector say there's no room for downloads under the 20 GB one, answers the Local Network prompt (UserNotificationCenter's, over the window's top; shooting again if it was up), sizes the window by dragging it by its toolbar over the grid (SwiftUI resizes one the app sizes), and crops to the window by `terrarium shot --crop`, its corners made clear by [frame.swift](screenshots/frame.swift), the window found by [windows.swift](screenshots/windows.swift) in the guest; by the helpers it shares with Phonotheque's, the monorepo's [mac-vm.zsh](../../tools/mac-vm.zsh). A Retina display of 1440×900 points (`--retina --display 2880x1800`).
* **Settings** (`settings`), in the VM, on a copy of the mock library, its person and device named (Avery's "hal"), its source moved to the VM's server named as a NAS, `mediaunit` (shown "mediaunit › media"; mac-vm.zsh's `nas`), a new device offering to pair, named `perihelion` (`person pair` on a data directory of its own, never paired; `offer`), wanting Worldhoppers' first season, The Last Gate Station, and Quiet Orbit, which the app downloads from the VM's server as it opens: Settings opened (⌘,), each tab clicked in its toolbar (at its center, in points from the window's corner, measured) and checked chosen (`tab`), and each pane shot in its window: Sources' first, as the window opens on People with its name field focused and comes back to it with none; People's before the offer starts, still looking, at once (`shot --now`), as Looking Nearby's spinner never holds still (`glance`, not `take`); then, the offer started, Devices' once it holds still, which it does only once perihelion's row, its code's boxes empty, replaces the spinner (`take`, shooting it as it is, with a warning, after some 20 seconds); then the rest, the offer stopped after. The four in a grid by [grid.swift](screenshots/grid.swift), 2 by 2, 40 pixels apart, scaled to 2400 pixels wide (each 1280×1136 at 2×, the grid 2600), on a clear ground: `mac-settings-dark.png` and `-light.png`.

* **The hero,** when the Mac's and the Apple TV's are both taken: the Mac's window, and in front of its lower right, the Apple TV's Home in a thin black bezel, by [hero.swift](screenshots/hero.swift).
* **The loop** (`video`): Movies clicked in the Mac's sidebar (its second row, below Watching), Hold the Corridor played, skipped ahead 30 seconds, and left (Escape), then, once the Mac's sync has reached it, resumed on the Apple TV, from its Home. The Apple TV is another of the mock person's devices, paired by the command-line app before either app starts, synced at the port `serve` prints for syncs (its `--port` is the web client's); the Mac reaches it by the host's address on the VM's network, added. The library's media is moved there too (`source move`), as Freight reaches a loopback source only from the device that wrote it, and a private network's address from every device. The Mac is driven at a person's pace in a 16:9 window (1244×700 points, where the Mac's shot left it), recorded by terrarium's `record`; the Apple TV plays by its Top Shelf link (`&play=1`), recorded by `simctl io recordVideo`. Each half is cut to 1280×720 at 15 frames a second with half-second fades, and both made a looping WebP by `img2webp` at quality 85 (lower leaves blocks in fades), as GitHub shows one inline; dark appearance only.

A shot is taken once what it shows holds still, not after a fixed wait: a simulator's once three shots in a row, half a second apart, are alike; the Mac's once 1.5 seconds of the window recorded (`terrarium record`, cropped to it, but for its trailing 20 points, where a scroll bar fades) take no frame past the first, as a still screen adds none (a VM's shot takes 1.5 seconds). Each PNG is squeezed by `pngquant`, then `oxipng`, each if installed. Every app it builds is unregistered from Launch Services (`lsregister -u`) as it ends, on a failure too.

### Options, for a fast loop

Each a variable in the script's environment; together, a run of the Mac's shots takes 30 seconds in a kept VM (69 the first time, booting it), where it took 135 (Debug built, a VM booted, the mock library copied in, each run); with none, 94.

* **`PREBUILT=APP`:** the Mac's Debug build (`…/Build/Products/Debug/Cinematheque.app`) to copy in, not building one (45 seconds); unregistering it is its builder's.
* **`CINEMATHEQUE_MOCK=DIR`:** the mock library, its `media` and `data`, made in DIR with `--port 8649` the first time (a quarter of an hour), copied from there after (its files' times kept); removed, to be made anew, when [mock-library.sh](mock-library.sh) or the data's format changes.
* **`KEEP_VM=DIR`:** the VM left running as the script ends, its ID (`DIR/vm`), what's been copied in, and the helpers built (`DIR/tools`) kept in DIR; the next run with that DIR reuses it while it's running, packing and copying in only what changed (the app, if rebuilt; never the unchanged 48 MB mock library), its server started again only if the mock library or the command-line app changed (as a run's new screenshots change the latter's stamp), Settings' NAS made once, the app's caches cleared, as a new VM's are. DIR is the session's own (its scratch directory), so no other session's run takes the VM; one DIR for both apps' scripts keeps one VM, not two (8 GB, which pushed the host into swap), each app's files in a guest folder of its own (`/tmp/m/<App>`), copied in once, and the other app quit before each launch. The `vm` lock is held, and renewed, while it runs; `terrarium stop $(cat DIR/vm)` ends it, then the lock is released.
* **`APPEARANCES=dark`:** one appearance, not both (`dark light`).
* **Scenes of an agent's own:** a copy of the script beside it in [tools/](.) (untracked, deleted after), its scenes replaced; several in one launch where they allow it: `launch` and `place_window` once, then for each, drive the app (`tm key $vm …`, `tm click $vm …`) and `take`.
* **Limit:** a window's frame can't be set at launch instead of dragged: AppKit keeps a window restored from defaults (`NSWindow Frame`) above the Dock, which the shots' windows reach.
* **Limit:** a dragged window lands within a point or two of the size asked (`place` accepts 4), so two runs' shots may differ by a point of width (the inspector's); otherwise each run's shots are alike, pixel for pixel.
* **Limit:** the VM isn't booted during the build: the two slow each other, saving nothing.
* **Limit:** the loop's (`video`) sleeps stay: they're its pace, a person's, not waits for the app.

