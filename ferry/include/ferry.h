// Ferry, for apps to embed, in C's own types: one function per action;
// strings NUL-terminated UTF-8, arrays a pointer and a count, records and
// results structs, each result freed whole by ferry_free. A failing call
// returns NULL or -1, ferry_error saying why, per thread. A key, naming data,
// is Ferry's or a content type's; a person's or device's ID is 64 lowercase
// hex digits, a library's or collection's 32.
//
// Functions belong to the app's main thread but the long ones and those
// marked "any thread". One library serves every app, each opening its suite
// with what names it (FerryApp). Ferry carries libraries and files' records;
// what files mean, which copy to fetch, and what to keep is the app's, with
// Freight's help (freight.h): sources, copies, crawls, racing,
// downloads, and folders served.

#ifndef FERRY_H
#define FERRY_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// Handles: a suite, this device's identity and libraries for the app; a
// collection, the app's part of one library; and a reader, a collection that
// only reads, on connections of its own, for another thread, one thread at a
// time (open one per thread).
// An app, as it opens its suite: its suite's name, its service type, its
// names, and its content types' key prefixes (CONTRACT.md, Libraries and
// collections), checked as it opens. What Ferry hashes and signs is kept
// apart from other suites' and apps' by separators of the suite's name and
// the service type's ("<suite> person", "<name> batch").
typedef struct {
    const char *instance_prefix;
    const char *environment_prefix;
    const char *data_directory; // lowercase under XDG
} FerryAppStrings;
// Who writes a prefix's keys, beside membership's (keys only their owner
// writes): a person's devices, for <prefix><person>/...; a device, for
// <prefix><device>/... (each ID in 64 hex digits); or, for <prefix><hash>
// (16 hex digits of BLAKE3 over its claim field's value), the device whose
// claim stands, alone writing fields (claim among them), anyone releasing
// the claim by emptying it.
typedef enum {
    FERRY_OWNER_PERSON = 0,
    FERRY_OWNER_DEVICE,
    FERRY_OWNER_CLAIMED,
} FerryOwner;
typedef struct {
    const char *prefix; // within the app's prefixes, ending /
    FerryOwner owner;
    const char *claim; // FERRY_OWNER_CLAIMED's, else NULL
    const char *const *fields;
    size_t field_count;
} FerryOwned;
// A field renamed with the split, which migrating a build's replica from
// before it renames.
typedef struct {
    const char *from;
    const char *to;
} FerryRenamedField;
typedef struct {
    const char *suite; // reverse DNS
    const char *service_type; // as released
    FerryAppStrings strings;
    const char *const *prefixes; // its content types', each ending /
    size_t prefix_count;
    const FerryOwned *owned; // rules on some of those prefixes' keys
    size_t owned_count;
    const FerryRenamedField *renamed_fields;
    size_t renamed_count;
    // The name of the list every person has first, until renamed, as the
    // app calls it ("Watchlist").
    const char *first_list;
    // What a session's version answers: the app's build, as Ferry's build
    // module makes it (its bytes unread); NULL for none.
    const char *build;
} FerryApp;

typedef struct FerrySuite FerrySuite;
typedef struct FerryCollection FerryCollection;

