import Foundation

/// Free space for downloads as the system judges it for an app's important
/// use, counting what it would purge (caches, offloadable apps) to make
/// room, as Settings › General › iPhone Storage does: what an app hands
/// Freight (`freight_read_free_space`) on iOS, where `statfs`'s free
/// blocks leave purgeable space out, often most of what's there.
public enum FreeSpace {
    /// The bytes available on the volume holding `path` (the folder, or its
    /// nearest existing parent), nil if the system doesn't say.
    public static func available(atPath path: String) -> Int64? {
        var url = URL(fileURLWithPath: path)
        while !FileManager.default.fileExists(atPath: url.path), url.pathComponents.count > 1 {
            url.deleteLastPathComponent()
        }
        #if os(macOS) || os(iOS)
        return (try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage
        #else
        return (try? url.resourceValues(forKeys: [.volumeAvailableCapacityKey]))?.volumeAvailableCapacity.map(Int64.init)
        #endif
    }
}
