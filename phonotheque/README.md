# Phonotheque

Phonotheque plays audiobooks kept on a NAS or on devices at home, on a Mac or an iPhone (a browser later). Before leaving home for minutes or days, a phone already holds the book in progress and the next; wherever a person listens, their other devices pick up where they stopped. It shows the book's words as it reads them, the word being spoken marked, from transcripts a Mac makes.

It knows a book by what its files say (Music's tags: album artist, album, disc and track, composer for the narrator), not where they are, as a collection's layout is its keeper's own: one keeps a folder per format (`AAC iTunes Plus/`, `AIFF/`), each `Author/Title/04 Chapter 1.m4b`, a file a chapter. So the same book's copies meet wherever they lie, its variants told apart by encoding, which differ vastly in size (a collection's AIFF 3 TB, its AAC 570 GB); a phone fetches the small one. One place holds across them all, as it's a time into the whole book. Paths only fill in what tags lack.

It's an app on [Ferry](../ferry/README.md) and [Freight](../freight/README.md), as [Cinematheque](../cinematheque/README.md) is, keeping videos the same way; a device paired for one serves its libraries to both. A prototype is built (the core, the command-line app, and the app for the Mac and iPhone): [AGENTS.md](AGENTS.md) specifies what it will be, [ARCHITECTURE.md](ARCHITECTURE.md) its keys and build, [DEVELOPMENT.md](DEVELOPMENT.md) holds the plans and spikes, and [docs/specifications](docs/specifications/README.md) indexes the outside specifications it relies on.

## Why not Apple Books

Books is polished, and has CarPlay, Apple Watch, and Siri for free; but it fails three of what Phonotheque must do:

* **Getting books onto a phone:** iOS Books takes an M4B only by Finder's sync from a Mac, with no way to start one, so a phone can't fetch a book from the NAS on its way out the door.
* **Sharing a place:** iCloud doesn't reliably carry the place in an audiobook one added oneself, and reading or writing it would mean Books' private databases, which an OS update may change.
* **Transcripts:** none.

An earlier design (this project, as Ferry) ferried books in and out of Mac Books for Finder to sync; it needed a Mac in every transfer, Accessibility to drive Books, and still couldn't share a place.

## How it was made

Phonotheque was written with [Claude](https://claude.com).

## License

Phonotheque is licensed under the BSD 3-Clause License; see [LICENSE](../LICENSE).
