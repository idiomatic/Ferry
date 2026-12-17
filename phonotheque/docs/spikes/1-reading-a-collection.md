# Spike 1: reading a collection

The first crawl's reads of every track's tags and stream, over a NAS on Wi-Fi, and whether keys from tags hold. Its conclusions are in [core/README.md](../../core/README.md#library).

## Steps

The prototype's command-line app on a Mac, a scratch library, one source: Caddy's JSON listings of the collection (`http://sulaco/Audio/Audiobook/`), skipping `AIFF (in progress)`; `crawl --reread` (every track read afresh), then `book list`.

## Results

* **Listing:** 45,347 files in 346 ms (11,501 skipped).
* **Reading:** 33,838 tracks (AAC in MP4, AIFF, MP3) in 131 s with 16 workers, none failing: 94,369 requests (2.8 a track) and 5.3 GB (156 KB a track, most of it the 64 KiB window's reach past what's needed; covers skipped).
* **Keys:** 465 books in 835 variants (`aac-256` 362, `pcm` 362, `mp3-64` 111), none split. Two causes of splitting found and fixed on the way:
  * **ID3v2.2:** iTunes writes about half the AIFFs' tags as v2.2 (three-letter frames), mixed with v2.3 in one book; unread, their tracks fell back on their paths.
  * **Measured rates:** a short track's silence lowers its measured rate (a 13-second AAC at 217 kbps); an MP4's `esds` declares its encoder's (256,000), now taken first.
* **Narrators split recordings:** one recording's composer may differ by track (*Squirrel Seeks Chipmunk*, a story each), so the narrator left the keys; two recordings in one encoding (*Wool*'s) meet, a known limit.
* **Anomalies in the collection** (the keeper's to fix): narrators spelled two ways within or across books; duplicates in the main tree (`MP3/…/Bullshit Jobs_ A Theory DUP`, `Clear and Present Danger DUP`); two files with one track number (*Power and Empire*'s 63, *Hornet's Nest*'s 12); *The Dark Forest*'s AAC truncated (Parts 1 and 3 a fraction of the AIFF's); AIFFs over 4 GiB, past what their chunks' sizes say; and AIFFs whose own `NAME` disagrees with their ID3 title.

## Next

* A smaller window (16 KiB) would fetch less at more requests; measure before choosing.
* QuickTime chapter tracks (an M4B's `tref`/`chap`), unread: none in this collection.
