// Phonotheque's C interface, a prototype's: a library's books, a book as it
// plays (a variant's tracks on one timeline, its chapters), this person's
// place in it, and this device's downloads. What's Ferry's (people,
// devices, pairing, syncing, serving) and Freight's (sources) an app calls
// through their own interfaces (ferry.h, freight.h), exported beside this
// one, on the handles pq_ferry_suite and pq_ferry_collection give. Results
// are structs, each freed whole by pq_free (Ferry's ferry_free); a failing
// call returns NULL or -1, pq_error_name saying why. Every function belongs
// to one thread (the app's main one), but those marked long, each on a
// connection of its own.

#ifndef PHONOTHEQUE_H
#define PHONOTHEQUE_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef struct pq_library pq_library;

// Opens this device's data directory `data_dir`; if NULL, $PHONOTHEQUE_DATA,
// else the platform's. It may hold no library yet: one's created
// (ferry_create_library) or joined (ferry_pair_offer, ferry_pair_state)
// through Ferry, then opened by pq_open_collection.
pq_library *pq_open(const char *data_dir);
void pq_close(pq_library *lib);

// The suite, and its collection of the library (NULL until there's one), as
// Ferry's interface opens them, to call it directly; this library's, closed
// with it. Any thread.
typedef struct FerrySuite FerrySuite;
typedef struct FerryCollection FerryCollection;
FerrySuite *pq_ferry_suite(pq_library *lib);
FerryCollection *pq_ferry_collection(pq_library *lib);
// Phonotheque as Freight takes an app, to attach Freight to the collection
// (freight_attach). Any thread.
typedef struct FreightApp FreightApp;
const FreightApp *pq_freight_app(void);

// What this build is: which app, its version, what it was built from (git
// describe), how it was optimized, and by which Zig.
typedef struct {
    const char *app;
    const char *version;
    const char *revision;
    const char *mode;
    const char *zig;
} pq_build;

// What this build is, static (not freed). Any thread.
const pq_build *pq_version(void);

// The library's collection, and its fetcher, opened and closed on the
// thread that uses it: opened once there's a library (as pq_open does if
// there's one); closed before leaving off that thread, Busy while another
// thread has a connection open (a crawl's, downloads'), none opening
// meanwhile.
int pq_open_collection(pq_library *lib);
int pq_close_collection(pq_library *lib);
// Long: leaves the library and forgets this device's identity, to found or
// pair afresh: removes this device, syncing that with a device it reaches,
// unless no one else is in it; NoOneReached, keeping it all, if none took
// it. Off the collection's thread, once pq_close_collection.
int pq_leave(pq_library *lib);

// What this device keeps of a book: nothing, wanted (some of its tracks
// still to come), or all of its variant's tracks here.
typedef enum {
    PQ_DOWNLOAD_NONE = 0,
    PQ_DOWNLOAD_WANTED = 1,
    PQ_DOWNLOAD_HELD = 2,
} pq_download_state;

typedef struct {
    const char *key;
    const char *name;
    // Its name as it sorts: less a leading article ("Martian").
    const char *name_sort;
    const char *authors;
    const char *narrators;
    const char *series;
    // Its series as it sorts: less a leading article ("Expanse").
    const char *series_sort;
    const char *place;
    // Its cover as recorded (its source, path, range, and stamp), new as its
    // cover is, so what shows it reads it again; "" if it has none.
    const char *art;
    // The playing variant's length, and this person's place in it; -1 if
    // none.
    int64_t duration_ms;
    int64_t position_ms;
    // When this person's place in it was last written (wall ms), as it was
    // last played; 0 if never.
    int64_t played_ms;
    // This person's finished it: its last 30 seconds reached, or marked so
    // by hand (`pq_mark_finished`).
    bool finished;
    pq_download_state download;
    // Some file this device holds of it is held by no other source alike
    // (Freight's confirmed copy), so deleting its download loses it.
    bool only_copy;
    // Every track of the variant it plays is in one of this device's own
    // folders on its own disks (Freight's onDisk; not a NAS's share mounted
    // here): nothing to download, none planned.
    bool on_disk;
    // A source holds its transcript (`<book>/t`, a `.vtt.gz`), downloaded
    // with it where it's downloaded.
    bool transcript;
} pq_book;

typedef struct {
    const pq_book *books;
    size_t count;
} pq_books;

