# Ferry, the monorepo

Ferry and Freight, and the apps on them, in one repository, so a change to Ferry and its apps' following it land as one commit. This file holds what's common to its parts; each part's own AGENTS.md specifies it, and wins for that part.

## Parts

* **[Ferry](ferry/AGENTS.md):** the library apps embed, naming no content type, app, or suite; its [CONTRACT.md](ferry/CONTRACT.md) sets its terms with apps, binding them and Freight. Its package is the root ([build.zig](build.zig), [build.zig.zon](build.zig.zon), [stamp.zig](stamp.zig)), building `libferry.a` and `libferry_freight.a`; its C interfaces are in [include](include/ferry.h), with their [module map](include/module.modulemap); FerryKit is in [ferry/kit](ferry/kit/README.md).
* **[Freight](freight/AGENTS.md):** what libraries point at (sources, copies, crawls, racing, downloads, folders served), on Ferry's API alone, in Ferry's package.
* **[Cinematheque](cinematheque/AGENTS.md):** video, on Ferry and Freight: its core, command-line app, and Apple apps.
* **[Phonotheque](phonotheque/AGENTS.md):** audiobooks, on Ferry and Freight; specified, not yet built.

## Rules

* **Ferry's words** ([its Lexicon](ferry/AGENTS.md#lexicon)) are every part's; an app adds its own and redefines none.
* **Boundaries:** Ferry depends on nothing here, Freight on Ferry alone, each app on Ferry's package as a path dependency (`../..`), never on another app; Ferry's and Freight's code and headers name no app, as CI checks (Zig keeps a module's imports within its directory, so only names can cross).
* **One commit** carries a change to Ferry or Freight with every app's following it, so `main` always builds whole.
* **Changelogs:** Ferry's package (Ferry and Freight) in [ferry/CHANGELOG.md](ferry/CHANGELOG.md), each app in its own; a line goes in the part it describes.
* **Plans:** each part's DEVELOPMENT.md, with its Routine table, and the monorepo's own in [DEVELOPMENT.md](DEVELOPMENT.md).
* **Specifications:** Ferry's in [docs/specifications](docs/specifications/README.md), each app's beside it.
* **Agents** working at once coordinate as `.coordination/README.md` says, one for the whole repository.
* **CI** ([build.yml](.github/workflows/build.yml)), but for documentation-only changes: the boundary check; Ferry's and Freight's formatting, tests, and ReleaseSafe build on Linux and macOS; FerryKit's tests; Cinematheque's core, command-line app (and its end-to-end test), and Apple app for macOS and the tvOS and iOS simulators.
* **Tests:** `zig build test` here, `swift test` in [ferry/kit](ferry/kit/README.md), and each app's as its AGENTS.md says.
