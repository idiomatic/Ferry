// Ferry's Freight, in C's own types, as ferry.h: sources and their
// copies, as the app files them (freight_file_copies); crawling sources'
// listings for the app to file; copy racing; downloads, as the app wants
// them; and folders served. Its library, libfreight.a, links beside
// libferry.a; its results are freed by ferry_free, and a failing call says
// why through ferry_error.

#ifndef FREIGHT_H
#define FREIGHT_H

#include "ferry.h"

#ifdef __cplusplus
extern "C" {
#endif

// An app, as Freight takes it: its names that only Freight uses.
typedef struct FreightApp {
    // A device's own source's URL scheme ("haldevice", for
    // haldevice://<device>/<path>/), which sources' IDs hash, so never changed
    // once released: a lowercase letter, then lowercase letters, digits, +, -,
    // and ., never http or https.
    const char *device_scheme;
} FreightApp;
// Freight over a collection or a reader (ferry_open_reader), with its app,
// checked and copied: what the calls that resolve or add sources take, on
// that collection's thread. Detached before its collection closes; NULL for
// an app ill formed (FERRY_ERROR_INVALID_ARGUMENT).
typedef struct Freight Freight;
Freight *freight_attach(FerryCollection *collection, const FreightApp *app);
void freight_detach(Freight *freight);

// Sources and copies: their records, kept in the app's collection.

typedef struct {
    const char *dir; // relative to its source; empty for all of it
    int64_t since_ms;
} FreightUnavailable;

// What serves a source: a server (a NAS's HTTP or WebDAV), a device's own
// folder, or a device's downloads (served, never crawled).
typedef enum {
    FREIGHT_SOURCE_SERVER = 0,
    FREIGHT_SOURCE_DEVICE_FOLDER,
    FREIGHT_SOURCE_DOWNLOADS,
} FreightSourceOrigin;

// One of a source's settings that's its app's: a field Ferry stores and
// syncs unread, empty as none.
typedef struct {
    const char *name;
    const char *value;
} FreightSetting;
// How this device's last crawl of a source went, kept on this device alone
// (never synced) across launches: none yet; crawled; away (its device not
// saying where it serves, or not answering: no failure); failed; or declined,
// its app choosing not to crawl it, for a reason the app gives (last_cause).
// A crawl skipping it as due (crawled lately, Manually) leaves it as it was.
typedef enum {
    FREIGHT_LAST_NONE = 0,
    FREIGHT_LAST_CRAWLED,
    FREIGHT_LAST_AWAY,
    FREIGHT_LAST_FAILED,
    FREIGHT_LAST_DECLINED,
} FreightLastCrawl;
typedef struct {
    const char *id;
    const char *url;
    const char *name; // what its owner calls it (freight_name_source), else empty
    FreightSourceOrigin origin;
    const char *address; // where it's reached now, once its device says
    const char *const *path; // segments, shown joined
    size_t path_count;
    const char *owner; // the device that wrote it
    const FreightSetting *settings; // its app's, set
    size_t setting_count;
    uint64_t copies;
    const FreightUnavailable *unavailable;
    size_t unavailable_count;
    FreightLastCrawl last;
    uint64_t last_ms; // when, wall-clock; 0 with FREIGHT_LAST_NONE
    FerryError last_failure; // FREIGHT_LAST_FAILED's, else FERRY_ERROR_NONE
    const char *last_cause; // FREIGHT_LAST_FAILED's cause by name, for display alone ("NotFound"), or FREIGHT_LAST_DECLINED's reason, its app's error by name ("UnknownSetting"), else empty
} FreightSource;
typedef struct {
    const FreightSource *items;
    size_t count;
} FreightSources;

// A copy: a file at a source.
typedef struct {
    const char *key; // as its app filed it
    const char *source; // its source's ID
    const char *url; // where it's fetched from now, by a range request or a player
    const char *path; // relative to its source, to show where it is
    uint64_t size;
    const char *mtime; // when the file was last modified, as its source's listing said, or empty
    bool unavailable; // out of reach for now, kept till it returns
} FreightCopy;
typedef struct {
    const FreightCopy *items;
    size_t count;
} FreightCopies;

// A file of a source, as a crawl listed it.
typedef struct {
    const char *path; // relative to its source
    uint64_t size;
    const char *mtime; // as the listing gave it, or empty
} FreightFile;
// What a crawl of a source listed, by paths relative to it: its files, and
// its directories (no trailing /), by which Freight tells one unavailable
// (listed, holding nothing) from one gone. Freight's crawls make
// it.
typedef struct {
    const FreightFile *files;
    size_t file_count;
    const char *const *dirs;
    size_t dir_count;
} FreightListing;


// A file filed as a copy: its path, and the key its copy is filed at, as its
// app names it (a variant whatever its key says, read by none here).
typedef struct {
    const char *path;
    const char *key;
} FreightCopyRecord;
// What filing changed.
typedef struct {
    uint64_t added;
    uint64_t changed;
    uint64_t removed;
    uint64_t kept_unavailable; // under unavailable folders, kept
} FreightFiled;

// Sources and copies. Every call is on its collection's thread; on a
// reader's, the reader's.
const FreightSources *freight_sources(Freight *freight);
// Adds a source as typed (trimmed of spaces, tabs, and line breaks,
// percent-encoded, ending in /, as the command line's), with its app's
// settings (setting_count of them).
int freight_add_source(Freight *freight, const char *url, const FreightSetting *settings, size_t setting_count);
// Begins moving a source (by ID or URL) to url, as typed: adds url with the
// source's settings and name, refusing an address already a source's, the
// source's own included, however typed (scheme and host in any case, a
// scheme's own port or none) (FERRY_ERROR_SOURCE_EXISTS), so no other source is
// overwritten or, after a failed crawl, removed. The app then crawls url
// afresh and removes the old source once that reached it, else url's.
int freight_add_moved_source(Freight *freight, const char *source, const char *url);
// Sets some of a source's app's settings, an empty one as none.
int freight_set_source_settings(Freight *freight, const char *source, const FreightSetting *settings, size_t setting_count);
// Names a source as its owner calls it; only its owner's counts.
int freight_name_source(Freight *freight, const char *source, const char *name);
int freight_remove_source(Freight *freight, const char *source);
// This device's downloads: the folder (path) Freight keeps them in,
// served as this device's downloads source at /downloads/ (among the folders
// freight_serve is given), never crawled, its copies filed as each download is
// done.
const FreightSource *freight_set_downloads_folder(Freight *freight, const char *path);
// Files one copy of this device's downloads source, as it's never crawled to
// file whole: record a done download, its path in the folder, with its size
// and time as the folder has them. freight_unfile_download removes the copy at
// path, once its file's deleted.
int freight_file_download(Freight *freight, const FreightCopyRecord *record);
int freight_unfile_download(Freight *freight, const char *path);
// Removes an unavailable directory's copies.
int freight_remove_unavailable(Freight *freight, const char *source, const char *dir);
// The copies filed at key and under it, as the app filed them, each with its
// key and its URL resolved (a device's folder at the address it serves now),
// to play, fetch, or show where it is.
const FreightCopies *freight_copies(Freight *freight, const char *key);
// Files a source's copies, as the app parsed a crawl's listing (Freight's):
// each record a listed file (its path) as a copy at its key.
// Copies the source held and no
// record names are removed, but under its unavailable folders, and the source
// is noted crawled (freight_mark_crawled). Call it once with every
// record of a crawl, else copies not named go.
const FreightFiled *freight_file_copies(Freight *freight, const char *source, const FreightListing *listing, const FreightCopyRecord *records, size_t count);

// Crawling's schedule, which crawls keep to.
// Notes that this device crawled source whole now, so others that sync needn't
// again soon, as freight_file_copies does.
int freight_mark_crawled(Freight *freight, const char *source);
// Hours between crawls not asked for, for every device; 0 for only when asked.
// Up to a year (8760) is taken, more read as the default (24); apps offer 0,
// 1, 3, 24, or 168.
int freight_set_crawl_interval(FerryCollection *collection, uint32_t hours);
// The hours between crawls not asked for, for every device (0 for only when
// asked), or -1.
int freight_crawl_interval(FerryCollection *collection);
// Removes device's downloads source, as the device is removed from the library
// (ferry_remove_device): no one would serve it again.
int freight_forget_device(Freight *freight, const char *device);

// How a source's crawl went: crawled; skipped, with why beside it; or failed,
// with its failure beside it.
typedef enum {
    FREIGHT_CRAWL_CRAWLED = 0,
    FREIGHT_CRAWL_SKIPPED,
    FREIGHT_CRAWL_FAILED,
} FreightCrawlOutcome;

// Why a crawl skipped a source: crawled lately, crawls only when asked, a
// device's downloads, or its device away (not saying where it serves, or
// not answering).
typedef enum {
    FREIGHT_SKIPPED_LATELY = 0,
    FREIGHT_SKIPPED_MANUAL,
    FREIGHT_SKIPPED_DOWNLOADS,
    FREIGHT_SKIPPED_AWAY,
} FreightSkipped;

// A source's crawl, and, crawled, what it listed, for the app to parse and
// file (freight_file_copies).
typedef struct {
    const char *source;
    const char *url;
    FreightCrawlOutcome outcome;
    FreightSkipped skipped; // FREIGHT_CRAWL_SKIPPED's; else ignored
    FerryError failure; // FREIGHT_CRAWL_FAILED's; else FERRY_ERROR_NONE
    FreightListing listing;
    uint64_t crawl_ms;
    uint64_t requests;
    uint64_t reused; // directories unchanged since the last crawl, not listed again
} FreightCrawled;
typedef struct {
    const FreightCrawled *items;
    size_t count;
} FreightCrawls;

// Long: crawls every source a device here can reach, a device's downloads
// aside, as asked for: every directory listed afresh, so a file rewritten in
// place (retagged), its directory's time unchanged, is seen.
const FreightCrawls *freight_crawl(Freight *freight);
// As freight_crawl, for a refresh not asked for: only sources due, reusing
// the last crawl's listings of directories whose files' times are unchanged.
const FreightCrawls *freight_crawl_due(Freight *freight);
// Long: crawls one source, by ID or URL, as it comes or goes, reusing as
// freight_crawl_due does.
const FreightCrawled *freight_crawl_source(Freight *freight, const char *source);

// Racing and downloads, for Freight's collection, on connections of its own:
// which servers didn't answer lately, and the download under way. Opened on
// the collection's thread, the Freight given not kept; then any thread, but
// freight_download.
typedef struct FreightFetcher FreightFetcher;

FreightFetcher *freight_open(Freight *freight);
void freight_close(FreightFetcher *fetcher);

typedef struct {
    const char *const *items;
    size_t count;
} FreightUrls;

// Long (a second and a half at most): urls, one item's copies, in the order
// to try them: those whose servers answer first, fastest first, those that
// didn't answer lately last; one of another device's sources at this
// device's own network (loopback, link-local) asked nothing, last.
const FreightUrls *freight_race(FreightFetcher *fetcher, const char *const *urls, size_t count);
// Notes that url's copy didn't load (a player's failure), so its server goes
// last for a while.
int freight_lost(FreightFetcher *fetcher, const char *url);

// A copy wanted downloaded: its key, as its app filed it.
typedef struct {
    const char *key;
} FreightWanted;

// What bringing the downloads in line did.
typedef struct {
    uint64_t fetched;
    uint64_t kept; // already here, whole
    uint64_t deleted; // done with: deleted, and their copies removed
    uint64_t failed;
    uint64_t away; // left as their copies are away for now, no failure
    const char *away_source; // the source the last of those waits on (its first copy's ID), else NULL
    uint64_t no_room; // left, keeping the free-space floor
    uint64_t held; // left while held (something playing)
    bool replan; // what's kept changed as it ran (freight_recheck): download again
    FerryError failure; // why the last that failed did, else FERRY_ERROR_NONE
    // Which that was: its copy's key (NULL for none, as a wanted key with no
    // copy's), and its path in the downloads folder (NULL for none, or one
    // not fit to fetch to); for FERRY_ERROR_PATH_TAKEN, the file in the way,
    // of another size, which isn't replaced, as it isn't a download of its.
    const char *failed_key;
    const char *failed_path;
} FreightDownloaded;

// Long, on the fetcher's own connections, so on a thread of its own: brings
// this device's downloads folder (freight_set_downloads_folder) in line
// with wanted, in the app's order, and done, the keys of copies it's done
// with: deletes those done with, and fetches the rest, each from the first of
// the copies at its key to give all of it, resumably, never past its
// size, outside the folder, or onto a hidden path, keeping the free-space
// floor; filing and recording each as fetched. A download neither wanted nor
// done with stays as it is.
const FreightDownloaded *freight_download(FreightFetcher *fetcher, const FreightWanted *wanted, size_t count, const char *const *done, size_t done_count);

// The download under way: its copy's key (NULL for none), and its bytes so
// far of its size.
typedef struct {
    const char *key;
    uint64_t done;
    uint64_t size;
} FreightProgress;

const FreightProgress *freight_progress(FreightFetcher *fetcher);
// While held (something playing, which a download would slow), no download
// begins; one under way finishes.
void freight_hold(FreightFetcher *fetcher, bool held);
// Stops the download under way at its next mebibyte (its part kept, to
// resume), and any after it, until freight_start.
void freight_stop(FreightFetcher *fetcher);
void freight_start(FreightFetcher *fetcher);
// Notes that what's kept changed (something wanted): a download under way
// stops before its next file, saying to download again (replan).
void freight_recheck(FreightFetcher *fetcher);
// Notes key (an item's, or a key above items) no longer kept: its file under
// way stops, its part deleted, and none is begun, until the download ends.
int freight_unwant(FreightFetcher *fetcher, const char *key);

// Free space for downloads, read by the app from now on (NULL: by the
// system's statfs again, on macOS and Linux alone): reader(path) gives the
// free bytes on the volume holding path, negative if unknown; called from
// whichever thread reconciles or reports. iOS's apps give
// volumeAvailableCapacityForImportantUsage, counting what iOS would purge.
typedef int64_t (*FreightFreeSpace)(const char *path);
void freight_read_free_space(FreightFreeSpace reader);

// This device's own folders, served as its sources, on a port of their own
// (Ferry's answers syncs): files with byte ranges, listings, and any
// directory's INDEX (its tree, each file's size and time), made as it's asked
// for. Who may read: anyone reaching the port, as a NAS's folders are, by a
// Host no other site can take (an address, localhost, this computer's own
// name, or host below), so a site rebinding its name to this device can't
// read them through a browser; then as the app's policy says, asked of each
// request with its mount and where it came from (from, its address, and
// local, whether it's this computer's): anyone (FREIGHT_OPEN) or no one
// (FREIGHT_REFUSED); with no policy, anyone.
// The policy is called from the server's threads. Served to its network
// (FREIGHT_NETWORK), every address bound, as a NAS's; or to this device
// alone (FREIGHT_THIS_DEVICE), loopback bound, so other devices can't
// connect and see its sources away, as when the app's closed, while this
// device reaches them at loopback (sources' address); served again (stop,
// then serve) to change it. Long, but returns once listening, on the port
// it last served on (this device's own), else any free port, recording
// where, at host (this device's, as only the app knows it: "hal.local"),
// for the library's devices. On the collection's thread.
// freight_set_folders serves others from then on, on the same port,
// requests under way finishing.
typedef struct FreightServer FreightServer;
typedef struct {
    const char *prefix; // the mount, as "downloads" for /downloads/
    const char *path;
} FreightFolder;
typedef enum {
    FREIGHT_OPEN = 0,
    FREIGHT_REFUSED,
} FreightAccess;
typedef FreightAccess (*FreightPolicy)(void *context, const char *mount, const char *from, bool local);
typedef enum {
    FREIGHT_NETWORK = 0,
    FREIGHT_THIS_DEVICE,
} FreightAudience;
FreightServer *freight_serve(FerryCollection *collection, const char *host, const FreightFolder *folders, size_t count, FreightAudience audience, FreightPolicy policy, void *context);
int freight_set_folders(FreightServer *server, const FreightFolder *folders, size_t count);
int freight_server_port(FreightServer *server);
void freight_stop_serving(FreightServer *server);

#ifdef __cplusplus
}
#endif

#endif
