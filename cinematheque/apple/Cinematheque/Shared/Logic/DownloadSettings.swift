import Foundation

/// An iPhone's or iPad's own download settings (Settings › Downloads), kept
/// in its defaults and handed to the core (`cq_download_prefer`), which
/// applies them as it reconciles; the Mac sets none, its picker giving each
/// download's quality and its series' the commonest.
struct DownloadSettings: Equatable {
    enum Quality: String, CaseIterable, Identifiable {
        /// The least of at least 720p it plays, else the least: room for
        /// more on a phone, still sharp on its screen.
        case smaller
        /// The quality Play would choose here.
        case playing

        var id: Self { self }

        var title: String {
            switch self {
            case .smaller: "Smaller"
            case .playing: "Same as Playing"
            }
        }
    }

    var quality: Quality
    /// Whether an episode or movie watched to the end has its download
    /// deleted, whoever asked for it (an only copy kept).
    var deleteWatched: Bool

    /// An iPhone's: Smaller, deleting what's watched. An iPad's: Same as
    /// Playing, its screen larger, deleting what's watched too, as a video
    /// watched through is seldom watched again soon.
    static func defaults(pad: Bool) -> DownloadSettings {
        .init(quality: pad ? .playing : .smaller, deleteWatched: true)
    }

    /// Smaller's least resolution.
    static let smallerLines: UInt32 = 720

    /// The lines the core's rule takes: Smaller's least; Same as Playing's
    /// most, Play's (`playingLines`).
    func lines(displayHeight: Double) -> UInt32 {
        switch quality {
        case .smaller: Self.smallerLines
        case .playing: Self.playingLines(displayHeight: displayHeight)
        }
    }

    /// The most lines Play plays on a display this tall, in pixels: 2160 on
    /// a 4K display, else 1080.
    static func playingLines(displayHeight: Double) -> UInt32 {
        displayHeight >= 2160 ? 2160 : 1080
    }

    // As kept in the defaults.
    static let qualityKey = "downloadQuality"
    static let deleteWatchedKey = "deleteWatchedDownloads"

    /// As kept, else the defaults.
    static func kept(in defaults: UserDefaults, pad: Bool) -> DownloadSettings {
        let fallback = Self.defaults(pad: pad)
        return .init(quality: defaults.string(forKey: qualityKey).flatMap(Quality.init(rawValue:)) ?? fallback.quality,
                     deleteWatched: defaults.object(forKey: deleteWatchedKey) as? Bool ?? fallback.deleteWatched)
    }

    func keep(in defaults: UserDefaults) {
        defaults.set(quality.rawValue, forKey: Self.qualityKey)
        defaults.set(deleteWatched, forKey: Self.deleteWatchedKey)
    }

    /// What Settings says of watched downloads kept as only copies, if any.
    static func keptNote(_ count: Int) -> String? {
        switch count {
        case 0: nil
        case 1: "One watched download is kept: it's the only copy. Swipe it in Downloaded to delete it."
        default: "\(count) watched downloads are kept: they're the only copies. Swipe them in Downloaded to delete them."
        }
    }
}

/// Space, as downloads' lists and warnings say it.
enum DownloadSpace {
    /// Bytes as gigabytes, one decimal, without the unit, for a column whose
    /// header names it ("Size (GB)"), so a list's sizes compare at a glance.
    static func gigabytes(_ bytes: Int) -> String {
        (Double(bytes) / 1e9).formatted(.number.precision(.fractionLength(1)))
    }

    /// Bytes as gigabytes, one decimal, with the unit.
    static func gigabytesUnit(_ bytes: Int) -> String { "\(gigabytes(bytes)) GB" }

    /// Why a download won't fit, in everyday words, saying what it needs
    /// and what's available.
    static func notEnough(needed: Int, available: Int) -> String {
        "Not enough space: it needs \(gigabytesUnit(needed)), and \(gigabytesUnit(available)) is available."
    }
}
