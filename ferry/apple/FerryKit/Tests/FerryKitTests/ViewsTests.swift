import Foundation
import Testing
@testable import FerryKit

/// Fixed, so the tests pass whatever the host's locale.
private let posix = Locale(identifier: "en_US_POSIX")

// ByteCount is Apple's formatter in the person's locale, so its tests
// check what holds in any locale: zero a numeral, the units fixed.
@Test func zeroIsANumeralWithItsUnit() {
    let zero = ByteCount.string(0)
    #expect(zero.contains("0"))
    #expect(zero.hasSuffix("KB"))
    #expect(!zero.localizedCaseInsensitiveContains("zero"))
    #expect(!zero.localizedCaseInsensitiveContains("byte"))
}

@Test func aCountsUnitSuitsIt() {
    #expect(ByteCount.string(640).hasSuffix("KB"))
    #expect(ByteCount.string(12_345_678).hasSuffix("MB"))
    #expect(ByteCount.string(2_100_000_000).hasSuffix("GB"))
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

// ItemLength is Apple's formatter in the person's locale: its tests check
// what holds in any locale, hours and minutes, not a clock's time.
@Test func aLengthIsHoursAndMinutesNotAClock() {
    #expect(ItemLength.string(ms: 0) == nil)
    let long = ItemLength.string(ms: 40_526_000)!
    #expect(long.contains("11") && long.contains("15"))
    #expect(!long.contains(":"))
    #expect(!ItemLength.string(ms: 2_640_000)!.contains(":"))
}

@Test func aPageCoverFitsItsWidthAndHeight() {
    #expect(PageCover.size(aspect: 1, width: 268) == CGSize(width: 268, height: 268))
    #expect(PageCover.size(aspect: 1, width: 500) == CGSize(width: 340, height: 340))
    #expect(PageCover.size(aspect: 2.0 / 3.0, width: 300).height == 340)
    #expect(PageCover.size(aspect: 1, width: -10) == .zero)
}