// Why a call or a result's step failed; FERRY_ERROR_OTHER for the system's
// or network's. ferry_name_error names one, for display alone.
typedef enum {
    FERRY_ERROR_NONE = 0,
    FERRY_ERROR_BUSY,
    FERRY_ERROR_NO_LIBRARY,
    FERRY_ERROR_PERSON_EXISTS,
    FERRY_ERROR_WRONG_CODE,
    FERRY_ERROR_CLOSED,
    FERRY_ERROR_REMOVED,
    FERRY_ERROR_NOT_A_MEMBER,
    FERRY_ERROR_REFUSED,
    FERRY_ERROR_STALE,
    FERRY_ERROR_BAD_SIGNATURE,
    FERRY_ERROR_WRONG_RECIPIENT,
    FERRY_ERROR_PATH_TAKEN,
    FERRY_ERROR_SOURCE_EXISTS,
    FERRY_ERROR_BAD_ADDRESS,
    FERRY_ERROR_TOO_MANY,
    FERRY_ERROR_TOO_DEEP,
    FERRY_ERROR_INVALID_ARGUMENT,
    FERRY_ERROR_NO_SUCH_KEY,
    FERRY_ERROR_OUTSIDE_TYPES,
    FERRY_ERROR_TOO_LARGE,
    FERRY_ERROR_STORAGE,
    FERRY_ERROR_CANCELED,
    FERRY_ERROR_NO_ONE_REACHED,
    FERRY_ERROR_UNREACHABLE,
    FERRY_ERROR_PROTOCOL,
    FERRY_ERROR_UNKNOWN_LIBRARY,
    FERRY_ERROR_READ_ONLY,
    FERRY_ERROR_SUITE,
    FERRY_ERROR_SERVICE_TYPE,
    FERRY_ERROR_STRINGS,
    FERRY_ERROR_SHARED_PREFIX,
    FERRY_ERROR_RESERVED_PREFIX,
    FERRY_ERROR_BAD_PREFIX,
    FERRY_ERROR_OWNED_PREFIX,
    FERRY_ERROR_OUT_OF_MEMORY,
    FERRY_ERROR_OTHER,
} FerryError;

// Arguments.


typedef enum {
    FERRY_METHOD_GET = 0,
    FERRY_METHOD_HEAD,
    FERRY_METHOD_POST,
    FERRY_METHOD_PUT,
    FERRY_METHOD_DELETE,
} FerryMethod;

// What the web's checks read of a browser's request to a front-end (an app's
// own server; ferry_serve answers no browser): its method, Host, Origin,
// Sec-Fetch-Site, and Cookie headers, as sent (NULL if none), the address it
// came from, as text ("192.168.1.20", "::1"), and Ferry's request header's
// value, as sent (NULL if none).
typedef struct {
    FerryMethod method;
    const char *host;
    const char *origin;
    const char *fetch_site;
    const char *cookie;
    const char *from;
    const char *ferry_request;
} FerryWebRequest;

// Ferry's request header, which a front-end's own pages send, with this
// value, on every change (any method but GET and HEAD), a change without it
// refused (FERRY_WEB_UNMARKED): a page elsewhere can't send a header of its
// choosing without the browser asking the front-end first (CORS's
// preflight), which a front-end refuses. Its name lowercase, as HTTP/2 sends
// it.
#define FERRY_REQUEST_HEADER "x-ferry-request"
#define FERRY_REQUEST_VALUE "1"

// Results. Each pointer returned is the caller's, freed whole (what it
// points to with it) by ferry_free; strings are valid UTF-8, NULL if absent;
// an absent integer is -1.

typedef struct {
    const char *const *items;
    size_t count;
} FerryStrings;

// One field of a key, its value the content type's own bytes, and when it was
// written (wall milliseconds, by its writer's clock).
typedef struct {
    const char *name;
    const uint8_t *value;
    size_t value_len;
    int64_t written_ms;
    bool own; // this device wrote it (on its own stream or its private one)
} FerryField;
typedef struct {
    const FerryField *items;
    size_t count;
} FerryFields;

// One write of many: value set on key's field, or the field cleared if value
// is NULL (an empty value is a non-NULL value of length 0).
typedef struct {
    const char *key;
    const char *field;
    const uint8_t *value;
    size_t value_len;
} FerryWrite;

// Keys under a prefix, in order; next, to start the next page after (NULL
// at the end).
typedef struct {
    const char *const *keys;
    size_t count;
    const char *next;
} FerryPage;

// A key and its fields, as they've won.
typedef struct {
    const char *key;
    const FerryField *fields;
    size_t field_count;
} FerryEntry;

// Keys under a prefix with their fields, in order, for reading a collection in
// one pass; next, to start the next page after (NULL at the end).
typedef struct {
    const FerryEntry *entries;
    size_t count;
    const char *next;
} FerryScan;

