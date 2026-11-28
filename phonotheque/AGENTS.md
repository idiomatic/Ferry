# Phonotheque

Audiobooks kept on a NAS or on devices at home, listened to on an iPhone, a Mac, or in a browser from wherever a copy is, each person's progress shared among their devices. It's an app on Ferry, whose [CONTRACT.md](../ferry/CONTRACT.md) binds this file.

This file specifies what's built; nothing is yet. Plans and the spikes that decide them are in [DEVELOPMENT.md](DEVELOPMENT.md); outside specifications are indexed in [docs/specifications](docs/specifications/README.md).

## Lexicon

[Ferry's words](../ferry/AGENTS.md#lexicon) are Phonotheque's, plus:

* **Book:** one audiobook, an M4B or a folder of files (MP3, M4A) in order.
* **Chapter:** a named span of a book, from an M4B's chapter track, else a file of a folder.
* **Transcript:** a book's words, each with its time, beside it as a WebVTT file.

## Principles

* **Sources keep the collection:** a NAS, or devices sharing folders; no server runs Phonotheque's code but Ferry's own on devices.
* **Devices keep what's next:** the book in progress and the next in its series, downloaded while home, for minutes to days away; deleted once finished and held alike elsewhere.
* **One progress per person per book,** shared by their devices, each device's last kept too, so another can offer to jump to it.
* **A device is its person's:** what it plays moves its owner's progress.
* **Its own player, not Apple Books:** iOS Books takes an M4B only by Finder's sync from a Mac, and keeps its place where nothing else reads it.

## Platforms

* **iPhone and Mac:** SwiftUI and AVFoundation; the Mac also makes transcripts.
* **Web client:** plain HTML, CSS, and JavaScript (`<audio>`, Media Session) on [Ferry's web server](../ferry/DEVELOPMENT.md#the-web), with no Apple technology and no transcripts.

## Implementation

* **The audiobook content type** (`a/`): kept here and given to Ferry ([its CONTRACT.md](../ferry/CONTRACT.md#what-each-owns)).
* **Apple apps:** Swift for what needs Apple's interfaces (SwiftUI, AVFoundation, Speech), Zig for logic where it suits, linking Ferry as an XCFramework and FerryKit for setup and pairing.
* **Web service:** Zig 0.17+ on Ferry, with `Io` for whatever waits, serving the web client without Apple technology.
