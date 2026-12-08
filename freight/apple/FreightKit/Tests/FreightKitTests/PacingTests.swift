import Foundation
import ImageIO
import Testing
@testable import FreightKit

/// A grayscale PNG of one bit a pixel, all black, `width` by `height`:
/// its rows deflate to almost nothing, however many pixels it says.
private func blackPNG(width: Int, height: Int) throws -> Data {
    func be32(_ v: UInt32) -> Data { withUnsafeBytes(of: v.bigEndian) { Data($0) } }
    func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0..<8 { crc = crc & 1 == 1 ? (crc >> 1) ^ 0xEDB8_8320 : crc >> 1 }
        }
        return ~crc
    }
    func chunk(_ type: String, _ body: Data) -> Data {
        let typed = Data(type.utf8) + body
        return be32(UInt32(body.count)) + typed + be32(crc32(typed))
    }
    // Each row its filter byte (none) and its bits, all zero.
    let raw = Data(count: height * (1 + (width + 7) / 8))
    // Its Adler-32, of zeros alone: A stays 1, B gains 1 a byte.
    let (a, b) = (UInt32(1), UInt32(raw.count % 65521))
    let deflated = try (raw as NSData).compressed(using: .zlib) as Data
    let zlib = Data([0x78, 0x9C]) + deflated + be32(b << 16 | a)
    var header = be32(UInt32(width)) + be32(UInt32(height))
    header += Data([1, 0, 0, 0, 0]) // 1 bit, grayscale, deflate, no filter, no interlace
    return Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) + chunk("IHDR", header) + chunk("IDAT", zlib) + chunk("IEND", Data())
}

@Test func aCoverSayingTooManyPixelsIsntDecoded() throws {
    // A real PNG, as one of a sane size decodes.
    let small = try blackPNG(width: 640, height: 480)
    let image = try #require(ArtCache.decode(small, 100))
    #expect(max(image.width, image.height) == 100)
    // 144 megapixels in a few kilobytes: refused before it's decoded.
    let huge = try blackPNG(width: 12_000, height: 12_000)
    #expect(huge.count < 1 << 20)
    #expect(ArtCache.decode(huge, 100) == nil)
}

/// A server sending a byte every 100 ms, `count` of them.
private func trickling(_ count: Int) async throws -> TestServer {
    try await TestServer { _ in
        TestServer.Answer(chunks: Array(repeating: Data([0]), count: count), pause: .milliseconds(100))
    }
}

@Test func aCoverTricklingInIsGivenUpOnOnceAStepPassesWithoutAMebibyte() async throws {
    let server = try await trickling(100)
    defer { server.stop() }
    let reach = Reach()
    reach.update(own: [server.base + "/"])
    let cover = Cover(url: "\(server.base)/a.m4b", offset: 0, length: 100, stamp: "")
    let began = ContinuousClock.now
    #expect(await ArtCache.fetch(cover, session: Fetching.session, reach: reach, step: .milliseconds(500)) == nil)
    #expect(ContinuousClock.now - began < .seconds(3))
    // One coming at once, within the same step: had.
    let quick = try await TestServer { _ in TestServer.Answer(chunks: [Data(count: 100)]) }
    defer { quick.stop() }
    reach.update(own: [server.base + "/", quick.base + "/"])
    let had = await ArtCache.fetch(Cover(url: "\(quick.base)/a.m4b", offset: 0, length: 100, stamp: ""), session: Fetching.session, reach: reach, step: .milliseconds(500))
    #expect(had?.count == 100)
}

@Test func aCoverIsHadFromItsOtherPlacesWhereItsOwnIsRefusedOrFails() async throws {
    let missing = try await TestServer { _ in TestServer.Answer(status: 404) }
    defer { missing.stop() }
    let good = try await TestServer { _ in TestServer.Answer(chunks: [Data(count: 100)]) }
    defer { good.stop() }
    let reach = Reach()
    reach.update(own: [missing.base + "/", good.base + "/"])
    // Its own not allowed (not http), the next not there, the last had.
    let cover = Cover(url: "file:///a.m4v", others: ["\(missing.base)/a.m4v", "\(good.base)/a.m4v"], offset: 0, length: 100, stamp: "")
    #expect(await ArtCache.fetch(cover, session: Fetching.session, reach: reach)?.count == 100)
    #expect(missing.paths.count == 1)
    // Past `mostPlaces`, none is tried.
    let far = Cover(url: "file:///a.m4v", others: Array(repeating: "file:///b.m4v", count: ArtCache.mostPlaces - 1) + ["\(good.base)/a.m4v"], offset: 0, length: 100, stamp: "")
    #expect(await ArtCache.fetch(far, session: Fetching.session, reach: reach) == nil)
}

@Test func aFileTricklingInIsGivenUpOnOnceAStepPassesWithoutAMebibyteItsPartDeleted() async throws {
    let server = try await trickling(100)
    defer { server.stop() }
    let dir = URL.cachesDirectory.appending(path: "FreightKitTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let local = dir.appending(path: "a.m4b")
    let began = ContinuousClock.now
    await #expect(throws: URLError.self) {
        try await FileCache.fetch(URL(string: "\(server.base)/a.m4b")!, to: local, cap: 1 << 30, step: .milliseconds(500))
    }
    #expect(ContinuousClock.now - began < .seconds(3))
    #expect((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) == [])
    // Mebibytes coming each well within a step: fetched whole, however
    // long it takes in all.
    let steady = try await TestServer { _ in
        TestServer.Answer(chunks: Array(repeating: Data(count: 1 << 20), count: 6), pause: .milliseconds(150))
    }
    defer { steady.stop() }
    try await FileCache.fetch(URL(string: "\(steady.base)/b.m4b")!, to: local, cap: 1 << 30, step: .milliseconds(500))
    #expect((try? Data(contentsOf: local))?.count == 6 << 20)
}
