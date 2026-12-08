# Command-line app

`phonotheque`, for macOS and Linux, on the [core](../core/README.md): a library's sources crawled, its books listed, and tracks read on their own, beside Ferry's and Freight's commands (people, devices, pairing, syncing, sources, downloads, and serving folders), shared with Cinematheque's command-line app; `phonotheque -h` lists them all, and [main.zig](src/main.zig) registers them. Its data directory is `--data DIR`, else `$PHONOTHEQUE_DATA`, else the platform's (`~/Library/Application Support/Phonotheque` on macOS), the Mac app's too.

```
zig build
zig-out/bin/phonotheque library create
zig-out/bin/phonotheque source add http://hal.local/Audiobooks/ --skip "In progress"
zig-out/bin/phonotheque crawl
zig-out/bin/phonotheque book list
zig-out/bin/phonotheque download want a/andy-weir/project-hail-mary
zig-out/bin/phonotheque progress set a/andy-weir/project-hail-mary 5400
zig-out/bin/phonotheque serve --media ~/Audiobooks   # until stopped
zig-out/bin/phonotheque probe "Author/Title/01 Chapter 1.m4b"
```

On macOS, reaching a server on the local network takes Local Network access for the terminal it runs in (System Settings › Privacy & Security).
