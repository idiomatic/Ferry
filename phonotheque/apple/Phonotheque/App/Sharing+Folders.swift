// This Mac's folders, served as the library's sources (Freight's folder
// server, beside Ferry's, on a port of its own), with its downloads at
// /downloads/ and its transcripts at /transcripts/ (a source of its own,
// added as it's first served, so the library's devices read and download
// the transcripts this Mac makes): each at /<its name>/, by this device's
// port-free address (`pqdevice://<device>/<name>/`), so a new port is one
// field, not every copy written again; to anyone on its network reaching
// the port, by a host no other site can take (no policy), or to this Mac
// alone (`sharingFolders`, Settings › Sources). Kept, by library, in this Mac's
// preferences, as Cinematheque keeps its own.

import CFerry
import CPhonotheque
import Foundation
#if os(macOS)
import SystemConfiguration
#endif

/// A folder this Mac serves: its mount (`/<prefix>/`), its path, and its
/// source's address.
struct Folder: Codable, Equatable {
    let prefix: String
    let path: String
    let url: String

    /// As people read it: its own name.
    var name: String { URL(fileURLWithPath: path).lastPathComponent }
}

extension Sharing {
    /// Where this Mac's downloads are served, beside its folders.
    static let downloadsPrefix = "downloads"
    /// Where this Mac's transcripts are served, beside its folders.
    static let transcriptsPrefix = "transcripts"

    private var foldersKey: String { "folders-" + (status?.library ?? "") }

    /// The folders, read once a library.
    func loadFolders() {
        guard loadedFoldersKey != foldersKey else { return }
        loadedFoldersKey = foldersKey
        folders = UserDefaults.standard.data(forKey: foldersKey).flatMap { try? JSONDecoder().decode([Folder].self, from: $0) } ?? []
    }

    func saveFolders() {
        UserDefaults.standard.set(try? JSONEncoder().encode(folders), forKey: foldersKey)
    }

    /// The folder a source serves from this Mac, if it's one.
    func folder(of source: Source) -> Folder? {
        loadFolders()
        return folders.first { $0.url == source.url }
    }

    /// Serves a folder of this Mac as a source, adds it, and looks for
    /// books in it. Refused, saying why, if it holds the downloads folder or
    /// is in it.
    func addFolder(_ path: String) async {
        loadFolders()
        if let refusal = downloadsRefusal(path) { return say(refusal) }
        let transcripts = Transcript.folder.path
        if Self.overlap(path, transcripts) {
            return say("That folder \(path.hasPrefix(transcripts) ? "is in" : "holds") this Mac's transcripts folder, served already: choose another.")
        }
        guard !folders.contains(where: { Self.overlap($0.path, path) }) else {
            return say("That folder is served already, or holds or is in one that is.")
        }
        // Its own name, whole, as its address's path (encoded); nothing
        // hidden, as the server serves nothing starting with a dot.
        let name = URL(fileURLWithPath: path).lastPathComponent.trimmingCharacters(in: CharacterSet(charactersIn: "."))
        let base = name.isEmpty ? "Folder" : name
        var prefix = base
        var n = 2
        while folders.contains(where: { $0.prefix == prefix }) || prefix == Self.downloadsPrefix || prefix == Self.transcriptsPrefix {
            prefix = "\(base) \(n)"
            n += 1
        }
        guard let url = served(prefix) else { return }
        folders.append(Folder(prefix: prefix, path: path, url: url))
        saveFolders()
        serveFolders()
        change("add the folder") { try library.addServer(url, skips: []) }
        await refresh()
    }

    /// A prefix's address, by this device: `pqdevice://<device>/<prefix>/`.
    func served(_ prefix: String) -> String? {
        let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        guard let device = status?.device, let encoded = prefix.addingPercentEncoding(withAllowedCharacters: unreserved) else { return nil }
        return "pqdevice://\(device)/\(encoded)/"
    }

    /// What the transcripts folder's source is called, as its address
    /// (`/transcripts/`) can't put it: "hal › Transcripts".
    static let transcriptsName = "Transcripts"

