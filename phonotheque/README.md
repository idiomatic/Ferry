# Phonotheque

Phonotheque plays the audiobooks you keep on a NAS or on your own computers, on a Mac and an iPhone. Wherever you listen, your other devices pick up where you stopped. As it plays, it can show the book's words, the word being spoken marked, from transcripts your Mac makes. There's no server to run, no account, and nothing to subscribe to: your devices share the library directly with each other, and with the family and friends you invite.

> **Status:** a prototype, at version 0.1 (see [Status](#status)).

<p align="center"><picture><source media="(prefers-color-scheme: light)" srcset="docs/screenshots/hero-light.png"><img src="docs/screenshots/hero-dark.png" alt="The Mac app's Books shelf, the inspector on a book partway through, and in front of it, the iPhone app's player showing the book's words" width="820"></picture></p>

<table><tr>
<td align="center"><a href="docs/screenshots/mac-library-dark.png"><picture><source media="(prefers-color-scheme: light)" srcset="docs/screenshots/mac-library-light.png"><img src="docs/screenshots/mac-library-dark.png" alt="The Mac app's library window: the shelves, the Books shelf with each book's progress, and the inspector on a book partway through" height="120"></picture></a><br><sub>Mac library</sub></td>
<td align="center"><a href="docs/screenshots/mac-player-dark.png"><picture><source media="(prefers-color-scheme: light)" srcset="docs/screenshots/mac-player-light.png"><img src="docs/screenshots/mac-player-dark.png" alt="The Mac app's player window: the book's gauge marked at each chapter, the chapter's slider, the controls, and the transcript, the word being spoken marked" height="120"></picture></a><br><sub>Mac player</sub></td>
<td align="center"><a href="docs/screenshots/iphone-dark.png"><picture><source media="(prefers-color-scheme: light)" srcset="docs/screenshots/iphone-light.png"><img src="docs/screenshots/iphone-dark.png" alt="The iPhone app: the full player showing the transcript, and the book's page with the mini player along its foot" height="120"></picture></a><br><sub>iPhone</sub></td>
</tr></table>

<sub>Shown on a made-up library.</sub>

## What it does

* **Plays from where your books are.** A NAS, a web server, or folders on a Mac: Phonotheque reads them over HTTP and never changes or copies their files, except to download a book you ask for.
* **Knows a book by its tags, not its folders.** Your collection's layout is your own (a folder per format, `Author/Title/04 Chapter 1.m4b`), so Phonotheque reads each file's tags the way Music does (album artist, album, disc and track, composer for the narrator), and uses its path only for what the tags lack. The same book's copies meet wherever they lie.
* **One place across every copy.** Your place is a time into the whole book, not into a file, so it holds whether you play a book's AIFF on the Mac or its AAC, a fifth the size, on your phone, and on whichever of your devices you pick up next.
* **Plays the smallest copy that will do.** A book's variants (AAC, MP3, AIFF, and their bit rates) are told apart and ranked, so a phone fetches the small one. If one copy stops answering, it moves to another.
* **By the chapter.** The player shows the book's progress as a gauge marked at each chapter, and a slider for the chapter playing. Books whose files are cut every few minutes, like CD rips, have their pieces joined into chapters; and where tracks name no chapters at all, Phonotheque can find them by listening for "Chapter seven" at each track's start. You can also join and split chapters yourself.
* **Transcripts.** On macOS 26 and iOS 26, Apple's speech model transcribes on the device: a whole book on a Mac, shared with your other devices, or a book as it plays. Click a word to play from it.
* **Downloads,** on a Mac and an iPhone, for away from home, with the book's transcript.
* **Lists,** of your own or shared with the people in your library, starting with Want to Listen.
* **Works offline.** Every device keeps the whole library, so browsing never waits on the network, and catches up with the others when it can reach them.

## Why not Apple Books

Books is polished, and has CarPlay, Apple Watch, and Siri. But it can't do three things Phonotheque is for:

* **Getting books onto a phone:** iOS Books takes an M4B only by Finder's sync from a Mac, so a phone can't fetch a book from the NAS on its way out the door.
* **Sharing a place:** iCloud doesn't reliably carry your place in an audiobook you added yourself, and nothing else can read it.
* **Transcripts:** it has none.

## Status

A prototype: its first release is 0.1, the Mac app and the command-line app. Expect rough edges, and changes between versions.

| | State |
| --- | --- |
| **Mac** (macOS 15+) | Setup, shelves, a book's page, the player window with its transcript, downloads, transcribing, and Settings for sources, people, devices, and downloads |
| **iPhone and iPad** (iOS 18+) | Setup, the Mac's shelves (stacked), a book's page, the mini and full players with the transcript, downloads, and Settings; Home, Library, Lists, and Search tabs still to come |
| **Command-line app** | For macOS and Linux, for a computer that stays on: looking through sources, syncing, and listing books |
| **Still to come** | Downloading the book you're listening to on its own, and Leaving Now on the iPhone (fetching what's wanted at once); a Finished shelf; CarPlay and Apple Watch |

[DEVELOPMENT.md](DEVELOPMENT.md#plan) has the plan, step by step.

## How it works

Every device keeps its own copy of the library, and of each person's place in each book, but not the audio, which it plays from the book's sources or a download. Devices sync directly with each other on your network, with no server in the middle.

* **Library:** the books shared by its people and their devices, and where each book's files are.
* **Source:** a folder or server holding your audiobooks, read and never changed. A NAS or web server needs nothing installed; a Mac shares its folders, and its transcripts, while Phonotheque runs.
* **Variant:** a book's tracks in one encoding, such as AAC at 256 kbps or AIFF, wherever they're kept.
* **Device:** anything running Phonotheque. A new one joins by a six-digit code it shows, entered on a device already in the library.

Phonotheque shares its libraries with [Cinematheque](../cinematheque/README.md), its sibling for video: a device that's joined one is in the other's too.

## Getting it

* **The Mac app and the command-line app** (for macOS and Linux) are on the [releases page](https://github.com/idiomatic/Phonotheque/releases).
* **The iPhone and iPad app** isn't released yet: build it with Xcode, as [apple/README.md](apple/README.md) says; the command-line app builds with Zig, as [cli/README.md](cli/README.md) says.

### Opening the Mac app

Releases aren't notarized yet, so macOS stops the app the first time it's opened:

1. Unzip it, move Phonotheque.app to Applications, and open it.
2. When macOS says it can't check it for malicious software, choose Done.
3. In System Settings › Privacy & Security, under Security, choose Open Anyway beside Phonotheque, and confirm with your password.

Control-click › Open no longer gets past the check since macOS 15. Or clear the download's quarantine mark in Terminal, then open it as usual:

```sh
xattr -dr com.apple.quarantine /Applications/Phonotheque.app
```

### Running the command-line app

On macOS, clear the mark a browser's download leaves (a file fetched with `curl` has none):

```sh
tar -xzf phonotheque-*.tar.gz
cd phonotheque-*/
xattr -d com.apple.quarantine phonotheque
./phonotheque --version
```

On Linux, it needs SQLite and Avahi's library for DNS-SD, with Avahi's daemon running: `apk add sqlite-libs avahi-compat-libdns_sd` (Alpine), `dnf install sqlite-libs avahi-compat-libdns_sd` (Fedora), or `apt install libsqlite3-0 libavahi-compat-libdnssd1` (Debian, Ubuntu).

Check any download against its `.sha256` file (`shasum -a 256 -c FILE.sha256` on macOS, `sha256sum -c FILE.sha256` on Linux).

## Getting started

1. **Open the app** and create a library, or join one by the code it shows, entered on a device already in it.
2. **Add a source:** on the Mac, Settings › Sources, then Add Folder or Add Server under the table. Phonotheque looks through it and the books appear; File › Look for New Books looks again.
3. **Transcribe a book,** if you like: on the Mac, Transcribe Book in its row's menu. Its transcript is shared with your other devices as it's done.

<p align="center"><a href="docs/screenshots/mac-settings-dark.png"><picture><source media="(prefers-color-scheme: light)" srcset="docs/screenshots/mac-settings-light.png"><img src="docs/screenshots/mac-settings-dark.png" alt="The Mac app's Settings, each pane in its window: People, the library's people and New People; Devices, your devices and New Devices; Sources, sharing this Mac's folders and the sources, each with its count of files; Downloads, the folder and the books downloaded, with their sizes; and Transcripts, its folder" width="820"></picture></a></p>

## Using it

The [guide](docs/guide.md) covers it all, and the Mac app's Help menu opens each of its sections: [setting up a home library](docs/guide.md#setting-up-a-home-library), [adding audiobooks](docs/guide.md#adding-audiobooks) and [naming their files](docs/guide.md#naming-your-files-and-folders), [listening](docs/guide.md#listening), [transcripts](docs/guide.md#transcripts), [chapters](docs/guide.md#finding-chapters), [lists](docs/guide.md#using-lists), [downloading](docs/guide.md#downloading), [sharing with others](docs/guide.md#sharing-with-others), [keyboard shortcuts](docs/guide.md#keyboard-shortcuts), and [troubleshooting](docs/guide.md#troubleshooting).

## Privacy

Phonotheque has no accounts and no central server. Nothing leaves your devices except to the devices in your library and the sources you add. Your places, and your lists unless you share them, sync only directly among your own devices. Transcripts are made on your devices by Apple's speech model, and chapters are never looked up from an outside service, which would tell it what you listen to. It's all kept from other people, but not hardened against someone with access to a device that holds it.

## For developers

Phonotheque is developed in the [Ferry monorepo](../README.md), on [Ferry](../ferry/README.md) (libraries, people, devices, and sync) and [Freight](../freight/README.md) (sources, copies, and downloads), as Cinematheque is.

* **What's built:** the docs beside its code specify it, as [AGENTS.md](AGENTS.md) maps them; [ARCHITECTURE.md](ARCHITECTURE.md) lists its keys and how it's built, and [DEVELOPMENT.md](DEVELOPMENT.md) holds the plan, spikes, and open questions.
* **Components:** the [core](core/README.md), the [command-line app](cli/README.md), and the [Apple app](apple/README.md).
* **Specifications** it relies on are indexed in [docs/specifications](docs/specifications/README.md).
* **Releases** are tagged in the monorepo (`phonotheque-v0.1`) and published at [idiomatic/Phonotheque](https://github.com/idiomatic/Phonotheque/releases) (`v0.1`), as [storefront/README.md](storefront/README.md) says, with what changed in [CHANGELOG.md](CHANGELOG.md).

## How it was made

Phonotheque was written with [Claude](https://claude.com).

## License

Phonotheque is licensed under the BSD 3-Clause License; see [LICENSE](../LICENSE).
