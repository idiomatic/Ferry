# Ferry

Ferry carries libraries between devices: who's in them, what's in them, and where each person stopped. Apps embed it, each bringing its content types: small values carried inline, large ones by reference, such as a URL to a video. There's no central server: every device holds what it's in, syncs with the others it can reach, and fetches from any source that holds a file.

* [AGENTS.md](AGENTS.md) specifies what's built; [CONTRACT.md](CONTRACT.md) sets the terms with apps; [DEVELOPMENT.md](DEVELOPMENT.md) holds the plans.
* [kit](kit/README.md) holds what Apple apps share. Browsers reach a library only through an app's own front-end, which asks Ferry's checks of each request; Ferry's port is for devices.

```sh
zig build test
(cd ferry/kit && swift test)
```

## Modules

Ferry, module `ferry` ([root.zig](root.zig)), its files by layer; Freight's, beside it on its API, are in [its README](../freight/README.md).

| Module | What it does |
|---|---|
| **[app](app/app.zig)** | An app as it gives itself to Ferry: its suite, service type, strings, and content types, and their check |
| [strings](app/strings.zig) | The strings naming an app and its suite, as values |
| [content_type](app/content_type.zig), [owned](app/owned.zig) | A content type, its key prefixes and Ferry's reserved keys; keys only their owner writes |
| [suite_name](app/suite_name.zig), [service](app/service.zig), [id](app/id.zig) | A suite's name, a service type, and libraries' and collections' IDs |
| [sample](app/sample.zig) | A sample app and content type, for tests |
| **[replica](replica/replica.zig)** | Operations in SQLite, signed in Merkle batches; membership and removal; private streams; the device's own state (`local`); its tests in [replica_tests.zig](replica/replica_tests.zig) |
| [op](replica/op.zig), [hlc](replica/hlc.zig), [merkle](replica/merkle.zig) | An operation and its encoding; the hybrid logical clock in 64 bits; Merkle trees over a batch of up to 1,024 operations, so one signature covers it and each operation is provable alone |
| [frames](replica/frames.zig) | The sync frame protocol: version vectors, and a sync's operations by batch, written and checked |
| [reads](replica/reads.zig) | A replica's reads as the API offers them: a key's fields with their write times, scans of chosen fields, private keys relative to this person's, and values this device keeps alone |
| [sqlite](replica/sqlite.zig) | Minimal SQLite bindings |
| **[store](library/store.zig)** | A device's data directory: its identity, its libraries, each library's membership and the app's collection of it; offering to be added, and taking what adding it sent |
| [migrate](library/migrate.zig) | A replica from before the split made into its library's membership and its collection, once |
| [common_dir](library/common_dir.zig) | A library's membership kept in common by a suite's apps on one device, in the suite's common directory |
| [keys](library/keys.zig) | The keys Ferry writes, by name |
| [names](library/names.zig) | People's and devices' names, models, and forms |
| [lists](library/lists.zig) | A person's lists (the first named by its app), private, and lists shared with every member |
| [model](library/model.zig) | What kind of device one is, shown under its name |
| [browsers](library/browsers.zig), [signed](library/signed.zig) | Browsers paired as this device's person's; requests signed as a device for another |
| **[sync](net/sync.zig)** | Sync in sessions, gzipped: requests signed by the device and certified by its person, served only to members, without other people's private streams; syncing with each device in turn, and leaving |
| [session](net/session.zig) | Ferry's port's sessions over TCP: a hello of one round trip, signed by the device answering, agreeing a key each way; messages sealed with ChaCha20-Poly1305, numbered |
| [discover](net/discover.zig) | DNS-SD: advertising and browsing devices |
| [host](net/host.zig), [serve](net/serve.zig) | A server on a task of its own, advertised by DNS-SD once it listens; connections limited, each answered by HTTP (heads within a deadline, `/version`, the rest a handler's or a chain's) or given whole to a stream's handler |
| [routes](net/routes.zig), [libraries](net/libraries.zig), [links](net/links.zig), [pair](net/pair.zig) | Ferry's port: sessions' syncs, libraries in common (for syncing, nearby, and invitations), sessions kept open between devices serving (links), and the app's version; pairing a new device by a 6-digit code it shows (CPace over the code), and the new devices nearby offering |
| [client](net/client.zig), [deadline](net/deadline.zig), [url](net/url.zig) | Requests to other hosts, following no redirect; deadlines for what waits on another host, as `Io`'s reads have none; percent-encoding |
| [web](net/web.zig) | The web's checks, for an app's front-end |
| **[api](api/api.zig)** | The API in Zig: a [suite](api/suite.zig), and a [collection](api/collection.zig), a reader a collection that only reads |
| [capi](api/capi.zig), [cresult](api/cresult.zig) | The API in C ([ferry.h](../include/ferry.h)); its results, freed whole by `ferry_free` |
| [progress](api/progress.zig) | How far a long run has come, read from any thread |
| [testkit](testkit.zig) | What Ferry's tests share: a replica in memory |

## Why Ferry

Every content type needs the same hard parts (signed replication, pairing, private data, and, in Freight beside Ferry, crawling HTTP sources, copy racing, downloads, and serving a device's folders); only its parsing, metadata, and views differ. One Ferry means one sync engine to secure and fix. It's a transporter: it carries libraries and the record of where files are, and leaves what's in them to the apps (parsing a crawl's listing, filing its copies, describing them), so a new content type needs nothing of Ferry.

## Libraries and collections

A library is its people and their devices, shared by a suite of apps its embedder names: a device pairs by a code once, and a person joins a library once, after which every app of the suite serves it to them. Each app keeps its own collection of each library, with its own replica and sync, so one app's release, migration, or bug never reaches another's, and each pins whichever Ferry release suits it.

## How it was made

Ferry was written with [Claude](https://claude.com).

## License

Ferry is licensed under the BSD 3-Clause License; see [LICENSE](../LICENSE).
