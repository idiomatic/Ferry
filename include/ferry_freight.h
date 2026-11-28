// Ferry's Freight, in C's own types, as ferry.h: sources and their
// copies, as the app files them (ferry_freight_file_copies); crawling sources'
// listings for the app to file; copy racing; downloads, as the app wants
// them; and folders served. Its library, libferry_freight.a, links beside
// libferry.a; its results are freed by ferry_free, and a failing call says
// why through ferry_error.

#ifndef FERRY_FREIGHT_H
#define FERRY_FREIGHT_H

#include "ferry.h"

#ifdef __cplusplus
extern "C" {
#endif

// Sources and copies: their records, kept in the app's collection.

typedef struct {
    const char *dir; // relative to its source; empty for all of it
    int64_t since_ms;
} FerryUnavailable;

// What serves a source: a server (a NAS's HTTP or WebDAV), a device's own
// folder, or a device's downloads (served, never crawled).
typedef enum {
    FERRY_SOURCE_SERVER = 0,
    FERRY_SOURCE_DEVICE_FOLDER,
    FERRY_SOURCE_DOWNLOADS,
} FerrySourceOrigin;

// One of a source's settings that's its app's: a field Ferry stores and
// syncs unread, empty as none.
typedef struct {
    const char *name;
    const char *value;
} FerrySetting;
typedef struct {
    const char *id;
    const char *url;
    const char *name; // what its owner calls it (ferry_freight_name_source), else empty
    FerrySourceOrigin origin;
    const char *address; // where it's reached now, once its device says
    const char *const *path; // segments, shown joined
    size_t path_count;
    const char *owner; // the device that wrote it
    const FerrySetting *settings; // its app's, set
    size_t setting_count;
    uint64_t copies;
    const FerryUnavailable *unavailable;
    size_t unavailable_count;
} FerrySource;
typedef struct {
    const FerrySource *items;
    size_t count;
} FerrySources;

// A copy: a file at a source.
typedef struct {
    const char *key; // as its app filed it
    const char *source; // its source's ID
    const char *url; // where it's fetched from now, by a range request or a player
    const char *path; // relative to its source, to show where it is
    uint64_t size;
    const char *mtime; // when the file was last modified, as its source's listing said, or empty
    bool unavailable; // out of reach for now, kept till it returns
} FerryCopy;
typedef struct {
    const FerryCopy *items;
    size_t count;
} FerryCopies;

// A file of a source, as a crawl listed it.
typedef struct {
    const char *path; // relative to its source
    uint64_t size;
    const char *mtime; // as the listing gave it, or empty
} FerryFile;
// What a crawl of a source listed, by paths relative to it: its files, and
// its directories (no trailing /), by which Freight tells one unavailable
// (listed, holding nothing) from one gone. Freight's crawls make
// it.
typedef struct {
    const FerryFile *files;
    size_t file_count;
    const char *const *dirs;
    size_t dir_count;
} FerryListing;


// A file filed as a copy: its path, and the key its copy is filed at, as its
// app names it (a variant whatever its key says, read by none here).
typedef struct {
    const char *path;
    const char *key;
} FerryCopyRecord;
// What filing changed.
typedef struct {
    uint64_t added;
    uint64_t changed;
    uint64_t removed;
    uint64_t kept_unavailable; // under unavailable folders, kept
} FerryFiled;

// Sources and copies. Every call on a collection is on its thread; on a reader
// (ferry_open_reader), on the reader's.
const FerrySources *ferry_freight_sources(FerryCollection *collection);
// Adds a source as typed, with its app's settings (setting_count of them).
int ferry_freight_add_source(FerryCollection *collection, const char *url, const FerrySetting *settings, size_t setting_count);
// Sets some of a source's app's settings, an empty one as none.
int ferry_freight_set_source_settings(FerryCollection *collection, const char *source, const FerrySetting *settings, size_t setting_count);
// Names a source as its owner calls it; only its owner's counts.
int ferry_freight_name_source(FerryCollection *collection, const char *source, const char *name);
int ferry_freight_remove_source(FerryCollection *collection, const char *source);
// This device's downloads: the folder (path) Freight keeps them in,
// served as this device's downloads source at /downloads/ (among the folders
// ferry_freight_serve is given), never crawled, its copies filed as each download is
// done.
const FerrySource *ferry_freight_set_downloads_folder(FerryCollection *collection, const char *path);
// Files one copy of this device's downloads source, as it's never crawled to
// file whole: record a done download, its path in the folder, with its size
// and time as the folder has them. ferry_freight_unfile_download removes the copy at
// path, once its file's deleted.
int ferry_freight_file_download(FerryCollection *collection, const FerryCopyRecord *record);
int ferry_freight_unfile_download(FerryCollection *collection, const char *path);
// Removes an unavailable directory's copies.
int ferry_freight_remove_unavailable(FerryCollection *collection, const char *source, const char *dir);
// The copies filed at key and under it, as the app filed them, each with its
// key and its URL resolved (a device's folder at the address it serves now),
// to play, fetch, or show where it is.
const FerryCopies *ferry_freight_copies(FerryCollection *collection, const char *key);
// Files a source's copies, as the app parsed a crawl's listing (Freight's):
// each record a listed file (its path) as a copy at its key.
// Copies the source held and no
// record names are removed, but under its unavailable folders, and the source
// is noted crawled (ferry_freight_mark_crawled). Call it once with every
// record of a crawl, else copies not named go.
const FerryFiled *ferry_freight_file_copies(FerryCollection *collection, const char *source, const FerryListing *listing, const FerryCopyRecord *records, size_t count);

// Crawling's schedule, which crawls keep to.
// Notes that this device crawled source whole now, so others that sync needn't
// again soon, as ferry_freight_file_copies does.
int ferry_freight_mark_crawled(FerryCollection *collection, const char *source);
// Hours between crawls not asked for, for every device; 0 for only when asked.
// Up to a year (8760) is taken, more read as the default (24); apps offer 0,
// 1, 3, 24, or 168.
int ferry_freight_set_crawl_interval(FerryCollection *collection, uint32_t hours);
// The hours between crawls not asked for, for every device (0 for only when
// asked), or -1.
int ferry_freight_crawl_interval(FerryCollection *collection);
// Removes device's downloads source, as the device is removed from the library
// (ferry_remove_device): no one would serve it again.
int ferry_freight_forget_device(FerryCollection *collection, const char *device);

// How a source's crawl went: crawled; skipped, with why beside it; or failed,
// with its failure beside it.
typedef enum {
    FERRY_FREIGHT_CRAWL_CRAWLED = 0,
    FERRY_FREIGHT_CRAWL_SKIPPED,
    FERRY_FREIGHT_CRAWL_FAILED,
} FerryFreightCrawlOutcome;

// Why a crawl skipped a source: crawled lately, crawls only when asked, a
// device's downloads, or its device away (not saying where it serves).
typedef enum {
    FERRY_FREIGHT_SKIPPED_LATELY = 0,
    FERRY_FREIGHT_SKIPPED_MANUAL,
    FERRY_FREIGHT_SKIPPED_DOWNLOADS,
    FERRY_FREIGHT_SKIPPED_AWAY,
} FerryFreightSkipped;

// A source's crawl, and, crawled, what it listed, for the app to parse and
// file (ferry_freight_file_copies).
typedef struct {
    const char *source;
    const char *url;
    FerryFreightCrawlOutcome outcome;
    FerryFreightSkipped skipped; // FERRY_FREIGHT_CRAWL_SKIPPED's; else ignored
    FerryError failure; // FERRY_FREIGHT_CRAWL_FAILED's; else FERRY_ERROR_NONE
    FerryListing listing;
    uint64_t crawl_ms;
    uint64_t requests;
    uint64_t reused; // directories unchanged since the last crawl, not listed again
} FerryFreightCrawled;
typedef struct {
    const FerryFreightCrawled *items;
    size_t count;
} FerryFreightCrawls;

// Long: crawls every source a device here can reach, a device's downloads
// aside.
const FerryFreightCrawls *ferry_freight_crawl(FerryCollection *collection);
// As ferry_freight_crawl, every directory listed afresh.
const FerryFreightCrawls *ferry_freight_crawl_fully(FerryCollection *collection);
// As ferry_freight_crawl, for a refresh not asked for: only sources due.
const FerryFreightCrawls *ferry_freight_crawl_due(FerryCollection *collection);
// Long: crawls one source, by ID or URL.
const FerryFreightCrawled *ferry_freight_crawl_source(FerryCollection *collection, const char *source);

// Racing and downloads, for a collection: which servers didn't answer
// lately, and the download under way. Any thread, but ferry_freight_download.
typedef struct FerryFetcher FerryFetcher;

FerryFetcher *ferry_freight_open(FerryCollection *collection);
void ferry_freight_close(FerryFetcher *fetcher);

typedef struct {
    const char *const *items;
    size_t count;
} FerryFreightUrls;

// Long (a second and a half at most): urls, one item's copies, in the order
// to try them: those whose servers answer first, fastest first, those that
// didn't answer lately last.
const FerryFreightUrls *ferry_freight_race(FerryFetcher *fetcher, const char *const *urls, size_t count);
// Notes that url's copy didn't load (a player's failure), so its server goes
// last for a while.
int ferry_freight_lost(FerryFetcher *fetcher, const char *url);

// A copy wanted downloaded: its key, as its app filed it.
typedef struct {
    const char *key;
} FerryFreightWanted;

// What bringing the downloads in line did.
typedef struct {
    uint64_t fetched;
    uint64_t kept; // already here, whole
    uint64_t deleted; // done with: deleted, and their copies removed
    uint64_t failed;
    uint64_t away; // left as their copies are away for now, no failure
    uint64_t no_room; // left, keeping the free-space floor
    uint64_t held; // left while held (something playing)
    bool replan; // what's kept changed as it ran (ferry_freight_recheck): download again
    FerryError failure; // why the last that failed did, else FERRY_ERROR_NONE
} FerryFreightDownloaded;

// Long, on the fetcher's own connections, so on a thread of its own: brings
// this device's downloads folder (ferry_freight_set_downloads_folder) in line
// with wanted, in the app's order, and done, the keys of copies it's done
// with: deletes those done with, and fetches the rest, each from the first of
// the copies at its key to give all of it, resumably, never past its
// size, outside the folder, or onto a hidden path, keeping the free-space
// floor; filing and recording each as fetched. A download neither wanted nor
// done with stays as it is.
const FerryFreightDownloaded *ferry_freight_download(FerryFetcher *fetcher, const FerryFreightWanted *wanted, size_t count, const char *const *done, size_t done_count);

// The download under way: its copy's key (NULL for none), and its bytes so
// far of its size.
typedef struct {
    const char *key;
    uint64_t done;
    uint64_t size;
} FerryFreightProgress;

const FerryFreightProgress *ferry_freight_progress(FerryFetcher *fetcher);
// While held (something playing, which a download would slow), no download
// begins; one under way finishes.
void ferry_freight_hold(FerryFetcher *fetcher, bool held);
// Stops the download under way at its next mebibyte (its part kept, to
// resume), and any after it, until ferry_freight_start.
void ferry_freight_stop(FerryFetcher *fetcher);
void ferry_freight_start(FerryFetcher *fetcher);
// Notes that what's kept changed (something wanted): a download under way
// stops before its next file, saying to download again (replan).
void ferry_freight_recheck(FerryFetcher *fetcher);
// Notes key (an item's, or a key above items) no longer kept: its file under
// way stops, its part deleted, and none is begun, until the download ends.
int ferry_freight_unwant(FerryFetcher *fetcher, const char *key);

// This device's own folders, served as its sources, on a port of their own
// (Ferry's answers syncs): files with byte ranges, listings, and any
// directory's INDEX (its tree, each file's size and time), made as it's asked
// for. Who may read is the app's policy's,
// asked of each request with its mount and where it came from (from, its
// address, and local, whether it's this computer's): anyone (FERRY_FREIGHT_OPEN), the library's
// devices by a folder's token (FERRY_FREIGHT_TOKEN), or no one
// (FERRY_FREIGHT_REFUSED); with no policy, a token every time. A token is
// signed by a member's device for this device and the folder (its mount, as
// /downloads/), within a day, as a header (x-ferry-token, as crawls send it)
// or in the URL (?ferry=, as copies' URLs from ferry_freight_copies carry it).
// The policy is called from the server's threads. Long, but returns once
// listening, on the port it last served on (this device's own), else any
// free port, recording where, at host (this device's, as only the app knows
// it: "hal.local"), for the library's devices. On the collection's thread.
// ferry_freight_set_folders serves others from then on, on the same port,
// requests under way finishing.
typedef struct FerryFreightServer FerryFreightServer;
typedef struct {
    const char *prefix; // the mount, as "downloads" for /downloads/
    const char *path;
} FerryFreightFolder;
typedef enum {
    FERRY_FREIGHT_OPEN = 0,
    FERRY_FREIGHT_TOKEN,
    FERRY_FREIGHT_REFUSED,
} FerryFreightAccess;
typedef FerryFreightAccess (*FerryFreightPolicy)(void *context, const char *mount, const char *from, bool local);
FerryFreightServer *ferry_freight_serve(FerryCollection *collection, const char *host, const FerryFreightFolder *folders, size_t count, FerryFreightPolicy policy, void *context);
int ferry_freight_set_folders(FerryFreightServer *server, const FerryFreightFolder *folders, size_t count);
int ferry_freight_server_port(FerryFreightServer *server);
void ferry_freight_stop_serving(FerryFreightServer *server);

#ifdef __cplusplus
}
#endif

#endif
