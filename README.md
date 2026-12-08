# Ferry

Ferry carries libraries between devices: who's in them, what's in them, and where each person stopped. This repository holds it, Freight beside it, and two apps built on them, which double as its fullest examples.

| Part | What it is |
|---|---|
| [ferry](ferry/README.md) | The library apps embed: signed replication, pairing, private data, and the web's checks, naming no content type, app, or suite |
| [freight](freight/README.md) | What libraries point at: sources, copies, crawls, copy racing, downloads, and a device's folders served |
| [cinematheque](cinematheque/README.md) | Videos kept at home, played on a Mac, iPhone, iPad, Apple TV, or in a browser |
| [phonotheque](phonotheque/README.md) | Audiobooks, the same way (a prototype, unreleased) |

To build an app on Ferry, start with [Ferry's README](ferry/README.md) and its [CONTRACT.md](ferry/CONTRACT.md); an app needs only the `ferry` and `freight` packages, and vendoring the repository brings the apps along, unbuilt unless asked for.

## Building and testing

Every part at once from here, or each from its own directory:

```sh
zig build test                         # every part's
zig build test-cinematheque            # one part's
zig build check                        # formatting; Ferry and Freight name no app; layers;
                                       # every part compiled for every target
zig build release                      # every part ReleaseSafe
zig build test -Dapple                 # and Swift's tests and the Xcode builds
(cd ferry && zig build test)
(cd ferry/apple/FerryKit && swift test)        # FerryKit
(cd freight/apple/FreightKit && swift test)    # FreightKit
(cd freight && zig build test)
(cd cinematheque && zig build test)
(cd phonotheque && zig build test)
```

The Apple apps also build in Xcode, as [Cinematheque's](cinematheque/apple/README.md) and [Phonotheque's](phonotheque/apple/README.md) READMEs say.

## Contributing

[AGENTS.md](AGENTS.md) holds the rules common to every part; each part's AGENTS.md specifies it, and its DEVELOPMENT.md holds its plans. The monorepo's own plans are in [DEVELOPMENT.md](DEVELOPMENT.md).

## How it was made

Ferry was written with [Claude](https://claude.com).

## License

BSD 3-Clause; see [LICENSE](LICENSE).
