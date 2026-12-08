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
| Screenshots | Cinematheque: every player, the hero, and the loop, on the mock library ([tools/screenshots.sh](cinematheque/tools/screenshots.sh)) | 2026-12-08 | `8ad5691` |

## Findings

From the security audit of 2026-12-07 (since `9358062`; Phonotheque's since `7f9e3b1`), its High and Mediums fixed then; by severity, each to fix, or to accept as a `Limit:` where it applies.

* **Low: no protection on `main` or the release tags (a GitHub setting, the developer's):** `idiomatic/Ferry` has no ruleset, so a leaked write token could force-push `main` or move a `*-v*` tag, which the storefronts' stubs build from (`@main`) and release daily, unasked ([phonotheque-release.yml:49](.github/workflows/phonotheque-release.yml:49)); the release now builds the commit the tag names when its run begins, and its notes name it, but a moved tag still releases. Fix, by the developer, two rulesets, no actor bypassing them (an agent applies neither):
  * `main`, no force-push or deletion: `gh api -X POST repos/idiomatic/Ferry/rulesets --input - <<<'{"name":"main","target":"branch","enforcement":"active","conditions":{"ref_name":{"include":["refs/heads/main"],"exclude":[]}},"rules":[{"type":"non_fast_forward"},{"type":"deletion"}]}'`
  * Release tags, created but never moved or deleted: `gh api -X POST repos/idiomatic/Ferry/rulesets --input - <<<'{"name":"release tags","target":"tag","enforcement":"active","conditions":{"ref_name":{"include":["refs/tags/cinematheque-v*","refs/tags/phonotheque-v*"],"exclude":[]}},"rules":[{"type":"update"},{"type":"deletion"}]}'`
  * Optionally, an environment needing approval on each storefront's release job.
* **Low: SHA pinning not enforced (a GitHub setting, the developer's):** every workflow pins its actions by commit, but nothing refuses one that doesn't. Fix, by the developer, "Require actions to be pinned to a full-length commit SHA" on each repository (`gh api -X PUT repos/idiomatic/REPO/actions/permissions -F enabled=true -f allowed_actions=all -F sha_pinning_required=true`, for `Ferry`, `Cinematheque`, and `Phonotheque`; each now `enabled`, `all`, `false`). Unknown whether it also refuses the storefronts' stubs calling `idiomatic/Ferry/…@main` (a reusable workflow, not an action): after setting it on a storefront, run its workflows by hand, and pin the stubs to a commit or leave the setting off there if they're refused.

The monorepo's own, from the code review and security audit of its builds and CI of 2026-12-03 (since `e287964`), by severity.

* **Medium: tag pushes likely get no CI run:** [ferry.yml:9](.github/workflows/ferry.yml:9), [freight.yml:8](.github/workflows/freight.yml:8), [cinematheque.yml:10](.github/workflows/cinematheque.yml:10), [phonotheque.yml:10](.github/workflows/phonotheque.yml:10), [check.yml:10](.github/workflows/check.yml:10) filter pushes by `paths` alone, and a release commit is Markdown alone (inferred from GitHub's behavior). Add `branches` and `tags`, or test in the release's build jobs.
* **Low: the layers check skips Cinematheque's command-line app:** [tools/layers.zig:36](tools/layers.zig:36) walks only the parts it lists, so `cinematheque/cli/src` passes unchecked; fail on a `src/` with no entry.
* **Low: the layers scanner reads strings for imports:** [tools/layers.zig:207](tools/layers.zig:207); tokenize instead.
* **Low: the layers tool's doc misstates its exit codes:** [tools/layers.zig:5](tools/layers.zig:5) says 0 or 1; a usage error is 2.
* **Low: macOS end-to-end failures never fail CI:** [cinematheque.yml:103](.github/workflows/cinematheque.yml:103)'s `continue-on-error` covers all of test.sh, which now skips discovery itself.

## History

The repository began afresh, its parts' earlier histories not carried over. Cinematheque's is kept privately on GitHub (`idiomatic/Cinematheque-legacy`); Ferry's and Phonotheque's aren't kept.
