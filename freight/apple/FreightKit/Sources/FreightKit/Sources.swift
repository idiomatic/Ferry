import Foundation
import Observation
import SwiftUI

/// A source as FreightKit's views list it: an app's own type, read from
/// Freight's (`FreightSource`), saying what they show.
public protocol ListedSource: Identifiable where ID == String {
    /// Whether it's a device's downloads, that device's to manage.
    var isDownloads: Bool { get }
    /// A server's name as people read it ("nas › Video › Movies").
    var shownName: String { get }
    /// Where it's reached now: a server's URL, a device's folder's at the
    /// address it serves.
    var reached: String { get }
    /// How many copies it holds, as its app counts them.
    var copies: Int { get }
    /// How its last crawl here went, as its row says it ("Couldn't be
    /// reached", "Away"); none once it's crawled.
    var status: String? { get }
    /// What its status means, said whole, as its help.
    var statusText: String? { get }
    /// How its last crawl here went, nil if it hasn't been crawled here.
    var lastCrawl: LastCrawlKind? { get }
    /// How many of its folders are on drives that aren't there.
    var unavailableCount: Int { get }
}

/// How a source's last crawl here went (`FreightLastCrawl`), as its row
/// shows it: crawled; away (its device not saying where it serves, or not
/// answering), dimmed, no failure; failed; or declined, its app choosing
/// not to crawl it, for a reason the app words.
public enum LastCrawlKind: Sendable {
    case crawled
    case away
    case failed
    case declined

    /// Whether its row warns of it (`WarningSymbol`): failed or declined.
    public var warns: Bool {
        switch self {
        case .failed, .declined: true
        case .crawled, .away: false
        }
    }
}

/// A folder of this Mac's, served as a source.
public struct ServedFolder: Sendable {
    public let path: String
    /// Whether it isn't there (its drive unplugged).
    public let unavailable: Bool

    public init(path: String, unavailable: Bool) {
        self.path = path
        self.unavailable = unavailable
    }

    public var name: String { URL(fileURLWithPath: path).lastPathComponent }
}

/// An app's words for what its sources hold, as FreightKit's views say it.
public struct SourceWords: Sendable {
    /// What its items are, plural ("videos").
    public var items: String
    /// The list's count's heading ("Videos").
    public var counted: String
    /// A server's address, as an example ("nas.local/Video/Movies/").
    public var example: String

    public init(items: String, counted: String, example: String) {
        self.items = items
        self.counted = counted
        self.example = example
    }
}

/// What FreightKit's Sources pane acts on: an app's model of the library's
/// sources, each with settings of its app's own (`Settings`, edited in
/// `settingsForm`), and what they do through Freight.
@MainActor
public protocol SourcesModel: AnyObject, Observable {
    associatedtype Source: ListedSource
    associatedtype Settings: Equatable
    associatedtype SettingsForm: View

    /// The library's sources, devices' downloads among them.
    var sources: [Source] { get }
    var sourceWords: SourceWords { get }
    /// The folder of this Mac's a source serves, if it's one.
    func servedFolder(of source: Source) -> ServedFolder?
    /// Serves a folder of this Mac's as a new source.
    func addFolder(_ path: String) async
    /// Removes a source, its files untouched (a folder of this Mac's no
    /// longer served).
    func remove(_ source: Source)
    /// A source's settings, or a new server's (`source` nil).
    func settings(of source: Source?) -> Settings
    /// Whether settings can be saved as they are.
    func canSave(_ settings: Settings) -> Bool
    /// The settings' sections, as a source's sheet shows them: what they
    /// are and say, and the source's own state (its unavailable folders).
    @ViewBuilder func settingsForm(_ source: Source?, _ settings: Binding<Settings>) -> SettingsForm
    /// Adds a server, by its typed address, with its settings.
    func addServer(_ address: String, _ settings: Settings)
    /// Moves a server to another address, a source of its own, with its
    /// settings.
    func moveServer(_ source: Source, to address: String, _ settings: Settings) async
    /// Sets a source's settings, changed.
    func setSettings(_ source: Source, _ settings: Settings)
    /// Serves a folder source from where its files are now.
    func changeFolder(_ source: Source, to path: String) async
}

extension URL {
    /// A web address (http or https, with a host), else nil: what a source's
    /// URL is opened in a browser by, and fetched from.
    public init?(web string: String) {
        guard let url = URL(string: string), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https", url.host() != nil else { return nil }
        self = url
    }
}

/// An address as typed, made a source's URL: trimmed, `http://` put first
/// if it names no scheme ("nas.local/Video/Movies"), `/` last, as Freight
/// types a source's URL; nil if it isn't a web address even so.
public func webAddress(_ typed: String) -> String? {
    let trimmed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }
    var address = trimmed.contains("://") ? trimmed : "http://" + trimmed
    if !address.hasSuffix("/") { address += "/" }
    return URL(web: address) != nil ? address : nil
}

/// A source's address as two are compared, however typed: scheme and
/// host lowercased, a scheme's own port dropped, the path decoded with a
/// trailing `/`, no user, query, or fragment; nil if it isn't a web
/// address. So "nas.local/Video" typed is "http://nas.local/Video/" saved,
/// as Freight types a source's URL.
public func sourceAddress(_ string: String) -> String? {
    guard let url = URL(web: string.trimmingCharacters(in: .whitespacesAndNewlines)),
          let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
          let scheme = parts.scheme?.lowercased(), let host = parts.host?.lowercased() else { return nil }
    let port = parts.port.flatMap { (scheme, $0) == ("http", 80) || (scheme, $0) == ("https", 443) ? nil : $0 }
    var path = parts.path.isEmpty ? "/" : parts.path
    if !path.hasSuffix("/") { path += "/" }
    return "\(scheme)://\(host)\(port.map { ":\($0)" } ?? "")\(path)"
}

/// A copy's path within its source, decoded, from its URL as served
/// (`url`) and the source's address (`base`): without the URL's query or
/// fragment, as a device's own source's copies carry its token
/// (`?ferry=`); nil if it isn't under `base`, is `base` itself (empty), is
/// absolute (a leading `/`, as a `%2F` decodes), or has a dot segment (`.`
/// or `..`), any of which would climb out of the folder it's joined to.
public func copyPath(_ url: String, under base: String) -> String? {
    let plain = String(url.prefix { $0 != "?" && $0 != "#" })
    guard plain.hasPrefix(base), let path = String(plain.dropFirst(base.count)).removingPercentEncoding,
          !path.isEmpty, !path.hasPrefix("/"),
          !path.split(separator: "/", omittingEmptySubsequences: false).contains(where: { $0 == "." || $0 == ".." }) else { return nil }
    return path
}

/// The warning a source that couldn't be reached shows, yellow as macOS's
/// and iOS's own.
public struct WarningSymbol: View {
    public init() {}

    public var body: some View {
        Image(systemName: "exclamationmark.triangle.fill")
            .symbolRenderingMode(.multicolor)
            .accessibilityHidden(true)
    }
}
