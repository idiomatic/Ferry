import Foundation
import Synchronization

/// Where an app's own fetches from sources (covers, files) may go, as
/// Freight's own reach keeps its crawls, races, and downloads: any member
/// may write a source at any URL, so one at this device's own network
/// (loopback, link-local, unspecified, multicast, or broadcast) is fetched
/// from only if it's within a source this device wrote (`update`), else
/// refused. A private LAN's addresses stay open, as NASes live there.
///
/// Limit: checked by resolving the host before `URLSession` connects, not
/// at the address it connects to (as Freight checks), so a name whose DNS
/// answers change between the two can get past it; and an IPv6 link-local
/// address among a name's others is let through, as a Mac's `.local`
/// name gives one beside its LAN's. Closing both needs Freight's own range
/// read in its C interface. FreightKit's own fetches follow a redirect only
/// within its origin (`Fetching`).
///
/// Limit: a player (AVFoundation) given a copy `Reach` allowed follows its
/// server's redirects on its own, anywhere, as nothing in its interface
/// lets an app see or refuse them; so a member's server can send a player
/// to this device's own network. Closing it needs the player's fetches
/// through the app (an `AVAssetResourceLoader` delegate, a custom scheme
/// fetching by `Fetching`).
public final class Reach: Sendable {
    /// The app's, as its sources are read.
    public static let shared = Reach()

    /// Where the sources this device wrote are reached now.
    private let own = Mutex<[String]>([])

    public init() {}

    /// The sources this device wrote, as reached now (a folder's at the
    /// address it serves, a server's at its URL).
    public func update(own bases: [String]) {
        own.withLock { $0 = bases }
    }

    /// Whether `url` may be fetched: http or https, within a source this
    /// device wrote, or at a host none of whose addresses is this device's
    /// own network.
    public func allows(_ url: URL) async -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host(percentEncoded: false), !host.isEmpty else { return false }
        if own.withLock({ $0.contains { Self.within($0, url) } }) { return true }
        let addresses = await Task.detached { Self.resolve(host) }.value
        return Self.permitted(addresses)
    }

    /// Whether `url` is within `base`: the same scheme, host, and port, and
    /// a path under its path, with no dot segment (`.` or `..`, encoded or
    /// not), which would climb out of it as its server resolves them.
    static func within(_ base: String, _ url: URL) -> Bool {
        guard let base = URL(string: base),
              base.scheme?.lowercased() == url.scheme?.lowercased(),
              base.host(percentEncoded: false)?.lowercased() == url.host(percentEncoded: false)?.lowercased(),
              base.port == url.port,
              !url.path(percentEncoded: false).split(separator: "/", omittingEmptySubsequences: false).contains(where: { $0 == "." || $0 == ".." }) else { return false }
        var prefix = base.path(percentEncoded: true)
        if !prefix.hasSuffix("/") { prefix += "/" }
        return url.path(percentEncoded: true).hasPrefix(prefix)
    }

    /// Whether a host resolving to `addresses` may be fetched from: some
    /// address, and none of this device's own network but an IPv6
    /// link-local one beside others.
    static func permitted(_ addresses: [[UInt8]]) -> Bool {
        guard !addresses.isEmpty, !addresses.allSatisfy(ownNetwork) else { return false }
        return !addresses.contains { ownNetwork($0) && !linkLocal6($0) }
    }

    /// Whether `address` (4 or 16 bytes) is on this device's own network,
    /// as Freight's reach.zig has it: loopback (127.0.0.0/8, ::1),
    /// link-local (169.254.0.0/16, fe80::/10), unspecified (0.0.0.0/8, ::),
    /// or multicast and broadcast (224.0.0.0/4, 255.255.255.255,
    /// ff00::/8), an IPv4-mapped IPv6 address as its IPv4.
    static func ownNetwork(_ b: [UInt8]) -> Bool {
        if b.count == 4 {
            return b[0] == 127 || b[0] == 0 || (b[0] == 169 && b[1] == 254) || b[0] & 0xf0 == 224 || b == [255, 255, 255, 255]
        }
        guard b.count == 16 else { return true }
        if b[0..<10].allSatisfy({ $0 == 0 }), b[10] == 0xff, b[11] == 0xff { return ownNetwork(Array(b[12..<16])) }
        if b[0..<15].allSatisfy({ $0 == 0 }), b[15] <= 1 { return true }
        return linkLocal6(b) || b[0] == 0xff
    }

    private static func linkLocal6(_ b: [UInt8]) -> Bool {
        b.count == 16 && b[0] == 0xfe && b[1] & 0xc0 == 0x80
    }

    /// The host's addresses, each 4 or 16 bytes; none if it doesn't
    /// resolve.
    private static func resolve(_ host: String) -> [[UInt8]] {
        let name = host.hasPrefix("[") && host.hasSuffix("]") ? String(host.dropFirst().dropLast()) : host
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = SOCK_STREAM
        var list: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(name, nil, &hints, &list) == 0, let first = list else { return [] }
        defer { freeaddrinfo(first) }
        var out: [[UInt8]] = []
        for info in sequence(first: first, next: { $0.pointee.ai_next }) {
            guard let address = info.pointee.ai_addr else { continue }
            switch Int32(address.pointee.sa_family) {
            case AF_INET:
                address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
                    out.append(withUnsafeBytes(of: $0.pointee.sin_addr) { Array($0) })
                }
            case AF_INET6:
                address.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) {
                    out.append(withUnsafeBytes(of: $0.pointee.sin6_addr) { Array($0) })
                }
            default: break
            }
        }
        return out
    }
}
