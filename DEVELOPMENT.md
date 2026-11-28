# Development

The monorepo's own plans; each part's are in its DEVELOPMENT.md.

## Routine

Each part's routines (reviews, audits, screenshots) are in its own DEVELOPMENT.md's table; one spanning parts is recorded in each.

## Releases

* **Thin repositories for apps' releases:** a repository of each app's name (Cinematheque's, `idiomatic/Cinematheque` on GitHub) holding its release workflow alone, building a tag of this repository, so an app's releases and their page are its own. Cinematheque's workflow waits in [cinematheque/.github/workflows/release.yml](cinematheque/.github/workflows/release.yml), unrun here, written for its old repository's layout.
* **Tags by part** (`ferry-v0.1`, `cinematheque-v0.1`): each part's build stamps the newest tag of its own (`git describe --tags --match`), not the newest of any part's, as [stamp.zig](stamp.zig) does today.

## History

The repository began afresh, its parts' earlier histories not carried over. Cinematheque's is kept privately on GitHub (`idiomatic/Cinematheque-legacy`); Ferry's and Phonotheque's aren't kept.
