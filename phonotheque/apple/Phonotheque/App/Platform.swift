// What differs by platform, named once: images, colors, and fonts as AppKit
// and UIKit have them.

import SwiftUI

#if os(macOS)
import AppKit

typealias PlatformImage = NSImage
typealias PlatformColor = NSColor
typealias PlatformFont = NSFont

extension Image {
    init(platformImage image: PlatformImage) { self.init(nsImage: image) }
}

extension PlatformColor {
    /// Text's own color, and a faint one for what's to come.
    static var text: NSColor { .textColor }
    static var faint: NSColor { .tertiaryLabelColor }

    /// The color at `alpha`, following light and dark mode as it does:
    /// AppKit's `withAlphaComponent` keeps the mode it was made in, so text
    /// set in it vanishes as the mode changes (Auto's, at the lock screen).
    func translucent(_ alpha: CGFloat) -> NSColor {
        NSColor(name: nil) { appearance in
            var resolved = self
            appearance.performAsCurrentDrawingAppearance { resolved = self.usingColorSpace(.sRGB) ?? self }
            return resolved.withAlphaComponent(alpha)
        }
    }
}

extension PlatformImage {
    /// The image, its longer side `points`, drawn at the display's scale.
    func scaled(to points: CGFloat) -> NSImage {
        guard let target = size.fitted(to: points) else { return self }
        let small = NSImage(size: target)
        small.lockFocus()
        NSGraphicsContext.current?.imageInterpolation = .high
        draw(in: NSRect(origin: .zero, size: target), from: .zero, operation: .copy, fraction: 1)
        small.unlockFocus()
        return small
    }
}
#else
import UIKit

typealias PlatformImage = UIImage
typealias PlatformColor = UIColor
typealias PlatformFont = UIFont

extension Image {
    init(platformImage image: PlatformImage) { self.init(uiImage: image) }
}

extension PlatformColor {
    static var text: UIColor { .label }
    static var faint: UIColor { .tertiaryLabel }

    /// The color at `alpha`, following light and dark mode as it does.
    func translucent(_ alpha: CGFloat) -> UIColor {
        UIColor { self.resolvedColor(with: $0).withAlphaComponent(alpha) }
    }
}

extension PlatformImage {
    func scaled(to points: CGFloat) -> UIImage {
        guard let target = size.fitted(to: points) else { return self }
        return UIGraphicsImageRenderer(size: target).image { _ in draw(in: CGRect(origin: .zero, size: target)) }
    }
}
#endif

extension CGSize {
    /// The size scaled so its longer side is `points`, rounded; nil if it's
    /// empty.
    fileprivate func fitted(to points: CGFloat) -> CGSize? {
        guard width > 0, height > 0 else { return nil }
        let scale = points / max(width, height)
        return CGSize(width: (width * scale).rounded(), height: (height * scale).rounded())
    }
}

/// What differs by platform outside the interface: where this device's
/// data and downloads are, and its person's name to start with (its own
/// name, model, and class are FerryKit's `ThisDevice`).
enum Platform {
    #if os(macOS)
    static let isMac = true
    #else
    static let isMac = false
    #endif

    /// The data directory: `PHONOTHEQUE_DATA` if given, else on the Mac the
    /// core's default (shared with the command-line app), on iOS the app's
    /// Application Support.
    static var dataDir: String? {
        if let given = ProcessInfo.processInfo.environment["PHONOTHEQUE_DATA"] { return given }
        #if os(iOS)
        let dir = URL.applicationSupportDirectory.appending(path: "Phonotheque")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.path
        #else
        return nil
        #endif
    }

    /// The free space downloads leave, unless the environment gives one
    /// (Freight's `PHONOTHEQUE_DOWNLOAD_FLOOR`, read as it reconciles): a
    /// phone's 2 GB, as Freight's 20 GB is a Mac's, more than many a phone
    /// has free; set before the core opens.
    static func setDownloadFloor() {
        #if os(iOS)
        setenv("PHONOTHEQUE_DOWNLOAD_FLOOR", "\(floorBytes)", 0)
        #endif
    }

    /// The floor, as Settings says it.
    static var floorBytes: Int64 {
        if let given = ProcessInfo.processInfo.environment["PHONOTHEQUE_DOWNLOAD_FLOOR"].flatMap(Int64.init) { return given }
        #if os(iOS)
        return 2_000_000_000
        #else
        return 20_000_000_000
        #endif
    }

    /// Where downloads go unless chosen: the Mac's beside its transcripts,
    /// in Music; the iPhone's in the app's Application Support, which iOS
    /// keeps.
    static var downloadsDir: String {
        #if os(macOS)
        FileManager.default.homeDirectoryForCurrentUser.appending(path: "Music/Phonotheque/Downloads").path
        #else
        URL.applicationSupportDirectory.appending(path: "Downloads").path
        #endif
    }

    /// The person's name until one's set: the account's first name on a
    /// Mac; on an iPhone, which has no account's name to offer, the first
    /// name its device name gives ("Brian's iPhone"), where iOS tells it
    /// (only with an entitlement since iOS 16, else "iPhone").
    @MainActor static var personName: String? {
        #if os(macOS)
        NSFullUserName().split(separator: " ").first.map(String.init)
        #else
        firstName(fromDeviceName: UIDevice.current.name)
        #endif
    }

    /// "Brian's iPhone", "Brian’s iPad", or "iPhone de Brian" gives "Brian".
    static func firstName(fromDeviceName name: String) -> String? {
        for apostrophe in ["'s ", "’s "] {
            if let r = name.range(of: apostrophe) {
                let first = name[..<r.lowerBound].split(separator: " ").first.map(String.init)
                if let first, !first.isEmpty { return first }
            }
        }
        if let r = name.range(of: " de ") {
            return name[r.upperBound...].split(separator: " ").first.map(String.init)
        }
        return nil
    }
}
