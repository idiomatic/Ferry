// What a saved transcript is named: Save Transcript's file, ending
// `.vtt.gz` whatever was typed in the save panel.

import Foundation

public enum SavedName {
    /// Every saved transcript's whole extension.
    public static let suffix = ".vtt.gz"

    /// `url` as saved: ending `.vtt.gz` whatever was typed (`foo`,
    /// `foo.vtt`, `foo.gz`), less those extensions it ends with (any case,
    /// each as often as it's there), never to nothing (`.gz` is a name).
    public static func of(_ url: URL) -> URL {
        var name = url.lastPathComponent
        while let ext = [".gz", ".vtt"].first(where: { name.lowercased().hasSuffix($0) && name.count > $0.count }) {
            name.removeLast(ext.count)
        }
        return url.deletingLastPathComponent().appendingPathComponent(name + suffix)
    }
}
