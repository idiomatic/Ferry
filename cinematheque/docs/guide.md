# Cinematheque Help

How to set up Cinematheque, give it your videos, and share them with the people in your library. The [README](../README.md) says what it is; [cli/README.md](../cli/README.md) covers the command line in full. On a Mac, the Help menu opens each section here.

* [Getting Started](#getting-started)
* [Setting Up a Home Library](#setting-up-a-home-library)
* [Adding Videos](#adding-videos)
* [Naming Your Files and Folders](#naming-your-files-and-folders)
* [Quality](#quality)
* [Refreshing the Library](#refreshing-the-library)
* [Searching](#searching)
* [Using Lists](#using-lists)
* [Watching](#watching)
* [Downloading](#downloading)
* [Sharing with Others](#sharing-with-others)
* [Keeping Devices in Sync](#keeping-devices-in-sync)
* [Watching in a Browser](#watching-in-a-browser)
* [Keyboard Shortcuts](#keyboard-shortcuts)
* [Troubleshooting](#troubleshooting)

## Getting Started

1. **Install the app** (see [Installing](#installing)).
2. **Create a library,** or join one you or someone you share with already has, by the code the app shows (see [Setting Up a Home Library](#setting-up-a-home-library)).
3. **Add your videos:** a folder or a server holding them (see [Adding Videos](#adding-videos)). The library fills in as Cinematheque looks through it.
4. **Play something.** Wherever you stop, your other devices pick up from there.

On a Mac, Settings (⌘,) manages your videos, the people in your library, and your devices, so nobody needs the command line. The Mac app and the command-line app on one Mac share one library, so either can manage it.

### Installing

* **The Mac app** and **the command-line app** (for macOS and Linux) are on the [releases page](https://github.com/idiomatic/Cinematheque/releases), with what changed in each; the Apple TV, iPhone, and iPad apps come later (build them with Xcode, as [apple/README.md](../apple/README.md) says).
* **Without a screen,** on a home server or a NAS that runs Linux, the command-line app builds and shares a library, and offers it to browsers (see [Watching in a Browser](#watching-in-a-browser)).
* **Checking a download:** against its `.sha256` file, with `shasum -a 256 -c FILE.sha256` on macOS or `sha256sum -c FILE.sha256` on Linux.

Releases aren't notarized yet, so macOS stops the Mac app the first time:

1. Unzip it, move Cinematheque.app to Applications, and open it.
2. When macOS says it can't check it for malicious software, choose Done.
3. In System Settings › Privacy & Security, under Security, choose Open Anyway beside Cinematheque, and confirm with your password.

Control-click › Open no longer gets past the check since macOS 15. Or clear the download's mark in Terminal, then open it as usual:

```sh
xattr -dr com.apple.quarantine /Applications/Cinematheque.app
```

The command-line app:

* **On macOS,** clear the mark a browser's download leaves (a file fetched with `curl` has none), then run it:

  ```sh
  tar -xzf cinematheque-*.tar.gz
  cd cinematheque-*/
  xattr -d com.apple.quarantine cinematheque
  ./cinematheque --version
  ```

* **On Linux,** it needs SQLite and Avahi's library for DNS-SD, with Avahi's daemon running:
  * Alpine: `apk add sqlite-libs avahi-compat-libdns_sd`
  * Fedora: `dnf install sqlite-libs avahi-compat-libdns_sd`
  * Debian, Ubuntu: `apt install libsqlite3-0 libavahi-compat-libdnssd1`

When either app first reaches your network, macOS asks to let it find devices on your local network. Allow it, or it can't reach your NAS or your other devices (see [Troubleshooting](#troubleshooting)). The command-line app asks through Terminal, so start it from there.

## Setting Up a Home Library

A library is your catalog of movies and series, the people who share it, and their devices. There's no server or account behind it: every device keeps its own copy and syncs directly with the others on your network.

* **Where the videos live:** wherever they already are. A NAS that serves files over the web, or a Mac sharing its folders while Cinematheque runs, is all it takes (see [Adding Videos](#adding-videos)). Cinematheque only reads them, and never changes or copies them unless you download one.
* **Creating it:** on the first device, choose Create a Library. Do this once; every other device joins it.
* **Joining it:** on each other device, choose Join a Library. It shows a 6-digit code; enter it on a device already in the library, as [Sharing with Others](#sharing-with-others) says, choosing whether the new device is yours or someone new's.
* **Phonotheque apart:** [Phonotheque](../../phonotheque/README.md), the audiobook app, is a device of its own on every computer, phone, and Apple TV: it joins a library on its own, you name yourself in each app, and each finds only its own app's devices; joining or naming in one doesn't carry to the other.

What syncs and what doesn't:

* **Everyone's:** the catalog (titles, their details, and where each file is), the sources, the people, and their devices.
* **Yours alone:** where you are in each video, what you've watched, and your lists, shared only among your own devices, unless you share a list.
* **Each device's own:** its downloads, its own settings (where downloads go, which of its folders it shares), and covers, fetched from your sources as they're shown.
* **Not at all:** the videos themselves, which play from your sources or a download.

Devices sync on their own while the apps run: a minute after they last did, whenever one comes to the front, and a second after you change something. A device away from home catches up when it's back.

## Adding Videos

A source is a folder of videos your devices can reach over your network. The easiest is one you already have, as it is.

### A Folder

* **On a Mac,** choose Add Folder in Settings › Sources: a folder on the Mac, on a drive plugged into it, or on a NAS share mounted in Finder. While the app runs, it shares the folder with your other devices, which play from it. Anyone on your network can play it, as from a NAS; to keep your folders and downloads to the Mac, turn off Share this Mac's folders and downloads on your network, above the list. Your other devices then show them away, though they still catch up with the Mac.
* **Anywhere else,** on macOS or Linux, the command-line app shares a folder, then adds it:

  ```sh
  cinematheque serve --media /srv/videos
  cinematheque source add http://hal.local:8008/media/
  ```

### A Web Server

If your videos are on a server that already serves files, such as a NAS's web server, Caddy, nginx, or Apache, add its address instead: Add Server (a drive with a plus) under the Mac's Sources list, Add Server in the iPhone's and Apple TV's Settings › Sources, or `cinematheque source add URL`.

* **Seeking:** any server that lists its folders will do if players can seek within a file, as nearly all can. Python's built-in `http.server` can't: its videos are listed, but won't play.
* **No listings?** Put a file named `INDEX` in the served folder, listing its files, and remake it whenever they change:

  ```sh
  find . -type f ! -name INDEX > INDEX
  ```

  It works on Linux, macOS, BSD, and most NAS shells. An `INDEX` is also the fastest way to read a large source; the command-line app's server makes one for you.

### Removing One

Removing a source in Settings › Sources removes its videos from the library on every device, so titles it alone held stop showing; its files stay where they are.

## Naming Your Files and Folders

Cinematheque recognizes titles by their file and folder names, as Plex, Jellyfin, and Kodi name them, and common download names. The year is what tells a title best.

* **Movies:** `Title (Year)`, alone or in a folder of its own:

  ```
  Movies/All Systems Red (2017).mkv
  Movies/Network Effect (2020)/Network Effect (2020).mkv
  Movies/Network Effect (2020) {tmdb-12345}/Network Effect (2020).mkv
  ```

* **Editions:** after a ` - `, so they're versions of one title, each with its own place:

  ```
  Movies/All Systems Red (2017) - Director's Cut.mkv
  ```

* **Parts:** a movie split across files is one title, its parts listed in order, numbered after the year:

  ```
  Movies/Fugitive Telemetry (2021) - Part 1.mkv
  Movies/Fugitive Telemetry (2021) - Part 2.mkv
  ```

* **Series:** a folder for the show, a folder a season, and the episode's code in each name:

  ```
  TV Shows/Sanctuary Moon/Season 01/Sanctuary Moon S01E02.mp4
  TV Shows/Sanctuary Moon (2019)/Season 01/Sanctuary Moon - S01E01 - Pilot.mkv
  TV Shows/Worldhoppers/Worldhoppers 102 The Wormhole.m4v
  ```

* **Specials:** a file without an episode number beside a series' episodes, named for the series (`Worldhoppers The Lost Signal.m4v`), or in a `Specials` folder.
* **Dated shows,** as a channel's archive has them, are a series of a season a year and an episode a day:

  ```
  Channels/Feed Watch/Feed Watch 2024-03-12 The Wormhole Explained [youtube-ID].mp4
  ```

  The ID tag keeps two videos of one day apart. The words between the date and the tag are for you, and aren't read for a year or an episode code. yt-dlp writes such names with this output template:

  ```
  %(channel)s/%(channel)s %(upload_date>%Y-%m-%d)s %(title).150B [youtube-%(id)s].%(ext)s
  ```

* **Ignored:** hidden files (`._Alien.m4v`), and names of numbers alone without a year.

### Covers and Details

Covers and descriptions come from your own files, not the internet:

* **Covers:** a `poster.jpg` beside a movie, or a `season01-poster.jpg` beside a series, if you keep them; else the cover your MP4 files carry. A dated show's year takes its earliest video's thumbnail, so for one that stays, save the channel's picture in its folder as `poster.jpg` (or `season2026-poster.jpg` for one year).
* **Details** from MP4 tags, as HandBrake, iTunes, and tagging tools write them: the description, genre, release date, network, content rating, artist, and credits (cast, directors, screenwriters, producers); and each episode's name and description.
* **Sorting:** a title's sort name tag, where it has one (so *The Expanse* sorts under E, or wherever you say), else its name less a leading "The", "A", or "An".

## Quality

A file's quality comes from its name (its resolution, origin, codec, and dynamic range), so a title's qualities can sit side by side, and the Quality picker chooses which to play:

```
Movies/All Systems Red (2017)/All Systems Red (2017) - 1080p.mkv
Movies/All Systems Red (2017)/All Systems Red (2017) - 4K HDR.mkv
Movies/Network.Effect.2020.1080p.BluRay.x264-GROUP.mkv
```

A name that says no resolution takes the nearest folder above it that says a quality, by the folder's whole name, so folders of qualities work at any depth:

```
Video/TV Shows/1080p/30 Rock/30 Rock 101 Pilot.mkv           1080p
Movies/HQ 1080p30 Surround/Alien (1979).m4v                  HQ 1080p30 Surround
TV Shows/30 Rock (2006) 1080p/30 Rock 101 Pilot.mkv          1080p (a title's folder gives only its tokens)
```

Where a source's files are all one quality though nothing says so (everything one encoder preset made, say), name it for the whole source:

* **On the Mac:** in a source's sheet in Settings › Sources, Quality: Named.
* **On the iPhone:** on a source's page in Settings › Sources.
* **On the command line:** `source add URL --quality NAME`; `source set SOURCE --quality ""` goes back to names and folders.

## Refreshing the Library

* **On their own,** devices look through your sources about once a day, sparing a NAS's disks; Look for videos in the Mac's Settings › Sources (Look for New Videos on the Apple TV and iPhone) changes how often, for everyone, or sets it to Manually.
* **Refresh Library** (File › Refresh Library, ⌘R, on the Mac; in Settings on the Apple TV and iPhone) catches up with your other devices first, then looks through every folder of every source afresh, so it finds a file retagged in place too. Only files whose size or date changed are read again.
* **Episode details:** a season's cover and details come from one of its files as it's found; each episode's own as you look at it, or all at once with File › Get Episode Details on the Mac (Stop Getting Episode Details while it runs).
* **Renamed or moved files** keep their place in the library, as long as the name still says the same title.
* **Unplugged drives:** when a folder's drive is unplugged or its share unmounted, its videos stay in the library, dimmed, until it's back, a year passes, or you remove them in Settings › Sources.

## Searching

Search finds titles on the shelf shown as you type (on the Mac, the field above the covers: ⌘F reaches it, and Escape clears it). It ignores case and accents, and finds what you type in:

* **A title's name:** `sanctuary` finds *Sanctuary Moon*.
* **A person:** an actor's, director's, writer's, or producer's name, from your files' credits. A name matches within one person's, so `Tom Hanks` finds his titles, not every Tom's.
* **A genre or network:** `Comedy`, `HBO`.
* **An episode's name,** for a series' seasons, once its details are read.
* **A year:** `1979` finds titles of that year, as well as any with 1979 in their names.

Terms narrow a search further; each must hold, and a value with spaces goes in quotes:

| Term | Finds titles |
| --- | --- |
| `year:1999`, `year:1990-1999`, `year:1990s`, `year:<1970`, `year:>=2020` | Of those years |
| `genre:`, `network:`, `cast:`, `director:`, `screenwriter:`, `producer:`, `artist:` | With those words in that field: `cast:"Lena Park"` |
| `rating:R` | With that content rating |
| `audio:French`, `subtitles:en`, `audio:"Surround 5.1"` | With a track in that language (its name, or its two- or three-letter code), else a track so named |
| `has:subtitles`, `has:cover` | With it: `cover`, `description`, `released`, `director`, `cast`, `screenwriter`, `producer`, `artist`, `rating`, `genre`, `network`, `audio`, or `subtitles` |
| `missing:cover`, `missing:details` | Read, and lacking it, of the same; `details` is any of cover, description, release date, and director |
| `is:unread` | Whose file couldn't be read for details (an MKV, or a damaged MP4) |

A term Cinematheque doesn't know is searched for as words, so a name with a colon is still found. On the Mac, the magnifier in the search field opens a menu of common terms (Missing Cover, Has Subtitles, Unread Files, Year…) and your recent searches.

On the Mac, the inspector's names, year, genre, network, and audio and subtitle tracks are links: click one to search for it on the title's shelf (Control-click to copy it instead). On an iPhone or iPad, a title's page's names and tracks are too: tap one to search for it in Search (touch and hold to copy it). Back and Forward (⌘[ and ⌘], or ‹ › in the toolbar) step through the shelves and searches you've been to, as in a browser.

## Using Lists

Lists are yours: a Watchlist to start, and as many more as you make.

* **Making one:** on the Mac, File › New List (⇧⌘N), the ⊕ beside Lists in the sidebar, or a title's Lists star › New List…; on the iPhone and Apple TV, New List on the Lists shelf, or Add to List › New List… on a title. Type its name in place.
* **Adding titles:** the star (Lists) on a title's page, or Add to List in a title's context menu (on the iPhone and iPad, touch and hold its cover), checks each of your lists it's on (others' shared lists are theirs to change); New List… there makes one with it on. A title's star is yellow while it's on any.
* **Removing titles:** uncheck the list, or, on the iPhone and iPad, touch and hold a cover in the list and choose Remove from it.
* **Renaming and deleting:** a list's context menu in the sidebar, or the File menu while it's shown. Deleting asks first; its titles stay in the library.
* **Sharing:** Share List… shows it to everyone in the library, marked with two people; only you can change it. Stop Sharing List takes it back, though devices keep what they've already received.
* **Others' lists** they've shared appear under yours, named for them ("Avery's Favorites").
* **Downloading a list:** on the Mac, its context menu's Download All downloads every title on it; Delete Downloads deletes them, asking first for any that's the only copy. Downloaded's context menu has New List from Downloads, so what this Mac keeps is easy to download again.
* **Titles not here yet** can go on a list by name, from the command line (`cinematheque want add`, as [cli/README.md](../cli/README.md#placeholders) says); the title takes its place when its file arrives.

## Watching

* **Shelves:** on the Mac, Watching, Movies, Series, Watched, and Downloaded, then your lists; on the Apple TV and iPhone, Home, Movies, Series, Lists, and Watched (on the iPhone, Downloaded too). View › Sort By chooses each shelf's order, and View › Group by Series shows a tile per series on the Series shelf, its seasons opening below it.
* **Marks:** a thin white bar for how far you are, a green check when watched, a yellow star when on a list, and a blue arrow when downloaded. Click the watched mark on a title's page to change it.
* **The inspector,** on the Mac, shows the selected title: its cover, details, credits, quality, and its versions or episodes, each playable; a series', its seasons, then its years, episode count, and running time, its size in each quality, any episodes missing by number, and the cast and crew credited most; a season's, the same of that season, below its episodes. As details are read from about one episode a season, counts and a total running time show only where every episode's were read; else it says how many they're from. On an iPhone or iPad, a title's page shows the same below its description, episodes, or seasons.
* **Playing** resumes where you left off, on any of your devices. A season plays on from the episode you're partway through, else its next unwatched one, and on through every later season to the series' last episode (specials aside).
* **Where it plays:** on the Mac, in the library's window (Escape or Back returns); hold ⌘ as you click Play for a window of its own.
* **Starting over:** Start Over, or stopping within the first 10 seconds, which forgets where you were, so going back to the start sticks.
* **Forgetting what's watched:** the Watched shelf's Forget Watched… marks everything unwatched, asking first.
* **What plays:** Apple's players and browsers play MP4, M4V, and MOV files, not MKV or ISO. With [VLC](https://www.videolan.org/vlc/) installed, the Mac, iPhone, and Apple TV hand an MKV or ISO to it instead (Play says "Play in VLC"); where you stop there isn't saved.
* **Status bar,** on the Mac: View › Show Status Bar (⌘/) shows the shelf's counts below the covers, and what's under way or went wrong. It's hidden at first.

## Downloading

On a Mac, iPhone, or iPad, download what you'll watch away from home, or keep on hand when the network is slow:

* **Movies:** the download button beside the title's name downloads the version Play plays; on a Mac, Control-click it to choose a quality. Its size ends the details line (on an iPhone, the line under the button).
* **Series:** a season's download button chooses which episodes the device keeps as you watch: Nothing, the Next one or few, or All. The details line says what's chosen. In its list of episodes, each one here has a blue arrow, and one coming a ring, filling as it downloads (empty while it waits its turn).
* **Where:** on a Mac, `~/Movies/Cinematheque`, unless Settings › Downloads says otherwise; on an iPhone or iPad, inside the app, left out of backups, as each comes again from its source.
* **Space:** each choice gives its size and the space available for downloads: what's free, less what Cinematheque always leaves free (20 GB on a Mac, 2 GB on an iPhone or iPad). It's orange when a choice wouldn't fit; on an iPhone, it says what it needs and what's available.
* **While something streams,** downloads wait, so as not to slow it.
* **Sharing:** a Mac's downloads are a source like any other, so your other devices play from them while the app runs; an iPhone's and iPad's are its own.
* **What stays:** what you download yourself stays until you delete it, with Delete Download (a season's, Delete Season's Downloads) in the menu its download button opens, which asks first if it's the only copy.
* **What goes:** a series' episodes you've watched are deleted (unless you chose All), but only if a source still holds the same file, never the only copy.
* **On an iPhone or iPad:**
  * **Quality:** Settings › Downloads › Quality: Smaller (the smallest at 720p or above, so more fits; an iPhone's) or Same as Playing (the quality Play chooses; an iPad's).
  * **Delete Watched Downloads** (on at first): whatever you watch to the end is deleted, making room, and with Next the next episode comes; an only copy is kept, and Settings › Downloads says so.
  * **When:** only while Cinematheque is open; it pauses as you leave it and picks up when you're back. Before you go, choose Leaving Now (atop Downloaded, or in Settings › Downloads): it downloads everything asked for at once, keeping the screen on until it's done. If a source is off or out of reach, it says it's waiting for it, tries again every 30 seconds, and goes on once it's back.
  * **Downloaded,** on Home beside Watched, lists what's here and coming; swipe one to delete it. Settings › Downloads lists each with its size, and the space used and available.
  * **Offline:** a download plays from the device, with no network at all.

## Sharing with Others

A library is shared by the people in it, each on their own devices. Everyone sees the same catalog; each person keeps their own place in every video, their own watched marks, and their own lists.

* **Adding your own device:** on the new device, choose Join a Library; it shows a code. On a Mac already in the library, open Settings › Devices, find it under New Devices, enter the code, and choose Add. On an Apple TV or iPhone, it's at the end of Settings › Your Devices. Your new device then uses the library as you, with your places and lists.
* **Adding someone else:** the same, from Settings › People › New People (on an Apple TV or iPhone, at the end of Settings › People). They join as a person of their own, with nothing of yours.
* **From the command line:** `cinematheque person pair CODE` for your own device, or `cinematheque member pair CODE` for someone else's; off your network too (see [cli/README.md](../cli/README.md#sharing-a-library)).
* **Kept private:** your places, watched marks, and lists sync only among your own devices; nobody else in the library sees them, unless you share a list (see [Using Lists](#using-lists)).
* **Everyone's say:** any person in the library can add or remove another, whoever created it. Removing someone or one of their devices stops their later changes everywhere, while what they did before stands.
* **Leaving:** Leave This Library… (Settings › Devices on the Mac; Settings on the Apple TV and iPhone) takes this device out, asking first; it forgets the library and starts over at setup. Your other devices stay in.

The code seals what's sent, so only the device showing it can open it; the new device stops answering an address after 3 wrong tries from it, and everyone after 30, until it offers a new code. Each device checks, by signature, that every change comes from a person in the library, and serves the library only to their devices.

## Keeping Devices in Sync

There's no server: your devices sync directly with each other on your network, and only while their apps run. What they share is listed under [Setting Up a Home Library](#setting-up-a-home-library).

### Telling It's Out of Sync

* **Last seen:** Settings › Devices on a Mac (its Last Seen column), or Settings › Your Devices on an Apple TV or iPhone ("Seen 5 minutes ago"), says when each of your devices last synced with this one; "Not seen yet" means never.
* **A change missing:** something done on one device (a watched mark, a list, a new title) hasn't shown on another a minute after both were open.
* **On a computer,** `cinematheque sync` syncs at once, printing a line for each device it reached, and saying why for each it couldn't.

### Common Causes

* **Not on the same network:** a guest Wi-Fi, a VPN, or a network that keeps its devices apart (as some hotels' and offices' do) hides them from each other. Join the same Wi-Fi, without the VPN.
* **Local Network access off:** see [Troubleshooting](#troubleshooting).
* **The app not running:** an iPhone or Apple TV syncs only while Cinematheque is open. Open it for a minute at home, and it catches up.
* **A device removed:** it says so, and starts over at setup; join again (see [Sharing with Others](#sharing-with-others)).
* **Never awake together:** a phone used on the train and a Mac opened in the evening may never run at once. An always-on device carries between them.

### An Always-On Device

One of your devices that stays on, with Cinematheque running, so the others catch up through it whenever they're open. Simplest first:

* **A Mac** that stays on, with Cinematheque open (it needn't be in front), kept from sleeping in System Settings › Energy.
* **A Linux computer:** a home server, a Raspberry Pi, or a NAS that runs Linux programs or containers. Install the command-line app (see [Installing](#installing)), join it as one of your devices (`cinematheque person pair` shows a code; enter it in Settings › Devices), and run `cinematheque serve` in the background, with an hourly `cinematheque refresh --jitter 600`, as [cli/README.md](../cli/README.md#in-the-background) gives them. `cinematheque sync` then checks it reaches your devices.
* **A Mac without the app open:** `cinematheque serve` in Terminal, left open. It can't run as a login item yet, as macOS keeps such programs off the local network.

### What It Carries

* **For you:** everything your devices share: the catalog, sources, people, and devices, and your places, watched marks, and lists.
* **For other people in your library:** the catalog, people, and devices, and lists they've shared, but not their places, watched marks, or own lists. Those go only to their own devices, so yours never holds them. Each person who wants theirs carried needs an always-on device of their own: a Mac of theirs left on, or the command-line app joined as theirs.
* **Each app's own:** Cinematheque's catalog is apart from [Phonotheque](../../phonotheque/README.md)'s, so an always-on computer runs each app's `serve`, and each joins on its own.

## Watching in a Browser

The command-line app serves a web client, so you set up, browse, and play the library in a browser, with nothing installed. It runs on a computer that stays on: a home server, a NAS that runs Linux, or a Mac.

1. **Get the command-line app** onto that computer (see [Installing](#installing)).
2. **Serve it,** with a folder of videos (`--media`):

   ```sh
   cinematheque serve --media /srv/videos
   ```

3. **Open it in a browser on that computer:** `http://localhost:8008/`. From another computer, reach it through an SSH tunnel, which counts as that computer's own: `ssh -L 8008:localhost:8008 hal`, then open `http://localhost:8008/` there.
4. **Give it a library,** one of two ways:
   * **Create a Library,** if you have none yet.
   * **Join a Library,** to add it to one you have: it shows a code. Add it from one of your devices already in the library, as yours (see [Sharing with Others](#sharing-with-others)); the browser acts as that device's person, so add it from a device of whoever watches there.
5. **Add its folder as a source:** in Settings › Sources, choose Add This Server's Folder, then Refresh Library.
6. **Keep it running** in the background, as [cli/README.md](../cli/README.md#in-the-background) says, so it's there whenever someone opens it.

What to know:

* **Only a browser on that computer** acts as it (or one through an SSH tunnel to it), as anyone who could reach the port could otherwise act as you; any other is told so. On a network where everyone may, start it with `--permissive`. `--no-web` turns the web client off. It answers only by an IP address, a `.local` or single-word name, or `localhost`, so another website can't use it from your browser.
* **Download** brings a movie or an episode to the browser's own computer.
* **Changes** (what's watched, your lists) reach your other devices a few seconds after you stop making them.
* **More,** for the curious: [cli/README.md](../cli/README.md#in-a-browser).

## Keyboard Shortcuts

On the Mac:

| Keys | Does |
| --- | --- |
| ⌘, | Settings |
| ⇧⌘N | New List |
| ⌘R | Refresh Library |
| ⌘F | Find: the search field |
| ⌘[ and ⌘] | Back and Forward |
| ⌃⌘S | Show or Hide Sidebar |
| ⌘/ | Show or Hide Status Bar |
| Arrow keys | Move among the covers |
| Return | Play the selected title |
| Escape | Close the open series; in the search field, clear it |

While a video plays:

| Keys | Does |
| --- | --- |
| Space | Play or pause |
| ← and → | Back or ahead 10 seconds |
| F | Full screen |
| M | Mute |
| C | Captions on or off |
| Escape | Back to the library |

## Troubleshooting

* **"Couldn't be reached":** a source that didn't answer shows a warning in Settings › Sources, with why, and its titles are dimmed where it holds their only copy. Check that the NAS or Mac is on and on your network, and that its address hasn't changed; a Mac's folders are there only while Cinematheque runs on it, with sharing on.
* **A NAS asleep:** the first play may take a moment while its disks wake; Cinematheque tries any other copy at once. To wake it less, set Look for videos to a day or longer (see [Refreshing the Library](#refreshing-the-library)).
* **"Another file is in its place":** a download found a different file where it would go, in the downloads folder. Cinematheque leaves it alone in case it's yours: Settings › Downloads names it, with Show in Finder; move or delete it, and the download goes on.
* **A retagged file not noticed:** editing a file's tags in place doesn't change its folder, so automatic looks can miss it. Choose Refresh Library (⌘R), which looks through every folder afresh.
* **A title in the wrong place,** or split in two: rename its file or folder as [Naming Your Files and Folders](#naming-your-files-and-folders) says, with its year, then Refresh Library.
* **A device removed:** a device removed from the library forgets it and returns to setup, saying why. To use it again, join again with a new code.
* **Devices or a NAS not found:** Cinematheque needs Local Network access. On a Mac, turn it on in System Settings › Privacy & Security › Local Network; on an iPhone, in Settings › Privacy & Security › Local Network; then reopen the app. Devices also need to be on the same network, or reached as [cli/README.md](../cli/README.md#sharing-a-library) says.
* **An MKV won't play:** Apple's players can't; install [VLC](https://www.videolan.org/vlc/), or convert it to MP4.
* **Still stuck?** Help › Report an Issue… on the Mac.
