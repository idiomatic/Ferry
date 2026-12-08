import Foundation

/// Which of an item's copies an outside player (VLC) is handed: the first,
/// in order, that may be played (`allowed`: the app's `Failover.allowed`,
/// a download's file, or where `Reach` allows), as Apple's players are
/// handed only those, each refused passed to `refused`; nil if none may
/// be, so nothing's handed off, as Play queues nothing then. Tested apart
/// (CinemathequeTests).
enum HandOff {
    static func copy(of copies: [URL], allowed: (URL) async -> Bool, refused: (URL) -> Void = { _ in }) async -> URL? {
        for url in copies {
            if await allowed(url) { return url }
            refused(url)
        }
        return nil
    }
}
