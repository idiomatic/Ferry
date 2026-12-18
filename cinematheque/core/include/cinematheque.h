// Cinematheque's core, for apps in C and languages that call it (Swift),
// beside Ferry's interface (ferry.h). Results are the structs below, or
// strings, each freed whole with all it points to by Ferry's ferry_free (a
// few small ones by value); on failure, functions return NULL or -1, and
// Ferry's ferry_error and ferry_error_name say why. Arrays go in as a
// pointer and a count; optional pointers may be NULL, and optional
// integers are -1 when absent. See README.md beside this file, which documents each
// function and result's form.
//
// Functions belong to one thread, the app's main one, except the long ones
// (crawling, describing, leaving, copy racing, and downloads' configuring,
// deleting, and reconciling) and those marked "any thread", which may run
// on any thread. While a
// long one runs, other changes to the library fail with "Busy"; progress
// and private lists don't wait.

#ifndef CINEMATHEQUE_H
#define CINEMATHEQUE_H

#include <stdbool.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct cq_library cq_library;

// What a download's size is of: a key's own files, or a series' choice of
// episodes (the next count, or all).
typedef enum { CQ_DOWNLOAD_OWN = 0, CQ_DOWNLOAD_NEXT = 1, CQ_DOWNLOAD_ALL = 2 } cq_download_kind;
typedef struct {
    cq_download_kind kind;
    unsigned int count; // CQ_DOWNLOAD_NEXT's, at least 1; else ignored
} cq_download_choice;

// A result's strings: count of them at items.
typedef struct {
    const char *const *items;
    size_t count;
} cq_strings;

// What a long operation is doing: nothing, crawling, describing, describing
// every episode (the sweep), or syncing; and how far it's come.
typedef enum {
    CQ_PHASE_IDLE = 0,
    CQ_PHASE_CRAWLING,
    CQ_PHASE_DESCRIBING,
    CQ_PHASE_EPISODES,
    CQ_PHASE_SYNCING,
} cq_phase;
typedef struct {
    cq_phase phase;
    unsigned int done;
    unsigned int total;
} cq_steps_state;

// A source's crawl: crawled (with what it found, and for diagnosis how
// long listing and all of it took, how many listings it read and reused,
// and how many copies changed), failed (error, the failure's name, as
// ferry_error_name gives one), skipped (why: crawled lately by a device,
// the interval Manually, a device's downloads, or a device's folder whose
// device hasn't said where it serves, or doesn't answer: no failure), or
// declined (error, the reason's name, "UnknownQualitySetting": a newer
// device set its quality; no failure). Each is noted as the source's last
// crawl here (FreightSource's last) but one skipped as due.
typedef enum {
    CQ_CRAWL_CRAWLED = 0,
    CQ_CRAWL_FAILED,
    CQ_CRAWL_SKIPPED,
    CQ_CRAWL_DECLINED,
} cq_crawl_outcome;
typedef enum {
    CQ_SKIP_LATELY = 0,
    CQ_SKIP_MANUAL,
    CQ_SKIP_DOWNLOADS,
    CQ_SKIP_AWAY,
} cq_skip;
typedef struct {
    const char *url;
    cq_crawl_outcome outcome;
    const char *error; // CQ_CRAWL_FAILED's error or CQ_CRAWL_DECLINED's reason, else NULL
    cq_skip skipped;   // CQ_CRAWL_SKIPPED's
    size_t files, titles, requests, reused, changed;
    long long crawl_ms, total_ms;
} cq_crawled;
typedef struct {
    const cq_crawled *items;
    size_t count;
} cq_crawls;

