# Development

Unbuilt work and open questions, bound by [CONTRACT.md](CONTRACT.md); each moves into [AGENTS.md](AGENTS.md) when it ships.

## Routine

In [the monorepo's Routine table](../DEVELOPMENT.md#routine).

## The API

* **A schema number:** a replica's schema as one number, a build migrating an older forward and refusing a newer, saying to update; and a device of another protocol told which is newer, as [CONTRACT.md](CONTRACT.md) has it.
* **The split's migration** ([migrate.zig](src/library/migrate.zig)) goes in the release after the one that migrates.

## Devices' protocol

Ferry's own servers, which only Ferry speaks to, off HTTP and apart by job; the front-ends and a device's folders stay HTTP, as browsers, players, and other servers speak it. To come:

* **Firewalls:** random ports are awkward on a server with a firewall (a NAS under `ufw`); a setting for fixed ports, or a range, for those.
* **Uninterruptible waits on tvOS:** connects no longer block, so canceling stops one at once ([connecting.zig](src/net/connecting.zig)), and stopping a server or a link shuts its connections first, so their reads end at once ([serve.zig](src/net/serve.zig), [links.zig](src/net/links.zig)); both checked on an Apple TV. Other sleeps and reads through `Io` there still aren't interrupted (they are on macOS), so [deadline.zig](src/net/deadline.zig) stops waiting only once such a read returns: find why (the app's signal handling and `Io`'s `SIGIO`?).
* **Ferry's own connecting** ([connecting.zig](src/net/connecting.zig)) goes once Zig fixes `posixConnect`.
* **Syncing in parallel:** exchanges on connections of their own, the writer taken only to apply, so a slow device holds up none.
* **Set reconciliation:** range-based, if version vectors prove insufficient.
* **Partial replicas:** if rebuilding a purged tvOS replica proves too slow, thin players holding part of a library, fetched on demand by title prefix with shared Merkle proofs (both built once and dropped unused, after `ae9f1d6`), plus facet bitmaps.
* **Compaction:** tombstones grow with churn (over a quarter of winners in a reference library). Drop one once every member device's vector covers it, which needs devices to share the vectors they've seen; a long-silent device could be set aside, its stale writes refused. Sooner, with no coordination: delete a batch, with its leaves (32 bytes a write), once none of its writes still wins.

## Proposed by apps

None now. (Items made of several files, once proposed, are an app's several copies' keys, as Phonotheque's tracks are.)

## Libraries and collections

* **Reword "library"** (to do): the Lexicon's word for a suite's people and their devices, its replacement to choose, then carried through code, docs, the C interface, and the apps' words alike.
* **Stored on tvOS,** whose containers may be purged: the suite's identity in its Keychain access group (`<team>.<suite>`), through FerryKit, which hands it to Ferry; each library's membership in each app's own data, so no app holds a lock in another's way while suspended, tvOS rebuilding it from other devices.

## Building for an app

Every app opens its suite with its `App` (`FerryApp`), so one library serves all. For Apple platforms, Ferry's [build.zig](build.zig) is to export `addXcframework(b, ferry: *std.Build.Dependency, .{ .platforms = &default_platforms, .optimize = .ReleaseSafe }) LazyPath`, building one `Ferry.xcframework`. Verified with Zig 0.17.1 and Xcode's SDK 27.2, Swift importing `Ferry` on all four platforms:

* **Slices:** `aarch64-macos.13.0`, `x86_64-macos.13.0`; `aarch64-ios.16.0`; `aarch64-ios.16.0-simulator`, `x86_64-ios.16.0-simulator`; tvOS likewise; no `--sysroot`, as the library links nothing.
* **Per architecture:** built with `bundle_compiler_rt`, then `ld -r -arch <arch> -platform_version <platform> <min> <min> -exported_symbol '_ferry_*' -all_load` and `libtool -static`, so compiler-rt's symbols turn local, clashing with none of Xcode's; then `lipo` per platform, and `xcodebuild -create-xcframework` with [ferry.h](include/ferry.h) and [module.modulemap](include/module.modulemap) as its headers.
* **Swift:** `.binaryTarget(name: "Ferry", url:, checksum:)`, FerryKit depending on it, as one serves every app.
* **Pitfalls:** `-exported_symbol` hides every symbol but the C interface's; each slice carries its own compiler-rt; a published zip's checksum changes with every build.
* **Windows:** two POSIX calls outside `Io` need Windows paths: `listen` in [serve.zig](src/net/serve.zig) (`Io`'s `reuse_address` also sets `SO_REUSEPORT`) and a no-wait `poll` of DNS-SD's socket in [discover.zig](src/net/discover.zig). `Io` has no connect timeout, so connecting relies on deadlines around it.

## FerryKit

The C interface in Swift types (structs copied out and freed, errors thrown); setup and pairing (Create a Library; Join a Library by code, offered only to a device without a person; this device's name suggested from its platform's and host's, unless they're generic); and settings for people, devices, sources, and downloads, the library's pages' native twin.

## The web

* **No UI in `libferry`** but `ferryctl` (below): the library's pages (people, devices, pairing by code, libraries, Forget This Device) are each front-end's, or a shared package's, and [FerryKit](#ferrykit)'s views their native twin; Ferry keeps the calls they make.

## Command-line tool

`ferryctl`, diagnostic, the only UI Ferry keeps: what Ferry holds, whatever its content types (status, libraries, members and devices, collections, sources, streams and batches, keys and their winners, a sync with a device, the app's version through a session's `version`). An app's command-line app, with its content types' commands, stays the app's.

## Future

* **Shared devices:** a device switching among people (a family iPad), each one's progress and lists apart; needs several people's seeds in the suite's identity (each behind the device's lock, or a person's?), a private stream per person on the device, which person is current, and what removing a person does to a device they shared.

## Open

* **Ferry's part failing under the root's `zig build test`:** three times, each with every part's tests building and running at once, its output naming no test (a failing, crashing, or timed-out test always gets an `error:` line naming it), so likely its `zig build` exiting nonzero for another reason (contention in Zig's cache, a killed process). Not reproduced in six runs with the CPU saturated, ten rounds of every part's test binaries at once, or five uncached root runs. Next time, keep the whole output, unfiltered: the build runner's own lines say why.
* **Imports up the layers** ([tools/layers.zig](../tools/layers.zig)'s known exceptions): the library's store and paired browsers take pairing's codes, offers, and secrets from [pair.zig](src/net/pair.zig) (net), which takes the library's model, so pairing's types belong in the library; [replica.zig](src/replica/replica.zig) checks lists' fields by [lists.zig](src/library/lists.zig) and drops memberships through [common_dir.zig](src/library/common_dir.zig), both on the replica, so admission's rules for lists and the common directory's drop want a hook or a home below; and [replica_tests.zig](src/replica/replica_tests.zig) uses lists and signed requests.
* **Paired browsers' file** (`<identity>/browsers`) is read, changed, and written with no lock across a suite's apps, through one temporary name, so two apps pairing browsers at once can lose one; a lock (as the shared membership's) would close it.
* **What members are trusted with:** a cheating member's device may still cut a device off at 0, and claim to hold writes it left out (only winners are sent). Closing these needs proofs of what a remover had seen and what a sender's vector covers. Any member may remove all others, as none outranks another.
* **Beyond the LAN:** two devices behind NATs can't reach each other, which private data's direct syncing depends on; media isn't sealed, so it wants a TLS proxy before `serve`, or a VPN. Explored in other projects.
* **HTTP/2 or HTTP/3 alone,** for multiplexing and compressed headers: both need TLS in browsers and AVFoundation, so it waits on certificates players trust on the LAN (pinned keys in the apps; browsers harder) and on `std.http`, which has neither.
* **CloudKit** instead of the CRDT, if non-Apple players can use it without a Developer subscription and it honors private data's direct syncing.
* Checking each exported function's parameters against the header's declaration, as types and enums already are.
* **Bounds the fuzzing pass found** ([SECURITY.md](SECURITY.md)), inferred from the code, not measured:
  * Sync frames are bounded as they arrive gzipped (a stranger's to 1 MiB), not as they unzip: a stranger's mebibyte can unzip to about a gibibyte (gzip's ratio is about 1,000 to 1) of members' batches replayed, each one's signature checked before it's found known; memory stays within the batch and held-back bounds, but the work only within a sync's 10 minutes. A bound on the unzipped bytes (a multiple of the gzipped) would close it.
  * A batch's text is taken up to 64 MiB (`max_batch_bytes`) and batches held back to 256 MiB (`max_pending_bytes`), though a batch written is at most 16 MiB ([CONTRACT.md](CONTRACT.md#data)): a device pulling from a stranger may hold over 300 MiB before refusing it, much for an Apple TV; held to the contract's 16 MiB, unless an older build wrote more.

Freight's open items are in [its DEVELOPMENT.md](../freight/DEVELOPMENT.md#open); accepted limits are `Limit:` lines in each part's spec, beside what they qualify.
