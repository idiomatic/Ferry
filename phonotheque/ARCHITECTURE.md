# Architecture

What Phonotheque keeps in a library, what its devices answer on the network, and how it's built; [AGENTS.md](AGENTS.md) states its requirements. Ferry's ([its AGENTS.md](../ferry/AGENTS.md)) and Freight's ([its](../freight/AGENTS.md)) are theirs. A prototype is built.

## Keys and fields

Values are UTF-8: numbers in decimal, flags `1` and `0`, records tab-separated, lines by `\n`; a field is emptied, never deleted.

| Key | Fields | Whose |
|---|---|---|
| `a/<author>/<title>` | `name`, `authors`, `narrators`, `series`, `place`, `year`, `genre`, `description`, `publisher`, `added`; `art` (source, path, offset, length, stamp), `shape` | Audiobooks |
| `.../<encoding>` (a variant) | `bytes` (its tracks' sizes summed in the source last crawled); `chapters` (a line each: ms into the variant, its title; the first at 0, in order) and `chapters-by` (`spoken` or `hand`), found or set, taking the place of its tracks' | Audiobooks |
| `.../<encoding>/<track>` | `title`, `duration` (ms), `markers` (a line each: ms into the track, title); Freight's `held:<source>` | Audiobooks, Freight |
| `.../b/<name>`, `.../t`, `x/<path>` | Freight's `held:<source>` | Freight, keyed by audiobooks |
| `sources/<source>` | Freight's; audiobooks' setting `skip` (prefixes, a line each) | Freight |
| `private/<person>/<book key>` | Ferry's `progress` and `progress:<device>`: `<position>\t<duration>`, ms into the book as its variant plays it | Audiobooks' values, on Ferry's private streams |
| `private/<person>/watchlist`, `.../list/<ID>` | per book key, `1` or empty | Ferry, entries audiobooks' |

A book's `art` stamp is when a crawl described it (wall-clock ms), new each time, so a cover read again from a file that looks unchanged (Refresh Cover and Details) is keyed afresh in each device's cover cache; one written before stamps has none.

A book's `/e` holds transcript edits a build before wrote, unread now. Transcripts made as books play are no value of the library's but files in a cache of each device's ([AGENTS.md](AGENTS.md#transcripts)).

A track's start is the sum of the durations before it, read as views are built, never stored, so a track described again moves only what follows. Chapters are a variant's tracks, or their markers, placed on its timeline as its view is built.

A device's own (`local`): what it keeps (`want:<book>`, the encoding a book's kept in, wanted by hand, Freight's `Wants` at its prefix; the default to come), its chosen variant per book, Freight's downloads records and crawl listings, and the books whose chapters it surveyed (`chapters-surveyed:<variant>`).

## On the network

As Cinematheque's ([its ARCHITECTURE.md](../cinematheque/ARCHITECTURE.md#on-the-network)) but no web client: Ferry's port; `/pair`; Freight's folders on a port of their own (the Mac's folders by name, `/downloads/`, `/transcripts/`; the command-line app's `--media`), open to anyone reaching the port, by a host no other site can take. A session's version answers `app` as `macOS app`, `iOS app`, or `command-line app`.

## Building

Cinematheque's pattern ([its ARCHITECTURE.md](../cinematheque/ARCHITECTURE.md#building)), names changed: `libphonotheque.a` exporting `pq_*`, `ferry_*`, and `freight_*`; Swift's modules `CPhonotheque` and `CFerry`; steps `core`, `cli`, `test`, and `xcode`; the stamp by `phonotheque-v` tags.

Built so far: [apple](apple/README.md)'s Xcode project, one app for the Mac and iOS and the Transcribe tool, its build phase running `zig build xcode` (exporting `_pq_*`, `_ferry_*`, and `_freight_*`), Swift calling Ferry's and Freight's interfaces through `CFerry` on the handles `pq_ferry_suite` and `pq_ferry_collection` give.

## Fixtures

A test library generated, not collected: short silent tracks (AAC in MP4, MP3, AIFF), each tagged and with a small cover as Music writes them, laid out as the developer's is (`<format folder>/<author>/[<series>/<N. >]<title>/<[disc-]track> <chapter>.<ext>`) and in other ways (flat; a book's variants in one folder), so a layout is shown not to matter: one book's variants under folders that disagree (a misspelled author), two recordings alike in album, tracks, and encoding but their narrators (meeting at one key), one recording with a narrator a track, an untagged track read by its path's hints, an OverDrive-style MP3 with `MediaMarkers`, an M4B with a chapter track, a bonus PDF, a stray video, and a skipped folder of duplicates.
