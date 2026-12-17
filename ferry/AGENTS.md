# Ferry

Ferry, for apps to embed: a transporter of libraries (people and their devices, shared by a suite of apps) and each app's collection of them, naming no content type, app, or suite. [CONTRACT.md](CONTRACT.md) sets its terms with apps and binds this file.

This file is a guide: what Ferry is, its words, where each part is specified, and how it's built and tested. Each part's spec is beside its code; [README.md](README.md) elaborates it, plans are in [DEVELOPMENT.md](DEVELOPMENT.md), and outside specifications in [docs/specifications](docs/specifications/README.md). The monorepo's [AGENTS.md](../AGENTS.md) holds what's common to its parts (shape, CI, changelogs).

## Lexicon

Ferry's words, every app's, in code, docs, and interfaces alike; a content type adds its own and redefines none.

* **Suite:** the apps that share each device's identity and libraries, named in reverse DNS. Not family, group, or bundle.
* **Library:** its people and their devices, shared by a suite's apps. Not account, household, network, or database.
* **Collection:** one app's part of a library, with its own replica. Not library, catalog, or database.
* **Person:** someone with devices, known by their ID and holding their seed. Not user, account, or profile.
* **Member:** a person in a library. Not user or participant.
* **Device:** one machine's place in a suite, known by its ID. Not client, peer, node, or host.
* **Browser:** a web browser paired as a person's through a front-end, known by its cookie; not a device, having no ID. Not client or session.
* **ID:** what names a person or a device (its public key, 64 hex digits), or a library or a collection (16 bytes of a hash, 32). Not key, which names data.
* **Seed:** a person's or a device's secret, its keys' source. Not password or secret key.
* **Certificate:** a person's signature saying a device is theirs, in a library. Not token or credential.
* **Pair:** a new device's receiving its person by a code, once in its suite. Not log in or join.
* **Offer:** a new device's advertised readiness to be paired, with its code. Not invitation or request.
* **Join:** a device's or a person's becoming part of a library. Not sign up, connect, or enroll.
* **Invitation:** a library listing this device's person that the device hasn't joined. Not invite or request.
* **Open:** an app's taking up its collection of a library, as it does of every library its device is in. Not join or mount.
* **Replica:** a device's database of a library's membership or of a collection. Not store, cache, or copy.
* **Stream:** a device's numbered, signed writes to a replica, and a person's private one on each device. Not log or feed.
* **Batch:** writes signed and taken together, whole or not at all. Not transaction.
* **Session:** one encrypted conversation between devices on Ferry's port. Not request, channel, or connection.
* **Sync:** a session's pulls and pushes of a replica. Not refresh or update.
* **Link:** a session two devices keep open while serving, so changes arrive as they're made. Not connection, subscription, or stream.
* **Common directory:** where a suite's apps on a device keep what they hold in common (the suite's identity, its memberships' frames). Not shared directory or group container.
* **Front-end:** an app's own server for browsers. Not web app or portal.
* **Content type:** a sort of data an app keeps under prefixes of its own, its meaning the app's. Not kind, media type, or schema.
* **Item:** one thing a content type keeps (an episode, a book, a note), with its key, copies, and progress. Not entry, record, asset, or title.
* **Key:** a name in a collection (an item's, a copy's, a list's), under its content type's prefixes. Not ID, path, or slug.
* **Source, Copy, Unavailable, Away, Download:** Freight's words, in its [Lexicon](../freight/AGENTS.md#lexicon).
* **Progress:** a content type's bytes in an item for a person, saying their place. Not state.
* **Place:** where a person is in an item, as its progress says. Not position, playhead, or bookmark.
* **Finished:** an item done for a person, as its content type decides from progress. Not watched, read, played, or completed.
* **Freight:** the package beside Ferry (`freight`), carrying what libraries point at (sources, copies, downloads); a name for it alone. Not files or fetch.
* **Share:** making something of this person's every member's, as a list. Not publish or send.

## Where it's specified

Each part's spec is beside its code; a change updates the doc here that specifies it.

* **[CONTRACT.md](CONTRACT.md):** Ferry's terms with apps, binding them, Freight, and every doc here.
* **[ARCHITECTURE.md](ARCHITECTURE.md):** the module and its exports, its files by layer, and the layers; apps and content types (strings, suites, service types, IDs, prefixes, owned keys); platforms.
* **[src/library](src/library/README.md):** libraries and collections: the two replicas, several libraries a device, browsers paired, the suite's identity, and migration.
* **[src/replica](src/replica/README.md):** certificates' verdicts, and the membership kept in common by a suite's apps.
* **[src/net](src/net/README.md):** libraries in common, sessions, sync, links, time limits, listening, discovery, and connecting.
* **[include](include/README.md):** the C interface and the API: handles, data, libraries, membership, pairing, serving, the web's checks, syncing, progress and lists.
* **[src/cli](src/cli/README.md):** an app's command line: its frame, usage, exit status, output, logs, and Ferry's commands.
* **[apple/FerryKit](apple/FerryKit/README.md):** the Swift package Apple apps share: types, `LibraryModel`, pages, and the Mac's Settings, status bar, sidebar header, and About.
* **[SECURITY.md](SECURITY.md):** who's trusted, each parser's bounds and fuzz target, and reporting a vulnerability.

## Trust

Who's trusted with what, and within what bounds, is [SECURITY.md](SECURITY.md#whos-trusted)'s; in brief:

* **Trusted:** this device's own storage and writes, and members' devices, certified by their person, for what their certificates and owned keys allow, until removed.
* **Bounded:** devices not yet proven, strangers on the network, members' writes (within [CONTRACT.md](CONTRACT.md#data)'s limits), and browsers, which reach only an app's front-end, through the web's checks.
* **Parsers:** each with a fuzz target and a row in [SECURITY.md](SECURITY.md#parsers).

## Implementation

* Zig 0.17+, depending on nothing but the system's libraries (SQLite; DNS-SD, Avahi's compatibility library on Linux), which its module (`ferry`) leaves for an app to link, as a static library for iOS can't find the system's; its own tests link them. Whatever waits does so through `Io`; an `Io` call's error let go (best effort, or taken for an answer) tells a cancelation again ([cancel.zig](src/net/cancel.zig), `ferry.net.cancel.lenient`), else the rest of its task is deaf to it, and cleanups that must finish (permissions tightened, an inbox freed) run shielded from it. Ferry's own tasks (serving and each connection, links, telling of changes, asking of libraries) lower their threads to utility as they begin, on Apple platforms ([priority.zig](src/net/priority.zig), `ferry.net.priority`), as a thread takes its maker's priority and serving begins on an app's main thread.
* **Workarounds:** if a workaround needs a paragraph-long comment to justify it, the code is wrong: fix the code.
* **Releases** are ReleaseSafe, never ReleaseFast, as Ferry parses what others send.
* **Untrusted input:** each parser of it has a fuzz target, a test beside it, and a row in [SECURITY.md](SECURITY.md) (what it parses, from whom, its bounds); `zig build test` runs each on its seeds, and `-Dtest-filter=<name> --fuzz=<runs>` fuzzes one.
* **Tests:** `zig build test` here (Ferry's and the C interface's), and `swift test` in [apple/FerryKit](apple/FerryKit/README.md); CI runs both, as the monorepo's [AGENTS.md](../AGENTS.md) says. A test passing writes nothing to stderr, a warning it expects too (`std.testing.log_level` lowered around it), as Zig 0.17.1's `zig build` shows a passing test binary's stderr under "failed command:", which reads as a failure.
