#if os(macOS)
import Foundation
import Testing
@testable import FerryKit

// The status bar's fade: shown afresh as it changes, faded after its delay
// unless what it says holds it, or the pointer is near.

private let counts = StatusLine(rest: "24 books")
private let running = StatusLine(rest: "24 books", activity: StatusActivity("Looking in 1 of 3 sources…", progress: 0.3))
private let sweeping = StatusLine(rest: "24 books", activity: StatusActivity("Downloading…", hold: .onHover))
private let wrong = StatusLine(rest: "24 books", problem: "Couldn't reach a source.")

@Test func whatHoldsTheBar() {
    #expect(!counts.holds)
    #expect(running.holds)
    #expect(!sweeping.holds)
    #expect(wrong.holds)
}

@Test func progressIsKeptWithinItsBar() {
    #expect(StatusActivity("", progress: 1.5).progress == 1)
    #expect(StatusActivity("", progress: -1).progress == 0)
    #expect(StatusActivity("").progress == nil)
}

@Test func anActivitysMovingIsNoNews() {
    var moved = sweeping
    moved.activity?.progress = 0.9
    moved.activity?.text = "Downloading more…"
    #expect(moved.news == sweeping.news)
    #expect(running.news != counts.news)
    #expect(wrong.news != counts.news)
}

/// A clock the tests step: time passes only as they advance it, each
/// sleeper due by then woken, so no test rides real time.
final class SteppedClock: Clock, @unchecked Sendable {
    struct Instant: InstantProtocol {
        var offset: Duration
        func advanced(by duration: Duration) -> Instant { Instant(offset: offset + duration) }
        func duration(to other: Instant) -> Duration { other.offset - offset }
        static func < (a: Instant, b: Instant) -> Bool { a.offset < b.offset }
    }

    private let lock = NSLock()
    private var current = Instant(offset: .zero)
    private var sleepers: [UUID: (deadline: Instant, wake: CheckedContinuation<Void, Error>)] = [:]

    var now: Instant { lock.withLock { current } }
    var minimumResolution: Duration { .zero }

    func sleep(until deadline: Instant, tolerance: Duration?) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (wake: CheckedContinuation<Void, Error>) in
                let due = lock.withLock {
                    if Task.isCancelled || deadline <= current { return true }
                    sleepers[id] = (deadline, wake)
                    return false
                }
                if due { wake.resume() }
            }
        } onCancel: {
            lock.withLock { sleepers.removeValue(forKey: id) }?.wake.resume(throwing: CancellationError())
        }
    }

    /// Time passes by `duration`, waking each sleeper due.
    func advance(by duration: Duration) {
        let due = lock.withLock {
            current = current.advanced(by: duration)
            let due = sleepers.filter { $0.value.deadline <= current }
            for id in due.keys { sleepers.removeValue(forKey: id) }
            return due.values.map(\.wake)
        }
        for wake in due { wake.resume() }
    }
}

// Each fade runs on a stepped clock, its timer awaited once it's due.

@MainActor @Test func sayingNothingShowsNothing() {
    let fade = StatusFade(delay: .seconds(3), clock: SteppedClock())
    fade.changed(StatusLine())
    #expect(!fade.visible(StatusLine(), hovering: true))
}

@MainActor @Test func fadesAfterItsDelay() async {
    let clock = SteppedClock()
    let fade = StatusFade(delay: .seconds(3), clock: clock)
    fade.changed(counts)
    clock.advance(by: .milliseconds(2_999))
    #expect(fade.visible(counts, hovering: false))
    clock.advance(by: .milliseconds(1))
    await fade.timer?.value
    #expect(!fade.visible(counts, hovering: false))
    // The pointer near brings it back.
    #expect(fade.visible(counts, hovering: true))
}

@MainActor @Test func heldWhileSomethingRunsOrStaysWrong() async {
    let clock = SteppedClock()
    let fade = StatusFade(delay: .seconds(3), clock: clock)
    for line in [running, wrong] {
        fade.changed(line)
        #expect(fade.timer == nil)
        clock.advance(by: .seconds(60))
        #expect(fade.visible(line, hovering: false))
    }
}

@MainActor @Test func aChangeShowsItAfreshAndRestartsItsDelay() async {
    let clock = SteppedClock()
    let fade = StatusFade(delay: .seconds(3), clock: clock)
    fade.changed(counts)
    let first = fade.timer
    clock.advance(by: .seconds(2))
    let more = StatusLine(rest: "25 books")
    fade.changed(more)
    // The first timer, canceled, ends without fading it.
    await first?.value
    clock.advance(by: .seconds(2))
    // 4 seconds since the first change, 2 since the second: shown still.
    #expect(fade.visible(more, hovering: false))
    clock.advance(by: .seconds(1))
    await fade.timer?.value
    #expect(!fade.visible(more, hovering: false))
}

@MainActor @Test func whatRanFadesOnceItEnds() async {
    let clock = SteppedClock()
    let fade = StatusFade(delay: .seconds(3), clock: clock)
    fade.changed(running)
    clock.advance(by: .seconds(10))
    fade.changed(counts)
    #expect(fade.visible(counts, hovering: false))
    clock.advance(by: .seconds(3))
    await fade.timer?.value
    #expect(!fade.visible(counts, hovering: false))
}
#endif