// This device's downloads, as players show them: the folder and its
// source's ID, as configured (else NULL); the files held (each one's
// item, size, and whether no other source holds it alike); the items
// wanted by hand, in a quality; the series whose episodes download as
// they're watched, and the episodes (full item keys) that comes to now;
// the volume's free bytes (-1 if unknown) and the floor kept free; and
// reconciling: whether it's running, with done_mb of total_mb, the files
// its last pass left for want of room, and the file it's fetching (NULL if
// none); its downloads by its own records, to play and mark from; and the
// Downloaded shelf's tiles.
typedef struct {
    const char *item;
    const char *quality; // empty for a file of none
    unsigned long long size;
    bool only;
} cq_held;
typedef struct {
    const char *key;
    const char *quality;
} cq_wanted;
typedef struct {
    const char *title;
    cq_download_choice choice; // CQ_DOWNLOAD_NEXT or CQ_DOWNLOAD_ALL
} cq_next;
typedef struct {
    const char *item;
    const char *path;
    const char *quality;
    unsigned long long size;
} cq_download_file;
typedef struct {
    const char *item;
    unsigned long long size;
    unsigned long long done;
} cq_fetching;
// The Downloaded shelf's tiles, by tile ID ("t/m/alien/1979",
// "t/s/firefly/-#1"), in no order: held, a file of it here and nothing of
// it to come; or coming, an item of it asked for (by hand, or its series'
// next) not yet here whole, waiting its turn or for room or under way,
// size the bytes its items to come come to and here those here, the file
// under way's part too (both 0 for a held one).
typedef enum {
    CQ_SHELF_HELD = 0,
    CQ_SHELF_COMING = 1,
} cq_shelf_state;
typedef struct {
    const char *id;
    cq_shelf_state state;
    unsigned long long size;
    unsigned long long here;
} cq_shelf_tile;
typedef struct {
    const char *dir;
    const char *source;
    const cq_held *held;
    size_t held_count;
    const cq_wanted *wanted;
    size_t wanted_count;
    const cq_next *next;
    size_t next_count;
    cq_strings ahead;
    long long free;
    unsigned long long floor;
    bool running;
    unsigned int done_mb, total_mb, no_room;
    const cq_fetching *fetching;
    const cq_download_file *files;
    size_t file_count;
    const cq_shelf_tile *shelf;
    size_t shelf_count;
    // Items watched that cq_download_prefs' delete_watched keeps, as no
    // other source holds them alike.
    cq_strings kept_watched;
} cq_downloads_report;

// This device's own download settings, never synced: how it picks an
// item's quality where none's given (a series' next episodes, or
// cq_download's null): the commonest of a title's or season's
// (CQ_QUALITY_COMMONEST, the default); else each item's own, ranked as
// cq_play_rank (one there, then one Apple's players play): the least of at
// least lines, else the least (CQ_QUALITY_SMALLER); the most of at most
// lines, else the least above, as Play picks (CQ_QUALITY_PLAYING). And whether every
// download watched since it came goes (delete_watched), its want too, but
// an only copy; else only a series' next episodes go once watched.
typedef enum { CQ_QUALITY_COMMONEST = 0, CQ_QUALITY_SMALLER = 1, CQ_QUALITY_PLAYING = 2 } cq_quality_rule;
typedef struct {
    cq_quality_rule quality;
    unsigned int lines;
    bool delete_watched;
} cq_download_prefs;

// What downloading would come to, per choice, in the order given: the
// size of all its files, and what of that isn't here yet.
typedef struct {
    unsigned long long size;
    unsigned long long needed;
} cq_download_size;
typedef struct {
    const cq_download_size *items;
    size_t count;
} cq_sizes;

// What reconciling came to: files fetched, kept, deleted, failed (error
// naming the last failure, else NULL; failed_item, the item whose file it
// was, else NULL; failed_path, that file's path in the downloads folder,
// else NULL: for PathTaken, the file in the way, of another size, left
// alone), left for want of room, waiting while downloads are held, and left
// as their copies are away (no failure; away_source, the source the last of
// those waits on, its ID, else NULL); busy if one already ran, asked to run
// again.
typedef struct {
    size_t fetched, kept, deleted, failed, no_room, held, away;
    const char *error;
    const char *failed_item;
    const char *failed_path;
    const char *away_source;
    bool busy;
} cq_reconciled;

// The sweep's items described, and those that couldn't be read (tried
// again at the next).
typedef struct {
    size_t described;
    size_t failed;
} cq_described;

// Browsing. A cover: a byte range of a file at url, the same range at
// others (other_count of them, the same file at other sources, to try in
// order where url can't be had), and what changes when the file does
// (stamp).
typedef struct {
    const char *url;
    const char *const *others;
    size_t other_count;
    unsigned long long offset;
    unsigned long long length;
    const char *stamp;
} cq_cover;

typedef enum { CQ_MOVIE = 0, CQ_SERIES } cq_title_kind;

