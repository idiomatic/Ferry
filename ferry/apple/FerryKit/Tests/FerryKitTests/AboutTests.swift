#if os(macOS)
import AppKit
import Testing
@testable import FerryKit

private let info = AboutInfo(revision: "v0.1-3-ga9eea2d1b2c3", mode: "safe", storefront: URL(string: "https://github.com/idiomatic/Hal")!)

@Test func aboutsVersionIsTheCoresBuild() {
    #expect(info.version == "v0.1-3-ga9eea2d1b2c3, safe")
    #expect(info.options[.version] as? String == info.version)
}

@Test func aboutsCreditsLinkTheStorefrontAndNameTheLicense() throws {
    let credits = info.credits
    #expect(credits.string == "github.com/idiomatic/Hal\nBSD 3-Clause License")
    var range = NSRange()
    #expect(credits.attribute(.link, at: 0, effectiveRange: &range) as? URL == info.storefront)
    #expect(range == NSRange(location: 0, length: "github.com/idiomatic/Hal".utf16.count))
    #expect(credits.attribute(.link, at: credits.length - 1, effectiveRange: nil) == nil)
    let font = try #require(credits.attribute(.font, at: credits.length - 1, effectiveRange: nil) as? NSFont)
    #expect(font.pointSize == NSFont.smallSystemFontSize)
    #expect(credits.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor == .secondaryLabelColor)
}
#endif
