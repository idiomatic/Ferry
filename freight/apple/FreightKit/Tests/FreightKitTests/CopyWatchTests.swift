import AVFoundation
import Foundation
import Testing
@testable import FreightKit

/// An item of a file that isn't there, which fails as its player loads it.
private func missing() -> AVPlayerItem {
    AVPlayerItem(url: URL(fileURLWithPath: "/nonexistent/\(UUID().uuidString).m4a"))
}

/// Waits up to 5 seconds for `done`.
@MainActor
private func until(_ done: () -> Bool) async throws {
    let clock = ContinuousClock()
    let began = clock.now
    while !done(), clock.now - began < .seconds(5) { try await Task.sleep(for: .milliseconds(20)) }
}

@MainActor
@Test func aStallIsCountedWhileItLasts() async throws {
    // A plain player keeps its item, failed or not, where a queue player
    // would drop it.
    let player = AVPlayer(playerItem: missing())
    var heard: [CopyTrouble] = []
    let watch = CopyWatch(player, interval: .milliseconds(50)) { _, trouble in
        if case .stalled = trouble { heard.append(trouble) }
    }
    defer { watch.stop() }
    watch.watchStall(true)
    try await until { heard.count >= 2 }
    #expect(Array(heard.prefix(2)) == [.stalled(checks: 1), .stalled(checks: 2)])
    // Ended, then again: counted afresh.
    watch.watchStall(false)
    heard = []
    try await Task.sleep(for: .milliseconds(150))
    #expect(heard.isEmpty)
    watch.watchStall(true)
    try await until { !heard.isEmpty }
    #expect(heard.first == .stalled(checks: 1))
}

@MainActor
@Test func aFailedItemIsSaidEvenOnceItsPlayerDropsIt() async throws {
    let item = missing()
    let player = AVQueuePlayer(items: [item])
    var failed: [AVPlayerItem] = []
    let watch = CopyWatch(player) { item, trouble in
        if trouble == .failed { failed.append(item) }
    }
    defer { watch.stop() }
    try await until { !failed.isEmpty }
    #expect(failed.first === item)
    #expect(item.status == .failed)
    // A failure arriving while its copy was checked isn't hidden by the
    // copy's answering.
    let failover = Failover(probe: { _ in true }, sleep: { _ in })
    #expect(await failover.stillServes(URL(string: "http://nas.local/a.m4a")!, .erred))
    #expect(await !failover.stillServes(item, at: URL(string: "http://nas.local/a.m4a")!, .erred))
}

@MainActor
@Test func anotherPlayersItemIsNotHeard() async throws {
    let mine = missing()
    let player = AVQueuePlayer(items: [mine])
    let theirs = missing()
    var erred: [AVPlayerItem] = []
    let watch = CopyWatch(player) { item, trouble in
        if trouble == .erred { erred.append(item) }
    }
    defer { watch.stop() }
    #expect(watch.owns(mine))
    #expect(!watch.owns(theirs))
    NotificationCenter.default.post(name: AVPlayerItem.newErrorLogEntryNotification, object: theirs)
    NotificationCenter.default.post(name: AVPlayerItem.newErrorLogEntryNotification, object: mine)
    try await until { !erred.isEmpty }
    try await Task.sleep(for: .milliseconds(50))
    #expect(erred.count == 1)
    #expect(erred.first === mine)
}
