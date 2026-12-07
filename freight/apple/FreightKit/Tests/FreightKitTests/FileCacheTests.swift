import Foundation
import Testing
@testable import FreightKit

/// A directory of its own in the caches folder, and its URL.
private func scratch() -> (name: String, url: URL) {
    let name = "FreightKitTests-\(UUID().uuidString)"
    return (name, URL.cachesDirectory.appending(path: name, directoryHint: .isDirectory))
}

/// Writes `size` bytes to `name` in `dir`, last used `ago` seconds before
/// `now`.
private func file(_ dir: URL, _ name: String, size: Int, ago: TimeInterval, now: Date) throws {
    let url = dir.appending(path: name)
    try Data(count: size).write(to: url)
    try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-ago)], ofItemAtPath: url.path)
}

private func names(_ dir: URL) -> Set<String> {
    Set((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [])
}

@Test func trimmingTakesTheLeastLatelyUsedButSparesWhatsJustHandedOut() throws {
    let (_, dir) = scratch()
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let now = Date.now
    try file(dir, "oldest", size: 400, ago: 3000, now: now)
    try file(dir, "older", size: 400, ago: 2000, now: now)
    try file(dir, "old", size: 400, ago: 1000, now: now)
    // Handed out within the last minute, and one coming: neither trimmed.
    try file(dir, "handed", size: 400, ago: 10, now: now)
    try file(dir, "coming.part", size: 400, ago: 5000, now: now)
    FileCache.trim(dir, to: 1000, now: now)
    #expect(names(dir) == ["old", "handed", "coming.part"])
    // Over the limit with only what's recent: kept, for now.
    FileCache.trim(dir, to: 100, now: now)
    #expect(names(dir) == ["handed", "coming.part"])
    FileCache.trim(dir, to: 100, now: now.addingTimeInterval(FileCache.recent))
    #expect(names(dir) == ["coming.part"])
}

@Test func aCacheOpeningDeletesPartialFilesLeftBehind() throws {
    let (name, dir) = scratch()
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    try file(dir, "a.m4b.part", size: 10, ago: 0, now: .now)
    try file(dir, "b.m4b", size: 10, ago: 0, now: .now)
    _ = FileCache(directory: name, limit: 1 << 20)
    #expect(names(dir) == ["b.m4b"])
}

@Test func aStreamedFilePastItsCapIsRefusedAndItsPartDeleted() async throws {
    // No length said: the cap's held as it comes. 64 KiB at a time, 1 MiB
    // in all, past the cache's half of 1 MiB.
    let server = try await TestServer { _ in
        TestServer.Answer(chunks: Array(repeating: Data(count: 64 << 10), count: 16), sayLength: false)
    }
    defer { server.stop() }
    let reach = Reach()
    reach.update(own: [server.base + "/"])
    let (name, dir) = scratch()
    defer { try? FileManager.default.removeItem(at: dir) }
    let cache = FileCache(directory: name, limit: 1 << 20, reach: reach)
    await #expect(throws: FileCache.Failure.tooLarge) { try await cache.file(for: URL(string: "\(server.base)/a.m4b")!) }
    #expect(names(dir).isEmpty)
    // Under it, kept.
    let small = try await TestServer { _ in
        TestServer.Answer(chunks: Array(repeating: Data(count: 64 << 10), count: 4), sayLength: false)
    }
    defer { small.stop() }
    reach.update(own: [server.base + "/", small.base + "/"])
    let got = try await cache.file(for: URL(string: "\(small.base)/b.m4b")!)
    #expect((try? Data(contentsOf: got))?.count == 256 << 10)
}

@Test func aFetchCanceledThenAskedForAgainAtOnceGivesTheFileWhole() async throws {
    // 16 MiB, then 64 KiB at a time a pause apart, so the first ask is
    // canceled partway, its fetch still reading what came as the second
    // comes.
    let chunks = [Data(repeating: 255, count: 16 << 20)] + (0..<16).map { Data(repeating: UInt8($0), count: 64 << 10) }
    let server = try await TestServer { _ in TestServer.Answer(chunks: chunks, pause: .milliseconds(20)) }
    defer { server.stop() }
    let reach = Reach()
    reach.update(own: [server.base + "/"])
    let (name, dir) = scratch()
    defer { try? FileManager.default.removeItem(at: dir) }
    let cache = FileCache(directory: name, limit: 64 << 20, reach: reach)
    let url = URL(string: "\(server.base)/a.m4b")!
    let first = Task { try await cache.file(for: url) }
    while server.sent == 0 { try await Task.sleep(for: .milliseconds(5)) }
    first.cancel()
    // Its leaving heard before asking again.
    for _ in 0..<8 { await Task.yield() }
    let got = try await cache.file(for: url)
    #expect((try? Data(contentsOf: got)) == chunks.reduce(Data(), +))
    _ = try? await first.value
    #expect(names(dir) == [got.lastPathComponent])
}
