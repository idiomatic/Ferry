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
| Code review | Ferry and Freight: the whole codebase, to genesis; then what came after `e287964`, with the builds, tools/layers.zig, and the workflows; then after `62d8453` (the moves of what the apps shared: FerryKit, FreightKit, crawl outcomes, keep, mp4, failover, the command line) | 2026-12-03 | `47da64c` |
| Code review | Cinematheque: the whole codebase, to genesis; then what came after `e287964`; then after `62d8453` | 2026-12-03 | `47da64c` |
| Code review, security audit, documentation audit | Phonotheque: the whole of it, kept outside Git, so its findings in its own DEVELOPMENT.md | 2026-12-03 | none |
| Screenshots | Cinematheque: every player and the hero, on the mock library ([tools/screenshots.sh](cinematheque/tools/screenshots.sh)) | 2026-11-24 | legacy `bc0fcd4` |

## Findings

The monorepo's own, from the code review and security audit of its builds and CI of 2026-12-03 (since `e287964`), by severity.

* **High: the root `zig build check` fails on a checkout holding Phonotheque:** [build.zig:52](build.zig:52) takes every directory with a build.zig for a part, and Phonotheque's has no `check` step, so the run fails (as run here); CI passes only as it's ignored by Git. Give Phonotheque a `check`, or skip parts Git doesn't track.
* **Medium: the release version reaches shell scripts unchecked:** [cinematheque-release.yml:63](.github/workflows/cinematheque-release.yml:63) (and 109, 137, 144, 176, 204) pastes `steps.version.outputs.version` and `.tag`, from a dispatch input or a tag name, into `run:` scripts, in the release job with `contents: write`. Refuse anything but `^[0-9]+\.[0-9]+(\.[0-9]+)?$`, and pass outputs through `env:`.
* **Medium: tag pushes likely get no CI run:** [ferry.yml:9](.github/workflows/ferry.yml:9), [freight.yml:8](.github/workflows/freight.yml:8), [cinematheque.yml:10](.github/workflows/cinematheque.yml:10), [check.yml:10](.github/workflows/check.yml:10) filter pushes by `paths` alone, and a release commit is Markdown alone (inferred from GitHub's behavior). Add `branches` and `tags`, or test in the release's build jobs.
* **Low: the storefront job's write token is readable by what it runs:** [cinematheque-storefront.yml:25](.github/workflows/cinematheque-storefront.yml:25) checks out with `persist-credentials` before running the monorepo's code; set it false.
* **Low: the layers check skips Cinematheque's command-line app:** [tools/layers.zig:36](tools/layers.zig:36) walks only the parts it lists, so `cinematheque/cli/src` passes unchecked; fail on a `src/` with no entry.
* **Low: the layers scanner reads strings for imports:** [tools/layers.zig:207](tools/layers.zig:207); tokenize instead.
* **Low: the layers tool's doc misstates its exit codes:** [tools/layers.zig:5](tools/layers.zig:5) says 0 or 1; a usage error is 2.
* **Low: the root build's header comment is stale:** [build.zig:7](build.zig:7) misses the layers tool's tests.
* **Low: macOS end-to-end failures never fail CI:** [cinematheque.yml:103](.github/workflows/cinematheque.yml:103)'s `continue-on-error` covers all of test.sh, which now skips discovery itself.
* **Docs: Phonotheque named as a part though it's outside Git:** [AGENTS.md](AGENTS.md), [README.md](README.md), and Cinematheque's AGENTS.md and DEVELOPMENT.md link it, broken in a clone. Decide whether it stays a named part, kept outside Git for now.
* **Docs: the newest commit's subject says the opposite of its fixup:** `283f551` says search keeps the keys as the inspector toggles; `9358062` reverses it. Reword it as they're folded.

## Releases

* **Storefronts for every app:** Phonotheque's, as Cinematheque's is ([cinematheque/storefront](cinematheque/storefront/README.md)), the reusable workflows generalized by the app's directory once there are two.

## History

The repository began afresh, its parts' earlier histories not carried over. Cinematheque's is kept privately on GitHub (`idiomatic/Cinematheque-legacy`); Ferry's and Phonotheque's aren't kept.
