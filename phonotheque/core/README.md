# Core

Phonotheque's Zig library: audiobooks, its content type, on [Ferry](../../ferry/README.md) and [Freight](../../freight/README.md). The Apple app reaches it through its C interface ([phonotheque.h](include/phonotheque.h)), the command-line app through its module.

## Layers

* [app](src/app/app.zig): Phonotheque as it gives itself to Ferry (suite, service type, names) and Freight (its devices' scheme).
* [audio](src/audio/read.zig): reading a track's tags and stream by range requests, through Freight's window (`freight.window`: 64 KiB fetched at a time, 16 MiB a file), never its audio or cover's bytes: MP4 ([mp4.zig](src/audio/mp4.zig), the items audiobooks read of Freight's reader, `freight.mp4`), ID3 ([id3.zig](src/audio/id3.zig), v2.2 to v2.4), MP3 ([mp3.zig](src/audio/mp3.zig)), AIFF ([aiff.zig](src/audio/aiff.zig)); what a track says ([track.zig](src/audio/track.zig)), its encoding's name among it.
* [book](src/book/crawl.zig): a track's keys from its tags, its path's hints for what they lack ([keys.zig](src/book/keys.zig)); a person's place in a book and whether it's finished ([progress.zig](src/book/progress.zig)); a crawl reading new tracks and filing every copy, or a book's tracks again however they look ([crawl.zig](src/book/crawl.zig)); books as they're shown, a variant's tracks on one timeline with its chapters ([views.zig](src/book/views.zig)).
* [capi.zig](src/capi.zig): the C interface, `pq_`, beside Ferry's and Freight's: opening with or without a library, the suite and collection for Ferry's and Freight's own interfaces, leaving; books, a book as it plays (a download's tracks from their files), covers' places (with their stamps), progress, this device's own values; crawling (how far, from any thread), and refreshing a book (its tracks read again, however unchanged they look); and downloads (wanting, the report, reconciling), each long one on a connection of its own.
* [keep.zig](src/book/keep.zig): what this device keeps downloaded: books wanted by hand, each in the variant it played, its files (tracks, then transcript) as Freight's planner plans them and its fetcher fetches them, and the tracks of those no longer wanted done with.

## Building

From [phonotheque](..): `zig build` (the command-line app), `zig build test`, and `zig build core` (`libphonotheque.a`, its header, and module map, in `zig-out`; `-Dtarget=aarch64-macos.15.0` for the Mac app).