    /// The transcripts folder's source, added if it isn't (as it's first
    /// served, or after it was removed), and named `transcriptsName` if it
    /// isn't, so every device shows it so; true if it was added now.
    @discardableResult
    func keepTranscriptsSource() -> Bool {
        guard hasLibrary, let url = served(Self.transcriptsPrefix) else { return false }
        var added = false
        if !library.sources().contains(where: { $0.url == url }) {
            change("serve this Mac's transcripts") { try library.addServer(url, skips: []) }
            added = true
        }
        if let source = library.sources().first(where: { $0.url == url }), source.path.last != Self.transcriptsName {
            change("name this Mac's transcripts") { try library.nameSource(source.id, Self.transcriptsName) }
        }
        return added
    }

    /// Stops serving a folder, and removes its source.
    func removeFolder(_ folder: Folder, source: String) {
        change("remove it") { try library.removeSource(source) }
        folders.removeAll { $0.prefix == folder.prefix }
        saveFolders()
        serveFolders()
    }

    /// Why `path` can't be served, if it holds this Mac's downloads folder
    /// or is in it.
    func downloadsRefusal(_ path: String) -> String? {
        guard let dir = downloads?.dir, Self.overlap(path, dir) else { return nil }
        return "That folder \(path.hasPrefix(dir) ? "is in" : "holds") this Mac's downloads folder: choose another."
    }

    /// Whether two folders are one, or one holds the other.
    static func overlap(_ a: String, _ b: String) -> Bool {
        let x = URL(fileURLWithPath: a).standardizedFileURL.path + "/", y = URL(fileURLWithPath: b).standardizedFileURL.path + "/"
        return x.hasPrefix(y) || y.hasPrefix(x)
    }

    /// Serves this Mac's folders, downloads, and transcripts on Freight's
    /// port, where Freight records it's reached (this Mac's name on the
    /// network): shared, to anyone on its network, as a NAS's; else to this
    /// Mac alone, at loopback, other devices finding them away. Changed in
    /// place if served already to the same, so a crawl under way finishes;
    /// served again to change whom.
    func serveFolders() {
        #if os(macOS)
        guard hasLibrary, let collection = library.collection else { return }
        let audience = sharingFolders ? FREIGHT_NETWORK : FREIGHT_THIS_DEVICE
        if let server = foldersServer, foldersAudience != audience {
            freight_stop_serving(server)
            foldersServer = nil
        }
        loadFolders()
        var mounts = folders.map { ($0.prefix, $0.path) }
        if let dir = downloads?.dir {
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            mounts.append((Self.downloadsPrefix, dir))
        }
        try? FileManager.default.createDirectory(at: Transcript.folder, withIntermediateDirectories: true)
        mounts.append((Self.transcriptsPrefix, Transcript.folder.path))
        let strings = mounts.flatMap { [strdup($0.0)!, strdup($0.1)!] }
        defer { strings.forEach { free($0) } }
        let cFolders = mounts.indices.map { FreightFolder(prefix: strings[2 * $0], path: strings[2 * $0 + 1]) }
        if let server = foldersServer {
            if freight_set_folders(server, cFolders, cFolders.count) != 0 { say("Couldn't serve this Mac's folders: \(reason(CoreError())).") }
            return
        }
        guard let server = freight_serve(collection, Self.localHost, cFolders, cFolders.count, audience, nil, nil) else {
            return say("Couldn't serve this Mac's folders: \(reason(CoreError())).")
        }
        let changedAudience = foldersAudience != audience
        foldersServer = server
        foldersAudience = audience
        keepTranscriptsSource()
        // Where its own folders are reached now (loopback, or its name),
        // which `Reach` lets in, and its books' copies with them.
        if changedAudience {
            reach(library.sources())
            reread()
            changed?()
        }
        #endif
    }

    /// Where whether this Mac's folders are shared is kept.
    static let sharingFoldersKey = "sharingFolders"

    func stopServingFolders() {
        if let server = foldersServer { freight_stop_serving(server) }
        foldersServer = nil
    }

    #if os(macOS)
    /// This Mac's name on the network, as Freight records it's reached.
    static var localHost: String {
        let name = SCDynamicStoreCopyLocalHostName(nil) as String? ?? ProcessInfo.processInfo.hostName
        return name.hasSuffix(".local") ? name : name + ".local"
    }
    #endif
}
