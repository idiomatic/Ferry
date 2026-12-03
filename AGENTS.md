# Ferry, the monorepo

Ferry, Freight, and the apps on them, in one repository, so a change to Ferry and its apps' following it land as one commit. This file holds what's common to the parts; each part's own AGENTS.md specifies it, and wins for that part.

## Parts

* **[Ferry](ferry/AGENTS.md):** the library apps embed, naming no content type, app, or suite; its [CONTRACT.md](ferry/CONTRACT.md) sets its terms with apps, binding them and Freight.
* **[Freight](freight/AGENTS.md):** what libraries point at, on Ferry's API alone.
* **[Cinematheque](cinematheque/AGENTS.md):** video, on Ferry and Freight.
* **[Phonotheque](phonotheque/AGENTS.md):** audiobooks, on Ferry and Freight; specified, not yet built.

## Rules

* **Ferry's and Freight's words** (their Lexicons, [Ferry's](ferry/AGENTS.md#lexicon) and [Freight's](freight/AGENTS.md#lexicon)) are every part's; an app adds its own and redefines none.
* **Boundaries:** Ferry depends on nothing here, Freight on Ferry alone, and each app on Ferry's and Freight's packages as path dependencies, never on another app. No package gathers them. Ferry's and Freight's code and headers name no app, as CI checks (Zig keeps a module's imports within its directory, so only names can cross). Within a part, imports go one way, down its layers, declared once (a map of each layer to its level, lowest first) in [tools/layers.zig](tools/layers.zig), which `zig build check` runs, failing an import up, a file in no layer, or a known exception no longer made; its known exceptions are findings in the part's DEVELOPMENT.md.
* **One commit** carries a change to Ferry or Freight with every app's following it, so `main` always builds whole.
* **Few commits, few pushes:** much churns, so a subproject's commits are folded before they're pushed, a session's related subprojects into one where they fit; as a guideline, not a rule, about three pushes a day, each carrying all that's done.
* **Pushes** are the user's to call: an agent neither pushes nor proposes or mentions pushing until the user brings it up.
* **Changelogs:** each part's own; a line goes in the part it describes.
* **Plans:** each part's in its DEVELOPMENT.md; the monorepo's own in [DEVELOPMENT.md](DEVELOPMENT.md), with the one Routine table, every part's routines by scope.
* **Shape:** every part alike: its AGENTS.md, README.md, DEVELOPMENT.md, and CHANGELOG.md at its top (and CONTRACT.md or ARCHITECTURE.md where it has one); a Zig package's `build.zig`, `src/`, and `include/` (its C header and module map); `apple/` for Swift (a Swift package in a directory of its own there, `apple/FerryKit`, as SwiftPM names a local package by its directory's name, so two `apple/`s would clash); `tools/`; `docs/` (`specifications/`, a guide, designs, screenshots); an app one Zig package at its top, an artifact with sources of its own (a library and an app) in a directory each, holding its `src/` (and `include/`) (Cinematheque's `core/`, `cli/`); and an app's `storefront/`.
* **Specifications:** each part's in its `docs/specifications/`, indexing only its own.
* **Agents** working at once coordinate as [.coordination/README.md](.coordination/README.md) says (read it before starting: a worktree a change, `main` merged into under its lock); one for the whole repository, in the main checkout alone, ignored by Git, so a worktree reaches it there.
* **CI** ([.github/workflows](.github/workflows)): a workflow a part, run as that part or one it builds on changes, but not for documentation alone: [check.yml](.github/workflows/check.yml), `zig build check`; [ferry.yml](.github/workflows/ferry.yml), [freight.yml](.github/workflows/freight.yml), and [cinematheque.yml](.github/workflows/cinematheque.yml), each part's builds and tests, as its AGENTS.md says, on macOS and Linux (Ubuntu on aarch64 and x86_64; Alpine, Fedora, and Debian as containers). Actions are pinned by commit, their version in a comment (`actions/checkout@<sha> # v5.1.0`); Zig by SHA-256, its sums in one place, [.github/actions/zig](.github/actions/zig/action.yml), which every workflow uses (the release's from its tag's checkout, the storefront's from main's). The token is read-only outside the release and storefront jobs.
* **Checks by part:** each part's `zig build check` compiles its modules, with their tests, and its executables for every target Ferry's [build.zig](ferry/build.zig) names (`checked`: macOS's and Linux's, glibc and musl, on aarch64 and x86_64; iOS's, tvOS's, and their simulators' on aarch64), emitting nothing, so linking nothing and needing no system library or SDK (CI runs it on Linux); about a minute uncached on a Mac, seconds cached. Swift isn't type-checked there, as that takes a full `xcodebuild` per platform: `zig build test -Dapple` builds it.
* **Versions by part:** each part's in its `build.zig.zon` (semantic, as Zig requires), its tags and releases giving it with a zero patch dropped (`0.1.0` as `cinematheque-v0.1`); Ferry's and Freight's stay `0.0.0`, their own versions and tags deferred until they release apart from an app.
* **Tags by part:** each part's own, `<part>-v<version>` (`cinematheque-v0.1`), its build stamping its newest of them alone (Ferry's `stamp`, given the prefix).
* **Storefronts:** an app's own repository on GitHub (Cinematheque's, `idiomatic/Cinematheque`) holds no code: its README and license made from the app's directory here, and its releases built from this repository's tags (`cinematheque-v0.2`), by stubs calling this repository's reusable workflows, as [cinematheque/storefront](cinematheque/storefront/README.md) says.
* **Builds and tests:** each part's from its own directory, as its AGENTS.md says, or every part's at once from here by [build.zig](build.zig) (`zig build`, `zig build test`, `zig build test-<part>`, `zig build check`, checking every part's formatting, Ferry's and Freight's naming no app, every part's layers, and every part's own `check`, and `zig build release`, every part ReleaseSafe), which runs each part's own `zig build` in its directory, at once (a failing one's output shown whole, its standard output too, ending with its exit status, `zig build test in <part>: exited with status N`), a part being a directory holding a build.zig, at the top or one below; with `-Dapple`, on a Mac, `test` also runs each part's Swift packages' tests (`apple/`'s, or a directory's in it) and builds its Xcode project for every platform the project supports, each build's derived data its own and the Mac's app unregistered after.

## Agent hazards

What an agent may touch, and how; the repository is public, so it names no personal device or host.

* **GitHub:** `idiomatic/Ferry` (this repository) and the storefront `idiomatic/Cinematheque`, both public: read freely; push, tag, release, or create a repository only when the user asks for that action; never force-push or rewrite pushed commits.
* **Simulators:** `Mockup …` ones are free to use; `Production …` ones are the developer's, used only once the developer approves it in that conversation, and never erased.
* **Real devices** (the developer's Apple TV, iPhone, and Macs): never install, launch, restart, or quit apps on them; the developer runs them from Xcode, often with the debugger attached.
* **The developer's own library:** its data directories (`~/Library/Application Support/Cinematheque`), the Keychain's items, and their NAS and sources are never read or changed; tests use scratch data directories, the mock library, and `_cinemock._tcp`.
* **Mac apps:** never launched on the host, as they take the developer's screen and keyboard; run in a terrarium macOS VM of 4 GB at most instead.
