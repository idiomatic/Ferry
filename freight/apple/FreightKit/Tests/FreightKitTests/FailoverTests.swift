import Foundation
import Synchronization
import Testing
@testable import FreightKit

private let a = URL(string: "http://nas.example/a.mp4")!
private let b = URL(string: "http://mac.example:8000/b.mp4")!
private let c = URL(string: "http://pi.example/c.mp4")!

/// Copies answering as a test says, round by round, and waits counted,
/// not waited: a fake network and clock.
private final class Fake: Sendable {
    /// Each round's copies that answer; the last round's from then on.
    let rounds: [Set<URL>]
    private let state = Mutex<(round: Int, sleeps: [Duration], asked: [URL])>((0, [], []))

    init(_ rounds: [Set<URL>]) { self.rounds = rounds }

    var sleeps: [Duration] { state.withLock { $0.sleeps } }
    var asked: [URL] { state.withLock { $0.asked } }

    @MainActor var failover: Failover {
        Failover(probe: { url in self.answers(url) }, sleep: { self.slept($0) })
    }

    private func answers(_ url: URL) -> Bool {
        state.withLock { s in
            s.asked.append(url)
            return rounds[min(s.round, rounds.count - 1)].contains(url)
        }
    }

    private func slept(_ d: Duration) {
        state.withLock { s in
            s.sleeps.append(d)
            s.round += 1
        }
    }
}

@Test func theChosenKindsCopiesAreRacedTheRestFollowInOrder() async {
    let d = URL(string: "http://other.example/d.mp4")!
    let ordered = await Failover.ordered([a, b, c, d], racing: 3) { $0.reversed() }
    #expect(ordered == [c, b, a, d])
    // One alone isn't raced.
    let alone = await Failover.ordered([a, b], racing: 1) { _ in Issue.record("raced"); return [] }
    #expect(alone == [a, b])
}

@MainActor @Test func startingTakesTheFirstThatLoads() async {
    var notes: [Failover.Note] = []
    let fake = Fake([[]])
    let first = await fake.failover.start([a, b, c], load: { $0 != a }, note: { notes.append($0) })
    #expect(first == b)
    #expect(notes == [.lost(a)])
    // Nothing asked first: the player's own loading tells.
    #expect(fake.asked.isEmpty)
    #expect(await fake.failover.start([a], load: { _ in false }) == nil)
}

@MainActor @Test func aCopyThatStopsGivesWayToTheFirstThatAnswersAndLoads() async {
    var notes: [Failover.Note] = []
    var loaded: [URL] = []
    // Its own copy's gone; b answers but doesn't load; c does both.
    let fake = Fake([[b, c]])
    let outcome = await fake.failover.failOver([a, b, c], begun: true, load: { url in
        loaded.append(url)
        return url == c
    }, note: { notes.append($0) })
    #expect(outcome == .playing(c))
    #expect(loaded == [b, c])
    #expect(notes == [.lost(b)])
    #expect(fake.sleeps.isEmpty)
}

@MainActor @Test func withNoneAnsweringItChecksEveryIntervalUntilOneDoes() async {
    var notes: [Failover.Note] = []
    // Nothing for three rounds, then its own copy's back.
    let fake = Fake([[], [], [], [a]])
    let outcome = await fake.failover.failOver([a, b], begun: true, load: { _ in true }, note: { notes.append($0) })
    #expect(outcome == .playing(a))
    #expect(fake.sleeps == [Failover.interval, Failover.interval, Failover.interval])
    // Said once, not each round.
    #expect(notes == [.waiting])
    #expect(fake.asked == [a, b, a, b, a, b, a])
}

@MainActor @Test func anItemNotYetBegunWithNoneAnsweringIsGivenUp() async {
    var notes: [Failover.Note] = []
    let fake = Fake([[], [a]])
    let outcome = await fake.failover.failOver([a, b], begun: false, load: { _ in true }, note: { notes.append($0) })
    #expect(outcome == .gaveUp)
    #expect(fake.sleeps.isEmpty)
    #expect(notes.isEmpty)
}

@MainActor @Test func waitingEndsAsItsTaskIsCanceled() async {
    let fake = Fake([[]])
    let task = Task { await fake.failover.failOver([a], begun: true, load: { _ in true }) }
    while fake.sleeps.count < 3 { await Task.yield() }
    task.cancel()
    #expect(await task.value == .canceled)
}

@MainActor @Test func aCopyReachRefusesIsNeverTried() async {
    var notes: [Failover.Note] = []
    var loaded: [URL] = []
    let failover = Failover(probe: { _ in true }, allowed: { $0 != a }, sleep: { _ in })
    let outcome = await failover.failOver([a, b], begun: true, load: { loaded.append($0); return true }, note: { notes.append($0) })
    #expect(outcome == .playing(b))
    #expect(loaded == [b])
    #expect(notes == [.refused(a)])
    #expect(await failover.start([a, b], load: { _ in true }) == b)
}

@MainActor @Test func aRefusedFirstCopyIsNeverMadeAPlayerItemOrLoaded() async {
    var notes: [Failover.Note] = []
    var loaded: [URL] = []
    let failover = Failover(probe: { _ in true }, allowed: { $0 != a }, sleep: { _ in })
    // As an app queues an item: of what `playable` gave alone, before any
    // loads.
    let copies = await failover.playable([a, b, c], note: { notes.append($0) })
    #expect(copies == [b, c])
    #expect(notes == [.refused(a)])
    #expect(await failover.start(copies, load: { loaded.append($0); return true }) == b)
    #expect(!loaded.contains(a))
    // An item whose only copy is refused has nothing to queue.
    #expect(await failover.playable([a]).isEmpty)
}

@MainActor @Test func aLoadEndedByCancelingNotesNothing() async {
    var notes: [Failover.Note] = []
    let fake = Fake([[a, b]])
    let task = Task { @MainActor in
        await fake.failover.start([a, b], load: { _ in
            withUnsafeCurrentTask { $0?.cancel() }
            return false
        }, note: { notes.append($0) })
    }
    #expect(await task.value == nil)
    #expect(notes.isEmpty)
    let failing = Task { @MainActor in
        await fake.failover.failOver([a, b], begun: true, load: { _ in
            withUnsafeCurrentTask { $0?.cancel() }
            return false
        }, note: { notes.append($0) })
    }
    #expect(await failing.value == .canceled)
    #expect(notes.isEmpty)
}

@MainActor @Test func aTroubledCopyIsJudged() async {
    let fake = Fake([[a]])
    let failover = fake.failover
    #expect(!(await failover.stillServes(a, .failed)))
    #expect(await failover.stillServes(a, .erred))
    #expect(!(await failover.stillServes(b, .erred)))
    // A stall's copy that still answers is given its first check, then
    // reloaded.
    #expect(await failover.stillServes(a, .stalled(checks: 1)))
    #expect(!(await failover.stillServes(a, .stalled(checks: 2))))
    #expect(!(await failover.stillServes(b, .stalled(checks: 1))))
}

@Test func filesAnswerWhileThereAndPlayWhereverReachWouldRefuse() async throws {
    let file = FileManager.default.temporaryDirectory.appending(path: "failover-\(UUID().uuidString).mp4")
    try Data([0]).write(to: file)
    #expect(await Failover.answers(file))
    #expect(await Failover.allowed(file, reach: Reach()))
    try FileManager.default.removeItem(at: file)
    #expect(!(await Failover.answers(file)))
    // Another device's source at this device's own network.
    #expect(!(await Failover.allowed(URL(string: "http://127.0.0.1:8642/media/a.mp4")!, reach: Reach())))
}
