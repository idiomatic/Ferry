# Development

The monorepo's own plans; each part's are in its own DEVELOPMENT.md.

## Routine

When each routine task was last done, for which part, and the commit it looked at (or made), so the next covers only what came after; its findings go in its part's DEVELOPMENT.md until they're fixed or accepted as limits. A legacy commit is in a part's history before the monorepo (Cinematheque's kept privately on GitHub, `idiomatic/Cinematheque-legacy`; Ferry's, Freight's then, not kept): the next after one covers from the monorepo's first commit, `32ae7c0`, which also holds what came after it.

| Task | Scope | Last done | Commit |
| --- | --- | --- | --- |
| Security audit | Ferry and Freight: the whole codebase, to genesis; then protocol 7, sessions' limits on strangers, and Freight's sources at this device's own network | 2026-11-28 | `e287964` |
| Security audit | Cinematheque: the whole codebase, to genesis | 2026-11-28 | legacy `084f9f2` |
| Fuzzing | Ferry and Freight: every parser of untrusted input ([ferry/SECURITY.md](ferry/SECURITY.md), [freight/SECURITY.md](freight/SECURITY.md)), each target about 100 seconds | 2026-12-01 | `31f0488` |
| Fuzzing | Cinematheque: every target in [its SECURITY.md](cinematheque/SECURITY.md), 300K runs each (`--fuzz=300K`) | 2026-12-01 | `a245353` |
| Documentation audit | Ferry and Freight: the whole of it, to genesis | 2026-11-28 | legacy `e4be282` |
| Documentation audit | Cinematheque: the whole of it, to genesis | 2026-11-28 | legacy `084f9f2` |
| Code review | Ferry and Freight: the whole codebase, to genesis; then the monorepo's reshaping and Freight's decoupling, the builds, and the workflows | 2026-11-28 | `e287964` |
| Code review | Cinematheque: the whole codebase, to genesis; then Freight's handle in Swift, the iPad, the builds, the storefront, and the workflows | 2026-11-28 | `e287964` |
| Screenshots | Cinematheque: every player and the hero, on the mock library ([tools/screenshots.sh](cinematheque/tools/screenshots.sh)) | 2026-11-24 | legacy `bc0fcd4` |

## Releases

* **Storefronts for every app:** Phonotheque's, as Cinematheque's is ([cinematheque/storefront](cinematheque/storefront/README.md)), the reusable workflows generalized by the app's directory once there are two.

## History

The repository began afresh, its parts' earlier histories not carried over. Cinematheque's is kept privately on GitHub (`idiomatic/Cinematheque-legacy`); Ferry's and Phonotheque's aren't kept.
