# Architecture

How Ferry is put together: its components and layers, what an app gives it, and the platforms it runs on. [AGENTS.md](AGENTS.md) is the guide; each part's spec is beside its code, as its map says.

## Components

* **Ferry** ([root.zig](src/root.zig)): module `ferry`, a package of its own ([build.zig](build.zig)), and `libferry.a` with a C interface ([ferry.h](include/ferry.h); as a module too, `ferry_c`, for an app's library to export), the Clang module `Ferry` by its [module map](include/module.modulemap). The module exports, the rest being Ferry's own:
  * `api`, the API;
  * `net`, what an app's front-end needs beside it: the server, requests to other hosts (a range asked and taken apart, `askRange` and `takeRange`, so a caller checks its connection between) and their deadlines, errors let go without losing cancelation (`cancel`), threads lowered (`priority`), connecting, URLs, names looked up, and the web's checks;
  * `model`, `version`, and `strings`, for an app to check its own against what it released;
  * `build`, an app's build as its build stamped it ([build.zig](build.zig)'s `stamp`, by [stamp.zig](tools/stamp.zig)), in a stamp object of its own exporting its version and revision (its newest tag of the prefix the app gives, `git describe --tags --match`, as a repository holds several parts' tags) as C strings, so a commit recompiles that alone, and as a session's version answers it;
  * `sample` and `testkit`, for tests (`testkit.internals` reaching past the API);
  * `cresult`, for an app's own C interface beside Ferry's, as Ferry's and Freight's use it: results made and freed by `ferry_free`, errors numbered as the header's (`Code`, `codeOf`) and told by `ferry_set_error`, and C's arguments and strings taken and given;
  * `cli`, an app's command line: its frame and Ferry's commands ([Command line](src/cli/README.md)).

  Its files by layer:
  * [app](src/app/app.zig): an app, its strings, content types, owned keys, service type, suite name, and IDs, and the sample tests use.
  * [replica](src/replica/replica.zig): operations, clocks, Merkle batches, sync frames, SQLite, a replica's reads ([reads.zig](src/replica/reads.zig)), and a suite's apps keeping a membership in common ([common_dir.zig](src/replica/common_dir.zig)).
  * [library](src/library/store.zig): a device's store, the split's migration, keys (lists' among them, as admission takes them), names, lists, models, paired browsers, and pairing's code and secrets.
  * [net](src/net/sync.zig): sync and its sessions, discovery, hosting and serving, requests to other hosts and their deadlines, Ferry's routes, libraries in common, links, pairing, URLs (percent-encoding, origins, and what lies within one), and the web's checks.
  * [api](src/api/api.zig): the API in Zig (a suite and a collection, each in a file of its own) and in C ([capi.zig](src/api/capi.zig)), results, and progress.
  * [cli](src/cli/cli.zig): an app's command line, on the API: its frame, and Ferry's commands ([commands.zig](src/cli/commands.zig)).

  **Layers:** a file imports its own layer's and lower ones', app, replica, library, net, api, then cli, lowest first, with four leaves lowest ([cancel.zig](src/net/cancel.zig), [keys.zig](src/library/keys.zig), [progress.zig](src/api/progress.zig), and [shown.zig](src/shown.zig), text from others shown safely, which the server's log and the command line share); [root.zig](src/root.zig) and [testkit.zig](src/testkit.zig) outside them, as [tools/layers.zig](../tools/layers.zig) declares and `zig build check` enforces, with no known exception.
* **Freight** ([its AGENTS.md](../freight/AGENTS.md)): module `freight`, beside Ferry, on its API alone.
* **FerryKit** ([apple/FerryKit](apple/FerryKit/README.md)): the Swift package every Apple app on Ferry shares, as [FerryKit](apple/FerryKit/README.md) says; it declares no type named `Ferry`.

## Apps and content types

* **An app** ([app.zig](src/app/app.zig); `FerryApp` in C) gives Ferry its suite's name, its service type, its names, its content types' prefixes, the name of the list every person has first (`first_list`, as Ferry names no content), and its build as a session's version answers it (`build`, `ferry.build.answer`'s) as it opens its suite; `App.check`, run first, refuses an ill-formed suite or service type, ill-formed names, content types' prefixes ill formed or meeting Ferry's or each other's, and rules off their prefixes or meeting each other.
* **Strings** ([strings.zig](src/app/strings.zig)) are the only ones Ferry uses that name an app or suite, so every key and signature made with them stands or falls with them: separators, prefixed to what's hashed or signed, each Ferry's of a name and a role, never an app's to give: the suite's, its name and ` person` (a person's seed), ` device` and ` private` (a device's and a private stream's certificates), and ` pairing`; the app's, its service type's name and ` batch`, ` frames`, ` removed`, ` request`, and ` response`; a library's membership's, every app's alike (`strings.membership`), the suite's name and those five; a session's hello, `<suite> session`; a libraries-in-common ask, `<suite> libraries`; each at most 64 bytes, none beginning another. And the app's names (`AppStrings`): its instances' prefix, its environment's prefix, and its data directory, lowercase under XDG.
* **A suite** ([suite_name.zig](src/app/suite_name.zig)) is named in reverse DNS: two or more labels of lowercase letters, digits, and inner hyphens, at most 54 bytes, for every separator of it to fit 64.
* **A service type** ([service.zig](src/app/service.zig)) is `_<name>._tcp`, the name as RFC 6335 allows, lowercase, never `_ferry._tcp`, which every app advertises and browses for (unless its environment's `DNSSD` names a mock library's), its own only what its collections' IDs derive from.
* **IDs** ([id.zig](src/app/id.zig)), 16 bytes: a library's, of BLAKE3 over its creator's person ID; a collection's, of BLAKE3 over its library's ID and its app's service type.
* **Prefixes** are lowercase letters and digits ending in `/`, clear of Ferry's keys ([keys.zig](src/library/keys.zig): `members`, `revoked`, `settings`, `certificates/`, `lists/`, `names/`, `private/`, and `devices/`, which none writes now but collections migrated by builds before hold) and of each other.
* **A content type** ([content_type.zig](src/app/content_type.zig)) is its name, key prefixes, and rules on who writes some of them; what its data means is its app's.
* **Keys only their owner writes** ([owned.zig](src/app/owned.zig); `FerryOwned` in C), a rule on a prefix, as the replica admits another device's writes: `person`, `<prefix><person>/…` from that person's devices; `device`, `<prefix><device>/…` from that device; `claimed`, `<prefix><hash>` (16 hex digits of BLAKE3 over its claim field's value, which only that value may be), its fields from the device whose claim stands, anyone releasing it by emptying the claim. Ferry's own: shared lists, and a member's changes to collaborative ones (a person's); an app's (Freight's content type among them), on prefixes of its content types, each the same on every device, `App.check` refusing others (`OwnedPrefix`).
* **Tests** use a sample app and content type ([sample.zig](src/app/sample.zig)), as Ferry names no real one.

## Platforms

* **Platforms:** macOS, iOS, and tvOS (DNS-SD from Bonjour), and Linux, glibc's and musl's (DNS-SD from Avahi's compatibility library, `libdns_sd`, its daemon running for discovery), on aarch64 and x86_64. CI ([ferry.yml](../.github/workflows/ferry.yml)) runs the tests on macOS (aarch64), Ubuntu 24.04 (aarch64 and x86_64), and Alpine, Fedora, and Debian (x86_64, as containers), and FerryKit's on macOS; iOS and tvOS are built by the apps.
* **Unsupported:** Windows, as serving's `listen` ([serve.zig](src/net/serve.zig)) and discovery's no-wait `poll` of DNS-SD's socket ([discover.zig](src/net/discover.zig)) are POSIX calls outside `Io`, and Windows has no DNS-SD but Bonjour for Windows, installed apart ([DEVELOPMENT.md](DEVELOPMENT.md)); Android, as its NDK offers neither SQLite nor DNS-SD (its discovery is Java's `NsdManager`). Both are planned ([CONTRACT.md](CONTRACT.md)).
* **Limit:** on aarch64 Fedora, Zig 0.17.1 takes glibc for 2.31, as it looks for `libc.so.6` beside the dynamic linker (`/lib/ld-linux-aarch64.so.1`), not in `/lib64`, so linking the system's SQLite fails on newer symbols; a symlink (`/usr/lib/libc.so.6` to `../lib64/libc.so.6`) fixes it. Zig's, not Ferry's; x86_64 Fedora, which CI runs, keeps both in `/lib64`.
