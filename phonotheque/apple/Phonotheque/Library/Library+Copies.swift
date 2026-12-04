// A book's tracks' copies, Freight's (`freight_copies`), for the player to
// fail over to (FreightKit's `Failover`).

import CFerry
import CPhonotheque
import Foundation

extension Library {
    /// Each of `p`'s tracks' copies, in the order to try them: the one it
    /// plays (`Track.url`), then the others filed at its key, those
    /// unavailable last; a track whose key isn't found, its own alone.
    func copies(of p: Playable) -> [[URL]] {
        let own = p.tracks.map { [$0.url] }
        guard let c = collection, let f = freight_attach(c, pq_freight_app()) else { return own }
        defer { freight_detach(f) }
        guard let r = freight_copies(f, p.variantKey) else { return own }
        defer { ferry_free(r) }
        let all = UnsafeBufferPointer(start: r.pointee.items, count: r.pointee.count).compactMap { c -> (key: String, url: URL, path: String, unavailable: Bool)? in
            guard let url = URL(string: String(cString: c.url)) else { return nil }
            return (String(cString: c.key), url, String(cString: c.path), c.unavailable)
        }
        return p.tracks.map { t in
            // Its key: a copy's at its URL, or a download's at its path in
            // the folder.
            guard let key = all.first(where: { Self.same($0.url, t.url) || (t.url.isFileURL && t.url.path.hasSuffix("/" + $0.path)) })?.key else { return [t.url] }
            let others = all.filter { $0.key == key && !Self.same($0.url, t.url) }
            return [t.url] + (others.filter { !$0.unavailable } + others.filter(\.unavailable)).map(\.url)
        }
    }

    /// Whether two URLs are one copy's, but for their queries: a device's
    /// folder's token (`?ferry=`) is minted each time it's read.
    private static func same(_ a: URL, _ b: URL) -> Bool {
        var x = URLComponents(url: a, resolvingAgainstBaseURL: false), y = URLComponents(url: b, resolvingAgainstBaseURL: false)
        x?.query = nil
        y?.query = nil
        return x != nil && x?.url == y?.url
    }
}
