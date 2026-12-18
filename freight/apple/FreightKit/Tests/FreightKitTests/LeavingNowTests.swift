import Foundation
import Testing
@testable import FreightKit

/// A Leaving Now whose screen and passes are counted, trying again soon.
@MainActor private final class Rig {
    var awake: [Bool] = []
    var passes = 0
    lazy var leaving = LeavingNow(retryAfter: .milliseconds(50), keepAwake: { [unowned self] in awake.append($0) }, reconcile: { [unowned self] in passes += 1 })
}

@MainActor @Test func leavingNowNeedsSomethingComing() {
    let rig = Rig()
    rig.leaving.start(coming: false)
    #expect(!rig.leaving.isOn)
    #expect(rig.awake.isEmpty)
    #expect(rig.leaving.note(app: "Hal", coming: false, done: 0, total: 0, problem: nil) == "Everything you've asked for is downloaded.")
    #expect(rig.leaving.note(app: "Hal", coming: true, done: 0, total: 0, problem: nil).hasSuffix("as downloads stop when Hal isn't open."))
}

@MainActor @Test func leavingNowKeepsTheScreenOnAndEndsOnItsOwn() {
    let rig = Rig()
    rig.leaving.start(coming: true)
    #expect(rig.leaving.isOn)
    #expect(rig.awake == [true])
    #expect(rig.passes == 1)
    #expect(rig.leaving.note(app: "Hal", coming: true, done: 1_200_000_000, total: 3_400_000_000, problem: nil)
        == "Downloading what you've asked for (1.2 GB of 3.4 GB). Keep Hal open: the screen stays on until it's done.")
    // Everything here: done, the screen sleeping again.
    rig.leaving.update(coming: false, here: 0)
    #expect(!rig.leaving.isOn)
    #expect(rig.awake == [true, false])
}

@MainActor @Test func leavingNowWaitsForASourceAwayAndTriesAgain() async throws {
    let rig = Rig()
    rig.leaving.update(coming: true, here: 100)
    rig.leaving.start(coming: true)
    rig.leaving.reconciled(coming: true, away: "perihelion")
    #expect(rig.leaving.waitingFor == "perihelion")
    #expect(rig.leaving.note(app: "Hal", coming: true, done: 0, total: 0, problem: "Downloading failed.")
        == "Waiting for perihelion to come back… Trying again every 0 seconds while Hal stays open.")
    // Tried again after each wait, a pass ending or not.
    try await Task.sleep(for: .milliseconds(200))
    #expect(rig.passes >= 3)
    // Read with nothing more here: still waiting; bytes coming: no longer.
    rig.leaving.update(coming: true, here: 100)
    #expect(rig.leaving.waitingFor == "perihelion")
    rig.leaving.update(coming: true, here: 200)
    #expect(rig.leaving.waitingFor == nil)
    // A pass leaving none away but failing: its problem, tried again.
    rig.leaving.reconciled(coming: true, away: nil)
    #expect(rig.leaving.note(app: "Hal", coming: true, done: 0, total: 0, problem: "Downloading failed.")
        == "Downloading failed. Trying again every 0 seconds while Hal stays open.")
    // Stopped: no pass after.
    rig.leaving.stop()
    let passes = rig.passes
    try await Task.sleep(for: .milliseconds(200))
    #expect(rig.passes == passes)
    #expect(rig.awake == [true, false])
}
