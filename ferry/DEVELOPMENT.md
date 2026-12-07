# Development

Unbuilt work and open questions, bound by [CONTRACT.md](CONTRACT.md); each moves into [AGENTS.md](AGENTS.md) when it ships.

## Routine

In [the monorepo's Routine table](../DEVELOPMENT.md#routine).

## Findings

From the code review of 2026-12-07 (since `47da64c`), by severity; each to fix, or to accept as a `Limit:` where it applies.

* **Low: the status bar's fade tests ride real time:** [StatusBarTests.swift:62](apple/FerryKit/Tests/FerryKitTests/StatusBarTests.swift:62) has 80 ms of slack between real sleeps, so a loaded runner can fail it. Fix: hand `StatusFade` a clock the tests step, or widen the margins.
* **Low: `firstWord` tokenizes apart from `Args.parse`:** [cli.zig:379](src/cli/cli.zig:379) decides flags and values again beside [cli.zig:85](src/cli/cli.zig:85), so a change to one picks a command by other rules than run it. Fix: one tokenizer for both.
* **Low: `Filtered` passes bidirectional and line-separator characters:** [cli.zig:494](src/cli/cli.zig:494) prints U+202A–U+202E, U+2066–U+2069, U+2028, and U+2029 as given, so a name from another device can reorder or split a line. Fix: show them as `?`, saying so in Output.
* **Low: ItemLength's seconds unspecified, its rounding untested:** [Page.swift:220](apple/FerryKit/Sources/FerryKit/Page.swift:220) shows "40s" under a minute, which A page doesn't say; 59,999 ms may read "60s" and 3,599,999 ms "60m" (inferred). Fix: specify seconds, truncate explicitly, and test both edges.
* **Low (inferred): ByteCount's tests take the host's locale:** [ViewsTests.swift:10](apple/FerryKit/Tests/FerryKitTests/ViewsTests.swift:10) expects Latin digits, which a host in Arabic wouldn't give. Fix: a `locale:` on `ByteCount.string`, as `ByteColumn` has, pinned to `en_US_POSIX` in tests.
* **Low: the listen test checks nothing on macOS:** [serve.zig:250](src/net/serve.zig:250) returns once the second bind fails there, and the fallback at [serve.zig:279](src/net/serve.zig:279) isn't tested for a port refused at listening. Fix: test serving with a fallback while a socket holds the port bound but not listening.
* **Low (inferred): a slice of a temporary in `syncRun`:** [commands.zig:214](src/cli/commands.zig:214) slices an array literal made in an `if` branch and uses it after. Fix: bind it to a variable first.
* **Low: the closed-port race is likelier with parts tested at once:** the finding on [connecting.zig:311](src/net/connecting.zig:311) below stands; the review saw one unexplained `zig build test` failure (its output lost) with other reviewers testing beside it, which it may be (inferred).

From the code review and security audit of 2026-12-03 (since `e287964`), by severity; each to fix, or to accept as a `Limit:` where it applies.

* **Medium: removed people see their library as an invitation:** [libraries.zig:138](src/net/libraries.zig:138) now lists libraries where the asker's person was removed, with no mark saying so, and [suite.zig:294](src/api/suite.zig:294)'s `keepInvited` offers each as an invitation; accepting it syncs and is refused as `Removed`, and the answer tells a removed person the library's name and count. Mark removed libraries in the answer or filter them out, with a test of `answerFor` for a removed person.
* **Medium: no `Limit:` for a replica too large to sync:** [sync.zig:366](src/net/sync.zig:366) gzips a whole replica into one message, which `seal` refuses past 256 MiB and a puller past 1 GiB unzipped, so a collection that large never completes a first sync. Add the Limit, or send frames in parts.
* **Medium: holding back 32 MiB can fail a whole pull:** [frames.zig:302](src/replica/frames.zig:302): past 32 MiB of batches awaiting certificates, `readSync` refuses the pull (`Malformed`), including a member device's whose certificate hasn't arrived yet (inferred). Skip batches past the bound, or add a Limit.
* **Medium: collaborative lists keep removed members' entries:** [lists.zig:311](src/library/lists.zig:311)'s `merged` takes every member's contribution without checking they're still a member. Skip non-members, or record a Limit.
* **Medium: new key parsers have no fuzz target or SECURITY.md row:** [keys.zig:72](src/library/keys.zig:72)'s `parseContribution`, `validContributionField`, and `parsePublic` parse other devices' keys during admission.
* **Low: a push over 1 GiB is refused as `Malformed`:** [sync.zig:386](src/net/sync.zig:386); AGENTS.md says `TooLarge`.
* **Low: `setEntry` rebuilds every list per entry:** [lists.zig:282](src/library/lists.zig:282) calls `lists()`, merging every collaborative list; merge only the one.
* **Low: the common directory takes 16 MiB from anyone:** [common_dir.zig:38](src/replica/common_dir.zig:38), though AGENTS.md treats its files "as from the network", where an unknown sender gets 8 MiB.
* **Low: workaround comments without their bugs' links:** [links.zig:57](src/net/links.zig:57) and [connecting.zig:337](src/net/connecting.zig:337) cite Zig 0.17.1 `Threaded` bugs without links.
* **Low: a closed port's refusal can race:** [connecting.zig:311](src/net/connecting.zig:311)'s test closes a listener, then expects its port to refuse a connection, but meanwhile another process may listen on it, or the system pick it to connect from (a socket connecting to itself), each rare (on reasoning; 30 full runs, 500 of the test alone, and 40 at once all passed). Holding the port bound doesn't do: macOS drops a SYN to a socket bound but not listening, so the connect times out rather than being refused.
* **Low: dead code:** [connecting.zig:342](src/net/connecting.zig:342)'s Windows branch; [keys.zig:92](src/library/keys.zig:92)'s unused `value`; [keys.zig:103](src/library/keys.zig:103) repeating `isHex`.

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

Built: Ferry's records in Swift, the Mac's People and Devices panes and their lists, pairing, and confirmations ([AGENTS.md](AGENTS.md#ferrykit)); sources and downloads are FreightKit's. To come: the C interface in Swift types (structs copied out and freed, errors thrown), so apps stop reading Ferry's C themselves; setup (Create a Library; Join a Library by code, offered only to a device without a person; this device's name suggested from its platform's and host's, unless they're generic); and the iPhone's and Apple TV's Settings pages, the library's pages' native twin.

## The web

* **No UI in `libferry`** but `ferryctl` (below): the library's pages (people, devices, pairing by code, libraries, Forget This Device) are each front-end's, or a shared package's, and [FerryKit](#ferrykit)'s views their native twin; Ferry keeps the calls they make.

## Command-line tool

`ferryctl`, diagnostic, the only UI Ferry keeps: what Ferry holds, whatever its content types (status, libraries, members and devices, collections, sources, streams and batches, keys and their winners, a sync with a device, the app's version through a session's `version`). An app's command-line app, with its content types' commands, stays the app's.

## Future

* **Shared devices:** a device switching among people (a family iPad), each one's progress and lists apart; needs several people's seeds in the suite's identity (each behind the device's lock, or a person's?), a private stream per person on the device, which person is current, and what removing a person does to a device they shared.

## Open

* **Ferry's part failing under the root's `zig build test`:** three times, each with every part's tests building and running at once, its output naming no test (a failing, crashing, or timed-out test always gets an `error:` line naming it), so likely its `zig build` exiting nonzero for another reason (contention in Zig's cache, a killed process). Not reproduced in six runs with the CPU saturated, ten rounds of every part's test binaries at once, five uncached root runs, or five more after the layers and bounds changes. The root's build now ends a failing part's output with its exit status (`zig build test in ferry: exited with status N`, past 128 a signal's) and shows its standard output too, so next time, keep the whole output, unfiltered: it says why.
* **What members are trusted with:** a cheating member's device may still cut a device off at 0, and claim to hold writes it left out (only winners are sent). Closing these needs proofs of what a remover had seen and what a sender's vector covers. Any member may remove all others, as none outranks another.
* **Beyond the LAN:** two devices behind NATs can't reach each other, which private data's direct syncing depends on; media isn't sealed, so it wants a TLS proxy before `serve`, or a VPN. Explored in other projects.
* **HTTP/2 or HTTP/3 alone,** for multiplexing and compressed headers: both need TLS in browsers and AVFoundation, so it waits on certificates players trust on the LAN (pinned keys in the apps; browsers harder) and on `std.http`, which has neither.
* **CloudKit** instead of the CRDT, if non-Apple players can use it without a Developer subscription and it honors private data's direct syncing.
* Checking each exported function's parameters against the header's declaration, as types and enums already are.

Freight's open items are in [its DEVELOPMENT.md](../freight/DEVELOPMENT.md#open); accepted limits are `Limit:` lines in each part's spec, beside what they qualify.
