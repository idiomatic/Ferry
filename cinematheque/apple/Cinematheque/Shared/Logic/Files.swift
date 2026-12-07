import Foundation
import FreightKit

nonisolated extension URL {
    /// `path` within this folder, or nil if it would climb out of it, as a
    /// path another device recorded might (`../`).
    func within(_ path: String) -> URL? {
        guard !path.split(separator: "/", omittingEmptySubsequences: false).contains(where: { $0 == ".." || $0 == "." }) else { return nil }
        return appending(path: path)
    }
}

/// A copy's file in a folder of this device, from the copy's URL as served
/// (`url`, a token in its query or not) and the address the folder's served
/// at (`base`); nil if it isn't under `base`, or would climb out of `folder`.
/// What Show in Finder reveals, and a download plays from.
nonisolated func servedFile(_ url: String, at base: String, in folder: String) -> URL? {
    guard let path = copyPath(url, under: base) else { return nil }
    return URL(fileURLWithPath: folder).within(path)
}

/// As `servedFile`, if the file's there.
nonisolated func heldFile(_ url: String, at base: String, in folder: String) -> URL? {
    guard let file = servedFile(url, at: base, in: folder), FileManager.default.fileExists(atPath: file.path) else { return nil }
    return file
}
