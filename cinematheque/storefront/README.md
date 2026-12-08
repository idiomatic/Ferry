# Cinematheque's storefront

Cinematheque is developed here, in the monorepo, but people find, download, and report on it at its own repository, [idiomatic/Cinematheque](https://github.com/idiomatic/Cinematheque): its storefront. The storefront holds no code; everything it shows is made from this directory and [Cinematheque's README](../README.md), so nothing is written twice.

## What the storefront holds

| File | Made by |
|---|---|
| `README.md` | the monorepo's [storefront-readme.zig](../../tools/storefront-readme.zig), shared with [Phonotheque's](../../phonotheque/storefront/README.md) (`zig run tools/storefront-readme.zig -- cinematheque cinematheque/README.md OUT idiomatic/Ferry main`), from [../README.md](../README.md): every relative link (inline or a reference definition, but in code) made absolute, into this repository (images by their raw URLs, so GitHub shows them; one climbing past its root failing), and a line under the title saying where it's developed |
| `LICENSE` | copied from the monorepo's [LICENSE](../../LICENSE) |
| `.github/workflows/release.yml` | [workflows/release.yml](workflows/release.yml), copied by hand |
| `.github/workflows/storefront.yml` | [workflows/storefront.yml](workflows/storefront.yml), copied by hand |
| Releases | the release workflow, from this repository's tags |

The two workflows are stubs: each calls a reusable workflow of this repository's ([cinematheque-release.yml](../../.github/workflows/cinematheque-release.yml), [cinematheque-storefront.yml](../../.github/workflows/cinematheque-storefront.yml)), so what they do is changed, reviewed, and tested here. They're copied by hand because a workflow's own token can't change workflow files; they change rarely.

## CI

* **Builds and tests** run here, in the monorepo's [cinematheque.yml](../../.github/workflows/cinematheque.yml), as Cinematheque, Freight, or Ferry changes; the storefront runs none of its own, having no code.
* **The README and license** are made by a read-only job and committed by another that runs none of this repository's code (holding the only write token), brought up to date daily, or at once by hand (`gh workflow run storefront -R idiomatic/Cinematheque`), committed only if changed.
* **Releases:** a tag here, `cinematheque-v0.2` on a commit whose [build.zig.zon](../build.zig.zon) says 0.2.0 (a zero patch dropped), whose [Version.xcconfig](../apple/Version.xcconfig) says 0.2, and whose [CHANGELOG.md](../CHANGELOG.md) has a `## 0.2` section, is released there as `v0.2` within a day, or at once by hand (`gh workflow run release -R idiomatic/Cinematheque -f version=0.2`): the command-line app for macOS and Linux, and the Mac app, each with its checksum and provenance, the changelog's section its notes. The checks and notes are the monorepo's [release-check.sh](../../tools/release-check.sh), which refuses a version but digits and dots. The release, and the token making it, are the storefront's; the code is checked out from this public repository, needing no secret.
* **Provenance:** each release's files are attested by [actions/attest-build-provenance](https://github.com/actions/attest-build-provenance) as the release workflow builds them, the attestations kept in the storefront, and the notes end "Built from idiomatic/Ferry@<sha>", the tag's commit, which every job built. A download is checked with `gh attestation verify cinematheque-0.2-linux-x86_64.tar.gz --repo idiomatic/Cinematheque --signer-workflow idiomatic/Ferry/.github/workflows/cinematheque-release.yml` (the storefront ran it, this repository's workflow signed it); the `.sha256` beside it catches corruption alone. The stub's `permissions:` grants `id-token: write` and `attestations: write`, as a called workflow's jobs get no more than its caller's.
* **Pull, not push:** the storefront fetches from here, so the monorepo holds no token for it. Its cost: up to a day's delay unless run by hand, and GitHub stops a repository's schedules after 60 days without a commit, which a release or a README change resets; a run by hand restarts them.

## Marketing

* **About:** the description ("A video library for your household…"), its homepage (Cinematheque's directory here), and topics (`video-library`, `self-hosted`, `local-first`, `nas`, `apple-tv`, `macos`, `ios`, `swiftui`, `zig`), set once with `gh repo edit`.
* **Social preview:** 1280×640, from the hero screenshot ([tools/screenshots.sh](../tools/screenshots.sh)'s, with the app's name over it), uploaded by hand in the repository's settings, as GitHub's API takes none.
* **Screenshots and the loop** are this repository's ([docs/screenshots](../docs/screenshots)), shown in the storefront by URL, so retaking them changes the storefront with no copy to update.
* **Releases' notes** are the changelog's sections, written for people using it.
* **Issues** are taken at the storefront, where people are; a fix lands here, its issue closed by hand with a link to the commit.

What's to come for it is in [DEVELOPMENT.md](../DEVELOPMENT.md#storefront).