// Every book with a track a source holds, by author, series, and title.
// Any thread, on a connection of its own.
const pq_books *pq_list_books(pq_library *lib);

typedef struct {
    const char *title;
    // A downloaded track's file URL, else a copy's, as its source is
    // reached now.
    const char *url;
    int64_t start_ms;
    int64_t duration_ms;
} pq_track;

typedef struct {
    const char *title;
    int64_t start_ms;
} pq_chapter;

typedef struct {
    pq_book book;
    // The variant it plays: the one downloaded, else the smallest lossy
    // that a source holds whole.
    const char *encoding;
    // Its tracks' bytes, all of them.
    int64_t bytes;
    const pq_track *tracks;
    size_t track_count;
    const pq_chapter *chapters;
    size_t chapter_count;
    // How its chapters were found: "" (its tracks, joined where their
    // titles show it, or their markers), "spoken" (a survey of what its
    // tracks say first), or "hand" (set by a person, which no survey
    // replaces).
    const char *chapters_by;
    // Whether its tracks name its chapters (markers in any, or titles that
    // say something apart from the book and their numbers): if not, its
    // chapters are surveyed by what's said as it's first played.
    bool chapters_named;
    // Its transcript's downloaded file URL, else a copy's, as its source is
    // reached now; "" if none is.
    const char *transcript_url;
} pq_playable;

// Sets a variant's chapters (`variant_key`, `<book>/<encoding>`): a line
// each, ms into the variant, a tab, its title, the first at 0, in order;
// and how they were found ("spoken" or "hand"). Empty `chapters` empties
// both, its tracks' chapters standing again. Refused (FERRY_ERROR_INVALID_
// ARGUMENT) if malformed, as reading would ignore it.
int pq_set_chapters(pq_library *lib, const char *variant_key, const char *chapters, const char *by);

// A book as it plays.
const pq_playable *pq_playable_book(pq_library *lib, const char *book_key);

typedef struct {
    // A track's URL, as its source is reached now, and where in it the
    // image's bytes are, for one range request.
    const char *url;
    int64_t offset;
    int64_t length;
    // Changes as its book is described again (a refresh), so a cache keyed
    // by it fetches it afresh; empty for a cover described before stamps.
    const char *stamp;
} pq_cover;

// Where a book's cover is; NULL, as NoSuchKey, if it has none reachable.
const pq_cover *pq_cover_of(pq_library *lib, const char *book_key);

// Records this person's place in a book, as of its variant's length;
// finished, too, once in its last 30 seconds. A place in its first 10
// seconds isn't kept: it empties any earlier one (but not finished), so the
// book plays from its beginning.
int pq_set_position(pq_library *lib, const char *book_key, int64_t position_ms, int64_t duration_ms);

// Marks a book finished by this person, by hand, its place kept; or
// unfinished, its place forgotten too, so it plays from the beginning.
int pq_mark_finished(pq_library *lib, const char *book_key);
int pq_mark_unfinished(pq_library *lib, const char *book_key);

// This device's own values, never synced (Ferry's local values), as the
// transcript it makes as a book plays is kept: bytes by key, at most 4 MiB.
typedef struct {
    const uint8_t *bytes;
    size_t count;
} pq_bytes;

typedef struct {
    const char *const *keys;
    size_t count;
} pq_keys;

int pq_set_local(pq_library *lib, const char *key, const uint8_t *bytes, size_t count);
// NULL, as NoSuchKey, if there's none.
const pq_bytes *pq_get_local(pq_library *lib, const char *key);
int pq_remove_local(pq_library *lib, const char *key);
// Every local key beginning `prefix`, in order.
const pq_keys *pq_local_keys(pq_library *lib, const char *prefix);

// Long, on a connection of its own: crawls every source but devices'
// downloads, as asked for (Look for New Books), every folder listed afresh,
// reading what's new or changed (its size or time); returns how many failed, with
// the first's reason (Freight records each source's last crawl too), and
// whether it was stopped. pq_crawl_stop (any thread) stops it: each reader
// finishes the track in hand and takes no more, and the source under way
// files nothing, its tracks read again by the next crawl, as an app about
// to be suspended stops it, its sockets about to be taken back.
typedef struct {
    size_t sources;
    size_t failed;
    bool stopped;
    const char *error;
} pq_crawled;
const pq_crawled *pq_crawl(pq_library *lib);
void pq_crawl_stop(pq_library *lib);
// Any thread: how far pq_crawl has come: the sources it's looked in, of
// those it's to look in, and the one it's in, as shown ("nas › Audiobooks",
// at most 256 bytes, cut at a character's edge, or before any invalid
// UTF-8; NULL between sources); all
// zero and NULL while none runs.
typedef struct {
    size_t done;
    size_t total;
    const char *source;
} pq_crawl_steps;
const pq_crawl_steps *pq_crawl_progress(pq_library *lib);

