// Playing on (PlayOn.swift): an episode ending while the next is found,
// none after, and episodes with no copy to play passed over, with a fake
// library of episodes and copies.

import Foundation
import Testing
@testable import Logic

/// Holds back what waits on it until it's opened, so a test orders what
/// happens while the next is still being found.
@MainActor
private final class Gate {
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private var open = false

    func wait() async {
        guard !open else { return }
        await withCheckedContinuation { waiting.append($0) }
    }

    func release() {
        open = true
        for w in waiting { w.resume() }
        waiting = []
    }
}

/// A session's side of playing on: what it found, queued, and finished.
@MainActor
private final class Player {
    let gate = Gate()
    /// Each item's next, as the library has it; none for the last.
    var nexts: [String: String] = [:]
    var asked: [String] = []
    var queued: [(entry: String, resume: Bool)] = []
    var finished = 0
    lazy var playOn = PlayOn<String>(
        find: { [unowned self] item in
            asked.append(item)
            await gate.wait()
            return nexts[item]
        },
        queue: { [unowned self] entry, resume in queued.append((entry, resume)) },
        finished: { [unowned self] in finished += 1 })
}

@Test func queuesTheNextAheadOfTheEnd() async {
    let p = Player()
    p.nexts = ["s01e01": "s01e02"]
    p.gate.release()
    p.playOn.started("s01e01")
    // Asked once as it starts, however often it's told.
    p.playOn.started("s01e01")
    await p.playOn.settled()
    #expect(p.asked == ["s01e01"])
    #expect(p.queued.map(\.entry) == ["s01e02"])
    #expect(p.queued.map(\.resume) == [false])
    p.playOn.ended("s01e01")
    #expect(p.finished == 0)
    #expect(p.queued.count == 1)
}

@Test func anEpisodeEndingWhileTheNextIsFoundPlaysItOnceFound() async {
    let p = Player()
    p.nexts = ["s01e01": "s01e02"]
    p.playOn.started("s01e01")
    p.playOn.ended("s01e01")
    #expect(p.queued.isEmpty)
    p.gate.release()
    await p.playOn.settled()
    #expect(p.queued.map(\.entry) == ["s01e02"])
    // Played at once, as the one before it played out.
    #expect(p.queued.map(\.resume) == [true])
    #expect(p.finished == 0)
    // The next one's end isn't early.
    p.playOn.started("s01e02")
    await p.playOn.settled()
    #expect(p.finished == 0)
    p.playOn.ended("s01e02")
    #expect(p.finished == 1)
}

@Test func noneAfterFinishesAtTheEnd() async {
    let p = Player()
    p.gate.release()
    p.playOn.started("s01e10")
    await p.playOn.settled()
    #expect(p.finished == 0)
    p.playOn.ended("s01e10")
    #expect(p.finished == 1)
    #expect(p.queued.isEmpty)
}

@Test func noneAfterFoundOnceEndedFinishes() async {
    let p = Player()
    p.playOn.started("s01e10")
    p.playOn.ended("s01e10")
    #expect(p.finished == 0)
    p.gate.release()
    await p.playOn.settled()
    #expect(p.finished == 1)
    #expect(p.queued.isEmpty)
}

@Test func anotherItemsEndIsntThisOnes() async {
    let p = Player()
    p.gate.release()
    p.playOn.started("s01e10")
    await p.playOn.settled()
    p.playOn.ended("s01e09")
    #expect(p.finished == 0)
}

@Test func closedHandsNothingOver() async {
    let p = Player()
    p.nexts = ["s01e01": "s01e02"]
    p.playOn.started("s01e01")
    p.playOn.ended("s01e01")
    p.playOn.close()
    p.gate.release()
    await p.playOn.settled()
    #expect(p.queued.isEmpty)
    #expect(p.finished == 0)
    p.playOn.started("s01e02")
    #expect(p.asked == ["s01e01"])
}

/// A season's episodes in order, those with copies, and those whose copies
/// may be played from (`Reach`'s check).
private struct Library {
    let order = ["s01e01", "s01e02", "s01e03", "s01e04", "s01e05"]
    var copies: Set<String> = ["s01e01", "s01e03", "s01e04", "s01e05"]
    var playable: Set<String> = ["s01e01", "s01e04", "s01e05"]

    func after(_ item: String) -> String? {
        order.firstIndex(of: item).flatMap { $0 + 1 < order.count ? order[$0 + 1] : nil }
    }

    func first(after item: String, stop: () -> Bool = { false }) async -> String? {
        await PlayOn<String>.first(after: item, after: after, entry: { copies.contains($0) ? "copy of \($0)" : nil }, check: { entry in
            playable.contains(String(entry.dropFirst("copy of ".count))) ? entry : nil
        }, stop: stop)
    }
}

@Test func unplayablesArePassedOver() async {
    let library = Library()
    // s01e02 has no copy, s01e03 none it may play from.
    #expect(await library.first(after: "s01e01") == "copy of s01e04")
    #expect(await library.first(after: "s01e04") == "copy of s01e05")
    #expect(await library.first(after: "s01e05") == nil)
    var none = library
    none.playable = ["s01e01"]
    #expect(await none.first(after: "s01e01") == nil)
    #expect(await library.first(after: "s01e01", stop: { true }) == nil)
}