// A tile's title's place in each order, counting from what comes first in
// its usual direction (A to Z, the newest released, the latest added, the
// latest watched); -1 for none, which goes last.
typedef struct {
    int title;
    int released;
    int added;
    int modified;
    int watched;
} cq_order;

// One tile of the grid, a movie or a season of a series: its title's key,
// name, year (-1 if none), kind, and season (-1 for a movie's); its cover
// (NULL if none) and its width over its height (0 if unknown); this
// person's progress (every item watched; the share of its running time
// played; milliseconds elapsed of its runtime; whether any is begun); how
// many items it holds; whether every copy it has is unavailable; its
// places; and what a search finds it by beside its name, one a line
// (its genre, network, and credits' names; a season's episodes' too).
typedef struct {
    const char *key;
    const char *name;
    int year;
    cq_title_kind kind;
    int season;
    const cq_cover *cover;
    double aspect;
    bool watched;
    double progress;
    unsigned long long elapsed;
    unsigned long long runtime;
    bool started;
    size_t items;
    bool unavailable;
    cq_order order;
    const char *details;
} cq_tile;
typedef struct {
    const cq_tile *items;
    size_t count;
} cq_tile_list;

// A field of a title's or item's metadata (description, genre, an
// episode's title, a duration), or a cover's (art, art:s01...).
typedef struct {
    const char *name;
    const char *value;
} cq_field;
typedef struct {
    const char *field;
    cq_cover cover;
} cq_field_cover;

// A copy: its URL, ready to play; its size and time; its source; whether
// it's under an unavailable directory of its source's.
typedef struct {
    const char *url;
    unsigned long long size;
    const char *mtime;
    const char *source;
    bool unavailable;
} cq_copy;
// A quality: its label (as keyed), its name as its sources give it, its
// short name for a picker, its resolution's lines (-1 if unsaid), whether
// Apple's players play one of its copies (MP4, M4V, MOV) and one's there
// (not on a drive unplugged), as cq_play_rank weighs them, and its copies.
typedef struct {
    const char *label;
    const char *name;
    const char *short_name;
    int height;
    bool plays;
    bool present;
    const cq_copy *copies;
    size_t copy_count;
} cq_quality;
// An item, with what players call it: its key within its title; an
// episode's season and number (-1 for none; a dated one's season its year,
// its number its month and day, aired its date, else NULL); its label and
// its name in a list; its fields and qualities; this person's position and
// duration (ms) and whether it's watched; whether Play plays it (next); a
// movie's item's version (empty for an episode); whether it was
// described from one of its files as that file is now; and the key of the
// item that plays on after it (its season's next episode, else the next
// season's first; NULL after the series' last, a special, or a movie's).
typedef struct {
    const char *key;
    int season;
    int number;
    const char *aired;
    const char *label;
    const char *name;
    const cq_field *fields;
    size_t field_count;
    const cq_quality *qualities;
    size_t quality_count;
    unsigned long long position;
    unsigned long long duration;
    bool watched;
    bool next;
    const char *version;
    bool described;
    const char *after;
} cq_item;
// A series' whole (cq_series_summary): a quality's size; episodes missing
// by number (first and last -1: the whole season); a name and how many
// episodes credit it.
typedef struct {
    const char *label;
    const char *short_name;
    int height;
    unsigned long long size;
    unsigned episodes;
} cq_quality_size;
typedef struct {
    int season;
    int first;
    int last;
} cq_gap;
typedef struct {
    const char *name;
    unsigned episodes;
} cq_credited;
typedef struct {
    int first_year;
    int last_year;
    unsigned seasons;
    unsigned specials;
    unsigned episodes;
    unsigned long long typical_ms;
    unsigned long long total_ms;
    unsigned timed;
    unsigned credited;
    const cq_quality_size *sizes;
    size_t size_count;
    const cq_gap *gaps;
    size_t gap_count;
    size_t more_gaps;
    const cq_credited *starring;
    size_t starring_count;
    const cq_credited *directors;
    size_t director_count;
    const cq_credited *writers;
    size_t writer_count;
} cq_series_summary;
// One title in full: its key, name, year (-1 if none), metadata, covers by
// field, items in order (each season's episodes by number, specials last; a
// movie's versions), a series' seasons in order (specials, 0, last), and a
// series' summary (NULL for a movie) and each season's, season_count of
// them in its seasons' order (NULL for a movie).
typedef struct {
    const char *key;
    const char *name;
    int year;
    const cq_field *fields;
    size_t field_count;
    const cq_field_cover *covers;
    size_t cover_count;
    const cq_item *items;
    size_t item_count;
    const unsigned short *seasons;
    size_t season_count;
    const cq_series_summary *summary;
    const cq_series_summary *season_summaries;
} cq_title_detail;

