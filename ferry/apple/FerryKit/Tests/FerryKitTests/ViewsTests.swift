import Foundation
import Testing
@testable import FerryKit

/// Fixed, so the tests pass whatever the host's locale.
private let posix = Locale(identifier: "en_US_POSIX")

// ByteCount's tests pinned to a locale, so they pass whatever the host's;
// its rules ByteCountFormatter's.
@Test func zeroIsANumeralWithItsUnit() {
    #expect(ByteCount.string(0, locale: posix) == "0 KB")
}

@Test func aCountsUnitSuitsIt() {
    #expect(ByteCount.string(499, locale: posix) == "0 KB")
    #expect(ByteCount.string(500, locale: posix) == "1 KB")
    #expect(ByteCount.string(640, locale: posix) == "1 KB")
    #expect(ByteCount.string(999_499, locale: posix) == "999 KB")
    #expect(ByteCount.string(999_999, locale: posix) == "1 MB")
    #expect(ByteCount.string(12_345_678, locale: posix) == "12.3 MB")
    #expect(ByteCount.string(2_100_000_000, locale: posix) == "2.1 GB")
    #expect(ByteCount.string(1_250_000_000_000, locale: posix) == "1.25 TB")
    #expect(ByteCount.string(-2_100_000_000, locale: posix) == "-2.1 GB")
    #expect(ByteCount.string(999_999_999_999_999_999, locale: posix) == "1000 PB")
}

@Test func aCountIsInItsLocalesNumerals() {
    #expect(ByteCount.string(2_100_000_000, locale: Locale(identifier: "de_DE")) == "2,1 GB")
    #expect(ByteCount.string(2_100_000_000, locale: Locale(identifier: "ar_EG")).hasPrefix("\u{662}"))
}

@Test func aColumnIsInItsLocalesNumerals() {
    #expect(ByteColumn(largest: 2_200_000_000, locale: Locale(identifier: "de_DE")).shown(990_000_000) == "0,99")
}

@Test func aColumnKeepsOneUnitAndPrecision() {
    let column = ByteColumn(largest: 2_200_000_000, locale: posix)
    #expect(column.heading == "Size (GB)")
    #expect(column.shown(0) == "0.00")
    #expect(column.shown(990_000_000, of: 2_200_000_000) == "0.99 of 2.20")
    #expect(ByteColumn(largest: 0, locale: posix).shown(0) == "0")
}

@Test func aCodeKeepsItsDigits() {
    #expect(CodeBoxes.digits("123 456") == "123456")
    #expect(CodeBoxes.digits("12a34567") == "123456")
}

@Test func aDeviceIsShownByItsForm() {
    let mini = Device(id: "a", name: nil, you: false, model: "Mac mini (2024)", form: .desktop, seen: nil)
    #expect(mini.symbol == "macmini")
    #expect(mini.shownName == "Mac mini (2024)")
    #expect(mini.seenText == "Not seen yet")
    let old = Device(id: "b", name: "hal", you: false, model: "iPod touch", form: .other, seen: .now)
    #expect(old.symbol == "ipodtouch")
    // Under a minute, said in words of its own, whatever the locale.
    #expect(old.seenText == "Seen just now")
}

@Test func aPersonWithoutANameIsUnnamed() {
    #expect(Member(id: "a", name: nil, you: false).shownName == "Unnamed")
    #expect(Member(id: "b", name: "Avery", you: false).shownName == "Avery")
}

// ItemLength's tests pinned to a locale, so they pass whatever the host's.
@Test func aLengthIsHoursAndMinutesNotAClock() {
    #expect(ItemLength.string(ms: 0) == nil)
    #expect(ItemLength.string(ms: 40_526_000, locale: posix) == "11h 15m")
    #expect(ItemLength.string(ms: 2_640_000, locale: posix) == "44m")
}

@Test func aLengthIsTruncated() {
    #expect(ItemLength.string(ms: 999, locale: posix) == "0s")
    #expect(ItemLength.string(ms: 40_900, locale: posix) == "40s")
    #expect(ItemLength.string(ms: 59_999, locale: posix) == "59s")
    #expect(ItemLength.string(ms: 60_000, locale: posix) == "1m")
    #expect(ItemLength.string(ms: 3_599_999, locale: posix) == "59m")
    #expect(ItemLength.string(ms: 3_600_000, locale: posix) == "1h")
}

@Test func aPageCoverFitsItsWidthAndHeight() {
    #expect(PageCover.size(aspect: 1, width: 268) == CGSize(width: 268, height: 268))
    #expect(PageCover.size(aspect: 1, width: 500) == CGSize(width: 340, height: 340))
    #expect(PageCover.size(aspect: 2.0 / 3.0, width: 300).height == 340)
    #expect(PageCover.size(aspect: 1, width: -10) == .zero)
}
