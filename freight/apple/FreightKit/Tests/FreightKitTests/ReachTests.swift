import Foundation
import Testing
@testable import FreightKit

@Test func ownNetworkAddressesAreRefused() {
    for own: [UInt8] in [[127, 0, 0, 1], [0, 0, 0, 0], [169, 254, 1, 2], [224, 0, 0, 251], [255, 255, 255, 255],
                         [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1],
                         [0xfe, 0x80, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1],
                         [0xff, 0x02, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0xfb],
                         [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0xff, 0xff, 127, 0, 0, 1]] {
        #expect(Reach.ownNetwork(own), "\(own)")
    }
    for lan: [UInt8] in [[192, 168, 1, 2], [10, 0, 0, 1], [172, 16, 0, 1], [0xfd, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1]] {
        #expect(!Reach.ownNetwork(lan), "\(lan)")
    }
}

@Test func aHostIsPermittedOffItsOwnNetwork() {
    let lan: [UInt8] = [192, 168, 1, 2]
    let linkLocal: [UInt8] = [0xfe, 0x80, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1]
    #expect(Reach.permitted([lan]))
    // A Mac's .local name, beside its LAN's.
    #expect(Reach.permitted([lan, linkLocal]))
    #expect(!Reach.permitted([linkLocal]))
    #expect(!Reach.permitted([lan, [127, 0, 0, 1]]))
    #expect(!Reach.permitted([]))
}

@Test func onlyItsOwnSourcesReachItsOwnNetwork() async {
    let reach = Reach()
    let url = URL(string: "http://127.0.0.1:8008/Hal/cover.jpg")!
    #expect(await !reach.allows(url))
    reach.update(own: ["http://127.0.0.1:8008/Hal/"])
    #expect(await reach.allows(url))
    #expect(await !reach.allows(URL(string: "http://127.0.0.1:8008/HalNot/cover.jpg")!))
    #expect(await !reach.allows(URL(string: "http://127.0.0.1:8009/Hal/cover.jpg")!))
    #expect(await !reach.allows(URL(string: "file:///etc/hosts")!))
    #expect(await !reach.allows(URL(string: "http://localhost/")!))
}

@Test func aCoverIsBounded() {
    #expect(ArtCache.range(Cover(url: "", offset: 10, length: 5, stamp: "")) == 10...14)
    #expect(ArtCache.range(Cover(url: "", offset: -1, length: 5, stamp: "")) == nil)
    #expect(ArtCache.range(Cover(url: "", offset: 0, length: 0, stamp: "")) == nil)
    #expect(ArtCache.range(Cover(url: "", offset: 0, length: ArtCache.largest + 1, stamp: "")) == nil)
    #expect(ArtCache.range(Cover(url: "", offset: .max, length: 2, stamp: "")) == nil)
}

@Test func aFileIsKeptByItsURLWithoutItsFragment() {
    let url = URL(string: "http://perihelion.local:8008/f/a/b.m4a#x")!
    #expect(FileCache.key(url) == "http://perihelion.local:8008/f/a/b.m4a")
}

@Test func aFailedOrDeclinedCrawlWarns() {
    #expect(LastCrawlKind.failed.warns)
    #expect(LastCrawlKind.declined.warns)
    #expect(!LastCrawlKind.away.warns)
    #expect(!LastCrawlKind.crawled.warns)
}

@Test func aDotSegmentLeavesNoOwnSource() async {
    let reach = Reach()
    reach.update(own: ["http://127.0.0.1:8008/Hal/"])
    for path in ["/Hal/../other/a.mp4", "/Hal/%2e%2e/other/a.mp4", "/Hal/./a.mp4", "/Hal/a/%2E%2E/%2E%2E/b"] {
        #expect(!Reach.within("http://127.0.0.1:8008/Hal/", URL(string: "http://127.0.0.1:8008\(path)")!), "\(path)")
        #expect(await !reach.allows(URL(string: "http://127.0.0.1:8008\(path)")!), "\(path)")
    }
    #expect(await reach.allows(URL(string: "http://127.0.0.1:8008/Hal/a..b/c.mp4")!))
}

@Test func anOwnSourceAtLocalhostIsReached() async {
    let reach = Reach()
    let url = URL(string: "http://localhost:8008/Hal/cover.jpg")!
    #expect(await !reach.allows(url))
    reach.update(own: ["http://localhost:8008/Hal/"])
    #expect(await reach.allows(url))
    #expect(await reach.allows(URL(string: "http://LOCALHOST:8008/Hal/cover.jpg")!))
    #expect(await !reach.allows(URL(string: "http://localhost:8008/Other/cover.jpg")!))
}
