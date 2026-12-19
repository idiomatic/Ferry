# Phonotheque Help

How to set up Phonotheque, give it your audiobooks, listen, and share them with the people in your library. The [README](../README.md) says what it is; [cli/README.md](../cli/README.md) covers the command line. On a Mac, the Help menu opens each section here.

* [Getting Started](#getting-started)
* [Setting Up a Home Library](#setting-up-a-home-library)
* [Adding Audiobooks](#adding-audiobooks)
* [Naming Your Files and Folders](#naming-your-files-and-folders)
* [Listening](#listening)
* [Transcripts](#transcripts)
* [Finding Chapters](#finding-chapters)
* [Using Lists](#using-lists)
* [Downloading](#downloading)
* [Sharing with Others](#sharing-with-others)
* [Keeping Devices in Sync](#keeping-devices-in-sync)
* [Keyboard Shortcuts](#keyboard-shortcuts)
* [Troubleshooting](#troubleshooting)

## Getting Started

1. **Install the app:** the Mac app is on the [releases page](https://github.com/idiomatic/Phonotheque/releases), as the [README](../README.md#getting-it) says, with how to open it the first time; the iPhone and iPad app isn't released yet.
2. **Create a library,** or join one you or someone you share with already has, by the code the app shows (see [Setting Up a Home Library](#setting-up-a-home-library)).
3. **Add your audiobooks:** in Settings (⌘,) › Sources, Add Folder or Add Server under the list (see [Adding Audiobooks](#adding-audiobooks)). Phonotheque looks through it and the books appear.
4. **Play a book:** select it and choose Play. Wherever you stop, your other devices pick up from there.

The Mac has two windows: the library (⌘2), for choosing, downloading, and transcribing, and the player (⌘1), for listening. Closing the player doesn't stop the book.

When the app first reaches your network, macOS asks to let it find devices on your local network. Allow it, or it can't reach your NAS or your other devices (see [Troubleshooting](#troubleshooting)).

## Setting Up a Home Library

A library is your collection of audiobooks, the people who share it, and their devices. There's no server or account behind it: every device keeps its own copy and syncs directly with the others on your network.

* **Where the books live:** wherever they already are. A NAS that serves files over the web, or a Mac sharing its folders while Phonotheque runs, is all it takes. Phonotheque only reads them, and never changes or copies them unless you download one.
* **Creating it:** on the first device, choose Create a Library. Do this once; every other device joins it.
* **Joining it:** on each other device, choose Join a Library. It shows a 6-digit code; enter it on a device already in the library, as [Sharing with Others](#sharing-with-others) says, choosing whether the new device is yours or someone new's.
* **Cinematheque apart:** [Cinematheque](../../cinematheque/README.md), the video app, is a device of its own on every computer, phone, and Apple TV: it joins a library on its own, you name yourself in each app, and each finds only its own app's devices; joining or naming in one doesn't carry to the other.

What syncs and what doesn't:

* **Everyone's:** the books (their details, chapters found or set, and where each file is), the sources, the people, and their devices.
* **Yours alone:** your place in each book, what you've finished, and your lists, shared only among your own devices, unless you share a list.
* **Each device's own:** its downloads, its own settings (where downloads go, which of its folders it shares), and a transcript made as a book plays.
* **Not at all:** the audio itself, which plays from your sources or a download. A Mac's transcripts reach your other devices as a source, as its folders do.

Devices sync on their own while the app runs, about every minute and whenever you change something. A device away from home catches up when it's back.

## Adding Audiobooks

A source is a folder of audiobooks your devices can reach over your network.

* **A folder on a Mac:** Settings › Sources › Add Folder: a folder on the Mac, on a drive plugged into it, or on a NAS share mounted in Finder. While the app runs, it shares the folder with your other devices. To keep your folders to this Mac, turn off Share this Mac's folders, downloads, and transcripts on your network, above the list.
* **A web server:** if your books are on a server that already serves files, such as a NAS's web server, Caddy, nginx, or Apache, choose Add Server and give its address. Any server that lists its folders will do.
* **Looking again:** Phonotheque looks through a source as you add it, and again only when you ask: File › Look for New Books (⌘R) lists every folder afresh, reading only files that are new or changed.
* **A book retagged:** a book's row menu has Refresh Cover and Details, reading its files again however unchanged they look.
* **Skipping folders:** a source's sheet in Settings › Sources takes folders to skip, separated by commas (`AIFF (in progress)`), for rips not ready yet.
* **Removing a source** removes its books from the library on every device, unless another source has them; its files stay where they are.

Phonotheque reads M4B, M4A, MP4, MP3, and AIFF files, not FLAC or WAV. A book's copies in several formats (AAC, MP3, AIFF) are kept side by side as its variants; each device plays the smallest that will do, unless you choose one on the book's page.

## Naming Your Files and Folders

Phonotheque knows a book by its files' tags, the way Music reads them, so your folders can be laid out however you like. Folder and file names fill in only what the tags leave out.

* **Book:** the album.
* **Author:** the album artist, else the artist.
* **Narrator:** the composer.
* **Order:** the disc and track numbers.
* **Series and its number:** MP4's movement name and number (as Music's Work and Movement), ID3's `MVNM` and `MVIN`, or a `SERIES` tag.
* **Also read:** the year, genre, description, and publisher, from the book's first track; and each track's title, which names its chapter.
* **Cover:** the first track's embedded picture, else an image beside the tracks named `cover.jpg`, `cover.png`, `folder.jpg`, or `folder.png`.

Without tags, names say it, from the folders up:

```
Audiobooks/Martha Wells/All Systems Red/01 Chapter 1.mp3
Audiobooks/Martha Wells/The Murderbot Diaries/2. Artificial Condition/01.m4b
Audiobooks/Andy Weir/Project Hail Mary/1-01 Opening.m4a
```

* **A book's folder** names the book; the folder above it, its author.
* **A folder of numbered book folders** is a series (`2. Artificial Condition` is its second book), its author the folder above it.
* **A file's leading numbers** are its disc and track (`1-01`, `04`); the rest of its name, the track's title.
* **Folders above the author** (`Audiobooks`, a folder a format) aren't read, so the same book's copies in different folders, or on different sources, meet as one.
* **Anything else beside a book's tracks,** a PDF say, is kept as its bonus.

## Listening

The player window (Window › Player, ⌘1) holds what's playing:

* **The book's gauge,** along the top, is the whole book, a gap marking each chapter. Point at it to see a chapter's name and start; click to go to a chapter's beginning.
* **The chapter's slider,** below it, is the chapter playing, for finer moves. The times beneath say what's left of the chapter and the book; point at one for the time into it.
* **Controls:** previous chapter (this chapter's start, if more than 3 seconds in), back 15 seconds, play or pause, ahead 30 seconds, and next chapter; the chapter's name opens a menu of every chapter.
* **Speed, sleep, AirPlay, and the transcript** are in the capsule at the window's top right, shown as the pointer comes over the window. Speed runs from 0.8× to 3×, keeping the voice's pitch, set for each book. The sleep timer pauses after 5 to 60 minutes, or at the chapter's end, fading out over its last 10 seconds.
* **Your place** is saved as you go, and when you pause or quit. If another of your devices got further, the book's page offers to jump there ("Jump to 4:12:30 from iPhone").
* **Finished:** a book is finished in its last 30 seconds, or by its page's finished mark. Marking it unfinished forgets your place, asking first.
* **Starting over:** choose the first chapter.
* **Keep Player on Top** (View) floats the player over other apps' windows.
* **Show in Library:** click the player's cover; in the library, Show in Player (in the toolbar) loads the selected book, paused.

Away from the window, the Controls menu, the keyboard, your headphones' buttons, and the system's Now Playing controls drive it. Unplugging headphones pauses.

## Transcripts

On macOS 26 and iOS 26, Phonotheque can show a book's words as it plays, the word being spoken marked, made on your device by Apple's speech model (in English).

* **Showing it:** the transcript button (a quote bubble) in the player, or View › Show Transcript (⌘T). Click any word to play from it.
* **Transcribe Book,** on the Mac, in a book's row menu or its page's ⋯ menu, makes the whole book's transcript, a track at a time, one book after another; the status bar says how far it is. Stop Transcribing stops it, and it goes on later where it was; Don't Transcribe takes a waiting book out of line.
* **Shared:** a Mac's transcripts are shared with your other devices while Phonotheque runs on it, and a downloaded book brings its transcript along.
* **As it plays:** a book without a transcript is transcribed a track ahead as you listen, on that device alone, kept only for a while.
* **Uncertain words:** View › Highlight Uncertain Words marks the words the speech model was least sure of, in yellow, stronger as it's less sure; point at one to see how sure.
* **Saving:** File › Save Transcript… (⇧⌘S) saves a book's transcript as a WebVTT file (`.vtt.gz`), which other players read too. On the iPhone, Share Transcript, at the player's top while the transcript shows, shares it as plain text.

## Finding Chapters

Phonotheque shows a book by its chapters, as its files name them:

* **Chapter markers** in a file, as M4Bs carry, are its chapters.
* **Otherwise each track is one,** named by its title; tracks cut every few minutes, as CD rips are, join into chapters where their titles say so ("Chapter 3", "Chapter 3 (Part 2)").
* **Found by what's said:** where the tracks name no chapters at all ("Track 07"), a Mac or iPhone that can transcribe listens to each track's first seconds for "Chapter seven", "Part two", "Prologue", and the like, as the book is first played. To do it yourself, choose Find Chapters in the book page's ⋯ menu; it says how many it found.
* **By hand:** a chapter's menu on the book's page joins it with the one before, or splits it where you're listening.
* **Going back:** Use Tracks' Chapters, in the ⋯ menu, forgets chapters found or set by hand.

Chapters found or set are shared with everyone in the library. Phonotheque never looks chapters up online, which would tell a service what you listen to.

## Using Lists

Lists are yours: Want to Listen to start, and as many more as you make.

* **Making one:** File › New List (⇧⌘N), or the ⊕ beside Lists in the sidebar, shown as the pointer comes near. Type its name in place.
* **Adding books:** the star (Lists) on a book's page, or Lists in a book's row menu. A book's star is yellow while it's on any list.
* **Who sees it:** a list's menu in the sidebar (on an iPhone or iPad, touch and hold it) sets it to Only You, Everyone Sees It (everyone in the library sees it; only you change it), or Everyone Changes It. The same menu renames it, and deletes it, asking first.
* **Others' lists** they've shared appear under yours, named for them ("Avery's Road Trip").
* **Downloading a list:** its menu's Download All downloads every book on it; Delete Downloads deletes them, asking first for any that's the only copy. Downloaded's menu has New List from Downloads, so what this device keeps is easy to download again.

## Downloading

On a Mac or an iPhone, download a book for away from home:

* **Downloading:** the download button beside the book's name on its page. A ring fills as it comes; Downloaded, in the sidebar, lists every book here or coming.
* **Its transcript** comes with it, if the book has one.
* **Where:** on a Mac, `~/Music/Phonotheque/Downloads`, unless Settings › Downloads says otherwise; on an iPhone, the app's own storage.
* **Leaving Now** (iPhone): downloads only run while Phonotheque is open. Before you go, choose Leaving Now (atop Downloaded, or in Settings › Downloads): it downloads everything asked for at once, keeping the screen on until it's done. If a source is off or out of reach, it says it's waiting for it, tries again every 30 seconds, and goes on once it's back.
* **Space:** downloads always leave 20 GB free on a Mac and 2 GB on an iPhone, and wait, saying so, when a book won't fit.
* **Already here:** a book in one of this Mac's own folders needs no download ("Already on this Mac").
* **Deleting:** the download button's menu, or Settings › Downloads. A book whose download is its only copy anywhere asks first.
* **When you finish a book,** its download is deleted, but only if a source still holds the same files.

## Sharing with Others

A library is shared by the people in it, each on their own devices. Everyone sees the same books; each person keeps their own place in every book, their own finished marks, and their own lists.

* **Adding your own device:** on the new device, choose Join a Library; it shows a code. On a Mac already in the library, open Settings › Devices, find it under New Devices, enter the code, and choose Add. Your new device then uses the library as you, with your places and lists.
* **Adding someone else:** the same, from Settings › People › New People. They join as a person of their own, with nothing of yours.
* **Kept private:** your places, finished marks, and lists sync only among your own devices; nobody else in the library sees them, unless you share a list (see [Using Lists](#using-lists)).
* **Everyone's say:** any person in the library can add or remove another, whoever created it. Removing someone or one of their devices stops their later changes everywhere, while what they did before stands.
* **Leaving:** Settings › Devices › Leave This Library… takes this device out, asking first; it forgets the library and starts over at setup. Your other devices stay in.

## Keeping Devices in Sync

There's no server: your devices sync directly with each other on your network, and only while their apps run. What they share is listed under [Setting Up a Home Library](#setting-up-a-home-library).

### Telling It's Out of Sync

* **Last seen:** Settings › Devices on a Mac (its Last Seen column), or Settings on an iPhone ("Seen 5 minutes ago", under each device), says when each of your devices last synced with this one; "Not seen yet" means never.
* **A change missing:** something done on one device (your place in a book, a finished mark, a list, a new book) hasn't shown on another a minute after both were open.
* **On a computer,** `phonotheque sync` syncs at once, printing a line for each device it reached, and saying why for each it couldn't.

### Common Causes

* **Not on the same network:** a guest Wi-Fi, a VPN, or a network that keeps its devices apart (as some hotels' and offices' do) hides them from each other. Join the same Wi-Fi, without the VPN.
* **Local Network access off:** see [Troubleshooting](#troubleshooting).
* **The app not running:** an iPhone syncs only while Phonotheque is open. Open it for a minute at home, and it catches up.
* **A device removed:** it says so, and starts over at setup; join again (see [Sharing with Others](#sharing-with-others)).
* **Never awake together:** a phone used on the train and a Mac opened in the evening may never run at once. An always-on device carries between them.

### An Always-On Device

One of your devices that stays on, with Phonotheque running, so the others catch up through it whenever they're open. Simplest first:

* **A Mac** that stays on, with Phonotheque open (it needn't be in front), kept from sleeping in System Settings › Energy.
* **A Linux computer:** a home server, a Raspberry Pi, or a NAS that runs Linux programs or containers. Get the command-line app for Linux from the [releases page](https://github.com/idiomatic/Phonotheque/releases), join it as one of your devices (`phonotheque person pair` shows a code; enter it in Settings › Devices), and run `phonotheque serve` in the background, with an hourly `phonotheque refresh --jitter 600`, as [cli/README.md](../cli/README.md#in-the-background) gives them. `phonotheque sync` then checks it reaches your devices. An app for Linux with a window is planned.
* **A Mac without the app open:** `phonotheque serve` in Terminal, left open. It can't run as a login item yet, as macOS keeps such programs off the local network.

### What It Carries

* **For you:** everything your devices share: the books, their chapters, sources, people, and devices, and your places, finished marks, and lists.
* **For other people in your library:** the books, people, and devices, and lists they've shared, but not their places, finished marks, or own lists. Those go only to their own devices, so yours never holds them. Each person who wants theirs carried needs an always-on device of their own: a Mac of theirs left on, or the command-line app joined as theirs.
* **Each app's own:** Phonotheque's books are apart from [Cinematheque](../../cinematheque/README.md)'s catalog, so an always-on computer runs each app's `serve`, and each joins on its own.

## Keyboard Shortcuts

On the Mac:

| Keys | Does |
| --- | --- |
| ⌘, | Settings |
| ⇧⌘N | New List |
| ⌘R | Look for New Books |
| ⇧⌘S | Save Transcript… |
| ⌘F | Find: the search field |
| ⌘T | Show or Hide Transcript |
| ⌘/ | Show or Hide Status Bar |
| ⌘1 | Player window |
| ⌘2 | Library window |
| Return | Play the selected book |
| Escape | In the search field, clear it, then leave it |

Playing, wherever you're not typing:

| Keys | Does |
| --- | --- |
| Space | Play or pause |
| ← or ⌘← | Back 15 seconds |
| → or ⌘→ | Ahead 30 seconds |
| ⌥⌘← | Previous chapter |
| ⌥⌘→ | Next chapter |

## Troubleshooting

* **"Couldn't be reached":** a source that didn't answer shows a warning in Settings › Sources, with why. Check that the NAS or Mac is on and on your network; a Mac's folders and transcripts are there only while Phonotheque runs on it, with sharing on. A book with another copy plays from that one.
* **A NAS asleep:** the first play may take a moment while its disks wake. Phonotheque looks through sources only when you ask, so it never wakes the NAS on its own.
* **"Another file is in its place":** a download found a different file where it would go, in the downloads folder. Phonotheque leaves it alone in case it's yours: Settings › Downloads names it, with Show in Finder; move or delete it, and the download goes on.
* **A retagged book not noticed:** choose Refresh Cover and Details in its row menu, or Look for New Books (⌘R), which lists every folder afresh.
* **A book split in two, or under the wrong author:** its tracks' album and album artist tags differ. Make them agree (see [Naming Your Files and Folders](#naming-your-files-and-folders)), then Look for New Books.
* **No transcript or Find Chapters:** both need macOS 26 or iOS 26, and English speech.
* **A device removed:** a device removed from the library forgets it and returns to setup, saying why. To use it again, join again with a new code.
* **Devices or a NAS not found:** Phonotheque needs Local Network access. On a Mac, turn it on in System Settings › Privacy & Security › Local Network; on an iPhone, in Settings › Privacy & Security › Local Network; then reopen the app.
* **Still stuck?** Help › Report an Issue… on the Mac.