// A value of this device's own, never synced.
typedef struct {
    const uint8_t *value;
    size_t value_len;
} FerryValue;

// A page of keys changed since a data version, in key order: next, to start
// the next page after (NULL at the end); version, the data version as of the
// page. Pass the first page's as since once the last page is read: a key
// changed while paging comes again.
typedef struct {
    long long version;
    const char *const *keys;
    size_t count;
    const char *next;
} FerryChanges;

typedef struct {
    const char *person;
    const char *device;
    bool paired; // acting as another of its person's devices
    uint32_t libraries; // how many it's in
    const char *instance; // the name it advertises its instance by
} FerryStatus;

typedef struct {
    const char *id;
    const char *name;
    uint32_t members;
} FerryLibraryInfo;
typedef struct {
    const FerryLibraryInfo *items;
    size_t count;
} FerryLibraries;

typedef struct {
    const char *person; // this device's person, as ferry_suite_status has it
    const char *device; // and this device: so an app with a library needs this alone
    const char *library;
    const char *creator; // the person who created the library, its ID of their ID
    uint32_t others;     // its person's other devices in the library, not removed
} FerryCollectionStatus;

typedef struct {
    const char *id; // in 64 hex digits
    const char *name;
    bool you;
} FerryMember;
typedef struct {
    const FerryMember *items;
    size_t count;
} FerryMembers;

// A device's class, as the device says of itself, which apps map to their
// own symbols beside its model; never a product's name, so none is added with
// each new one. FERRY_FORM_OTHER for any it isn't (a headset, a watch) or a
// device that hasn't said.
typedef enum {
    FERRY_FORM_OTHER = 0,
    FERRY_FORM_PHONE,
    FERRY_FORM_TABLET,
    FERRY_FORM_TV,
    FERRY_FORM_LAPTOP,
    FERRY_FORM_DESKTOP,
} FerryForm;

typedef struct {
    const char *id; // in 64 hex digits
    const char *name;
    bool you;
    const char *model;
    FerryForm form;
    int64_t seen_ms; // when it last synced with this device, either way; 0 if it hasn't
} FerryDevice;
typedef struct {
    const FerryDevice *items;
    size_t count;
} FerryDevices;

// How a device found nearby stands to this one, one relation at a time:
// offering to pair (so in no library yet); in a library this device is in; its
// person a member of one of them, though it isn't in it itself (a library it
// hasn't joined, or its own elsewhere); or none of these.
typedef enum {
    FERRY_RELATION_STRANGER = 0,
    FERRY_RELATION_OFFERING,
    FERRY_RELATION_OURS,
    FERRY_RELATION_MEMBER_ELSEWHERE,
} FerryRelation;

// A device found by DNS-SD or added by address.
typedef struct {
    const char *url;
    const char *device; // as this device's libraries name it, else by its host
    const char *model;
    const char *host;
    const char *person;
    const char *person_id;
    FerryRelation relation;
    bool added; // by address, else found by DNS-SD
} FerryNearby;
typedef struct {
    const FerryNearby *items;
    size_t count;
} FerryNearbyDevices;

// Where an offer to pair stands, one state at a time; code is the one shown
// while offering, else NULL.
typedef enum {
    FERRY_PAIR_IDLE = 0,
    FERRY_PAIR_OFFERING,
    FERRY_PAIR_PAIRED, // taken: the device has its person
    FERRY_PAIR_CLOSED, // stopped after too many wrong codes
} FerryPairStatus;
typedef struct {
    FerryPairStatus status;
    const char *code;
} FerryPairState;

typedef struct {
    const char *person;
    const char *device;
} FerryPaired;

// A browser paired as a device: its ID, its person, and when it was.
typedef struct {
    const char *id;
    const char *person;
    int64_t paired_ms;
} FerryBrowser;
typedef struct {
    const FerryBrowser *items;
    size_t count;
} FerryBrowsers;



