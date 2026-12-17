# Ferry

Ferry carries libraries between devices: who's in them, what's in them, and where each person stopped. Apps embed it, each bringing its content types: small values carried inline, large ones by reference, such as a URL to a video. There's no central server: every device holds what it's in, syncs with the others it can reach, and fetches from any source that holds a file.

* [AGENTS.md](AGENTS.md) is the guide, mapping where each part is specified (beside its code, [ARCHITECTURE.md](ARCHITECTURE.md) the whole's), its [Lexicon](AGENTS.md#lexicon) every part's words (Freight's in [its own](../freight/AGENTS.md#lexicon)); [CONTRACT.md](CONTRACT.md) sets the terms with apps; [DEVELOPMENT.md](DEVELOPMENT.md) holds the plans; [CHANGELOG.md](CHANGELOG.md) records its changes; [SECURITY.md](SECURITY.md) lists what it parses from others, within what bounds, each parser's fuzz target, and how to report a vulnerability.
* [apple/FerryKit](apple/FerryKit/README.md) holds what Apple apps share; [Freight](../freight/README.md), beside Ferry, what libraries point at. Browsers reach a library only through an app's own front-end, which asks Ferry's checks of each request; Ferry's port is for devices.

```sh
zig build test
(cd apple/FerryKit && swift test)
```

## Modules

Ferry, module `ferry` ([root.zig](src/root.zig)), its files by layer; Freight's, beside it on its API, are in [its README](../freight/README.md).

| Module | What it does |
|---|---|
| **[app](src/app/app.zig)** | An app as it gives itself to Ferry: its suite, service type, strings, and content types, and their check |
| [strings](src/app/strings.zig) | The strings naming an app and its suite, as values |
| [content_type](src/app/content_type.zig), [owned](src/app/owned.zig) | A content type, its key prefixes and Ferry's reserved keys; keys only their owner writes |
| [suite_name](src/app/suite_name.zig), [service](src/app/service.zig), [id](src/app/id.zig) | A suite's name, a service type, and libraries' and collections' IDs |
| [build](src/app/build.zig) | An app's build (its version, revision, optimization, and Zig), as a session's version answers it |
| [sample](src/app/sample.zig) | A sample app and content type, for tests |
| **[replica](src/replica/replica.zig)** | Operations in SQLite, signed in Merkle batches; membership and removal; private streams; the device's own state (`local`); its tests in [replica_tests.zig](src/replica/replica_tests.zig) |
| [op](src/replica/op.zig), [hlc](src/replica/hlc.zig), [merkle](src/replica/merkle.zig) | An operation and its encoding; the hybrid logical clock in 64 bits; Merkle trees over a batch of up to 1,024 operations, so one signature covers it and each operation is provable alone |
| [frames](src/replica/frames.zig) | The sync frame protocol: version vectors, and a sync's operations by batch, written and checked |
| [reads](src/replica/reads.zig) | A replica's reads as the API offers them: a key's fields with their write times, scans of chosen fields, private keys relative to this person's, and values this device keeps alone |
| [sqlite](src/replica/sqlite.zig) | Minimal SQLite bindings |
| [common_dir](src/replica/common_dir.zig) | A library's membership kept in common by a suite's apps on one device, in the suite's common directory |
| **[store](src/library/store.zig)** | A device's data directory: its identity, its libraries, each library's membership and the app's collection of it; offering to be added, and taking what adding it sent |
| [migrate](src/library/migrate.zig) | A replica from before the split made into its library's membership and its collection, once |
| [keys](src/library/keys.zig) | The keys Ferry writes, by name, and lists' keys and fields as admission takes them |
| [names](src/library/names.zig) | People's and devices' names, models, and forms |
| [lists](src/library/lists.zig) | A person's lists (the first named by its app), private, and lists shared with every member |
| [model](src/library/model.zig) | What kind of device one is, shown under its name |
| [browsers](src/library/browsers.zig), [pairing](src/library/pairing.zig) | Browsers paired as this device's person's; pairing's code and the secrets it sends |
| **[sync](src/net/sync.zig)** | Sync in sessions, gzipped: requests signed by the device and certified by its person, served only to members, without other people's private streams; syncing with each device in turn, and leaving |
| [session](src/net/session.zig) | Ferry's port's sessions over TCP: a hello of one round trip, signed by the device answering, agreeing a key each way; messages sealed with ChaCha20-Poly1305, numbered |
| [discover](src/net/discover.zig) | DNS-SD: advertising and browsing devices |
| [host](src/net/host.zig), [serve](src/net/serve.zig) | A server on a task of its own, advertised by DNS-SD once it listens; connections limited, each answered by HTTP (heads within a deadline, `/version`, the rest a handler's or a chain's) or given whole to a stream's handler, and shut down as it stops |
| [routes](src/net/routes.zig), [libraries](src/net/libraries.zig), [links](src/net/links.zig), [pair](src/net/pair.zig) | Ferry's port: sessions' syncs, libraries in common (for syncing, nearby, and invitations), sessions kept open between devices serving (links), and the app's version; pairing a new device by a 6-digit code it shows (CPace over the code), and the new devices nearby offering |
| [client](src/net/client.zig), [deadline](src/net/deadline.zig), [url](src/net/url.zig) | Requests to other hosts, following no redirect; deadlines for what waits on another host, as `Io`'s reads have none; percent-encoding, origins, and what lies within a URL |
| [connecting](src/net/connecting.zig) | An `Io` whose connecting, reads, and writes are Ferry's own, around Zig 0.17.1's panics |
| [cancel](src/net/cancel.zig), [priority](src/net/priority.zig) | Errors let go without losing cancelation; Ferry's own threads lowered to utility on Apple platforms |
| [web](src/net/web.zig) | The web's checks, for an app's front-end |
| **[api](src/api/api.zig)** | The API in Zig: a [suite](src/api/suite.zig), and a [collection](src/api/collection.zig), a reader a collection that only reads; what they share in [common.zig](src/api/common.zig), their tests in [tests.zig](src/api/tests.zig) |
| [capi](src/api/capi.zig), [cresult](src/api/cresult.zig) | The API in C ([ferry.h](include/ferry.h)); its results, freed whole by `ferry_free` |
| [progress](src/api/progress.zig) | How far a long run has come, read from any thread |
| **[cli](src/cli/cli.zig)** | An app's command line: its frame (`NOUN VERB`, options anywhere, help, exit statuses), logs, and Ferry's commands ([commands.zig](src/cli/commands.zig)); its tests in [tests.zig](src/cli/tests.zig) |
| [shown](src/shown.zig) | Text from others shown safely: control, bidirectional, and invisible characters, and bytes that aren't UTF-8, as `?`, for the command line's output and logs and the server's log |
| [testkit](src/testkit.zig) | What Ferry's tests share: a replica in memory |

## Why Ferry

Every content type needs the same hard parts (signed replication, pairing, private data, and, in [Freight](../freight/README.md), what libraries point at); only its parsing, metadata, and views differ. One Ferry means one sync engine to secure and fix. It's a transporter: it carries libraries and the record of where files are, and leaves what's in them to the apps (parsing a crawl's listing, filing its copies, describing them), so a new content type needs nothing of Ferry.

## Libraries and collections

A device pairs by a code once, and a person joins a library once, after which every app of the suite serves it to them ([CONTRACT.md](CONTRACT.md#libraries-and-collections)). Each app keeps its own collection of each library, with its own replica and sync, so one app's release, migration, or bug never reaches another's.

## How it was made

Ferry was written with [Claude](https://claude.com).

## License

Ferry is licensed under the BSD 3-Clause License; see [LICENSE](../LICENSE).
