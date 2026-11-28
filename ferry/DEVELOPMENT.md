# Development

Unbuilt work and open questions, bound by [CONTRACT.md](CONTRACT.md); each moves into [AGENTS.md](AGENTS.md) when it ships.

## Routine

Commits marked legacy are in this part's history before the monorepo (not kept); the next of each covers from the monorepo's first commit, which also holds what came after them.

| Task | Done | Commit | Notes |
| --- | --- | --- | --- |
| Security audit | 2026-11-28 | legacy `7c5d6da` | The whole codebase, to genesis. Fixed through `b4bcf74`: a stranger's answers capped before pulling, the web's hosts narrowed to this computer's (DNS rebinding), HTTP bodies and writes time-limited, copy racing's `SIGPIPE`, crawls' memory, plans' paths, FIFOs served, tokens logged, deadlines lost without a task, discovery crowded by one host, browsers outliving the identity, pairing's sending untimed. Left in Open below. |
| Documentation audit | 2026-11-28 | legacy `e4be282` | The whole of it, to genesis; fixed in `7c5d6da`. |
| Code review | 2026-11-28 | legacy `7c5d6da` | The whole codebase, to genesis. Fixed through `b4bcf74`: leaving's removal outside the suite's common lock, membership changes over links unshared, writes after a failed leave, changes paged with limit 0, leaks at a deadline, cancelation reported as `Storage`, Freight's crawl interval panic, downloads by one copy's size, failures named once, dead code. |

## Boundaries

What's Ferry's, what's an app's, and what's Freight's; to decide before the API settles.

