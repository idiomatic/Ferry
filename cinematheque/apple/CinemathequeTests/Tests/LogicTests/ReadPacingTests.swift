// When the catalog is read back as others' changes stream in
// (ReadPacing.swift): a read waits four times as long as the last took.

import Testing
@testable import Logic

@Test func theFirstReadIsDue() {
    #expect(ReadPacing().due(.now))
}

@Test func aReadWaitsFourTimesAsLongAsTheLastTook() {
    let began = ContinuousClock.now
    let ended = began + .seconds(2)
    var pacing = ReadPacing()
    pacing.read(began: began, ended: ended)
    #expect(!pacing.due(ended))
    #expect(!pacing.due(ended + .milliseconds(7_999)))
    #expect(pacing.due(ended + .seconds(8)))
}

@Test func aQuickReadHardlyWaits() {
    let began = ContinuousClock.now
    var pacing = ReadPacing()
    pacing.read(began: began, ended: began + .milliseconds(10))
    #expect(pacing.due(began + .milliseconds(50)))
}
