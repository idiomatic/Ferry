# Command-line app

`phonotheque`, for macOS and Linux, on the [core](../core/README.md): a library's sources crawled, its books listed, and tracks read on their own, beside Ferry's and Freight's commands (people, devices, pairing, syncing, sources, downloads, and serving folders), shared with Cinematheque's command-line app. Its data directory is `--data DIR`, else `$PHONOTHEQUE_DATA`, else the platform's (`~/Library/Application Support/Phonotheque` on macOS), the Mac app's too.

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

## Commands

Optional, as Cinematheque's: Ferry's and Freight's commands ([Ferry's](../../ferry/src/cli/README.md#command-line), [Freight's](../../freight/src/cli/README.md#command-line)) and Phonotheque's beside them, as [main.zig](src/main.zig) registers them; `phonotheque -h` lists them all, usage errors exiting 2 with their synopsis on stderr, failures 1 with why in words.

* **Ferry's:** `person`, `library` (show, create [NAME], join, leave), `member`, `device`, `sync`.
* **Freight's,** with audiobooks' words: `source` list (each one's prefixes to skip, copies, and how this device's last crawl of it went: `crawled`, `away`, or `failed (Unreachable: UnknownHostName)`), show, add (`--skip PREFIX`, each given), set, move, and remove; `library set --crawl`; `crawl [SOURCE] [--workers N] [--reread]` (every folder listed afresh, as it's run by hand; `--reread`: every track read afresh; one failing said on stderr, the rest crawled still, exiting 1 at the end; a device's downloads not crawled, saying so); `refresh [--jitter SECONDS]` (run unattended, reusing unchanged folders' listings); `download` list, folder, want (`BOOK [--encoding ENCODING]`, else as it plays), and remove (`keep.wantIn`, `keep.remove`), fetching none yet; `serve [--media DIR]` (no web client).
* **Its own:** `book list`, `book show BOOK`, `progress set BOOK POSITION` (this person's place, in seconds into the book as its ranked variant plays it, as the apps set it) and `progress set BOOK --finished | --unfinished`, and `probe FILE...` (local tracks read as a crawl reads them, their keys, and what reading took).
* **Output:** as Ferry's frame has it, each value on its line (a book's name, authors, a track's title, a path), its newlines and tabs escaped; `book show`'s lines are tested so ([main.zig](src/main.zig)).

## In the background

Run `serve` with systemd on Linux, and `refresh --jitter 600` hourly by a timer: each refresh waits up to 10 minutes, so devices don't refresh together, syncs every time, and crawls as often as the library says: once a day unless `library set --crawl` gives another interval, or `manually`, to look only when asked, sparing a NAS's disks. On macOS, a launch agent can't reach the local network ([Cinematheque's DEVELOPMENT.md](../../cinematheque/DEVELOPMENT.md)), so run them in Terminal. Releases carry the app for Linux (aarch64 and x86_64), needing SQLite and Avahi as [Cinematheque's](../../cinematheque/docs/guide.md#installing) does.

On Linux, as the [guide's always-on device](../docs/guide.md#an-always-on-device) is set up, alike to [Cinematheque's](../../cinematheque/cli/README.md#in-the-background), whose user (`media`, the default data directory, not `--data`, so both apps are one device, paired once) it shares:

* **`/etc/systemd/system/phonotheque.service`:** `serve`, restarted 30 seconds after a failure; its port in its log (`journalctl -u phonotheque`). Drop `--media` to share no folder.

  ```ini
  [Unit]
  Description=Phonotheque's library, served to your devices
  Wants=network-online.target
  After=network-online.target avahi-daemon.service

  [Service]
  User=media
  ExecStart=/usr/local/bin/phonotheque serve --media /srv/audiobooks
  Restart=on-failure
  RestartSec=30

  [Install]
  WantedBy=multi-user.target
  ```

* **`/etc/systemd/system/phonotheque-refresh.service`** and **`phonotheque-refresh.timer`:** `refresh --jitter 600` hourly, and at boot if an hour was missed.

  ```ini
  [Unit]
  Description=Phonotheque's library, synced and looked through when due

  [Service]
  Type=oneshot
  User=media
  ExecStart=/usr/local/bin/phonotheque refresh --jitter 600
  ```

  ```ini
  [Unit]
  Description=Phonotheque's library, refreshed hourly

  [Timer]
  OnCalendar=hourly
  Persistent=true

  [Install]
  WantedBy=timers.target
  ```

* **Starting them:** `useradd --system --create-home --home-dir /var/lib/media media` (if Cinematheque's hasn't), `sudo -u media -H phonotheque person pair` (unless paired for Cinematheque), entering its code on a device of yours; then `systemctl enable --now phonotheque.service phonotheque-refresh.timer`, and `sudo -u media -H phonotheque sync` prints a line per device it reached.
* **Checked:** by `systemd-analyze verify` (systemd 257, Debian 13), each passing; not yet run on a real host.
