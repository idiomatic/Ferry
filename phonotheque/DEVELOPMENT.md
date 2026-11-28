# Development

Plans and open questions; what ships moves into [AGENTS.md](AGENTS.md). Phonotheque is in [Ferry](../ferry/CONTRACT.md)'s suite `com.rbrian.media` with Cinematheque (its Keychain access group, identity directory, and app group `group.com.rbrian.media`, chosen for good, as a suite's strings never change once released), pinning Ferry's commits by hash until its first release. What it needs of Ferry is under [Proposed by apps](../ferry/DEVELOPMENT.md#proposed-by-apps).

## Routine

| Task | Done | Commit | Notes |
| --- | --- | --- | --- |
| Security audit | | | |
| Code review | | | |
| Screenshots | | | |

## Spikes

Each records its steps and results in `spikes/`, its conclusions moving into [AGENTS.md](AGENTS.md); on test books, never the collection.

1. **Word timings:** `SpeechTranscriber` with time ranges over a whole M4B of 10 hours or more: are times per word, do they drift, and how long, and how much memory, on an Apple M2?
2. **On the phone:** transcribing ahead of where it's playing on an iPhone 13 mini: speed against real time, battery, heat, and whether it goes on in the background.
3. **Marking the word:** the time read at the display's rate, found by binary search among 100,000 words, and a long text scrolled and marked in SwiftUI (TextKit 2) without stutter.
4. **Folders of files:** order by ID3 track numbers, else names; gapless from file to file (`AVQueuePlayer`); one place across files.
5. **The web client on iOS Safari:** lock-screen controls (Media Session) and playing on with the screen off, from a plain-HTTP server on the LAN.
6. **CarPlay:** the audio entitlement requested, and whether development builds get it.

## Plan

* **The audiobook content type** (here, given to Ferry), with its readers (MP4; ID3 in a package of its own, should music share it), its prefixes clear of Cinematheque's `t/` and `u/`: keys `a/<author>/<title>/<year or ->` (`/f/<n>` a book's files), and a prefix of its own for unparsed files, to name; parsed from `Author/Title (Year).m4b` and `Author/Title (Year)/01.mp3`, and a series' place (`Series 3 - Title`); described by MP4 tags and ID3: title, author, narrator, series, duration, cover, chapters.
* **Playing:** background audio, lock-screen and remote controls, chapters, speed with pitch kept, skips back and ahead, a sleep timer (to a chapter's end, too), AirPlay.
* **Progress:** saved every 10 seconds, on pause, and on leaving; resumed a few seconds early; across a folder's files, a book's current file and the time in it. When another device's last is later than this one's, offer "Jump to 4:12:30 from iPhone."
* **Downloads:** per book, kept until deleted, or by default the book in progress and the next in its series, fetched in the background whenever home; Leaving Now fetches what's wanted at once; a floor of free space kept.
* **Transcripts:** a Mac transcribes each book once into a folder it shares (a NAS is static and takes no writes), `Book.vtt` beside `Book.m4b`, a word to an inline timestamp; a phone transcribes ahead of its place only for a book without one. Shown as the book's text, scrolled with the word being spoken marked; tapping a word plays from it.
* **Shelves:** In Progress, Authors, Series, Downloaded, Lists; each book's page with its chapters and transcript.
* **The web client:** shelves, a book's page, and its player, on [Ferry's web server](../ferry/DEVELOPMENT.md#the-web).

## Future

* **Shared devices:** a device switching among people, each with their own progress, as on a family iPad (planned in [Ferry's DEVELOPMENT.md](../ferry/DEVELOPMENT.md#future)).
* **iPad, CarPlay, Apple Watch.**
* **An EPUB's text** aligned to the audio, for a transcript with the book's own spelling and punctuation.

## Open

* Parsing's conventions: which naming schemes for authors, series, and narrators (Audiobookshelf's, as many collections follow it).
