import Foundation
import FreightKit
import os
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// VLC, if it's installed, for copies Apple's players can't play (MKV,
/// ISO): handed the copy's address (or a download's file) rather than
/// leaving it unplayable. Its progress isn't seen, so none is saved. It's
/// handed only a copy Apple's players would be (`HandOff`): a download's
/// file, or one `Reach` allows.
enum VLC {
    /// Whether VLC takes a request: its copy is one Apple's players can't
    /// play, and VLC is installed.
    @MainActor static func takes(_ request: PlayRequest) -> Bool {
        !Playback.playsNatively(request.first.url) && installed
    }

    /// Hands a request to VLC if it takes it; whether it did. VLC opens
    /// the first of its copies `Reach` allows, once checked; with none, it
    /// isn't opened, which is logged, as Play queues nothing then.
    @MainActor static func handOff(_ request: PlayRequest) -> Bool {
        guard takes(request) else { return false }
        Task {
            let item = request.first.item
            let copies = [request.first.url] + request.first.alternates
            guard let url = await HandOff.copy(of: copies, allowed: { await Failover.allowed($0, reach: .shared) }, refused: { url in
                PlaybackSession.log.notice("Playing \(item, privacy: .public) in VLC: not handing it \(url.host() ?? "a copy", privacy: .public), another device's source at this one's own network")
            }) else {
                return PlaybackSession.log.notice("Playing \(item, privacy: .public) in VLC: no copy it may play from")
            }
            open(url, request)
        }
        return true
    }

    #if os(macOS)
    private static let bundle = "org.videolan.vlc"

    @MainActor static var installed: Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) != nil
    }

    @MainActor private static func open(_ url: URL, _ request: PlayRequest) {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else { return }
        NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }
    #else
    /// VLC's x-callback-url scheme, which both its iPhone and Apple TV apps
    /// take (see DEVELOPMENT.md); asking whether it's there takes its
    /// declaring in Info.plist (`LSApplicationQueriesSchemes`).
    private static let scheme = "vlc-x-callback"

    @MainActor static var installed: Bool {
        URL(string: "\(scheme)://").map(UIApplication.shared.canOpenURL) ?? false
    }

    @MainActor private static func open(_ url: URL, _ request: PlayRequest) {
        var parts = URLComponents()
        parts.scheme = scheme
        parts.host = "x-callback-url"
        parts.path = "/stream"
        parts.queryItems = [URLQueryItem(name: "url", value: url.absoluteString)]
        #if os(tvOS)
        // Back to the title's page once playback's done, as the Top Shelf
        // opens it.
        if let tile = ItemKey(request.first.item)?.tile, let link = TopShelfPublisher.url(tile: tile) {
            parts.queryItems?.append(URLQueryItem(name: "x-success", value: link.absoluteString))
        }
        #endif
        // Every reserved character escaped, as the address is a parameter's
        // value within another URL.
        parts.percentEncodedQuery = parts.queryItems?.map { "\($0.name)=\(($0.value ?? "").addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")" }.joined(separator: "&")
        if let link = parts.url { UIApplication.shared.open(link) }
    }
    #endif
}
