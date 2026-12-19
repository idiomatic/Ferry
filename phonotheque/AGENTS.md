# Phonotheque

Audiobooks kept on a NAS or on devices at home, listened to on a Mac or an iPhone from wherever a copy is, each person's place shared among their devices. It's an app on Ferry and Freight, bound by Ferry's [CONTRACT.md](../ferry/CONTRACT.md); libraries, replication, pairing, sources, copies, crawls, and downloads are theirs ([Ferry's AGENTS.md](../ferry/AGENTS.md), [Freight's](../freight/AGENTS.md)), not restated here.

This file is a guide: what Phonotheque is, its words, where each part is specified, and how it's built and tested. A prototype is built (the core, the command-line app, and the app for the Mac and iPhone), [DEVELOPMENT.md](DEVELOPMENT.md#plan) saying how far. Its keys and fields, and how it's built, are in [ARCHITECTURE.md](ARCHITECTURE.md); plans, spikes, and open questions in [DEVELOPMENT.md](DEVELOPMENT.md); outside specifications in [docs/specifications](docs/specifications/README.md); rules common to the monorepo in its [AGENTS.md](../AGENTS.md).

## Lexicon

Ferry's [Lexicon](../ferry/AGENTS.md#lexicon) and Freight's ([its](../freight/AGENTS.md#lexicon)) hold here, plus:

* **Book:** audiobooks' item, by author and title, whatever its variants. Not album, title, or audiobook (but in prose).
* **Variant:** a book's tracks in one encoding (`aac-256`, `mp3-64`, `pcm`), as its files say, wherever they are; variants differ vastly in size (a book's AIFF five times its AAC). Not format, quality, edition, or rendition.
* **Track:** one file of a variant, in its order (disc, then track). Not part or file (but in prose).
* **Chapter:** a named span of a book: a track, or a marker within one. Not section or track.
* **Series:** books in order, each with its place (`3`, `3.5`). Not collection or saga.
* **Bonus:** a book's file that isn't audio (a PDF). Not extra or attachment.
* **Transcript:** a book's words, each with its time, as a WebVTT file. Not captions or text.
* **Listening** and **finished:** Ferry's progress, shown; a book begun and not finished is listening.

## Principles

* **Sources keep the collection:** a NAS (static, running no Phonotheque code) or devices' folders served; no server of its own.
* **One timeline a book:** a place is a time into the whole book, not into a track, so it holds across a book's variants (an AAC made from an AIFF times alike) and across devices.
* **Devices keep what's playing:** the book listening (never the next in its series, unasked), downloaded while home, in the smallest variant that plays; deleted once finished and held alike elsewhere.
* **A device is its person's:** what it plays moves its person's progress; each device's last place is kept too, so another can offer to jump to it.
* **Files say what they are; paths only hint:** a collection's layout is its keeper's convention (a folder per format, `Author/Title/04 Chapter 1.m4b`), with its slips (`Elle Wiesel` beside `Elie Wiesel`) and its names' `_` for `:` and `?`; so keys and names come from each file's tags and encoding, alike on every device that reads it, and its path stands in only for what its tags lack.
* **Its own player, not Apple Books:** iOS Books takes an M4B only by Finder's sync from a Mac, and keeps its place where nothing else reads it.

## Components

* **One package** ([build.zig](build.zig)), as Cinematheque's: [core](core/README.md), the Zig library (the content type, describing, views, what's kept), its C interface `pq_` ([phonotheque.h](core/include/phonotheque.h)), exporting Ferry's and Freight's beside it on one copy of each; [cli](cli/README.md), `phonotheque`, for macOS and Linux, optional, for a server's crawling, syncing, and serving its folders, and for tests.
* [apple](apple/README.md): one SwiftUI app, `com.rbrian.phonotheque`, for macOS 15+ and iOS 18+ (the iPad's shelves in a sidebar beside the books and a book's page, the iPhone's as a list).
* [storefront](storefront/README.md): what's published at `idiomatic/Phonotheque`.

## Where it's specified

Each part's spec is beside its code; a change updates the doc here that specifies it.

* **[core/README.md](core/README.md):** As Ferry's app; Library (reading, keys, describing, covers, refreshing, chapters, ranking, progress); Crawling; What a device keeps, as the core plans it.
* **[apple/README.md](apple/README.md):** targets and running; shelves, lists, a book's page, and searching; the Mac's windows and Settings; the iPhone and iPad; Playing; what a device keeps, as the app shows it; Debugging.
* **[Transcripts' README](apple/Phonotheque/Transcripts/README.md):** transcripts made, shared, opened, shown, and saved.
* **[cli/README.md](cli/README.md):** the command-line app's commands.
* **[docs/guide.md](docs/guide.md):** the user's guide, each section a Help menu topic ([HelpTopics.swift](apple/Phonotheque/App/HelpTopics.swift), checked against it by the root's `zig build check`); agrees with the specs above, which win.
* **[SECURITY.md](SECURITY.md):** who's trusted, each parser's bounds, and what others can grow.
* **[ARCHITECTURE.md](ARCHITECTURE.md):** keys and fields, the network, building, versions, releases, CI, and fixtures.
* **[storefront/README.md](storefront/README.md)**, **[tools/README.md](tools/README.md):** what's published; the mock library and screenshots.

## Trust

Ferry's ([its](../ferry/SECURITY.md#whos-trusted)) and Freight's ([its](../freight/SECURITY.md#whos-trusted)) hold; Phonotheque's additions are [SECURITY.md](SECURITY.md#whos-trusted)'s:

* **Untrusted:** sources' audio files, listings, and transcripts, and fields other devices write; each reader bounded, a damaged file filed unparsed.
* **Served:** the Mac's folders, downloads, and transcripts, to anyone reaching their port, or to itself alone while Sources' switch is off.
* **Parsers:** each with a fuzz target (TranscriptKit's, tests of damaged input) and a row in [SECURITY.md](SECURITY.md#parsers).

## Implementation

* Ferry's rules ([its AGENTS.md](../ferry/AGENTS.md#implementation)) for the core and command-line app; Swift for what needs Apple's interfaces (SwiftUI, AVFoundation, MediaPlayer, Speech).
* **Running from here:** `zig build run-mac` (the Mac app, Debug, run in the foreground, its output here) and `zig build run-sim` (in a simulator, `-Dsim=NAME`, "Mockup iPhone 17" unless named), `-- ARGS` to the app and `-Ddata=DIR` its `PHONOTHEQUE_DATA`, by the monorepo's [apple-run.zig](../tools/apple-run.zig), which this build builds; agents run neither, as `run-mac` opens a window on the developer's screen and `run-sim` opens Simulator there.
* **Checks:** `zig build check` compiles the core, its C interface, and the command-line app, with their tests, for every target Ferry's `checked` names, emitting nothing, as the monorepo's root `check` runs it; the core's imports go one way, down its layers (`app`, `audio`, `book/keys` and `book/progress`, `book/views`, then `book/crawl` and `book/keep`, then `capi`), as [tools/layers.zig](../tools/layers.zig) declares.
* **Swift tests:** TranscriptKit's, in a package of their own ([TranscriptKitTests](apple/TranscriptKitTests/Package.swift), its source the app's [TranscriptKit](apple/TranscriptKit/WebVTT.swift) folder, linked, as a target's sources lie within its package): WebVTT read, a transcript as plain text, Save Transcript's naming, and gzip and WebVTT given damaged, cut short, or oversized input ([DamagedTests.swift](apple/TranscriptKitTests/Tests/TranscriptKitTests/DamagedTests.swift)); `swift test` there, as the root's `zig build test -Dapple` runs it.
* **Tests:** the package's (`zig build test`; `-Dtest-filter=TEXT`, those named with it, and with `--fuzz` one fuzz target, as [SECURITY.md](SECURITY.md) says) on a fixture library of short generated tracks laid out as a real one is ([ARCHITECTURE.md](ARCHITECTURE.md#fixtures)), never the collection.
* **Screenshots:** the README's, by [tools/screenshots.sh](tools/screenshots.sh), on a mock library of made-up books ([tools/mock-library.sh](tools/mock-library.sh), the same every run, its devices on `_pqmock._tcp`), the Mac's in an ephemeral VM from the layer `ferry-macos`, the iPhone's in the `Mockup iPhone 17` simulator, as [tools/README.md](tools/README.md) says, with [options for a fast loop](tools/README.md#options-for-a-fast-loop) in VM checks (a build reused, the VM kept).

## Scale

2,000 books, 200,000 tracks across their variants, chapters up to 500 a book, books up to 60 hours.
