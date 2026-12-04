import Foundation

/// The session every FreightKit fetch from a source goes through (a copy's
/// probe, a cover, a file): a redirect followed only within the origin
/// asked (its scheme, host, and port), as Freight's crawls follow them, so
/// a server `Reach` allowed can't send it to this device's own network
/// (`302 Location: http://127.0.0.1/…`); one leaving it is answered as the
/// redirect itself, which no fetch takes. Never cached, 6 connections a
/// host.
public enum Fetching {
    public static let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.httpMaximumConnectionsPerHost = 6
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCache = nil
        return URLSession(configuration: configuration, delegate: SameOrigin(), delegateQueue: nil)
    }()

    /// Whether `a` and `b` share an origin: scheme, host, and port, a
    /// scheme's own port as none.
    static func sameOrigin(_ a: URL, _ b: URL) -> Bool {
        func origin(_ url: URL) -> (String, String, Int)? {
            guard let scheme = url.scheme?.lowercased(), let host = url.host(percentEncoded: false)?.lowercased() else { return nil }
            return (scheme, host, url.port ?? (scheme == "https" ? 443 : 80))
        }
        guard let x = origin(a), let y = origin(b) else { return false }
        return x == y
    }
}

private final class SameOrigin: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        guard let from = task.originalRequest?.url, let to = request.url, Fetching.sameOrigin(from, to) else { return completionHandler(nil) }
        completionHandler(request)
    }
}
