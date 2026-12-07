# Development

Plans and open questions; what ships moves into [AGENTS.md](AGENTS.md), which with [ARCHITECTURE.md](ARCHITECTURE.md) specifies the design these build. What Phonotheque needs of Ferry would be in [Ferry's DEVELOPMENT.md](../ferry/DEVELOPMENT.md), under Proposed by apps; nothing now, as a book of several files is several copies' keys.

## Routine

| Task | Scope | Last done | Commit |
| --- | --- | --- | --- |
| Security audit | Phonotheque | 2026-12-03 | none (before it joined Git): the whole of it |
| Documentation audit | Phonotheque | 2026-12-03 | none (before it joined Git): the whole of it |
| Code review | Phonotheque: the whole of it, before it joined Git; then since `7f9e3b1` | 2026-12-07 | `3a6149e` |
| Screenshots | Phonotheque | Never | |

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
4. **Marking the word** (done: [its record](docs/spikes/4-marking-the-word.md)): the time read at the display's rate, found by binary search among 150,000 words, a long text scrolled and marked without stutter: TextKit 1's temporary attributes, as TextKit 2's don't redraw and its edits shift the text.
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
* **Screenshots** of the Mac and iPhone apps on a mock library of generated audiobooks, in `docs/screenshots`, shown in the README by URL, as Cinematheque's are.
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

* **No SECURITY.md, trust section, or fuzz target:** nothing says who's trusted, and no parser of untrusted input has a row or a fuzz target: the core's `iTunSMPB` (MP4's atoms are Freight's, fuzzed there), ID3v2.2 to v2.4 frames (`CHAP`, `TXXX`, `COMM`, `APIC`), OverDrive markers, MP3 frame headers and Xing, AIFF chunks and their 80-bit float, listings' paths (`keys.hints`, `transcriptOf`), and synced fields (views' durations, markers, `chapters`, `bytes`; `art`; progress); the app's gzip (bounded: a transcript file 16 MiB, unzipped 64 MiB, [Transcript.swift](apple/Phonotheque/Transcripts/Transcript.swift)), WebVTT, and words lists. Write SECURITY.md with a row each, and a fuzz test each through Freight's `window.Memory`.
* **Crafted audio crashes the crawl:** OverDrive's `<Time>inf</Time>` ([id3.zig:249](core/src/audio/id3.zig:249), `@intFromFloat` at :257); an AIFF rate near zero ([aiff.zig:29](core/src/audio/aiff.zig:29)); an MP3 frame sync in a file's last bytes ([mp3.zig:24](core/src/audio/mp3.zig:24), `w.size - xing_at` underflowing); an ID3v2.3 extended header of `FFFFFFFC` or more ([id3.zig:58](core/src/audio/id3.zig:58), added in u32). Each traps in Debug and ReleaseSafe: one file on a source crashes every device that crawls it. Bound each, refusing as `Malformed`.
* **A member's synced fields crash every device:** [views.zig:174](core/src/book/views.zig:174) and :177 add durations and markers unchecked, and [capi.zig:268](core/src/capi.zig:268) (and 269, 311, 315, 317, 329) `@intCast` them to `int64_t`, so a `duration` of `18446744073709551615` on two tracks aborts `pq_list_books` everywhere; progress in `placeOf` ([capi.zig:285](core/src/capi.zig:285)) alike. Parse bounded values, add saturating, and cast with a fallback.
* **A crafted transcript crashes the app:** [Gzip.swift:27](apple/TranscriptKit/Gzip.swift:27) skips a header's extra field unchecked, then reads past the end; [WebVTT.swift:73](apple/TranscriptKit/WebVTT.swift:73)'s `(h * 60 + m) * 60 …` overflows on a huge hour (and `.48` reads as 48 ms). A `.vtt.gz` on any source crashes the app each time it opens. Check every read and field.
* **No limit on a transcript's size:** [Transcript.swift:37](apple/Phonotheque/Transcripts/Transcript.swift:37) reads a whole response, and [Gzip.swift:35](apple/TranscriptKit/Gzip.swift:35) inflates it whole (some 1,000:1), so a small file can exhaust memory, the iPhone's first. Cap the download (64 MiB) and inflate in a stream to a cap (256 MiB; a 60-hour book's WebVTT is some 13 MB).

### Medium

* **Refresh can erase a cover another source gave** (code review, 2026-12-07): [crawl.zig:507](core/src/book/crawl.zig:507)'s `emptyUnwritten` blanks `art` for a source that wrote none, and [coverSidecars](core/src/book/crawl.zig:437) ignores what was recorded for a refreshed book, so a refresh with the covering source away (a NAS asleep) drops the cover, its unchanged tracks never read again. Fix: blank `art` only where this source wrote it; test two sources, one away.
* **A library failing to open leaves no window** (code review, 2026-12-07): with a book loaded last time, [PhonothequeApp.swift:92](apple/Phonotheque/App/PhonothequeApp.swift:92) keeps the library window closed, and only [Model.swift:384](apple/Phonotheque/App/Model.swift:384)'s `open` shows one, which a throwing `Library(dataDir:)` never reaches; its error is the library window's to show. Fix: open the library window in the `catch`, or choose the window in one place for both outcomes.
* **The spec's transcribing status on a page contradicts itself** (code review, 2026-12-07): [AGENTS.md](AGENTS.md#transcripts)'s Made on a Mac promises "Waiting to transcribe, 2 in line" and a failure on its page until asked again, and also that the page and row say nothing of it, as built; a failure now shows 6 seconds in the status bar alone. Fix: drop the page's wording, and keep a failure shown until asked again, or a `Limit:`.
* **A read failing for now is filed unreadable:** [crawl.zig:167](core/src/book/crawl.zig:167) files every failed read as `x/<path>`, timeouts and `DeviceAway` too, though AGENTS.md keeps the key it had or leaves it unfiled; a flaky crawl takes tracks out of their books. Tell unreadable (`Malformed`, `Truncated`) from unread.
* **Each crawl leaks its tracks' strings:** [crawl.zig:346](core/src/book/crawl.zig:346)'s `keep` copies tags and descriptions into `smp_allocator`, never freed; the app's process grows by every crawl.
* **`art` from synced fields names any path:** [capi.zig:362](core/src/capi.zig:362) passes a member's `art` (any source, any path) to the app's cover fetch. Its range is now bounded, checked for overflow, and streamed, and another device's source at this device's own network refused, by FreightKit's `ArtCache` and `Reach` (whose own limit is [Freight's](../freight/AGENTS.md#freightkit)); a cover still may be any file on any source. Take only a held copy of one of the book's tracks.
* **Transcripts filed from any source for any book:** [crawl.zig:233](core/src/book/crawl.zig:233) files any `.vtt.gz` on any source as `a/<folder>/<name>/t`, synced and downloaded (`Books.files` in [keep.zig](core/src/book/keep.zig)): a stray `Misc/notes.vtt.gz` makes a junk key everywhere. File by folder only for books that exist.
* **Folders' overlaps checked in one path, not the other:** Change… ([Sharing+Sources.swift:62](apple/Phonotheque/App/Sharing+Sources.swift:62)) doesn't refuse the transcripts folder, as Add Folder does; changing the downloads folder ([Sharing.swift:448](apple/Phonotheque/App/Sharing.swift:448)) serves the old one until relaunch, checking no overlap. One function for both.
* **Playing's spec items unbuilt:** copies raced (the core gives one URL a track, the first reachable, and the Swift app reaches no `freight_race` but by a `FreightFetcher` of its own: give `pq_playable` each track's copies raced, or a `pq_race`, as Cinematheque's `cq_race`); a failing track giving way to the next variant once no copy answers ([Player.swift:394](apple/Phonotheque/Playing/Player.swift:394): `pq_playable` gives one variant's tracks, so another's need a C function, as a place maps across variants by its share of the book); speed per book ([Player.swift:16](apple/Phonotheque/Playing/Player.swift:16)); interruptions and unplugged headphones ([Player.swift:44](apple/Phonotheque/Playing/Player.swift:44)).
* **Unbuilt behavior written as built:** an MP4's chapter track (Freight's reader reads only `chpl`; [its plan](../freight/DEVELOPMENT.md)), a variant chosen on a book's page, the Finished shelf and the rows' finished mark ([BookList.swift:25](apple/Phonotheque/Views/BookList.swift:25)), bonuses on the page, default downloads and Leaving Now, and the iPhone's tabs. Build each, or move it to the plan.
* **UTF-16 `COMM` descriptions dropped:** [id3.zig:164](core/src/audio/id3.zig:164) takes an empty UTF-16 description (a BOM and terminator) for one, losing v2.3 tags' descriptions.
* **No fixture library or format tests:** [ARCHITECTURE.md](ARCHITECTURE.md#fixtures)'s generator doesn't exist; AIFF, Xing, `CHAP`, `chpl`, `esds`, the `.vtt.gz` crawl, and reuse or reread are untested; nor any Swift (no test target: Gzip, WebVTT, `Transcript`, `GaugeLayout`, `Caches.trim`, `overlap`, `Heading`, `TranscriptText`).
* **An unreachable source marks a book surveyed for good:** [ChapterSurvey.swift:160](apple/Phonotheque/Transcripts/ChapterSurvey.swift:160) takes a read error for no heading, and the survey's mark is set; don't set it when a track went unread.
* **Two transcript views' hooks:** [TranscriptView.swift:165](apple/Phonotheque/Transcripts/TranscriptView.swift:165)'s `stop()` clears the text's hooks though another view may own them now (inferred).
* **A book's place back at 0:00 after the app was killed** (seen once on the Mac, 2026-12; not reproduced): investigated 2026-12-07 in a VM (a 3-track book over HTTP from a scratch server), `kill -9` mid-play, right after launching (0.7 s, 6 s), 1 s after pausing, and with play pressed as it launched, from a fast source, one taking 2.5 to 4.5 s to answer each request (stalling, so failing over), and one failing the player's first requests (its item failing, its probe answering): the place came back each time, at most 10 s early, by design. Ruled out by reading: no write of 0 (`save` writes only after a move of the person's, `moved`; `follow` skips a place it hasn't; a book loads at its stored place, -1 as 0 only with none); the core's write is committed at once (`BEGIN IMMEDIATE` … `COMMIT`), so a kill loses nothing saved. Suspected but disproved: failing over from the item's time ([Player.swift:417](apple/Phonotheque/Playing/Player.swift:417)) reading 0 before its seek lands; a stalled or failed item read its sought time each time. Untried: a one-file M4B; the developer's NAS waking; another device's place synced in as the Mac launched; a kill during a failover's own load.
* **Steering kept though measured useless:** `LiveTranscriber` passes contextual strings and reads `<title>.words` ([Vocabulary.swift](apple/TranscriptKit/Vocabulary.swift)), unspecified, though [Transcribing](#transcribing) found they change nothing.

### Low

* **Each minute's sync reconciles and rereads every book** (code review, 2026-12-07; inferred): [Sharing.swift:229](apple/Phonotheque/App/Sharing.swift:229)'s sync calls `reconcile()`, which starts its task before the `reconciling` guard, polls each second, and ends with `reread()`, so an idle app reads its 2,000 books a minute, against Idle. Fix: start after the guard; reread only when something was fetched, deleted, or changed.
* **Refresh waits for a crawl by polling** (code review, 2026-12-07): [Sharing.swift:358](apple/Phonotheque/App/Sharing.swift:358) sleeps 250 ms at a time while `crawling`, as `:270` does. Fix: queue behind the crawl.
* **Unmarking a finished book forgets its place unasked** (code review, 2026-12-07): [Model.swift:241](apple/Phonotheque/App/Model.swift:241) from [BookPage.swift:39](apple/Phonotheque/Views/BookPage.swift:39)'s circle empties a place a book marked finished by hand halfway kept, irreversibly. Fix: confirm when a place short of the end would go, or keep it.
* **The header lags the code** (code review, 2026-12-07): [phonotheque.h:170](core/include/phonotheque.h:170)'s `pq_set_position` doesn't say a place in the first 10 seconds empties it; [phonotheque.h:215](core/include/phonotheque.h:215) says 255 bytes where `CrawlSteps.source` holds 256 ([capi.zig:78](core/src/capi.zig:78)). Fix: both comments, or the buffer.
* **The layers' map has `book/progress`; Checks doesn't** (code review, 2026-12-07): [tools/layers.zig:96](../tools/layers.zig:96) puts it beside `book/keys`, which [AGENTS.md](AGENTS.md#implementation)'s Checks line omits. Fix: name it there.
* **Untested** (code review, 2026-12-07): Save Transcript's naming (`savedName` in [TranscriptExport.swift](apple/Phonotheque/Transcripts/TranscriptExport.swift): `foo`, `foo.vtt`, `foo.GZ`), `CrawlSteps.in` cutting past 256 bytes at a character's edge, and another source's cover kept. Fix: tests, the naming moved into TranscriptKit to be testable.
* **The speed menu's two steps:** the player's speed menu holds a Speed submenu rather than the speeds themselves (its `Picker` not `.inline`, as the chapters menu's is), seen in a VM while checking the player window (2026-12-04).
* **A library window not key, once:** in a VM, after View › Keep Player on Top was turned on and TextEdit came forward and back, the library window drew as not key though Phonotheque was in front, until it was clicked; not seen again (2026-12-04, unexplained).
* **The live transcriber looks while hidden:** [LiveTranscriber.swift](apple/Phonotheque/Transcripts/LiveTranscriber.swift) looks every 5 to 10 seconds (no longer every second) while the transcript's closed or paused; stop it while hidden, or wait on the player.
* **A failure outlives its track:** a failure keeps saying "Trying again" after the place moves on from the failed track; and the results' collector isn't canceled on an error ([Transcribing.swift](apple/Phonotheque/Transcripts/Transcribing.swift), inferred).

* **A transcript's path from an unchecked key:** [Transcript.swift:20](apple/Phonotheque/Transcripts/Transcript.swift:20) makes a key's author a path part, so `a/../x` reaches above the folder, for reading and BookTranscriber's write (inferred); the caches use `encoding` alike ([TranscriptCache.swift:30](apple/Phonotheque/Transcripts/TranscriptCache.swift:30), [BookTranscriber.swift:98](apple/Phonotheque/Transcripts/BookTranscriber.swift:98)). Refuse `.`, `..`, and anything outside `[a-z0-9-]`.
* **A removed transcripts source comes back only at relaunch:** [Sharing+Folders.swift:141](apple/Phonotheque/App/Sharing+Folders.swift:141); AGENTS.md says again if removed. Re-add it, or turn its Remove off, saying why.
* **ID3 details:** v2.4 unsynchronisation and data-length indicators, and `CHAP` subframes' synchsafe sizes, ignored ([id3.zig:63](core/src/audio/id3.zig:63)); `year` cut by bytes ([crawl.zig:282](core/src/book/crawl.zig:282)); markers neither sorted nor clamped ([views.zig:169](core/src/book/views.zig:169)); a field never emptied when a tag goes ([crawl.zig:289](core/src/book/crawl.zig:289)); a tab in a path breaking `art`; a `place` of "nan" breaking the sort ([views.zig:93](core/src/book/views.zig:93), inferred); `TXXX:SERIES-PART`, `©nrt`, and `©grp` read but unspecified.
* **CLIs:** Transcribe ([Transcribe.swift:52](apple/Transcribe/Transcribe.swift:52)) lacks `--help` and `--version`, prints usage to stdout, and prints tags' control characters unescaped (the command-line app, on Ferry's frame now, does none of these).
* **A canceled chapter survey can stamp another's status:** [Model+Chapters.swift:59](apple/Phonotheque/App/Model+Chapters.swift:59) (inferred).
* **Stale errors:** [Library+Lists.swift:69](apple/Phonotheque/Library/Library+Lists.swift:69) builds `CoreError()` with no collection, reporting whatever failed last.
* **⌃⌘I live while the inspector's toggle is hidden:** [ContentView.swift:323](apple/Phonotheque/Views/ContentView.swift:323).
* **Work redone each update:** the gauge's layout on each position ([Listening.swift:34](apple/Phonotheque/Views/Listening.swift:34)); the book list's filtering and sorting, read several times a body ([BookList.swift:17](apple/Phonotheque/Views/BookList.swift:17)).
* **The gauge's hover label runs past the bar** for a long title ([Listening.swift:54](apple/Phonotheque/Views/Listening.swift:54)).
* **`opus` named but not read:** AGENTS.md's `opus-48` example; `Codec` has none.
* **Long bullets:** AGENTS.md's Mac (some 3,250 characters), Chapters found by what's said, and Made as it plays; split them.

* **The iPhone's Add Server skips the Mac's checks:** [SettingsView.swift](apple/Phonotheque/Views/SettingsView.swift) calls `library.addServer` directly, without `Sharing.addServer`'s web-address check or its first look at the new server.
* **Small leftovers:** `setPosition` logs with `NSLog`, not `log()` ([Library.swift](apple/Phonotheque/Library/Library.swift)); `--check` looks for two titles by name ([Check.swift](apple/Phonotheque/App/Check.swift)); the iPhone's "on this Mac" label for a folder source can't show ([SettingsView.swift](apple/Phonotheque/Views/SettingsView.swift)); `BookPage`'s task is keyed by an interpolated string.

### From checking the Mac's Settings

From checking the Mac's Settings in a macOS 27.2 VM (Settings' redesign, 2026-12-02):

* **Settings lack Cinematheque's:** a crawl interval (Phonotheque looks only when asked), sharing's toggle (it serves while open), a source's quality and unavailable folders, books counted by source (its count is Freight's copies, files), and choosing the transcripts folder.
* **A variant's encoding shown by the Apple apps alone:** `Encoding.shown` ([Encoding.swift](apple/Phonotheque/Library/Encoding.swift)) turns a key (`aac-256`) into "AAC 256 kbps" for the book page and Downloads; it belongs in the core, beside `audio/track.zig`'s `encoding`, so the command-line app (which prints keys) and every player show it alike.

## Open

* **Other layouts:** Audiobookshelf's (`Author/Series/Vol 3 - Title`, `{Narrator}`, `desc.txt`, `reader.txt`), as other collections follow it.
* **Authors:** an artist tag naming several (`Michael Crichton and James Patterson`) is one author's folder now; whether Authors lists each.
