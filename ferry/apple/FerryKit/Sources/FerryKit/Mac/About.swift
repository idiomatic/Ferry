#if os(macOS)
import AppKit
import SwiftUI

// The app menu's About item, the standard About panel's: the app's version
// and, in parentheses, the build its core was made from ("Version 0.1
// (v0.1-3-ga9eea2d1b2c3, safe)") in place of its bundle's build
// number; Info.plist's copyright (NSHumanReadableCopyright); and credits,
// a line linking the app's storefront and its license, small and centered,
// in the system's colors, as TextEdit's and Xcode's About panels have them.

/// What an app's About panel says beyond its bundle: the build its core
/// was made from and how (as its C interface's `*_version` says), and where
/// it's published.
public struct AboutInfo: Sendable {
    /// What the core was built from (`git describe`), "v0.1-3-ga9eea2d1b2c3".
    public var revision: String
    /// How it was optimized, "safe".
    public var mode: String
    /// The app's storefront, its repository on GitHub.
    public var storefront: URL
    /// Its license, as the panel names it.
    public var license: String

    public init(revision: String, mode: String, storefront: URL, license: String = "BSD 3-Clause License") {
        self.revision = revision
        self.mode = mode
        self.storefront = storefront
        self.license = license
    }

    /// What the panel shows in parentheses after the version.
    public var version: String { "\(revision), \(mode)" }

    /// The panel's credits: the storefront, linked, shown without its
    /// scheme ("github.com/idiomatic/Hal"), and the license, on a
    /// line each, in the small system font, secondary, centered.
    public var credits: NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        let base: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
            .foregroundColor: NSColor.secondaryLabelColor,
            .paragraphStyle: paragraph,
        ]
        let shown = storefront.host().map { $0 + storefront.path() } ?? storefront.absoluteString
        let text = NSMutableAttributedString(string: shown, attributes: base.merging([.link: storefront]) { $1 })
        text.append(NSAttributedString(string: "\n" + license, attributes: base))
        return text
    }

    /// The panel's options, as `orderFrontStandardAboutPanel(options:)`
    /// takes them.
    public var options: [NSApplication.AboutPanelOptionKey: Any] {
        [.version: version, .credits: credits]
    }
}

/// The app menu's About item, replacing the system's: "About <app>",
/// opening the standard panel with `info`.
public struct AboutCommand: Commands {
    let name: String
    let info: AboutInfo

    public init(name: String, info: AboutInfo) {
        self.name = name
        self.info = info
    }

    public var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("About \(name)") { NSApplication.shared.orderFrontStandardAboutPanel(options: info.options) }
        }
    }
}
#endif
