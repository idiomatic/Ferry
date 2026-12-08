// Which copy VLC is handed (HandOff.swift): the first `Reach` allows, as
// Apple's players are handed, by FreightKit's own check.

import FreightKit
import Foundation
import Testing
@testable import Logic

private let loopback = URL(string: "http://127.0.0.1:8008/Video/Arrival%20(2016).mkv")!
private let linkLocal = URL(string: "http://169.254.1.2:8008/Video/Arrival%20(2016).mkv")!
private let lan = URL(string: "http://10.0.0.2/Video/Arrival%20(2016).mkv")!
private let download = URL(filePath: "/Users/hal/Movies/Downloads/Arrival (2016).mkv")

@Test func vlcIsHandedTheFirstCopyReachAllows() async {
    let reach = Reach()
    var refused: [URL] = []
    let chosen = await HandOff.copy(of: [loopback, linkLocal, lan, download], allowed: { await Failover.allowed($0, reach: reach) }, refused: { refused.append($0) })
    #expect(chosen == lan)
    #expect(refused == [loopback, linkLocal])
    // A download's file, as Apple's players are.
    #expect(await HandOff.copy(of: [loopback, download], allowed: { await Failover.allowed($0, reach: reach) }) == download)
}

@Test func vlcIsHandedNothingWithNoCopyAllowed() async {
    let reach = Reach()
    #expect(await HandOff.copy(of: [loopback, linkLocal], allowed: { await Failover.allowed($0, reach: reach) }) == nil)
    #expect(await HandOff.copy(of: [], allowed: { _ in true }) == nil)
    // This device's own source, at its own network, is allowed.
    reach.update(own: ["http://127.0.0.1:8008/Video/"])
    #expect(await HandOff.copy(of: [loopback, lan], allowed: { await Failover.allowed($0, reach: reach) }) == loopback)
}
