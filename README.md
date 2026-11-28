# Ferry

Ferry carries libraries between devices: who's in them, what's in them, and where each person stopped. This repository holds it, Freight beside it, and two apps built on them, which double as its fullest examples.

| Part | What it is |
|---|---|
| [ferry](ferry/README.md) | The library apps embed: signed replication, pairing, private data, and the web's checks, naming no content type, app, or suite |
| [freight](freight/README.md) | What libraries point at: sources, copies, crawls, copy racing, downloads, and a device's folders served |
| [cinematheque](cinematheque/README.md) | Videos kept at home, played on a Mac, iPhone, iPad, Apple TV, or in a browser |
| [phonotheque](phonotheque/README.md) | Audiobooks, the same way (specified, not yet built) |

An app on Ferry needs only the root package (`ferry` and `ferry_freight`); vendoring the repository brings the apps along, unbuilt unless asked for.

```sh
zig build test                         # Ferry and Freight
(cd ferry/kit && swift test)           # FerryKit
(cd cinematheque/core && zig build test)
```

[AGENTS.md](AGENTS.md) holds the rules common to every part; each part's AGENTS.md specifies it.

## How it was made

Ferry was written with [Claude](https://claude.com).

## License

BSD 3-Clause; see [LICENSE](LICENSE).
