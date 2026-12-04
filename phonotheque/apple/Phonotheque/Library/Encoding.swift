import Foundation

/// A variant's encoding, as people read it: its key's (`aac-256`, `mp3-64`,
/// `flac`) as Phonotheque's spec shows a variant ("AAC 256 kbps"; a
/// lossless codec by its name). Any other shown as it is.
enum Encoding {
    static func shown(_ key: String) -> String {
        let parts = key.split(separator: "-", maxSplits: 1)
        let codec = names[String(parts[0])] ?? parts[0].uppercased()
        guard parts.count == 2, let kbps = Int(parts[1]) else { return codec }
        return "\(codec) \(kbps) kbps"
    }

    /// Codecs whose names aren't their keys in capitals.
    private static let names: [String: String] = [
        "alac": "Apple Lossless",
        "other": "Other",
    ]
}
