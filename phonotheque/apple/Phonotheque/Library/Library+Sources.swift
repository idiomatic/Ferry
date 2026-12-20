// Freight's sources (freight.h), on the library's collection: servers
// added by address, each with its prefixes to skip, and how this device's
// last crawl of it went.

import CFerry
import CPhonotheque
import Foundation

struct Source: Identifiable, Equatable {
    let id: String
    /// What it is: a server's address, or a device's own folder's,
    /// port-free (`pqdevice://<device>/<path>`).
    let url: String
    /// Where it's reached now: its `url`, or for a device's own folder,
    /// where that device says it serves (none until it has).
    let address: String?
    let origin: FreightSourceOrigin
    let copies: Int
    let skips: [String]
    let last: FreightLastCrawl
    let lastAt: Date?
    let lastCause: String?
    /// The device that wrote it, whose own network it may be fetched from
    /// (`Reach`).
    let owner: String?

    /// Its server, then its folders, as a person reads them, as Freight
    /// gives them (`shown`'s parts): a device's own folder by where its
    /// device serves it now, its last folder as its owner names it.
    let path: [String]

    /// As people read it: its server (without `.local` or a port) and its
    /// folders, decoded ("sulaco › Audio › Audiobook"; a Mac's
    /// transcripts, "hal › Transcripts").
    var shown: String { path.joined(separator: " › ") }

    var isDownloads: Bool { origin == FREIGHT_SOURCE_DOWNLOADS }

    /// The setting naming the prefixes it skips, a line each.
    static let skipSetting = "skip"
}

extension Library {
    /// The library's sources, servers first, devices' downloads last.
    func sources() -> [Source] {
        guard let c = collection, let f = freight_attach(c, pq_freight_app()) else { return [] }
        defer { freight_detach(f) }
        guard let r = freight_sources(f) else { return [] }
        defer { ferry_free(r) }
        let all = UnsafeBufferPointer(start: r.pointee.items, count: r.pointee.count).map { s in
            let settings = UnsafeBufferPointer(start: s.settings, count: s.setting_count)
            let skip = settings.first { String(cString: $0.name) == Source.skipSetting }.map { String(cString: $0.value) } ?? ""
            let cause = String(cString: s.last_cause)
            return Source(
                id: String(cString: s.id),
                url: String(cString: s.url),
                address: s.address.map { String(cString: $0) },
                origin: s.origin,
                copies: Int(clamping: s.copies),
                skips: skip.split(separator: "\n").map(String.init),
                last: s.last,
                lastAt: s.last_ms == 0 ? nil : Date(timeIntervalSince1970: Double(s.last_ms) / 1000),
                lastCause: cause.isEmpty ? nil : reason(named: cause),
                owner: s.owner.map { String(cString: $0) },
                path: UnsafeBufferPointer(start: s.path, count: s.path_count).compactMap { $0.map { String(cString: $0) } }
            )
        }
        return all.filter { !$0.isDownloads } + all.filter(\.isDownloads)
    }

    /// Adds a server by its address, `http://` added if left off.
    func addServer(_ typed: String, skips: [String]) throws {
        var url = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        if !url.contains("://") { url = "http://" + url }
        if !url.hasSuffix("/") { url += "/" }
        let skip = skips.joined(separator: "\n")
        try withFreight { f in
            if skip.isEmpty { return freight_add_source(f, url, nil, 0) }
            return Self.withSkipSetting(skip) { freight_add_source(f, url, $0, 1) }
        }
    }

    /// Begins moving a source to `url` (Freight's
    /// `freight_add_moved_source`): `url` added with its settings, refused
    /// if it's a source's already (`FERRY_ERROR_SOURCE_EXISTS`).
    func addMovedServer(_ source: String, to url: String) throws {
        try withFreight { freight_add_moved_source($0, source, url) }
    }

    /// Names a source as its owner calls it (Freight's
    /// `freight_name_source`), as its address can't put it; only this
    /// device's own sources' names count.
    func nameSource(_ source: String, _ name: String) throws {
        try withFreight { freight_name_source($0, source, name) }
    }

    func setSkips(_ source: String, _ skips: [String]) throws {
        try withFreight { f in
            Self.withSkipSetting(skips.joined(separator: "\n")) { freight_set_source_settings(f, source, $0, 1) }
        }
    }

    /// Removes a source, and with it its copies, for every device; its
    /// files untouched.
    func removeSource(_ id: String) throws {
        try withFreight { freight_remove_source($0, id) }
    }

    /// `body` given the skip setting, `skip` its value.
    private static func withSkipSetting(_ skip: String, _ body: (UnsafeMutablePointer<FreightSetting>) -> Int32) -> Int32 {
        Source.skipSetting.withCString { name in
            skip.withCString { value in
                var setting = FreightSetting(name: name, value: value)
                return body(&setting)
            }
        }
    }
}

extension Source {
    /// Folders to skip, as typed: comma-separated, blanks dropped.
    static func skips(typed: String) -> [String] {
        typed.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
}
