# Tools

Scripts that work alongside Phonotheque, outside the apps.

## A mock library

[mock-library.sh](mock-library.sh) makes a library folder of audiobooks for screenshots and demos, the same every run. Every book, author, narrator, and series is made up, and so is every word of its two transcripts, from [mock-library/](mock-library) (a sentence a line).

```sh
tools/mock-library.sh /tmp/pq-mock/media
tools/mock-library.sh --data /tmp/pq-mock/data --serve /tmp/pq-mock/serve /tmp/pq-mock/media
```

It refuses a directory that isn't empty unless it made it (marked by a hidden `.phonotheque-mock`), and clears one it did. It needs FFmpeg and Swift (a Mac's), each helper compiled as it runs.

* **Books:** 13 by 7 authors, laid out as a collection is (`AAC/<author>/<title>/`, or `AAC/<author>/<series>/<N>. <title>/` for a series' books, its name and place read from the path): two series (Cartographers of Ash, two books; The Saltglass Chronicles, three) and Hollow Station (two), the rest standalones.
* **Tracks:** a chapter each, 18 to 43 minutes (credits under a minute), named where the book names them ("Harrowgate", "The Last Crossing"), else "Chapter One" and on; silent AAC in M4A, tagged as Music tags them (title, album, album artist, artist, composer for the narrator, track numbers, date, and genre). Each is cut from an hour of silence, its `esds` set to declare 64 kbps, and filled with a `free` atom to the size it would be at that rate, a hole in the file (sparse), by [mock-tracks.swift](mock-tracks.swift)'s `pad`: so a book reads as "AAC 64 kbps · 18 tracks · 8h 1m · 231.1 MB" though its files hold some 4 MB (the 13 books' 2.6 GB taking 60 MB of disk, and 2 MB as a `.tgz`).
* **Covers:** `cover.jpg` beside each book's tracks, 800 pixels square, by [mock-covers.swift](mock-covers.swift) in Core Graphics and Core Text: a two-color gradient, a motif in pale lines (a globe's meridians, waves, a lighthouse, gears), the title in a serif, its series and place above it, and the author along the foot.
* **Transcripts:** The Ninth Meridian and Night Ferry to Corvane each have one beside their tracks (`<title>.vtt.gz`), as the apps write them (a cue a sentence, each word timed), by [mock-tracks.swift](mock-tracks.swift)'s `transcript`: each chapter read from the book's prose in [mock-library/](mock-library), at a reader's pace, from a sentence of its own.
* **`--data DATA --serve SERVE`** also makes two data directories: SERVE, a device serving the folder (`serve --media`), keeping the port it served on; and DATA, the person's own device (Avery's "hal"), whose library adds the folder as a source by that address (`http://127.0.0.1:<port>/media/`), looks through it, and has listened partway through four books (The Ninth Meridian latest) and finished one, by `progress set`. It prints how to serve it again, at the same address:

```sh
PHONOTHEQUE_DNSSD=_pqmock._tcp zig-out/bin/phonotheque --data /tmp/pq-mock/serve serve --media /tmp/pq-mock/media
```

Everything on the mock library uses `_pqmock._tcp` (`PHONOTHEQUE_DNSSD`; `SIMCTL_CHILD_PHONOTHEQUE_DNSSD` for a simulator, `open --env` for the Mac app), so it and a person's own devices never see each other. A debug build runs on a copy of DATA, served as above: `SIMCTL_CHILD_PHONOTHEQUE_DATA=/tmp/pq-run xcrun simctl launch booted com.rbrian.phonotheque`, or on the Mac, `open --env PHONOTHEQUE_DATA=/tmp/pq-run`. Simulators named `Mockup …` run the mock library, and these scripts use only them; `Production …` ones are a developer's own.

## Screenshots

[screenshots.sh](screenshots.sh) takes the README's pictures, in dark and light appearance, into [docs/screenshots](../docs/screenshots): `tools/screenshots.sh`, or `mac` or `iphone` alone. It makes a fresh mock library (above) and builds the app, Debug, for its launch options ([AGENTS.md](../AGENTS.md#implementation)'s Debugging).

* **The iPhone** (`Mockup iPhone 17`, its appearance and status bar set, at 9:41): the full player on Night Ferry to Corvane, its transcript showing (`PHONOTHEQUE_TRANSCRIPT`), beside the book's page (`PHONOTHEQUE_SELECT`), the mini player along its foot, side by side by [side.swift](screenshots/side.swift), each with the phone's rounded corners; the library served from the host, which the simulator shares.
* **The Mac,** in a terrarium VM (the layer `ferry-macos`, ephemeral, 4 GB, a Retina display of 1440×900 points; the command is `$TERRARIUM`, else `terrarium` on the PATH, else `~/src/terrarium/zig-out/bin/terrarium`), the mock library and the app copied in and its folder served there: the library window (the Books shelf, The Ninth Meridian selected, its page in the inspector, the status bar's count, held by the pointer at the list's foot), 1280×700 points; and the player window on that book, loaded as last played (`playing`), its transcript showing, 720×720. Its appearance by `PHONOTHEQUE_APPEARANCE`. It answers the Local Network prompt (shooting again if it was up), sizes each window by dragging it, and crops to it by [frame.swift](screenshots/frame.swift), found by [windows.swift](screenshots/windows.swift) in the guest.
* **The hero,** when both are taken: the Mac's library window, and in front of its lower right, the iPhone's player in a thin black bezel, by [hero.swift](screenshots/hero.swift).

A shot is taken once the screen holds still for three frames in a row, not after a fixed wait. Every app it builds is unregistered from Launch Services (`lsregister -u`) as it ends, on a failure too. Each PNG is squeezed by `pngquant`, then `oxipng`, each if installed. frame.swift, windows.swift, and side.swift are Cinematheque's ([its tools](../../cinematheque/tools/README.md)), copied, as an app depends on no other.
