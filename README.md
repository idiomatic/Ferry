# Ferry

Ferry carries libraries between the devices of the people who share them: who's in a library, what's in it, and where each person stopped. There's no central server and no account. Every device keeps its own copy, syncs directly with the others it can reach, and plays or reads each file from wherever a copy is: a NAS, a web server, or another device's folder.

This repository holds Ferry, Freight beside it, and two apps built on them, which double as their fullest examples.

| Part | What it is |
|---|---|
| [ferry](ferry/README.md) | The library apps embed: people and their devices, pairing by a six-digit code, signed replication over encrypted sessions, private data, lists, progress, and the web's checks. It names no content type, app, or suite. |
| [freight](freight/README.md) | What libraries point at: sources and their copies, crawls, copy racing, downloads, and a device's folders served. |
| [cinematheque](cinematheque/README.md) | Movies and TV shows kept at home, played on a Mac, iPhone, iPad, Apple TV, or in a browser. |
| [phonotheque](phonotheque/README.md) | Audiobooks the same way, on a Mac and iPhone, with transcripts made on the device; an early prototype. |

## Getting the apps

Each app has a storefront of its own, where its releases, issues, and README live: [idiomatic/Cinematheque](https://github.com/idiomatic/Cinematheque) and [idiomatic/Phonotheque](https://github.com/idiomatic/Phonotheque). Their releases are built here, from this repository's tags (`cinematheque-v0.1`), as each app's [storefront README](cinematheque/storefront/README.md) says. Each app's guide, for the people using it, is here too ([Cinematheque's](cinematheque/docs/guide.md), [Phonotheque's](phonotheque/docs/guide.md)), and its Mac app's Help menu opens it.

## Building on Ferry

Start with [Ferry's README](ferry/README.md) and its [CONTRACT.md](ferry/CONTRACT.md), the terms between Ferry and the apps that embed it. An app needs only the `ferry` and `freight` packages, as path dependencies; vendoring the repository brings the apps along, unbuilt unless asked for. Ferry and Freight are written in Zig, with a C interface each ([ferry.h](ferry/include/ferry.h), [freight.h](freight/include/freight.h)); Apple apps share the Swift packages [FerryKit](ferry/apple/FerryKit/README.md) and [FreightKit](freight/apple/FreightKit/README.md).

They run on macOS, iOS, and tvOS, and on Linux (glibc and musl), on aarch64 and x86_64. Windows and Android are planned.

## Building and testing

Every part at once from here, or each from its own directory:

```sh
zig build test                         # every part's
zig build test-cinematheque            # one part's
zig build check                        # formatting; Ferry and Freight name no app;
                                       # layers; every part compiled for every target
zig build release                      # every part ReleaseSafe
zig build test -Dapple                 # and Swift's tests and the Xcode builds
(cd ferry && zig build test)
(cd ferry/apple/FerryKit && swift test)        # FerryKit
(cd freight/apple/FreightKit && swift test)    # FreightKit
```

The Apple apps build in Xcode: open [Ferry.xcworkspace](Ferry.xcworkspace) to work on both at once, or an app's own project alone, as [Cinematheque's](cinematheque/apple/README.md) and [Phonotheque's](phonotheque/apple/README.md) READMEs say.

## How the repository is laid out

Every part is shaped alike: its `AGENTS.md` maps where each part is specified (in READMEs beside the code, `ARCHITECTURE.md`, and `SECURITY.md`), its `README.md` explains it, its `DEVELOPMENT.md` holds plans and open findings, its `CHANGELOG.md` records changes, and its `SECURITY.md` lists what it parses from others and how each parser is bounded and fuzzed. Code is in `src/` and `include/` for Zig, `apple/` for Swift, and `tools/` for scripts.

* [AGENTS.md](AGENTS.md) holds the rules common to every part: how parts depend on each other, CI, versions and tags, storefronts, and what an agent may touch.
* [DEVELOPMENT.md](DEVELOPMENT.md) holds the monorepo's own plans, findings, and the routine tasks (reviews, audits, fuzzing, screenshots) with when each was last done.
* [tools](tools/README.md) holds what every part shares: the layers check, the Help menus' check against the guides, the storefronts' README maker, the release check, and a helper for a macOS VM's privacy prompts.

## Security

Each part's SECURITY.md says how to report a vulnerability privately; please don't open a public issue for one.

## How it was made

Ferry was written with [Claude](https://claude.com).

## License

BSD 3-Clause; see [LICENSE](LICENSE).