typedef struct {
    const char *url;
    const char *name;
    uint64_t new_ops; // won
    uint64_t sent;
    FerryError failure; // why it failed, else FERRY_ERROR_NONE
    // Its pulls counted, as a diagnostic tells them: operations received, of
    // them won, lost (older than held), known, rejected (from a device not
    // yet admitted), refused (past a cutoff); batches, bytes; and its time.
    uint64_t received, won, lost, known, rejected, refused, batches, bytes;
    int64_t ms;
} FerrySynced;
typedef struct {
    const FerrySynced *items;
    size_t count;
} FerrySyncs;

typedef enum { FERRY_PHASE_NONE = 0, FERRY_PHASE_CRAWLING, FERRY_PHASE_SYNCING } FerryPhase;
typedef struct {
    FerryPhase phase;
    uint64_t done;
    uint64_t total;
} FerrySteps;

// A device's last progress in a key: its place there.
typedef struct {
    const char *device;
    const uint8_t *place;
    size_t place_len;
} FerryDeviceProgress;

// Progress in a key: its content type's own bytes, carried unread; this
// person's place, as their devices last wrote it, whichever wrote it (NULL
// if they've written none), when (wall ms, by its writer's clock, as an
// item was last played; 0 if none), and each device's last.
typedef struct {
    const uint8_t *place;
    size_t place_len;
    int64_t written_ms;
    const FerryDeviceProgress *devices;
    size_t device_count;
} FerryProgress;

// Who sees a list, and who changes it: its owner alone; every member
// seeing it; or every member changing its entries too.
typedef enum { FERRY_MODE_PRIVATE = 0, FERRY_MODE_SHARED = 1, FERRY_MODE_COLLABORATIVE = 2 } FerryMode;

// An entry on a list: its key (any string under the app's content types'
// prefixes, an item's or one to come), and its value, the app's own ("1",
// say), both opaque to Ferry.
typedef struct {
    const char *key;
    const char *value;
} FerryListEntry;

typedef struct {
    const char *id; // another member's, "<owner>/<id>"
    const char *name;
    const char *owner;
    const char *owner_name;
    bool mine;
    FerryMode mode;
    const FerryListEntry *entries; // in key order
    size_t entry_count;
} FerryList;
typedef struct {
    const FerryList *items;
    size_t count;
} FerryLists;

// The suite: this device's identity and libraries, for the app.

// Opening
// Opens the app's data directory and the suite's common one, the container of
// the suite's app group on Apple platforms (NULL each: its default; none on
// Apple platforms), where the suite's identity is kept, for app,
// refused if ill formed (FERRY_ERROR_SUITE, _SERVICE_TYPE, _STRINGS, or a
// prefix's), and takes in the membership batches the suite's
// other apps have left there; it may hold no library yet. service_type
// overrides the service type it advertises and browses for (a test's, kept
// apart), _ferry._tcp, never the app's, which its collections' IDs derive
// from; NULL for _ferry._tcp.
FerrySuite *ferry_open_suite(const FerryApp *app, const char *data_dir, const char *common_dir, const char *service_type);
// Stops serving and pairing; its collections must be closed first.
void ferry_close_suite(FerrySuite *suite);
// Takes in the membership batches the suite's other apps have left in the
// common directory since, as the app comes to the front.
int ferry_take_common_membership(FerrySuite *suite);
// This device's person and device, and how many libraries it's in.
const FerryStatus *ferry_suite_status(FerrySuite *suite);

