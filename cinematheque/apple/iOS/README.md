# iPhone player

The iPhone's player, the iPad's too ([its code](../Cinematheque/iOS)). What every Apple player does is [apple/README.md](../README.md#what-they-do)'s; the Mac's and Apple TV's are beside this one ([macOS](../macOS/README.md), [tvOS](../tvOS/README.md)).

## What it does

* **Data directory:** the app's Application Support.
* **Shelves:** a tab bar of Home (links to Watched and Downloaded at its top, Continue Watching, a row per list with See All, Settings from its corner), Movies, Series (a justified layout of covers per series, each opening a page of its seasons under its play buttons), Lists (New List named in place in the navigation bar; a list's page renamed in place by its title, its title's menu sharing and deleting it, one's own), and Search (its field atop the covers it finds, always shown). Rows are carousels; grids give cells the column's width, a grid's Sort menu in its navigation bar.
* **Pages:** a movie's or season's, its cover in its own shape, Play or Resume, Start Over, quality, Lists and watched mark, versions or episodes; a season's neighbors (‹ ›) in the navigation bar.
* **Downloading** ([the guide's](../../docs/guide.md#downloading)): the Mac's page controls beside the quality, else under it (`ViewThatFits`), a line under them (what's here or coming, or what won't fit); rows marked (`ItemDownloadMark`): `DownloadedMark`, else FreightKit's `DownloadRing` (empty while waiting); Settings › Downloads' Quality (Smaller, an iPhone's default; Same as Playing, an iPad's) and Delete Watched Downloads (on), the core's `Prefs`; the app's folder, out of backups. Reconciled only at the front, stopped as it's backgrounded. Leaving Now (FreightKit's `LeavingNow`) keeps the screen on until all's here, retrying each 30 seconds, naming a source it waits on (the reconcile's `away_source`). Downloaded and Settings' list delete by swipe, an only copy confirmed.
* **Setup:** the Mac's welcome form, full screen.
* **Playing:** full screen in AVKit's player, fading in and out.
* **Settings:** a sheet of grouped pages, fields typed in place, removing by swipe too, a code on the number pad; a source's address opened in Safari; Add Server… a sheet.

* Limit: no background transfers ([DEVELOPMENT.md](../../DEVELOPMENT.md)), and none on the Apple TV, whose storage the system purges.

## Sources

* [Browser+iOS.swift](../Cinematheque/iOS/Browser+iOS.swift): `Browser`: tabs, a shelf's each (`ShelfPage`), each a navigation stack, Home's top linking to Watched; `Carousel` (covers 150 points high, `CoverImage`'s `shaped`); `CoverGrid`; the Series tab's `JustifiedGrid`, rows of one height scaled to fill, from shapes known before covers load (`CoverImage.shape(thumb:)`); `TileCover` over `UnderCover`'s `PosterName`. A list's page is renamed by `navigationTitle` bound to its name, `RenameButton` in its `toolbarTitleMenu` beside Share and Delete; New List… from a title's Lists menu is a sheet (`ListNameSheet`), as a menu holds no field. A series' page puts its whole name in the bar once scrolled past. Setup is `SetupForm`, filling the screen.
* [Settings+iOS.swift](../Cinematheque/iOS/Settings+iOS.swift): `SettingsSheet`, the shared pages in a sheet's stack.
* [Downloads+iOS.swift](../Cinematheque/iOS/Downloads+iOS.swift): `DownloadedPage`, `ItemDownloadMark`, `LeavingNowRows` (FreightKit's `LeavingNowSection`), `DownloadsSettingsPage`.
* [PhonePlayer.swift](../Cinematheque/iOS/PhonePlayer.swift): `PlaysFullScreen`, playing in AVKit's player inline in a full-screen cover of its own (`FadingIn` and `Curtain`), its close button lowering the curtain first.