// Long, on a connection of its own: reads a book's tracks again from every
// source holding them (but devices' downloads), however unchanged their
// files look, replacing what they describe (its name, authors, narrators,
// series, cover, and tracks' titles, lengths, and markers; a tag no longer
// given emptied), each such source crawled as pq_crawl would, but reusing
// unchanged folders' listings; its chapters found or set by hand stay. Its cover's `art` gets a new stamp, so a cover
// cache keyed by it fetches it afresh. NULL, as NoSuchKey, if no source
// holds it. pq_crawl_stop stops it too.
typedef struct {
    const char *key;           // the book's key now: its tags may move it
    size_t sources;            // the sources holding it, each tried
    size_t failed;             // of them, those that failed
    const char *failed_source; // the first that failed, as shown
                               // ("nas.local › Audiobooks"); NULL if none
    const char *error;         // its error's name; NULL if none
} pq_refreshed;
const pq_refreshed *pq_refresh_book(pq_library *lib, const char *book_key);
// Whether pq_refresh_book can read a book now, as far as this device knows:
// a source holding its tracks may be reached; sources hold them, but none
// can be (a device's own source whose device hasn't said where it serves
// can't; another may, until tried); or none does, but devices' downloads
// maybe, which no crawl reads (its files moved or renamed on its sources).
typedef enum {
    PQ_REFRESH_REACHABLE = 0,
    PQ_REFRESH_OUT_OF_REACH = 1,
    PQ_REFRESH_UNHELD = 2,
} pq_refreshable_state;
// A pq_refreshable_state; -1 on failure.
int pq_refreshable(pq_library *lib, const char *book_key);

// Downloads, this device's: kept in `dir` (Freight's downloads folder, a
// source of this device's own). pq_download wants a book kept, in the
// variant it plays now, until pq_download_remove, which stops wanting it;
// pq_reconcile fetches and deletes to match.
int pq_downloads_folder(pq_library *lib, const char *dir);
int pq_download(pq_library *lib, const char *book_key);
int pq_download_remove(pq_library *lib, const char *book_key);

typedef struct {
    const char *book;
    const char *encoding;
    // Its files' bytes (its variant's tracks and its transcript, those
    // already in this device's own folders aside), and those here now.
    int64_t bytes;
    int64_t held;
} pq_wanted;

typedef struct {
    // The folder, NULL until set; its volume's free bytes, -1 if unknown.
    const char *dir;
    int64_t free;
    const pq_wanted *wanted;
    size_t wanted_count;
    // Reconciling: whether it runs, and the file under way's book, its
    // bytes so far, and its size (book NULL if none).
    bool running;
    const char *fetching;
    int64_t fetching_done;
    int64_t fetching_size;
} pq_downloads;

const pq_downloads *pq_downloads_report(pq_library *lib);

typedef struct {
    uint64_t fetched;
    uint64_t kept;
    uint64_t deleted;
    uint64_t failed;
    uint64_t no_room;
    // Another reconciling ran; asked to run again, it will.
    bool busy;
    const char *error;
    // The last failure's file: its book's key, and its path in the
    // downloads folder (for PathTaken, the file in the way, of another
    // size, left alone); each NULL if none.
    const char *failed_book;
    const char *failed_path;
    // Left as their copies are away for now (no failure), and the source
    // the last of those waits on, its ID (NULL if none).
    uint64_t away;
    const char *away_source;
} pq_reconciled;

// Long, on a connection of its own: fetches the wanted books' tracks not
// here, deletes those no longer wanted. pq_reconcile_stop (any thread)
// stops it at the next mebibyte, keeping the file under way to resume.
const pq_reconciled *pq_reconcile(pq_library *lib);
void pq_reconcile_stop(pq_library *lib);

void pq_free(const void *result);
// Why the last call on this thread failed.
const char *pq_error_name(void);

#endif
