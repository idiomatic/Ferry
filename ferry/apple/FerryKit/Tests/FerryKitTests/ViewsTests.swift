import Foundation
import Testing
@testable import FerryKit

@Test func zeroIsANumeralWithItsUnit() {
    #expect(ByteCount.string(0) == "0 KB")
    #expect(ByteCount.string(2_100_000_000) == "2.1 GB")
}

@Test func aColumnKeepsOneUnitAndPrecision() {
    let column = ByteColumn(largest: 2_200_000_000)
    #expect(column.heading == "Size (GB)")
    #expect(column.shown(0) == "0.00")
    #expect(column.shown(990_000_000, of: 2_200_000_000) == "0.99 of 2.20")
    #expect(ByteColumn(largest: 0).shown(0) == "0")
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
    #expect(old.seenText == "Seen just now")
}
