# Phonotheque

Phonotheque plays audiobooks kept on a NAS or on devices at home, on an iPhone, a Mac, or a browser. Before leaving home for minutes or days, a phone already holds the book in progress and the next; wherever a person listens, their other devices pick up where they stopped. On Apple devices it shows the book's words as it reads them, the word being spoken marked.

It's an app on [Ferry](../ferry/README.md), the core it shares with Cinematheque, which keeps videos the same way; a device paired for one serves its libraries to both ([Ferry's CONTRACT.md](../ferry/CONTRACT.md#libraries-and-collections)). Nothing is built yet.

* [AGENTS.md](AGENTS.md) specifies what's built; [DEVELOPMENT.md](DEVELOPMENT.md) holds the plans and spikes; [Ferry's CONTRACT.md](../ferry/CONTRACT.md) sets the terms with Ferry.
* [docs/specifications](docs/specifications/README.md) indexes the outside specifications Phonotheque relies on.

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