// What this build is: which app, its version, what it was built from (git
// describe), how it was optimized, and by which Zig.
typedef struct {
    const char *app;
    const char *version;
    const char *revision;
    const char *mode;
    const char *zig;
} cq_build;


// Opens this device's data directory data_dir; if NULL, $CINEMATHEQUE_DATA, or
// else the
// default. It may hold no library yet.
cq_library *cq_open(const char *data_dir);
void cq_close(cq_library *library);
// The suite and its collection of the library (NULL until there's one), as
// Ferry's interface (ferry.h, exported beside this one) opens them, to call
// it directly; this library's, closed with it. Any thread.
typedef struct FerrySuite FerrySuite;
typedef struct FerryCollection FerryCollection;
FerrySuite *cq_ferry_suite(cq_library *library);
FerryCollection *cq_ferry_collection(cq_library *library);
// Cinematheque as Freight takes an app (freight.h), to attach Freight
// to a collection or reader (freight_attach). Any thread.
typedef struct FreightApp FreightApp;
const FreightApp *cq_freight_app(void);

// The library's collection, and its fetcher, opened and closed on the
// thread that uses the collection (an app's main thread). Opened once
// there's a library: created or joined through Ferry (ferry_create_library,
// ferry_pair_offer and ferry_pair_state), and as the library opens.
// Closed before leaving off that thread, as a connection is one thread's
// at a time; Busy while another thread has one open (the fetcher's calls
// among them), none opening meanwhile; opened again, as
// leaving that failed leaves it closed.
int cq_close_collection(cq_library *library);
int cq_open_collection(cq_library *library);
// Long: leaves the library and forgets this device's identity, to pair
// afresh: removes this device, syncing that with a device it reaches,
// unless no one else is in it or a sync found it removed already;
// NoOneReached, keeping it all, if none took it. Off the thread that uses
// the collection, once cq_close_collection; else it closes the collection
// itself, opening it again if it fails.
int cq_leave(cq_library *library);

// Looks up the names of the servers of urls, so copy racing's first race
// finds them answered. Long; any thread.
void cq_race_warm(cq_library *library, const char *const *urls, size_t count);
// Long (up to 1.5 s), any thread: copy racing. An item's copies' URLs in,
// the same out, in the order to try them: those whose servers answer
// first; one of another device's sources at this device's own network
// asked nothing, last. cq_race_lost notes a copy that didn't load.
const cq_strings *cq_race(cq_library *library, const char *const *urls, size_t count);
void cq_race_lost(cq_library *library, const char *url);
// This device's last refresh (synced, then crawled), kept on it alone, for
// players to say when the library was updated: cq_note_refreshed notes one
// finished now; cq_refreshed is when, in wall-clock milliseconds, -1 if
// never. A source's own last crawl here is Freight's (FreightSource's last).
int cq_note_refreshed(cq_library *library);
long long cq_refreshed(cq_library *library);

