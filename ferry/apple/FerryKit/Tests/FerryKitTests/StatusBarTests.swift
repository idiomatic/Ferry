#if os(macOS)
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

@MainActor @Test func sayingNothingShowsNothing() {
    let fade = StatusFade(delay: .milliseconds(50))
    fade.changed(StatusLine())
    #expect(!fade.visible(StatusLine(), hovering: true))
}

@MainActor @Test func fadesAfterItsDelay() async throws {
    let fade = StatusFade(delay: .milliseconds(50))
    fade.changed(counts)
    #expect(fade.visible(counts, hovering: false))
    try await Task.sleep(for: .milliseconds(300))
    #expect(!fade.visible(counts, hovering: false))
    // The pointer near brings it back.
    #expect(fade.visible(counts, hovering: true))
}

@MainActor @Test func heldWhileSomethingRunsOrStaysWrong() async throws {
    let fade = StatusFade(delay: .milliseconds(50))
    for line in [running, wrong] {
        fade.changed(line)
        try await Task.sleep(for: .milliseconds(300))
        #expect(fade.visible(line, hovering: false))
    }
}

@MainActor @Test func aChangeShowsItAfreshAndRestartsItsDelay() async throws {
    let fade = StatusFade(delay: .milliseconds(200))
    fade.changed(counts)
    try await Task.sleep(for: .milliseconds(120))
    let more = StatusLine(rest: "25 books")
    fade.changed(more)
    try await Task.sleep(for: .milliseconds(120))
    // 240 ms since the first change, 120 since the second: shown still.
    #expect(fade.visible(more, hovering: false))
    try await Task.sleep(for: .milliseconds(400))
    #expect(!fade.visible(more, hovering: false))
}

@MainActor @Test func whatRanFadesOnceItEnds() async throws {
    let fade = StatusFade(delay: .milliseconds(50))
    fade.changed(running)
    try await Task.sleep(for: .milliseconds(150))
    fade.changed(counts)
    #expect(fade.visible(counts, hovering: false))
    try await Task.sleep(for: .milliseconds(300))
    #expect(!fade.visible(counts, hovering: false))
}
#endif