// Libraries: a device may be in several; each app keeps a collection of each.
// The libraries this device is in.
const FerryLibraries *ferry_libraries(FerrySuite *suite);
// Long: libraries that list this device's person but that it hasn't joined,
// found by asking devices nearby (libraries in common).
const FerryLibraries *ferry_invitations(FerrySuite *suite);
// Accepts an invitation, joining the library, each app opening its collection
// of it.
int ferry_accept_invitation(FerrySuite *suite, const char *library);
// Creates a library, this person its first member; its ID.
const char *ferry_create_library(FerrySuite *suite, const char *name);
int ferry_name_library(FerrySuite *suite, const char *library, const char *name);
// Long: leaves a library, and each collection of it: removes this device from
// it, syncs that with the devices it reaches, and forgets it.
int ferry_leave_library(FerrySuite *suite, const char *library);
// Forget This Device: leaves every library and forgets the suite's identity,
// to pair afresh.
int ferry_forget_identity(FerrySuite *suite);

// Membership, per library.
const FerryMembers *ferry_members(FerrySuite *suite, const char *library);
int ferry_add_member(FerrySuite *suite, const char *library, const char *person_id);
// For good: a person removed comes back only as someone new.
int ferry_remove_member(FerrySuite *suite, const char *library, const char *person_id);
// This person's named devices in a library, not removed.
const FerryDevices *ferry_devices(FerrySuite *suite, const char *library);
int ferry_remove_device(FerrySuite *suite, const char *library, const char *device_id);
// Names a device or person, this one by its own ID (ferry_suite_status), in
// every library of this device's that has it.
int ferry_name_device(FerrySuite *suite, const char *device_id, const char *name);
int ferry_name_person(FerrySuite *suite, const char *person_id, const char *name);
// This device as its platform describes it, as it starts: Ferry records its
// model and class if changed, and its name and person's name if they have
// none, a generic name ("Apple TV") giving way to its host's as Bonjour
// advertises it ("Not Your AppleTV"); after its first sync, and as it
// creates or joins a library.
typedef struct {
    const char *name; // as the platform names it, generic or not
    const char *model; // an Apple identifier, or a name
    FerryForm form;
    const char *person; // its person's name, if the platform knows it; else NULL
} FerryDescription;
int ferry_describe_device(FerrySuite *suite, const FerryDescription *description);
// Long (up to about 9 seconds: 2 browsing, up to 4 resolving, and up to 3
// asking): devices found and added by address.
const FerryNearbyDevices *ferry_nearby(FerrySuite *suite);

// Pairing: a new device receives its person by a code, once in its suite.
// On a device without a person: serves pairing and advertises it as
// name, of model, with a new code.
const FerryPairState *ferry_pair_offer(FerrySuite *suite, const char *name, const char *model);
const FerryPairState *ferry_pair_state(FerrySuite *suite);
// While serving: looks for devices now, keeping a session open with each
// found or added that has none yet, over which changes arrive as they're
// made (as it does every minute besides).
void ferry_connect_now(FerrySuite *suite);
// The port an offer to pair is served on, while it's offered (for a device
// that can't find it nearby, at /pair), else -1.
int ferry_pair_port(FerrySuite *suite);
void ferry_pair_stop(FerrySuite *suite);
// Long: makes the device offering at url another of this person's, sending
// it their seed; it then joins each of their libraries.
const FerryPaired *ferry_pair_own_device(FerrySuite *suite, const char *url, const char *code);
// Long: gives the device offering at url a new person of its own, sending no
// seed, and adds that person to library.
const FerryPaired *ferry_pair_new_person(FerrySuite *suite, const char *library, const char *url, const char *code);
// Pairs the browser showing code as this person's, its pairing begun by a
// front-end of the suite's on this device (ferry_begin_browser_pairing). Every
// app's front-end of the suite on this host takes the one pairing.
int ferry_pair_browser(FerrySuite *suite, const char *code);
const FerryBrowsers *ferry_browsers(FerrySuite *suite);
int ferry_forget_browser(FerrySuite *suite, const char *id);

