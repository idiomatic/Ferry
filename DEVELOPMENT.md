# Development

The monorepo's own plans; each part's are in its own DEVELOPMENT.md.

## Routine

When each routine task was last done, for which part, and the commit it looked at (or made), so the next covers only what came after; its findings go in its part's DEVELOPMENT.md until they're fixed or accepted as limits. A legacy commit is in a part's history before the monorepo (Cinematheque's kept privately on GitHub, `idiomatic/Cinematheque-legacy`; Ferry's, Freight's then, not kept): the next after one covers from the monorepo's first commit, `32ae7c0`, which also holds what came after it.

| Task | Scope | Last done | Commit |
| --- | --- | --- | --- |
| Security audit | Ferry and Freight: the whole codebase, to genesis; then what came after `e287964` (collaborative lists, sync's bounds, Freight's crawl budget and volumes), with the builds and workflows; then after `9358062`, with the tools, workflows, and release path | 2026-12-07 | `c238a91` |
| Security audit | Cinematheque: the whole codebase, to genesis; then the monorepo's, from `32ae7c0`; then after `9358062` | 2026-12-07 | `c238a91` |
| Fuzzing | Ferry and Freight: every parser of untrusted input ([ferry/SECURITY.md](ferry/SECURITY.md), [freight/SECURITY.md](freight/SECURITY.md)), each target about 100 seconds | 2026-12-01 | `31f0488` |
| Fuzzing | Cinematheque: every target in [its SECURITY.md](cinematheque/SECURITY.md), 300K runs each (`--fuzz=300K`) | 2026-12-01 | `a245353` |
| Documentation audit | Ferry, Freight, and the monorepo's own: the whole of it, to genesis; then from `32ae7c0` | 2026-12-03 | `9358062` |
| Documentation audit | Cinematheque: the whole of it, to genesis; then from `32ae7c0` | 2026-12-03 | `9358062` |
| Code review | Ferry and Freight: the whole codebase, to genesis; then what came after `e287964`, with the builds, tools/layers.zig, and the workflows; then after `62d8453` (the moves of what the apps shared: FerryKit, FreightKit, crawl outcomes, keep, mp4, failover, the command line); then after `47da64c`, with the monorepo's tools, build, and workflows | 2026-12-07 | `3a6149e` |
| Code review | Cinematheque: the whole codebase, to genesis; then what came after `e287964`; then after `62d8453`; then after `47da64c` | 2026-12-07 | `3a6149e` |
| Code review, security audit, documentation audit | Phonotheque: the whole of it, before it joined Git; then the code review of what moved into Ferry and Freight | 2026-12-03 | none (before it joined Git) |
| Code review | Phonotheque: since `7f9e3b1` (its joining Git), as [its DEVELOPMENT.md](phonotheque/DEVELOPMENT.md#routine) records | 2026-12-07 | `3a6149e` |
| Security audit | Phonotheque: since `7f9e3b1` (its joining Git), as [its DEVELOPMENT.md](phonotheque/DEVELOPMENT.md#routine) records | 2026-12-07 | `c238a91` |
| Screenshots | Cinematheque: every player and the hero, on the mock library ([tools/screenshots.sh](cinematheque/tools/screenshots.sh)) | 2026-11-24 | legacy `bc0fcd4` |

## Findings

From the security audit of 2026-12-07 (since `9358062`; Phonotheque's since `7f9e3b1`), its High and Mediums fixed then; by severity, each to fix, or to accept as a `Limit:` where it applies.

* **Low: no protection on `main` or the release tags:** `idiomatic/Ferry` has no ruleset or branch protection, so a leaked write token could force-push `main` or move a `*-v*` tag, which the storefronts' stubs build from (`@main`) and release daily, unasked ([phonotheque-release.yml:44](.github/workflows/phonotheque-release.yml:44)). Fix: a ruleset blocking force-push and deletion on `main` and updates to `cinematheque-v*` and `phonotheque-v*` tags (a GitHub setting, the developer's); optionally an environment needing approval on each storefront's release job.
* **Low: the storefront job runs monorepo code beside its write token:** [cinematheque-storefront.yml:17](.github/workflows/cinematheque-storefront.yml:17) and [phonotheque-storefront.yml:17](.github/workflows/phonotheque-storefront.yml:17) build and run storefront-readme.zig in the job that later pushes, where a planted git hook or `$GITHUB_ENV` could reach the token. Fix: a read-only job making README and LICENSE as an artifact, and a write job that only commits it, as the release workflows split theirs.
* **Low: release jobs check out the tag by name, each on its own:** [phonotheque-release.yml:59](.github/workflows/phonotheque-release.yml:59) (and Cinematheque's alike) resolve the tag in four jobs, so a tag moved mid-run mixes commits, a branch of the tag's name may win (inferred), and no release names its commit. Fix: resolve `refs/tags/<tag>^{commit}` once in `check`, check out that SHA everywhere, and add "Built from idiomatic/Ferry@<sha>" to the notes.
* **Low: checksums without provenance:** [phonotheque-release.yml:206](.github/workflows/phonotheque-release.yml:206) and Cinematheque's publish `.sha256` beside the artifacts, which catch corruption, not replacement. Fix: `actions/attest-build-provenance`, pinned, in each build job.
* **Low: container images pinned by tag; SHA pinning not enforced:** [ferry.yml:32](.github/workflows/ferry.yml:32) and the other parts' matrices name `alpine:3.24`, `fedora:45`, and `debian:13` without digests, against Supply chain; and the repositories' Actions settings don't require pinned actions. Fix: digests on the images; "Require actions to be pinned to a full-length commit SHA" on all three repositories.
* **Low: storefront-readme's root check misses encoded `..`:** [storefront-readme.zig:199](tools/storefront-readme.zig:199) splits on a literal `..`, so `%2e%2e/` segments leave the repository once a browser normalizes them; only a README's author could, who's trusted. Fix: refuse `%` in a path's segments, or decode `%2e` first, tested; or say `PastRoot` is a correctness check.

The monorepo's own, from the code review and security audit of its builds and CI of 2026-12-03 (since `e287964`), by severity.

* **Medium: tag pushes likely get no CI run:** [ferry.yml:9](.github/workflows/ferry.yml:9), [freight.yml:8](.github/workflows/freight.yml:8), [cinematheque.yml:10](.github/workflows/cinematheque.yml:10), [phonotheque.yml:10](.github/workflows/phonotheque.yml:10), [check.yml:10](.github/workflows/check.yml:10) filter pushes by `paths` alone, and a release commit is Markdown alone (inferred from GitHub's behavior). Add `branches` and `tags`, or test in the release's build jobs.
* **Low: the layers check skips Cinematheque's command-line app:** [tools/layers.zig:36](tools/layers.zig:36) walks only the parts it lists, so `cinematheque/cli/src` passes unchecked; fail on a `src/` with no entry.
* **Low: the layers scanner reads strings for imports:** [tools/layers.zig:207](tools/layers.zig:207); tokenize instead.
* **Low: the layers tool's doc misstates its exit codes:** [tools/layers.zig:5](tools/layers.zig:5) says 0 or 1; a usage error is 2.
* **Low: macOS end-to-end failures never fail CI:** [cinematheque.yml:103](.github/workflows/cinematheque.yml:103)'s `continue-on-error` covers all of test.sh, which now skips discovery itself.

## History

The repository began afresh, its parts' earlier histories not carried over. Cinematheque's is kept privately on GitHub (`idiomatic/Cinematheque-legacy`); Ferry's and Phonotheque's aren't kept.
