import Foundation
import Testing
@testable import FreightKit

@Test func aRedirectIsFollowedOnlyWithinItsOrigin() async throws {
    // Another origin (another port): what a redirect mustn't reach.
    let elsewhere = try await TestServer { _ in .body("secret") }
    defer { elsewhere.stop() }
    let server = try await TestServer { path in
        switch path {
        case "/away": .redirect("\(elsewhere.base)/secret")
        case "/here": .redirect("/there")
        default: .body("ok")
        }
    }
    defer { server.stop() }
    let (away, awayResponse) = try await Fetching.session.data(from: URL(string: "\(server.base)/away")!)
    #expect((awayResponse as? HTTPURLResponse)?.statusCode == 302)
    #expect(String(decoding: away, as: UTF8.self) != "secret")
    #expect(elsewhere.paths.isEmpty)
    let (here, hereResponse) = try await Fetching.session.data(from: URL(string: "\(server.base)/here")!)
    #expect((hereResponse as? HTTPURLResponse)?.statusCode == 200)
    #expect(String(decoding: here, as: UTF8.self) == "ok")
    #expect(server.paths == ["/away", "/here", "/there"])
}

@Test func aCopyRedirectedAwayDoesNotAnswer() async throws {
    let elsewhere = try await TestServer { _ in Answer206() }
    defer { elsewhere.stop() }
    let server = try await TestServer { _ in .redirect("\(elsewhere.base)/a.mp4") }
    defer { server.stop() }
    #expect(!(await Failover.answers(URL(string: "\(server.base)/a.mp4")!)))
    #expect(elsewhere.paths.isEmpty)
    #expect(await Failover.answers(URL(string: "\(elsewhere.base)/a.mp4")!))
}

private func Answer206() -> TestServer.Answer {
    TestServer.Answer(status: 206, headers: ["Content-Range": "bytes 0-0/1"], chunks: [Data([0])])
}

@Test func aFileRedirectedAwayIsNotFetched() async throws {
    let elsewhere = try await TestServer { _ in .body("secret") }
    defer { elsewhere.stop() }
    let server = try await TestServer { _ in .redirect("\(elsewhere.base)/secret.txt") }
    defer { server.stop() }
    let reach = Reach()
    reach.update(own: [server.base + "/"])
    let cache = FileCache(directory: "FreightKitTests-\(UUID().uuidString)", limit: 1 << 20, reach: reach)
    await #expect(throws: FileCache.Failure.self) { try await cache.file(for: URL(string: "\(server.base)/a.txt")!) }
    #expect(elsewhere.paths.isEmpty)
}

@Test func aFetchIsCanceledOnceItsReaderIs() async throws {
    // A slow file: 64 KiB every 50 ms, some 40 seconds in all.
    let server = try await TestServer { _ in
        TestServer.Answer(chunks: Array(repeating: Data(count: 64 << 10), count: 800), pause: .milliseconds(50))
    }
    defer { server.stop() }
    let reach = Reach()
    reach.update(own: [server.base + "/"])
    let name = "FreightKitTests-\(UUID().uuidString)"
    let cache = FileCache(directory: name, limit: 1 << 30, reach: reach)
    let reader = Task { try await cache.file(for: URL(string: "\(server.base)/a.m4b")!) }
    let clock = ContinuousClock()
    let began = clock.now
    while server.sent == 0, clock.now - began < .seconds(5) { try await Task.sleep(for: .milliseconds(20)) }
    #expect(server.sent > 0)
    reader.cancel()
    await #expect(throws: (any Error).self) { try await reader.value }
    // Its connection closed soon, not after the whole file.
    let canceled = clock.now
    while server.ended == 0, clock.now - canceled < .seconds(5) { try await Task.sleep(for: .milliseconds(20)) }
    #expect(server.ended == 1)
    let sent = server.sent
    try await Task.sleep(for: .milliseconds(300))
    #expect(server.sent == sent)
    #expect(sent < 800 * (64 << 10))
    // Nothing kept, not even its partial file.
    let dir = URL.cachesDirectory.appending(path: name)
    #expect((try? FileManager.default.contentsOfDirectory(atPath: dir.path))?.isEmpty ?? true)
    try? FileManager.default.removeItem(at: dir)
}

@Test func aFetchTwoWaitForGoesOnWhileOneIsLeft() async throws {
    let server = try await TestServer { _ in
        TestServer.Answer(chunks: Array(repeating: Data(count: 1 << 10), count: 10), pause: .milliseconds(30))
    }
    defer { server.stop() }
    let reach = Reach()
    reach.update(own: [server.base + "/"])
    let name = "FreightKitTests-\(UUID().uuidString)"
    let cache = FileCache(directory: name, limit: 1 << 30, reach: reach)
    let url = URL(string: "\(server.base)/b.m4b")!
    let first = Task { try await cache.file(for: url) }
    let second = Task { try await cache.file(for: url) }
    while server.sent == 0 { try await Task.sleep(for: .milliseconds(10)) }
    first.cancel()
    let file = try await second.value
    #expect((try? Data(contentsOf: file))?.count == 10 << 10)
    // One fetch for both.
    #expect(server.paths == ["/b.m4b"])
    try? FileManager.default.removeItem(at: URL.cachesDirectory.appending(path: name))
}