// The web, for a front-end's server: any thread. ferry_check_web makes the
// web's checks of a browser's request before the front-end answers it: by its
// host, by its origin and Ferry's request header if it changes anything, then
// by its browser, on this device or paired (person, then, in hex; NULL for
// this device's). ferry_begin_browser_pairing begins pairing the browser that
// sent request (FERRY_ERROR_REFUSED by its host, origin, or a missing request
// header, as it's a change): the code to show it, and the
// Set-Cookie header's value to answer with. ferry_browser_state says where the
// browser whose Cookie header this is stands, or -1.
typedef enum {
    FERRY_WEB_ALLOWED = 0,
    FERRY_WEB_HOST, // a host name another site could take
    FERRY_WEB_CROSS_SITE, // a change from another site's page
    FERRY_WEB_UNPAIRED, // a browser neither on this device nor paired
    FERRY_WEB_UNMARKED, // a change without Ferry's request header
} FerryWebVerdict;
typedef struct {
    FerryWebVerdict verdict;
    const char *person;
} FerryWebCheck;
typedef struct {
    const char *code;
    const char *set_cookie;
} FerryBrowserPairing;
typedef enum {
    FERRY_BROWSER_NONE = 0,
    FERRY_BROWSER_WAITING,
    FERRY_BROWSER_PAIRED,
} FerryBrowserState;
const FerryWebCheck *ferry_check_web(FerrySuite *suite, const FerryWebRequest *request);
const FerryBrowserPairing *ferry_begin_browser_pairing(FerrySuite *suite, const FerryWebRequest *request);
int ferry_browser_state(FerrySuite *suite, const char *cookie);

// Serving, long, returning once listening.
// Serves devices: the libraries' memberships and the app's collections, and
// invitations, advertised by DNS-SD, as devices find each other by it, on
// the port it last served on (kept in its data directory), else, or if it's
// taken, any free port; the port. Serving already, it goes on as it is.
// (Folders are Freight's server's, freight_serve.) A session's
// version answers the app's build (FerryApp's build). No browser: those go
// to the app's front-end, which makes the web's checks (ferry_check_web).
int ferry_serve(FerrySuite *suite);
void ferry_stop_serving(FerrySuite *suite);

// A collection: the app's part of one library.

// Opening
// The app's collection of library, joined or created as needed.
FerryCollection *ferry_open_collection(FerrySuite *suite, const char *library);
void ferry_close_collection(FerryCollection *collection);
const FerryCollectionStatus *ferry_collection_status(FerryCollection *collection);
// A digest of everything the collection holds, as it's won, in hex: two
// devices synced alike hold the same.
const char *ferry_digest(FerryCollection *collection);
// Devices added by address, as found nowhere nearby (over a VPN, on another
// network), kept on this device alone: added and forgotten (each returning
// its base URL, as kept), and listed.
const char *ferry_add_device_address(FerryCollection *collection, const char *url);
const char *ferry_forget_device_address(FerryCollection *collection, const char *url);
const FerryPage *ferry_device_addresses(FerryCollection *collection);
// Any thread: how far a sync running has come (FERRY_PHASE_SYNCING, its
// devices), else no phase.
FerrySteps ferry_steps(FerryCollection *collection);

