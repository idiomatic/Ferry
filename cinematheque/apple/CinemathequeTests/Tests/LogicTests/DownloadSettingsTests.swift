// An iPhone's and iPad's download settings (DownloadSettings.swift): their
// defaults, what the core's rule is given, and how space is said.

import Foundation
import Testing
@testable import Logic

@Test func anIPhoneDownloadsSmallerAnIPadAsItPlaysBothDeletingWhatsWatched() {
    #expect(DownloadSettings.defaults(pad: false) == .init(quality: .smaller, deleteWatched: true))
    #expect(DownloadSettings.defaults(pad: true) == .init(quality: .playing, deleteWatched: true))
}

@Test func theRuleIsGivenSmallersLeastOrTheDisplaysMost() {
    #expect(DownloadSettings(quality: .smaller, deleteWatched: true).lines(displayHeight: 2556) == 720)
    // As Play's limit: 1080 unless the display is 2160 pixels or more
    // tall (an iPhone 13 mini's 2340, upright).
    #expect(DownloadSettings(quality: .playing, deleteWatched: true).lines(displayHeight: 1920) == 1080)
    #expect(DownloadSettings(quality: .playing, deleteWatched: true).lines(displayHeight: 2340) == 2160)
}

@Test func settingsAreKeptElseTheDefaults() throws {
    let defaults = try #require(UserDefaults(suiteName: "DownloadSettingsTests-\(UUID().uuidString)"))
    #expect(DownloadSettings.kept(in: defaults, pad: false) == .defaults(pad: false))
    let chosen = DownloadSettings(quality: .playing, deleteWatched: false)
    chosen.keep(in: defaults)
    #expect(DownloadSettings.kept(in: defaults, pad: false) == chosen)
    // A quality this build doesn't know: the default's.
    defaults.set("tiny", forKey: DownloadSettings.qualityKey)
    #expect(DownloadSettings.kept(in: defaults, pad: false).quality == .smaller)
}

@Test func watchedOnlyCopiesKeptAreSaid() {
    #expect(DownloadSettings.keptNote(0) == nil)
    #expect(DownloadSettings.keptNote(1)?.hasPrefix("One watched download is kept") == true)
    #expect(DownloadSettings.keptNote(3)?.hasPrefix("3 watched downloads are kept") == true)
}

@Test func spaceIsGigabytesToOneDecimal() {
    #expect(DownloadSpace.gigabytes(1_449_000_000) == 1.4.formatted(.number.precision(.fractionLength(1))))
    #expect(DownloadSpace.gigabytes(0) == 0.0.formatted(.number.precision(.fractionLength(1))))
    let said = DownloadSpace.notEnough(needed: 4_200_000_000, available: 1_100_000_000)
    #expect(said.contains(DownloadSpace.gigabytesUnit(4_200_000_000)) && said.contains(DownloadSpace.gigabytesUnit(1_100_000_000)))
}