// Downloads, this device's: kept in dir, served at served_at (a source
// of its own, never crawled). cq_download wants a title, season
// (TITLE/e/s01), or item kept, in a quality (null: the commonest), until
// deleted; cq_download_next chooses which of a series' episodes download
// as it's watched: the next N (CQ_DOWNLOAD_NEXT), whose watched ones go as
// their space is needed (if another source holds them), or all
// (CQ_DOWNLOAD_ALL), kept however watched (the next 0 stops); cq_download_remove deletes and stops wanting;
// cq_download_stop stops what's coming, leaving what's here;
// cq_downloads (any thread, on a connection of its own) is all of it;
// cq_reconcile fetches and deletes to
// match, returning at once, busy, if one runs, which then runs again,
// and cq_reconcile_stop (any thread) stops it, keeping the file under way
// to resume. Configuring, deleting, and reconciling are long, each on a
// connection of its own, waiting their turn to write.
int cq_downloads_configure(cq_library *library, const char *dir, const char *served_at);
int cq_download(cq_library *library, const char *key, const char *quality);
int cq_download_remove(cq_library *library, const char *key);
int cq_download_stop(cq_library *library, const char *key);
int cq_download_next(cq_library *library, const char *title_key, cq_download_choice choice);
// Sets this device's download settings, written only if changed.
int cq_download_prefer(cq_library *library, cq_download_prefs prefs);
// What downloading would come to, per choice in order: a series' (key its
// title) or key's own files in quality (NULL for the commonest), its total
// size and what of it isn't here yet (needed), in bytes.
const cq_sizes *cq_download_sizes(cq_library *library, const char *key, const cq_download_choice *choices, size_t count, const char *quality);
const cq_downloads_report *cq_downloads(cq_library *library);
const cq_reconciled *cq_reconcile(cq_library *library);
void cq_reconcile_stop(cq_library *library);
// Holds downloads back while a stream plays: none begins; resuming lets
// them go. Any thread.
void cq_downloads_hold(cq_library *library);
void cq_downloads_resume(cq_library *library);

// Long: crawling every source and describing what's new (committing
// as it goes, so reload when ferry_data_version changes), and reading an item's
// metadata from its file (syncing is Ferry's, ferry_sync). cq_crawl, asked
// for, lists every directory afresh, so files rewritten in place (retagged),
// whose directories' times don't change, are seen.
const cq_crawls *cq_crawl(cq_library *library);
// As cq_crawl, for a refresh not asked for (at launch, on a timer), once
// synced, reusing unchanged directories' listings: skips sources a device
// crawled within the library's interval (±1/24 of it), or all of them if
// it's 0 (only when asked).
const cq_crawls *cq_crawl_due(cq_library *library);
const cq_described *cq_describe_all(cq_library *library);
cq_steps_state cq_describe_steps(cq_library *library);
void cq_describe_stop(cq_library *library);
// As cq_crawl, one source (ID or URL), as it comes or goes or is added,
// reusing as cq_crawl_due does.
const cq_crawls *cq_crawl_source(cq_library *library, const char *source);
int cq_describe(cq_library *library, const char *item_key);

// While a crawl describes, which titles to take first (title keys, e.g.,
// the tiles on screen); any thread.
int cq_prioritize(cq_library *library, const char *const *title_keys, size_t count);

// How far the long operation running has come (not the sweep's, which
// cq_describe_steps tells). Any thread.
cq_steps_state cq_steps(cq_library *library);

// Browsing: the grid's tiles, with their covers' byte ranges, and one
// title, with its metadata and each copy's playable URL. Any thread: each
// reads on a connection of its own, so apps read them off the main thread
// while a long operation commits.
const cq_tile_list *cq_tiles(cq_library *library);
const cq_title_detail *cq_title(cq_library *library, const char *key);
// Each quality's short name by its label alone ("4K HDR", "1080p", "Other"),
// in order, as a list of what's downloaded shows them. Any thread.
const cq_strings *cq_quality_short_names(cq_library *library, const char *const *labels, size_t count);
// How much Play, on a display of lines (1080, 2160), wants a quality of
// height lines (-1 if unsaid), whether it plays and is present (as
// cq_quality has them): the most first; one there, then one Apple's
// players play, then the most of at most lines, else the least above,
// unknown last. As CQ_QUALITY_PLAYING downloads. Any thread.
long long cq_play_rank(unsigned int lines, int height, bool plays, bool present);

// This person's progress in items (e.g., "t/m/alien/1979/v/-"). Lists are
// Ferry's (ferry_lists), video's entries on them a movie's title key or a
// season's tile ("<title key>#<season>") valued "1", and placeholders,
// "w\t<name>\t<note>", put on lists by the command-line app.
int cq_set_progress(cq_library *library, const char *item_key, unsigned long long position_ms, unsigned long long duration_ms);
int cq_mark_watched(cq_library *library, const char *item_key);
// Forgets where this person stopped too, so it plays from the beginning.
int cq_mark_unwatched(cq_library *library, const char *item_key);
int cq_remove_progress(cq_library *library, const char *item_key);


// What this build is, static (not freed). Any thread.
const cq_build *cq_version(void);


#ifdef __cplusplus
}
#endif

#endif