// Data inline: a content type's small values, one field of a key at a time,
// under its content types' prefixes, values its own bytes (a key and field at
// most 64 KiB, a value 4 MiB, a batch 16 MiB). The private ones are this
// person's, on this device's private stream: their keys are relative
// (s/hal/03-daisy, under the content type's prefixes as any key), Ferry
// storing them under private/<person>/ itself, so no app builds a person's
// prefix; what they return is relative too.
int ferry_set_field(FerryCollection *collection, const char *key, const char *field, const uint8_t *value, size_t value_len);
int ferry_clear_field(FerryCollection *collection, const char *key, const char *field);
// Writes many fields as one signed batch, waiting on the writer once: all or
// none, here and on every device, which takes a batch whole. At most a batch's
// worth (1,024 writes, 16 MiB), else FERRY_ERROR_TOO_LARGE; an import larger
// calls again, each call atomic, not the whole.
int ferry_write_fields(FerryCollection *collection, const FerryWrite *writes, size_t count);
// A key's fields, as they've won.
const FerryFields *ferry_get_fields(FerryCollection *collection, const char *key);
// Keys under prefix, after after if given, at most limit.
const FerryPage *ferry_keys(FerryCollection *collection, const char *prefix, const char *after, uint32_t limit);
// A page of keys changed since data version since (0 for all), private ones
// among them, after after if given, at most limit (0 for none, one page): poll it, and reload what
// changed. A key changed while paging comes again next poll.
const FerryChanges *ferry_changes(FerryCollection *collection, long long since, const char *after, uint32_t limit);
// A number that changes as another connection (a sync, a long operation's,
// another app's) commits to the collection, so an app knows to read again;
// cheap enough to poll. -1 on failure.
long long ferry_data_version(FerryCollection *collection);
// The same of its library's membership (members, their devices, and
// names), so an app rereads them as they change. -1 on failure.
long long ferry_membership_version(FerryCollection *collection);
int ferry_set_private_field(FerryCollection *collection, const char *key, const char *field, const uint8_t *value, size_t value_len);
int ferry_clear_private_field(FerryCollection *collection, const char *key, const char *field);
int ferry_write_private_fields(FerryCollection *collection, const FerryWrite *writes, size_t count);
const FerryFields *ferry_get_private_fields(FerryCollection *collection, const char *key);
const FerryPage *ferry_private_keys(FerryCollection *collection, const char *prefix, const char *after, uint32_t limit);
// Keys under prefix with their fields, after after if given, at most limit: a
// collection read in one pass, not a call per key. With fields (field_count of
// them), only fields beginning one (copy fields' held:, art), and only keys
// with one; with none, all. Ferry's fields on a content type's keys (its
// copy fields) come as any.
const FerryScan *ferry_scan(FerryCollection *collection, const char *prefix, const char *const *fields, size_t field_count, const char *after, uint32_t limit);
const FerryScan *ferry_scan_private(FerryCollection *collection, const char *prefix, const char *const *fields, size_t field_count, const char *after, uint32_t limit);
// This device's own: values never synced, under keys of the app's choosing
// (downloads' state, a listing kept for the next crawl), each at most a
// value's limit. ferry_get_local fails FERRY_ERROR_NO_SUCH_KEY for none.
int ferry_set_local(FerryCollection *collection, const char *key, const uint8_t *value, size_t value_len);
const FerryValue *ferry_get_local(FerryCollection *collection, const char *key);
int ferry_remove_local(FerryCollection *collection, const char *key);
const FerryPage *ferry_local_keys(FerryCollection *collection, const char *prefix, const char *after, uint32_t limit);
// The device that wrote key's field as it's won (its ID in hex);
// FERRY_ERROR_NO_SUCH_KEY if none's held.
const char *ferry_field_writer(FerryCollection *collection, const char *key, const char *field);
// The person whose device wrote key's field as it's won, by that device's
// certificate, never by what the value says (their ID in hex); a content type
// telling who wrote what (an edit's "by Avery") names them by ferry_members.
// FERRY_ERROR_NO_SUCH_KEY if none's held, or its writer is certified by none.
const char *ferry_field_author(FerryCollection *collection, const char *key, const char *field);
// How many keys hold each field (not empty) beginning prefix (as "held:",
// copy fields, a source's copies), by name, in order.
typedef struct {
    const char *field;
    uint64_t count;
} FerryFieldCount;
typedef struct {
    const FerryFieldCount *items;
    size_t count;
} FerryFieldCounts;
const FerryFieldCounts *ferry_count_fields(FerryCollection *collection, const char *prefix);
// A reader of this collection: the same, on connections of its own, its
// writes refused (FERRY_ERROR_READ_ONLY), for reading off the thread that uses
// this one, by one thread at a time (open one per thread), never waiting on a
// writer; every collection read takes it. Each call reads one consistent
// state; pages of one scan may span commits, so a view built from them
// follows ferry_changes to catch up. ferry_close_collection it.
FerryCollection *ferry_open_reader(FerryCollection *collection);

