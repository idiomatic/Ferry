import Foundation
import Synchronization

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

    /// A fetch's pace, as Freight's downloads' (`step_ms`): a minute to
    /// answer, then a minute for each mebibyte after, so a large file goes
    /// on while bytes come, but a server trickling a byte at a time doesn't
    /// hold it for days, as `URLSession`'s idle timeout alone would.
    public static let step: Duration = .seconds(60)

    /// Headway a fetch makes, for `paced` to watch: noted as it's answered
    /// and as each mebibyte comes.
    final class Pace: Sendable {
        private let beats = Atomic<Int>(0)

        /// It answered, or a mebibyte more came.
        func beat() { beats.add(1, ordering: .relaxed) }

        var count: Int { beats.load(ordering: .relaxed) }
    }

    /// `body`'s result, it canceled and `URLError(.timedOut)` thrown once
    /// `step` passes without a beat of its `Pace`.
    static func paced<T: Sendable>(step: Duration = step, _ body: @escaping @Sendable (Pace) async throws -> T) async throws -> T {
        let pace = Pace()
        return try await withThrowingTaskGroup(of: T?.self) { group in
            group.addTask { try await body(pace) }
            group.addTask {
                var seen = pace.count
                var since = ContinuousClock.now
                while true {
                    try await Task.sleep(for: min(step, .milliseconds(250)))
                    let now = pace.count
                    if now != seen {
                        seen = now
                        since = .now
                    } else if ContinuousClock.now - since >= step {
                        throw URLError(.timedOut)
                    }
                }
            }
            defer { group.cancelAll() }
            guard let first = try await group.next(), let value = first else { throw CancellationError() }
            return value
        }
    }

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
