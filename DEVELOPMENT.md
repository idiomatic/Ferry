# Development

The monorepo's own plans; each part's are in its own DEVELOPMENT.md.

## Routine

When each routine task was last done, for which part, and the commit it looked at (or made), so the next covers only what came after; its findings go in its part's DEVELOPMENT.md until they're fixed or accepted as limits. A legacy commit is in a part's history before the monorepo (Cinematheque's kept privately on GitHub, `idiomatic/Cinematheque-legacy`; Ferry's, Freight's then, not kept): the next after one covers from the monorepo's first commit, `32ae7c0`, which also holds what came after it.

| Task | Scope | Last done | Commit |
| --- | --- | --- | --- |
| Security audit | Ferry and Freight: the whole codebase, to genesis; then what came after `e287964` (collaborative lists, sync's bounds, Freight's crawl budget and volumes), with the builds and workflows | 2026-12-03 | `9358062` |
| Security audit | Cinematheque: the whole codebase, to genesis; then the monorepo's, from `32ae7c0` | 2026-12-03 | `9358062` |
| Fuzzing | Ferry and Freight: every parser of untrusted input ([ferry/SECURITY.md](ferry/SECURITY.md), [freight/SECURITY.md](freight/SECURITY.md)), each target about 100 seconds | 2026-12-01 | `31f0488` |
| Fuzzing | Cinematheque: every target in [its SECURITY.md](cinematheque/SECURITY.md), 300K runs each (`--fuzz=300K`) | 2026-12-01 | `a245353` |
| Documentation audit | Ferry, Freight, and the monorepo's own: the whole of it, to genesis; then from `32ae7c0` | 2026-12-03 | `9358062` |
| Documentation audit | Cinematheque: the whole of it, to genesis; then from `32ae7c0` | 2026-12-03 | `9358062` |
| Code review | Ferry and Freight: the whole codebase, to genesis; then what came after `e287964`, with the builds, tools/layers.zig, and the workflows; then after `62d8453` (the moves of what the apps shared: FerryKit, FreightKit, crawl outcomes, keep, mp4, failover, the command line); then after `47da64c`, with the monorepo's tools, build, and workflows | 2026-12-07 | `3a6149e` |
| Code review | Cinematheque: the whole codebase, to genesis; then what came after `e287964`; then after `62d8453`; then after `47da64c` | 2026-12-07 | `3a6149e` |
| Code review, security audit, documentation audit | Phonotheque: the whole of it, before it joined Git; then the code review of what moved into Ferry and Freight | 2026-12-03 | none (before it joined Git) |
| Code review | Phonotheque: since `7f9e3b1` (its joining Git), as [its DEVELOPMENT.md](phonotheque/DEVELOPMENT.md#routine) records | 2026-12-07 | `3a6149e` |
| Screenshots | Cinematheque: every player and the hero, on the mock library ([tools/screenshots.sh](cinematheque/tools/screenshots.sh)) | 2026-11-24 | legacy `bc0fcd4` |

## Findings

From the code review of 2026-12-07 (since `47da64c`), by severity; each to fix, or to accept as a `Limit:` where it applies.

* **Medium: checkouts keep the token:** [phonotheque.yml:75](.github/workflows/phonotheque.yml:75) (and `:95`, `:110`), [check.yml:22](.github/workflows/check.yml:22), [ferry.yml:83](.github/workflows/ferry.yml:83), [freight.yml:83](.github/workflows/freight.yml:83), and [cinematheque.yml:84](.github/workflows/cinematheque.yml:84) set no `persist-credentials: false`, against the CI rule, so the read-only token sits in `.git/config` while the parts' code runs. Fix: add it to every checkout.
* **Medium: release-check.sh is untested and unwatched:** [tools/release-check.sh](tools/release-check.sh) gates every release and writes its notes, but no test runs it and no workflow's `paths` names it, so a broken edit shows only at a release. Fix: a test on a small temporary tree (good, bad version, mismatch, empty and missing section), run by `zig build test` or the apps' `paths`; or rewrite it in Zig, as storefront-readme.zig was.
* **Low: release-check.sh exits 2 for a missing file:** [release-check.sh:35](tools/release-check.sh:35) and `:43` exit with sed's 2 (a usage error) when `build.zig.zon` or `Version.xcconfig` is missing. Fix: check each file first, saying which, exiting 1.
* **Low: a stale comment in Phonotheque's release:** [phonotheque-release.yml:107](.github/workflows/phonotheque-release.yml:107) passes `-Dversion` "as build.zig gives none of its own yet", which it now does. Fix: drop `-Dversion` and the comment, as Cinematheque's release does.
* **Low (inferred): vm-prompts takes a missing Photos library as granted:** [vm-prompts.zig:153](tools/vm-prompts.zig:153) and `:228` count `.absent` as granted, so a layer made where Photos has no library lacks its grant. Fix: treat it as not granted, saying to open Photos once; or say so in tools/README.md.

The monorepo's own, from the code review and security audit of its builds and CI of 2026-12-03 (since `e287964`), by severity.

* **Medium: tag pushes likely get no CI run:** [ferry.yml:9](.github/workflows/ferry.yml:9), [freight.yml:8](.github/workflows/freight.yml:8), [cinematheque.yml:10](.github/workflows/cinematheque.yml:10), [phonotheque.yml:10](.github/workflows/phonotheque.yml:10), [check.yml:10](.github/workflows/check.yml:10) filter pushes by `paths` alone, and a release commit is Markdown alone (inferred from GitHub's behavior). Add `branches` and `tags`, or test in the release's build jobs.
* **Low: the layers check skips Cinematheque's command-line app:** [tools/layers.zig:36](tools/layers.zig:36) walks only the parts it lists, so `cinematheque/cli/src` passes unchecked; fail on a `src/` with no entry.
* **Low: the layers scanner reads strings for imports:** [tools/layers.zig:207](tools/layers.zig:207); tokenize instead.
* **Low: the layers tool's doc misstates its exit codes:** [tools/layers.zig:5](tools/layers.zig:5) says 0 or 1; a usage error is 2.
* **Low: macOS end-to-end failures never fail CI:** [cinematheque.yml:103](.github/workflows/cinematheque.yml:103)'s `continue-on-error` covers all of test.sh, which now skips discovery itself.

## History

The repository began afresh, its parts' earlier histories not carried over. Cinematheque's is kept privately on GitHub (`idiomatic/Cinematheque-legacy`); Ferry's and Phonotheque's aren't kept.
