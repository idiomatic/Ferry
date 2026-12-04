# Core

Cinematheque's core, a Zig library: video, its content type, on Ferry's API and Freight, built by Cinematheque's package ([build.zig](../build.zig), in `cinematheque/`, with the command-line app), which depends on Ferry's and Freight's beside it in the monorepo (`../ferry`, `../freight`).

```sh
zig build test    # in cinematheque/: the core's, its C interface's, and the app's
zig build core    # the static library alone
```

It links the system's SQLite and, on Linux, Avahi's `libdns_sd`, as Ferry does. `zig build core` makes a static library, `libcinematheque.a`, with a C interface for apps in other languages ([cinematheque.h](include/cinematheque.h), documented in [include/README.md](include/README.md)).

## Modules

Video, Cinematheque's content type, and its apps' C interface, on [Ferry](../../ferry/README.md) (module `ferry`: its API, and `net` for the command-line app's front-end) and [Freight](../../freight/README.md) (module `freight`), reaching nothing of theirs but what their modules export; [root.zig](src/root.zig) re-exports what the command-line app uses. By layer, each a directory of [src](src):

| Layer | Module | What it does |
|---|---|---|
| app | [app](src/app/app.zig) | Cinematheque as Ferry takes it: its suite's name, service type, and names, its content types, and the fields the split renamed |
| | [version](src/app/version.zig) | What the build is (which app, as the build's root names it, else the Apple app by its platform; its version, `-Dversion`; `git describe --tags` of its own tags, `cinematheque-v…`; its optimizing; its Zig), as a session's version answers, by Ferry's `ferry.build`; stamped by Ferry's stamp tool ([stamp.zig](../../ferry/tools/stamp.zig), its build.zig's `stamp`), which every build runs, as Zig caches its build scripts' configuring |
| video | [video](src/video/video.zig) | The content type: the files it takes (never a hidden one), a crawl's listing parsed and filed as copies through Freight, its qualities' order and a source's quality setting |
| | [naming](src/video/naming.zig) | The filename parser ([naming_tests.zig](src/video/naming_tests.zig) its fixtures) |
| | [titles](src/video/titles.zig) | Video's keys from titles' parsed identities; titles, and a title's details; progress (milliseconds in, finished in the last 5%); placeholders on lists |
| | [crawl_tests](src/video/crawl_tests.zig) | Crawling's tests, through Freight and video |
| art | [art](src/art/art.zig) | Describing: covers and metadata for movies and seasons, from sidecar images or MP4s, planned across sources and read by concurrent workers, prioritized titles first; the sweep of episodes; crawling and describing as every player refreshes, and how far a long operation has come |
| | [mp4](src/art/mp4.zig) | What video reads of an MP4 by Freight's reader (`freight.mp4`): its cover (as a byte range, and a JPEG's shape) and the items video names |
| | [jpeg](src/art/jpeg.zig) | A JPEG's width and height, from its frame header |
| views | [tiles](src/views/tiles.zig) | The grid's tiles, with covers and this person's progress |
| | [order](src/views/order.zig) | The orders shelves sort in, each tile's place in each |
| | [views](src/views/views.zig) | What players show: the grid's tiles, a title's detail, and the sources, for the C interface (as structs) and the web client (as JSON) alike |
| | [json](src/views/json.zig) | JSON with every string valid UTF-8, for the web client |
| keep | [keep](src/keep/keep.zig) | What video keeps downloaded, as Freight plans and fetches it: which quality's copy is a title's, season's, or item's file, series' next episodes, finished ones done with; Freight's sizes and report as players show them ([keep_tests.zig](src/keep/keep_tests.zig)) |
| carry | [carry](src/carry/carry.zig) | What a person keeps, exported as JSON and imported into another library (`export`, `import`) |
| C interface | [capi](src/capi.zig) | The C interface: the library's handle, errors (Ferry's `ferry_set_error`), and struct results (Ferry's `cresult`), its parts in [capi/](src/capi) (membership: the collection closed and opened, and leaving; sources: copy racing; downloads; long operations on their own connections; browsing; and private data), each imported so its exports are kept |

Tests share [fixture.zig](src/fixture.zig), a collection of a new library opened as Cinematheque opens one, and fuzz targets [fuzz.zig](src/fuzz.zig), their seeds and inputs ([SECURITY.md](../SECURITY.md)).

## Keys and fields

[ARCHITECTURE.md](../ARCHITECTURE.md) lists the keys and fields video writes, and those of Ferry's and Freight's it uses, with the [measurements](../ARCHITECTURE.md#measurements) behind its design; [titles.zig](src/video/titles.zig) documents video's keys beside the code that derives them.
