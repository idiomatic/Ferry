# Development

Plans and open questions; what ships moves into [AGENTS.md](AGENTS.md), which with [ARCHITECTURE.md](ARCHITECTURE.md) specifies the design these build. What Phonotheque needs of Ferry would be in [Ferry's DEVELOPMENT.md](../ferry/DEVELOPMENT.md), under Proposed by apps; nothing now, as a book of several files is several copies' keys.

## Routine

| Task | Scope | Last done | Commit |
| --- | --- | --- | --- |
| Security audit | Phonotheque: the whole of it, before it joined Git; then since `7f9e3b1` | 2026-12-07 | `c238a91` |
| Documentation audit | Phonotheque: the whole of it, before it joined Git; then all of it again | 2026-12-08 | `d156ac8` |
| Code review | Phonotheque: the whole of it, before it joined Git; then since `7f9e3b1` | 2026-12-07 | `3a6149e` |
| Fuzzing | Phonotheque: every target in [its SECURITY.md](SECURITY.md), 300K runs each (`--fuzz=300K`); the first, 1M runs each, as `cf4c0e1` added them | 2026-12-08 | `e7c8238` |
| Screenshots | Phonotheque: the Mac's library and player windows, the iPhone's player and a book's page, the hero | 2026-12-07 | `8ad5691`, with its debug launch options added |

## Plan

In order, each step usable alone:

1. **The package and core:** the shape ([AGENTS.md](AGENTS.md#components)), `As Ferry's app`'s names, the fixture library, reading tracks to keys and describing them (MP4, ID3 in MP3 and AIFF; chapters and markers; covers), with tests; the command-line app's `crawl`, `book list`, and `book show` beside it, to check reading against the collection (read-only; spike 1).
2. **Mac app:** setup, shelves, a book's page, playing (spike 2), progress and its offer to jump, sources, and serving its folders. Built: setup (Create a Library, or Join a Library by code), shelves (Downloaded among them), a book's page, the player, Now Playing, transcripts, and Settings' People, Devices (adding one by its code), Sources (servers added, removed, crawled), Downloads, and Transcripts panes, the library served and synced while the app runs, in the Xcode project ([apple](apple/README.md)). Next: the offer to jump; a folder gone (a drive unplugged) marked unavailable, as Cinematheque's are.
3. **iPhone app:** the same app, built for iOS (background audio, the player bar stacked, the transcript in UIKit's TextKit 1), joined to a library by its code, Settings a sheet from the gear. Next: Home, Library, Lists, and Search tabs, as [AGENTS.md](AGENTS.md#apple-apps) says.
4. **Downloads:** built: a book wanted by hand (its page's Download), in the variant it plays, planned by Freight's planner and fetched by its fetcher as the app runs, played from its files, deleted when unwanted (an only copy confirmed). Next: the default (the book listening and the next in its series), Leaving Now, done with once finished, downloads held while a stream plays, iOS's background downloading (spike 5).
   * **Download Next, proposed:** the default maps onto Freight's choices (`Nexts`, `Choice`) only loosely, as a series is a field of its books' (`series`, `place`), not a key, and a list's books have no order but their names. A design: a group is a series by its normalized name (`downloads/next/s/<series>`) or a list by its ID (`downloads/next/l/<list>`); `next N` the book listening (Listening's latest in the group) and the N unfinished after it by `place` (a list's, by name), `all` every book; each in its ranked variant, planned after the wanted (the planner's `keep`), and done with once finished and held elsewhere, as Cinematheque's series' episodes are. Unbuilt: which group a book listening belongs to when it's in a series and on lists, and whether the default (Next 1 of whatever's listening) needs a record at all.
5. **Transcripts:** built, on spikes 3 and 4: made as a book plays (its segments cached), Transcribe Book on the Mac, served and filed as the book's, and shown ([AGENTS.md](AGENTS.md#transcripts)). Next: choosing the transcripts folder.
6. **Sort names:** books and authors in order by their files' sort tags where given (MP4's `soal` and `soaa` or `soar`, ID3's `TSOA` and `TSO2` or `TSOP`; a track's `sonm`, `TSOT`), stored as the book's `sort` and `sort_authors`, else by name less a leading article, as Cinematheque orders titles.
7. **Command-line app's rest:** `sync`, `serve`, people and devices, for a NAS-side host.
8. **Chapters from tracks:** built: runs of tracks joined by title, chapters found by what's said and set by hand ([AGENTS.md](AGENTS.md#playing)). Next: tried on the collection's books cut every few minutes (CD rips), the heading's words tuned to what they say.
9. **Listening:** built: the book's gauge, the chapter slider, the controls and Controls menu, the sleep timer, the Mac's player window with the transcript in it, the iPhone's mini and full players, Now Playing by the chapter ([AGENTS.md](AGENTS.md#playing)). Next: the skips as a setting; checking the prior art named before trusting it.

* **C prefix `pq_` to `phq_`,** with Cinematheque's `cq_` to `ciq_` ([its DEVELOPMENT.md](../cinematheque/DEVELOPMENT.md#next)), once a search finds neither taken: `pq_` is libpq's (PostgreSQL), `pt_` taken too.

## Spikes

Each records its steps and results in `docs/spikes/`, its conclusions moving into [AGENTS.md](AGENTS.md); on test books, the collection only read.

1. **Reading a collection** (done: [its record](docs/spikes/1-reading-a-collection.md)): the first crawl's reads of every track's tags and stream description over a NAS on Wi-Fi (45,000 files, AIFF's `ID3 ` chunk wherever it lies, MP4's 500 KB covers in `moov`): requests a file, bytes, and time with 16 workers; and whether a track's key ever differs between its variants (tags edited in one).
2. **Tracks as one timeline:** `AVQueuePlayer` over 100+ tracks streamed by HTTP (MP4, MP3, AIFF): gapless between them, seeking across tracks, and how far ahead it buffers.
3. **Word timings** (done: [its record](docs/spikes/3-word-timings.md)): `SpeechTranscriber` with time ranges over a book of 10 hours or more: per word, drift, time taken, and memory, on an Apple M2.
4. **Marking the word** (done: [its record](docs/spikes/4-marking-the-word.md)): the time read at the display's rate, found by binary search among 150,000 words, a long text scrolled and marked without stutter: TextKit 1's temporary attributes, as TextKit 2's don't redraw and its edits shift the text; the Mac's moved to TextKit 2 since (2026-12-09), the word drawn over the text by a view of its own, so it reflows at once.
5. **Downloading in the background on iOS:** Freight's fetcher runs only while the app does; whether a background `URLSession` taking its plan (URLs with tokens, `.part` paths) is needed, and how its finished files are filed as Freight's downloads.
6. **CarPlay:** the audio entitlement requested, and whether development builds get it.

## Transcribing

* **Steering:** contextual strings (`AnalysisContext`) change nothing for `SpeechTranscriber`: *Project Hail Mary*'s Chapter 14 transcribed alike, byte for byte, with and without "Stratt" and "Eridian" among them (22 "Strat", 23 "Iridian(s)" both ways). `DictationTranscriber` heeds them (with the list, 22 "Stratt" and 29 "Eridian(s)", 1 "Strat" left), but is worse otherwise: 6 sentences' ends to `SpeechTranscriber`'s 634, names lost ("Dr. Leclerc" as "Dr. Clark", "LeClerc" as "the clerk"), "guesswork" as "guest work", 90% of its words alike, and 40× real time to 74×. So `SpeechTranscriber` transcribes, its words as it hears them; with transcript edits removed ([AGENTS.md](AGENTS.md#not)), a misheard name stays misheard.
* **The book's language, not just English:** every transcriber asks for English now ([Transcribers.swift](apple/TranscriptKit/Transcribers.swift)'s `SpeechModel.english()`, used by [LiveTranscriber.swift](apple/Phonotheque/Transcripts/LiveTranscriber.swift), [BookTranscriber.swift](apple/Phonotheque/Transcripts/BookTranscriber.swift), and [ChapterSurvey.swift](apple/Phonotheque/Transcripts/ChapterSurvey.swift)), so a book in another language gets an English guess at its words. To come:
  * **Its language, read as it's described:** ID3's `TLAN` (ISO 639-2, `ger`, `fre`), MP4's `mdhd` language (ISO 639-2/T packed in 15 bits; often `und`) or an `----:com.apple.iTunes:LANGUAGE` tag, FLAC's `LANGUAGE` comment; kept as the book's `language` field, from its variant read first, as its other fields are. None of the user's collection's tags have been surveyed for it yet.
  * **Set by hand where its files don't say:** a book page's Language menu (the speech model's locales), a field every device reads, as chapters set by hand are; `und` or none meaning the device's own language, then English.
  * **The locale:** `SpeechTranscriber.supportedLocale(equivalentTo:)` for it, its model installed as English's is; a book in one the device doesn't support says so ("This Mac can't transcribe German"), its transcript button off with that reason, never transcribed as English.
  * **Chapter headings in its language:** [ChapterSurvey.swift](apple/Phonotheque/Transcripts/ChapterSurvey.swift)'s words ("Chapter", "Part", "Prologue", spoken numbers) are English's; others' to add a language at a time, the survey off (saying why) for a language without them.
  * **Unresolved:** whether a book's language may change by track (a foreword in English), and whether segments and transcripts made in a wrong language are thrown away when it's set (their cache entries and file then by language).

## Storefront

For [the storefront](storefront/README.md), `idiomatic/Phonotheque`, made with its stubs, README, and license, but nothing released:

* **The first release:** CHANGELOG.md's Unreleased renamed `## 0.1`; then the tag `phonotheque-v0.1`. (The monorepo is pushed, and the versions are one: build.zig.zon's 0.1.0, Version.xcconfig's 0.1, held together by `check`.)
* **The iPhone app's distribution:** TestFlight or the App Store, needing a team's signing, which CI hasn't; until then it's built from source.
* **The Mac app's signing:** ad hoc, so Gatekeeper refuses it downloaded until it's signed with a Developer ID and notarized, as Cinematheque plans too.
* **Social preview:** 1280×640, from a hero screenshot with the app's name over it, uploaded by hand in the repository's settings, as Cinematheque's is.
* **Issue templates and badges,** as [Cinematheque's](../cinematheque/DEVELOPMENT.md#storefront).

## Future

* **Web client:** shelves, a book's page, and its player (`<audio>`, Media Session), served by the command-line app; AIFF only where Safari plays it.
* **Transcribing on the phone,** as the Mac does as it plays, for a book with none: speed, battery, and heat on an iPhone 13 mini.
* **Shared devices:** a device switching among people, each with their own progress, as on a family iPad (planned in [Ferry's DEVELOPMENT.md](../ferry/DEVELOPMENT.md)).
* **CarPlay, Apple Watch, Apple TV.**
* **An EPUB's text** aligned to the audio, for a transcript with the book's own spelling and punctuation.

## Findings

From the code review, security audit, and documentation audit of 2026-12-03 (the whole of it, never audited before), by severity; each to fix, or to accept as a `Limit:` where it applies. Untrusted bytes here come from sources (a NAS, other members' devices' served folders: audio files, listings and paths, transcripts) and other members' synced fields.

### High

None open.

### Medium

* **Each crawl leaks its tracks' strings:** [crawl.zig:649](core/src/book/crawl.zig:649)'s `keep` copies tags and descriptions into `smp_allocator`, never freed; the app's process grows by every crawl.
* **`art` from synced fields names any path:** [capi.zig:369](core/src/capi.zig:369) passes a member's `art` (any source, any path) to the app's cover fetch. Its range is now bounded, checked for overflow, and streamed, and another device's source at this device's own network refused, by FreightKit's `ArtCache` and `Reach` (whose own limit is [Freight's](../freight/AGENTS.md#freightkit)); a cover still may be any file on any source. Take only a held copy of one of the book's tracks.
* **Transcripts filed from any source for any book:** [crawl.zig:399](core/src/book/crawl.zig:399) files any `.vtt.gz` on any source as `a/<folder>/<name>/t`, synced and downloaded (`Books.files` in [keep.zig](core/src/book/keep.zig)): a stray `Misc/notes.vtt.gz` makes a junk key everywhere. File by folder only for books that exist.
* **Folders' overlaps checked in one path, not the other:** Change… ([Sharing+Sources.swift:57](apple/Phonotheque/App/Sharing+Sources.swift:57)) doesn't refuse the transcripts folder, as Add Folder does; changing the downloads folder ([Sharing.swift:573](apple/Phonotheque/App/Sharing.swift:573)) serves the old one until relaunch, checking no overlap. One function for both.
* **Playing's spec items unbuilt:** copies raced (the core gives one URL a track, the first reachable, and the Swift app reaches no `freight_race` but by a `FreightFetcher` of its own: give `pq_playable` each track's copies raced, or a `pq_race`, as Cinematheque's `cq_race`); a failing track giving way to the next variant once no copy answers ([Player.swift:444](apple/Phonotheque/Playing/Player.swift:444): `pq_playable` gives one variant's tracks, so another's need a C function, as a place maps across variants by its share of the book); speed per book ([Player.swift:22](apple/Phonotheque/Playing/Player.swift:22)); interruptions and unplugged headphones ([Player.swift:87](apple/Phonotheque/Playing/Player.swift:87)).
* **Unbuilt behavior written as built:** an MP4's chapter track (Freight's reader reads only `chpl`; [its plan](../freight/DEVELOPMENT.md)), a variant chosen on a book's page, the Finished shelf and the rows' finished mark ([Model.swift:9](apple/Phonotheque/App/Model.swift:9)'s `Shelf`), bonuses on the page, default downloads and Leaving Now, and the iPhone's tabs. Build each, or move it to the plan.
* **More unbuilt behavior written as built** (the documentation audit of 2026-12-08): Saving's offer to jump to another device's later place ([AGENTS.md](AGENTS.md#playing); nothing reads Ferry's `progress:<device>`, the plan's step 2 calling it next); What a device keeps' Done with, a finished book's download deleted once another source holds it alike (`keep.plan` in [keep.zig:188](core/src/book/keep.zig:188) is done only with books unwanted or here already, step 4 calling it next); Progress's place mapped by its share of the book for a variant of another length (`pq_set_position` in [capi.zig:432](core/src/capi.zig:432) stores the place as given, and a book loads at it as it is, so an AIFF's place plays at that time into its AAC); and [ARCHITECTURE.md](ARCHITECTURE.md#keys-and-fields)'s book fields `added` and `shape`, which nothing writes or reads. Build each, or move it to the plan.
* **UTF-16 `COMM` descriptions dropped:** [id3.zig:173](core/src/audio/id3.zig:173) takes an empty UTF-16 description (a BOM and terminator) for one, losing v2.3 tags' descriptions.
* **No fixture library or format tests:** [ARCHITECTURE.md](ARCHITECTURE.md#fixtures)'s generator doesn't exist; `chpl`, `esds`, a Xing header's length, the `.vtt.gz` crawl, and reuse are untested (AIFF, `CHAP`, and a read failing for now or for its file are, and each format's reader fuzzed); nor most Swift (TranscriptKit's tests cover gzip, WebVTT, plain text, and naming; none `Transcript`, `GaugeLayout`, `Caches.trim`, `overlap`, `Heading`, `TranscriptText`).
* **An unreachable source marks a book surveyed for good:** [ChapterSurvey.swift:159](apple/Phonotheque/Transcripts/ChapterSurvey.swift:159) takes a read error for no heading, and the survey's mark is set; don't set it when a track went unread.
* **Two transcript views' hooks:** [TranscriptFollower.swift:88](apple/Phonotheque/Transcripts/TranscriptFollower.swift:88)'s `stop()`, as the Mac's [TranscriptView.swift:96](apple/Phonotheque/Transcripts/TranscriptView.swift:96) dismantles one, clears the text's hooks though another view may own them now (inferred).
* **A book's place back at 0:00 after the app was killed** (seen once on the Mac, 2026-12; not reproduced): investigated 2026-12-07 in a VM (a 3-track book over HTTP from a scratch server), `kill -9` mid-play, right after launching (0.7 s, 6 s), 1 s after pausing, and with play pressed as it launched, from a fast source, one taking 2.5 to 4.5 s to answer each request (stalling, so failing over), and one failing the player's first requests (its item failing, its probe answering): the place came back each time, at most 10 s early, by design. Ruled out by reading: no write of 0 (`save` writes only after a move of the person's, `moved`; `follow` skips a place it hasn't; a book loads at its stored place, -1 as 0 only with none); the core's write is committed at once (`BEGIN IMMEDIATE` … `COMMIT`), so a kill loses nothing saved. Suspected but disproved: failing over from the item's time ([Player.swift:417](apple/Phonotheque/Playing/Player.swift:417)) reading 0 before its seek lands; a stalled or failed item read its sought time each time. Untried: a one-file M4B; the developer's NAS waking; another device's place synced in as the Mac launched; a kill during a failover's own load.
* **The Mac's transcript unverified before macOS 27:** TextKit 2's behavior it relies on (a live resize's end scrolling, a line placed after a reflow, the text segment's baseline) was checked on macOS 27.2 alone, the only VMs here; the app runs from macOS 15. Check it on 15 and 26.
* **The Mac player's transcript says nothing once words show** (2026-12-10, its status bar removed, as Music's MiniPlayer has none): how far it's made ("Transcribing Chapter 3… Ready through 1:54:28.", a track's progress), a track's failure and when it's tried again, and a file unread ("Couldn't read this book's transcript: …", "This book's transcript has no words.", an empty transcript saying nothing) show nowhere on the Mac; the spinner says what's done only while the place playing has no words. `OpenTranscript`'s `saying` is now read by nothing. Decide where, if anywhere, they go.
* **A row selected by the keyboard at the list's end sits under the status bar:** with the Mac library's status bar shown, ↓ to the last book leaves it half beneath the bar (AppKit's reveal of a List's row taking no account of the bar's safe area; seen in a VM, 2026-12-10); scrolled there, it's clear. Finder's ⌥↓ shows its last row whole.
* **Steering kept though measured useless:** `LiveTranscriber` passes contextual strings and reads `<title>.words` ([Vocabulary.swift](apple/TranscriptKit/Vocabulary.swift)), unspecified, though [Transcribing](#transcribing) found they change nothing.

### Low

* **The speed menu's two steps:** the player's speed menu holds a Speed submenu rather than the speeds themselves (its `Picker` not `.inline`, as the chapters menu's is), seen in a VM while checking the player window (2026-12-04).
* **A library window not key, once:** in a VM, after View › Keep Player on Top was turned on and TextEdit came forward and back, the library window drew as not key though Phonotheque was in front, until it was clicked; not seen again (2026-12-04, unexplained).
* **The live transcriber looks while hidden:** [LiveTranscriber.swift](apple/Phonotheque/Transcripts/LiveTranscriber.swift) looks every 5 to 10 seconds (no longer every second) while the transcript's closed or paused; stop it while hidden, or wait on the player.
* **A failure outlives its track:** a failure keeps saying "Trying again" after the place moves on from the failed track; and the results' collector isn't canceled on an error ([Transcribing.swift](apple/Phonotheque/Transcripts/Transcribing.swift), inferred).

* **A transcript's path from an unchecked key:** [Transcript.swift:21](apple/Phonotheque/Transcripts/Transcript.swift:21) makes a key's author a path part, so `a/../x` reaches above the folder, for reading and BookTranscriber's write (inferred); the caches use `encoding` alike ([TranscriptCache.swift](apple/Phonotheque/Transcripts/TranscriptCache.swift)'s `folder`, [BookTranscriber.swift](apple/Phonotheque/Transcripts/BookTranscriber.swift)'s work folder). Refuse `.`, `..`, and anything outside `[a-z0-9-]`.
* **A removed transcripts source comes back only at relaunch:** [Sharing+Folders.swift:170](apple/Phonotheque/App/Sharing+Folders.swift:170) calls `keepTranscriptsSource` only as the server's first started, not as a source is removed; AGENTS.md says again if removed. Re-add it, or turn its Remove off, saying why.
* **ID3 details:** v2.4 unsynchronisation and data-length indicators, and `CHAP` subframes' synchsafe sizes, ignored ([id3.zig:73](core/src/audio/id3.zig:73)); `year` cut by bytes ([crawl.zig:568](core/src/book/crawl.zig:568)); markers neither sorted nor clamped ([views.zig:171](core/src/book/views.zig:171)); a field never emptied when a tag goes by a crawl's reading a changed file, only by Refresh Cover and Details ([crawl.zig:263](core/src/book/crawl.zig:263)); a tab in a path breaking `art`; a `place` of "nan" breaking the sort ([views.zig:97](core/src/book/views.zig:97), inferred); `TXXX:SERIES-PART`, `©nrt`, and `©grp` read but unspecified.
* **CLIs:** Transcribe ([Transcribe.swift:76](apple/Transcribe/Transcribe.swift:76)) lacks `--help` and `--version`, prints usage to stdout, and prints tags' control characters unescaped (the command-line app, on Ferry's frame now, does none of these).
* **A canceled chapter survey can stamp another's status:** [Model+Chapters.swift:59](apple/Phonotheque/App/Model+Chapters.swift:59) (inferred).
* **Stale errors:** [Library+Lists.swift:69](apple/Phonotheque/Library/Library+Lists.swift:69) builds `CoreError()` with no collection, reporting whatever failed last.
* **⌃⌘I live while the inspector's toggle is hidden:** [ContentView.swift:300](apple/Phonotheque/Views/ContentView.swift:300).
* **Work redone each update:** the gauge's layout on each position ([Listening.swift:142](apple/Phonotheque/Views/Listening.swift:142)); the book list's filtering and sorting, read several times a body ([BookList.swift:26](apple/Phonotheque/Views/BookList.swift:26)).
* **The gauge's hover label runs past the bar** for a long title ([Listening.swift:162](apple/Phonotheque/Views/Listening.swift:162)).
* **`opus` named but not read:** AGENTS.md's `opus-48` example; `Codec` has none.
* **Long bullets:** AGENTS.md's Mac (some 3,250 characters), Chapters found by what's said, and Made as it plays; split them.

* **The iPhone's Add Server skips the Mac's checks:** [SettingsView.swift](apple/Phonotheque/Views/SettingsView.swift) calls `library.addServer` directly, without `Sharing.addServer`'s web-address check or its first look at the new server.
* **Small leftovers:** `setPosition` logs with `NSLog`, not `log()` ([Library.swift](apple/Phonotheque/Library/Library.swift)); `--check` looks for two titles by name ([Check.swift](apple/Phonotheque/App/Check.swift)); the iPhone's "on this Mac" label for a folder source can't show ([SettingsView.swift](apple/Phonotheque/Views/SettingsView.swift)); `BookPage`'s task is keyed by an interpolated string.

### From checking the Mac's Settings

From checking the Mac's Settings in a macOS 27.2 VM (Settings' redesign, 2026-12-02):

* **Settings lack Cinematheque's:** a crawl interval (Phonotheque looks only when asked), sharing's toggle (it serves syncs while open; its folders' is in Sources), a source's quality and unavailable folders, books counted by source (its count is Freight's copies, files), and choosing the transcripts folder.
* **A variant's encoding shown by the Apple apps alone:** `Encoding.shown` ([Encoding.swift](apple/Phonotheque/Library/Encoding.swift)) turns a key (`aac-256`) into "AAC 256 kbps" for the book page and Downloads; it belongs in the core, beside `audio/track.zig`'s `encoding`, so the command-line app (which prints keys) and every player show it alike.

## Open

* **Other layouts:** Audiobookshelf's (`Author/Series/Vol 3 - Title`, `{Narrator}`, `desc.txt`, `reader.txt`), as other collections follow it.
* **Authors:** an artist tag naming several (`Michael Crichton and James Patterson`) is one author's folder now; whether Authors lists each.