* **Paired browsers' file** (`<identity>/browsers`) is read, changed, and written with no lock across a suite's apps, through one temporary name, so two apps pairing browsers at once can lose one; a lock (as the shared membership's) would close it.
* **No UI in Ferry** but `ferryctl`: the library's pages and FerryKit's settings and setup views are the front-ends', or a package of their own; Ferry keeps the calls they make.

## The API

* **A schema number:** a replica's schema as one number, a build migrating an older forward and refusing a newer, saying to update; and a device of another protocol told which is newer, as [CONTRACT.md](CONTRACT.md) has it.
* **The split's migration** ([migrate.zig](library/migrate.zig)) goes in the release after the one that migrates.

## Devices' protocol

Ferry's own servers, which only Ferry speaks to, off HTTP and apart by job; the front-ends and a device's folders stay HTTP, as browsers, players, and other servers speak it. To come:

* **The app's version** read by `ferryctl`, through a session's `version`. (A device's folders' port needn't be told in it: `servers/<device>/`, which only that device writes, arrives in the very sync it carries.)
* **Firewalls:** random ports are awkward on a server with a firewall (a NAS under `ufw`); a setting for fixed ports, or a range, for those.
* **Uninterruptible waits on tvOS:** connects no longer block, so canceling stops one at once ([connecting.zig](net/connecting.zig)), but sleeps and reads through `Io` there aren't interrupted (they are on macOS), so [deadline.zig](net/deadline.zig) stops waiting only once a read returns. Verify on a device, and find why (the app's signal handling and `Io`'s `SIGIO`?).
* **Syncing in parallel:** exchanges on connections of their own, the writer taken only to apply, so a slow device holds up none.
* **Set reconciliation:** range-based, if version vectors prove insufficient.
* **Partial replicas:** if rebuilding a purged tvOS replica proves too slow, thin players holding part of a library, fetched on demand by title prefix with shared Merkle proofs (both built once and dropped unused, after `ae9f1d6`), plus facet bitmaps.
* **Compaction:** tombstones grow with churn (over a quarter of winners in a reference library). Drop one once every member device's vector covers it, which needs devices to share the vectors they've seen; a long-silent device could be set aside, its stale writes refused. Sooner, with no coordination: delete a batch, with its leaves (32 bytes a write), once none of its writes still wins.

## Proposed by apps

Items made of several files, as one item's copies.

## Libraries and collections

* **Reword "library"** (to do): the Lexicon's word for a suite's people and their devices, its replacement to choose, then carried through code, docs, the C interface, and the apps' words alike.
* **Stored on tvOS,** whose containers may be purged: the suite's identity in its Keychain access group (`<team>.<suite>`), through FerryKit, which hands it to Ferry; each library's membership in each app's own data, so no app holds a lock in another's way while suspended, tvOS rebuilding it from other devices.

## Building for an app

Every app opens its suite with its `App` (`FerryApp`), so one library serves all. For Apple platforms, Ferry's [build.zig](../build.zig) is to export `addXcframework(b, ferry: *std.Build.Dependency, .{ .platforms = &default_platforms, .optimize = .ReleaseSafe }) LazyPath`, building one `Ferry.xcframework`. Verified with Zig 0.17.1 and Xcode's SDK 27.2, Swift importing `Ferry` on all four platforms:

* **Slices:** `aarch64-macos.13.0`, `x86_64-macos.13.0`; `aarch64-ios.16.0`; `aarch64-ios.16.0-simulator`, `x86_64-ios.16.0-simulator`; tvOS likewise; no `--sysroot`, as the library links nothing.
* **Per architecture:** built with `bundle_compiler_rt`, then `ld -r -arch <arch> -platform_version <platform> <min> <min> -exported_symbol '_ferry_*' -all_load` and `libtool -static`, so compiler-rt's symbols turn local, clashing with none of Xcode's; then `lipo` per platform, and `xcodebuild -create-xcframework` with [ferry.h](../include/ferry.h) and [module.modulemap](../include/module.modulemap) as its headers.
* **Swift:** `.binaryTarget(name: "Ferry", url:, checksum:)`, FerryKit depending on it, as one serves every app.
* **Pitfalls:** `-exported_symbol` hides every symbol but the C interface's; each slice carries its own compiler-rt; a published zip's checksum changes with every build.
* **Windows:** two POSIX calls outside `Io` need Windows paths: `listen` in [serve.zig](net/serve.zig) (`Io`'s `reuse_address` also sets `SO_REUSEPORT`) and a no-wait `poll` of DNS-SD's socket in [discover.zig](net/discover.zig). `Io` has no connect timeout, so connecting relies on deadlines around it.

## FerryKit

The C interface in Swift types (structs copied out and freed, errors thrown); setup and pairing (Create a Library; Join a Library by code, offered only to a device without a person; this device's name suggested from its platform's and host's, unless they're generic); and settings for people, devices, sources, and downloads, the library's pages' native twin.

## The web

* **The library's pages** (people, devices, pairing by code, libraries, Forget This Device) are each front-end's, or a shared package's, outside Ferry.

## Command-line tool

`ferryctl`, diagnostic, the only UI Ferry keeps: what Ferry holds, whatever its content types (status, libraries, members and devices, collections, sources, streams and batches, keys and their winners, a sync with a device). An app's command-line app, with its content types' commands, stays the app's.

## Future

* **Shared devices:** a device switching among people (a family iPad), each one's progress and lists apart; needs several people's seeds in the suite's identity (each behind the device's lock, or a person's?), a private stream per person on the device, which person is current, and what removing a person does to a device they shared.

## Open

* **What members are trusted with:** a cheating member's device may still cut a device off at 0, and claim to hold writes it left out (only winners are sent). Closing these needs proofs of what a remover had seen and what a sender's vector covers. Any member may remove all others, as none outranks another.
* **Beyond the LAN:** two devices behind NATs can't reach each other, which private data's direct syncing depends on; media isn't sealed, so it wants a TLS proxy before `serve`, or a VPN. Explored in other projects.
* **HTTP/2 or HTTP/3 alone,** for multiplexing and compressed headers: both need TLS in browsers and AVFoundation, so it waits on certificates players trust on the LAN (pinned keys in the apps; browsers harder) and on `std.http`, which has neither.
* **CloudKit** instead of the CRDT, if non-Apple players can use it without a Developer subscription and it honors private data's direct syncing.
* Checking each exported function's parameters against the header's declaration, as types and enums already are.
* HTTP leaves a device's folders' content readable on the wire (and a token seen there good for a day): accepted for now, on local networks.
* **Limits the security audit accepted:**
  * A device's folders follow symlinks, out of the folder too: what's in a folder is its owner's to choose, and films are linked in from other drives.
  * Before anyone is proved, Ferry's port answers the app's version to anyone completing the hello, as `/version` did; and, to one naming a library's ID in it, whether this device is in that library and its certificate there (so its person's ID). IDs are no longer advertised, so that takes knowing one already (a former member).
  * A device's ID is told to anyone completing the hello (its instance name, the app's instance prefix and the ID's first 8 hex digits, tells part of it besides), so a device can be followed by it; only a library's devices learn its person.
  * Only the device with the lower ID links, so one added by address only on the side with the higher ID (over a VPN, say) gets no link, syncing as its apps' own syncs come; and a link sees its own device's changes by a data version read every second, as SQLite says no sooner.
  * A link is made only with a device this device's libraries already certify, so a device newly paired or joined links once a sync has carried its certificate here.
  * Syncing with every device found, and finding devices nearby, ask each which libraries it holds, signed by this device's person, so anyone advertising `_ferry._tcp` learns the person's ID as someone syncs or looks, linking the person's devices; links, which would do so every minute unasked, don't.
  * What a device answers of the libraries in common (their names, member counts, and collections) is its own say: a device claiming to serve a library is believed only as far as a sync with it proves, and an invitation's name and count only once joined.
  * A device never named in the library (none is, once an app runs on it) shows in a sync's results as DNS-SD advertised it, which anyone at its address could.
  * Before a request proves who's connected, a session takes a message of up to 1 MiB, so a device's 256 connections hold up to 256 MiB from anyone.
* **Open from the security audit** (not fixed yet):
  * A library's ID travels in the clear in a library session's hello ([session.zig](net/session.zig)), so an eavesdropper learns which library two devices sync. Fix: open syncs as sessions for no library, naming the library inside the encrypted `certify`, as links do; a protocol bump.
  * Anyone completing the hello can make a device open a replica and apply revocations for each unproved request ([sync.zig](net/sync.zig)'s `openFor`), a database's opening per message. Fix: keep membership in memory while serving, and limit unproved requests a session.
  * A signed request (`ferry_sign`, [signed.zig](library/signed.zig)) can be replayed within its ten minutes: an app mustn't authorize a change over plain HTTP by one alone, or must keep a cache of those seen.
  * A device of a person not yet known to be a member answers a pull with up to 16 MiB (a membership's frames, `unverified_frames`), as a device joining a library pulls its membership before it knows who's in it.
  * Freight's folders answer a 403 or 404 keeping the connection open; Ferry's server closes its own (a 404 it gives, a wrong pairing code).
  * Devices found are capped per host only once resolved ([discover.zig](net/discover.zig)), so a host advertising by the hundred still spends the 4 seconds resolving takes.
  * A member can add a source at any URL, so every device crawls it, internal services on its network (a router's page, `127.0.0.1`) among them, and files what it lists as copies every member sees; a crawl reads only listings and sends no credentials, so what leaks is what a service on a device's network lists without them. Fix: refuse a source at a loopback or link-local address unless its device's own, or ask before crawling a new source's private address.
