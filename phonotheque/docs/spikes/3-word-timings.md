# Spike 3: word timings

`SpeechTranscriber` (macOS 26's `SpeechAnalyzer`) over whole books, each word with its time; its conclusions are in [Transcripts' README](../../apple/Phonotheque/Transcripts/README.md).

## Steps

The spike's tool ([apple/Transcribe](../../apple/Transcribe/Transcribe.swift)): a book's tracks in order, read from the NAS's SMB mount; a transcriber and analyzer a track (`attributeOptions: [.audioTimeRange]`, final results only, en-US, its model already installed); each result a WebVTT cue (the file gzipped), each word an inline timestamp, its track's start (its audio's length as AVFoundation decodes it, summed) added. On an Apple M2 with 24 GB, the debug build, nothing else running.

## Results

| Book | Audio | Took | Speed | Words | Peak memory |
| --- | --- | --- | --- | --- | --- |
| *Eruption* (114 AAC tracks) | 10.5 h | 9.3 min | 68× | 90,505 | 28 MB |
| *Project Hail Mary* (31 AAC tracks) | 16.2 h | 13.8 min | 70× | 150,461 | 35 MB |

* **Every word timed,** in steps of 60 ms, none out of order; each track's last word 4 s or so before its end (its trailing silence), never past it. Times are within a track, so they can't drift across a book; a book's timeline is its tracks' lengths summed.
* **Fast and small:** 60–78× real time a track, a 16-hour book in a quarter of an hour; memory flat (a transcriber a track); a book's transcript 3.4 MB of WebVTT (16,923 cues), 61% of it inline timestamps. Compressed: gzip 1.0 MB, zstd 0.82, brotli 0.78, xz 0.75; gzip chosen, as the core (Zig's `std.compress.flate`), Apple's platforms (raw deflate in its header), and browsers (`DecompressionStream`) all inflate it, in 7 ms.
* **Accuracy:** ordinary speech near perfect; a book's own words as heard: *Project Hail Mary*'s "Rocky" (449) and "Astrophage" right, but "Stratt" as "Strat" (219 of 222), "Eridian" as "Iridian" (63 of 66). An EPUB's text, aligned, would spell them as written ([DEVELOPMENT.md](../../DEVELOPMENT.md#future)).
* **A timeline's length:** an AAC's `mvhd` counts its encoder's priming and padding (58 ms a track), which a gapless player skips: summed over *Eruption*'s 114 tracks, 6 s more than its audio, so chapters and places drifted from what played. The core now takes iTunes' `iTunSMPB` (valid samples over the sample rate), matching AVFoundation's to the millisecond.

## Next

* MP3s' encoder delay (LAME's header) as AAC's, should their timelines drift likewise.
* Transcribing in the Mac app: a book's tracks from its sources (fetched, as `AVAudioFile` reads files), each written as it's done, into the transcripts folder (since built: Transcribe Book, [Transcripts' README](../../apple/Phonotheque/Transcripts/README.md)).
