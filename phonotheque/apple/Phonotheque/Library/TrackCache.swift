// Tracks fetched whole for transcribing (the analyzer reads files), kept by
// FreightKit's `FileCache` in the caches folder (`com.rbrian.phonotheque/
// Tracks`, 2 GB, the least lately used going past it, a track 1 GB at
// most); a download's read where it is.

import FreightKit

enum TrackCache {
    static let shared = FileCache(directory: "com.rbrian.phonotheque/Tracks", limit: 2 << 30)
}