// Signed requests: bytes Ferry leaves unread (a request a layer over it
// sends), signed as this device for another (recipient, its ID in hex), now,
// in this collection, as FERRY_SIGNED_LEN bytes: the device's ID (32), its
// certificate (96), the time (8, Unix milliseconds, little-endian), and the
// signature (64), over the suite's "<suite> signed", the collection's ID, the
// recipient's ID, the time, and the bytes. ferry_sign is any thread's.
// ferry_check_signed says who signed one for this device: a member's device,
// not removed, within ten minutes of now; FERRY_ERROR_BAD_SIGNATURE,
// FERRY_ERROR_STALE, or FERRY_ERROR_NOT_A_MEMBER if not. Ferry keeps none it
// has checked, so one seen (over plain HTTP, say) can be sent again while
// fresh: one alone mustn't authorize a change, only a read (as Freight's
// folder tokens are reused on purpose within their day), unless the app
// keeps those it has taken.
#define FERRY_SIGNED_LEN 200
typedef struct {
    const char *device; // IDs in hex
    const char *person;
} FerrySigner;
int ferry_sign(FerryCollection *collection, const char *recipient, const uint8_t *bytes, size_t len, uint8_t *out);
const FerrySigner *ferry_check_signed(FerryCollection *collection, const uint8_t *signed_request, const uint8_t *bytes, size_t len);

// Long, and any thread's, beside the collection's own, each on connections of
// its own: syncs the collection, and its library's membership, with every
// device found.
const FerrySyncs *ferry_sync(FerryCollection *collection);
const FerrySynced *ferry_sync_with(FerryCollection *collection, const char *url);
// As sync, with the devices the last one found, without looking.
const FerrySyncs *ferry_sync_recent(FerryCollection *collection);

// This person's progress and lists.
// Progress is its content type's own bytes, carried unread: this person's
// place in key, set.
int ferry_set_progress(FerryCollection *collection, const char *key, const uint8_t *place, size_t place_len);
const FerryProgress *ferry_progress(FerryCollection *collection, const char *key);
int ferry_clear_progress(FerryCollection *collection, const char *key);
// This person's lists, then other members' shared and collaborative ones,
// by name.
const FerryLists *ferry_lists(FerryCollection *collection);
// A new list's ID.
const char *ferry_create_list(FerryCollection *collection, const char *name);
int ferry_rename_list(FerryCollection *collection, const char *id, const char *name);
int ferry_remove_list(FerryCollection *collection, const char *id);
// Puts an entry on one of this person's lists, or another member's
// collaborative one (its id, "<owner>/<id>"), its value the app's, or takes
// it off (an empty value).
int ferry_set_list_entry(FerryCollection *collection, const char *id, const char *key, const char *value);
// Shares one of this person's lists with every member (FERRY_MODE_SHARED, to
// see; FERRY_MODE_COLLABORATIVE, to change its entries too), or makes it
// theirs alone again; its entries, as they read, kept.
int ferry_set_list_mode(FerryCollection *collection, const char *id, FerryMode mode);

// Ferry's version, as its builder stamped it; static, never freed.
const char *ferry_version(void);

// Frees a result, and all it points to; NULL is taken.
void ferry_free(const void *result);

// Why the last call on this thread failed, and its error's name (static),
// the system's or network's own for FERRY_ERROR_OTHER.
FerryError ferry_error(void);
const char *ferry_error_name(void);
// Records why a call of a library built on Ferry's (Freight's)
// failed, as ferry_error and ferry_error_name then say: error, and its name
// (static), which an error Ferry numbers takes from it: FERRY_ERROR_OTHER
// with any error's name, an app's own beside Ferry's.
void ferry_set_error(FerryError error, const char *name);

// An error's name, for display alone (static): "Busy" for FERRY_ERROR_BUSY;
// "Other" for FERRY_ERROR_OTHER, "" for FERRY_ERROR_NONE, and NULL for a
// number no FerryError has.
const char *ferry_name_error(int error);

#ifdef __cplusplus
}
#endif

#endif
