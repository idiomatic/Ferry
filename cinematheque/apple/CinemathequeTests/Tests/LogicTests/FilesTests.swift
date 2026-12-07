// A copy's file in this device's folder (Files.swift), as Show in Finder
// and a download's playing find it: a device's own copies carry its token.

import Foundation
import Testing
@testable import Logic

private let base = "http://hal.local:8008/downloads/"

@Test func aCopysFileWithATokenInItsURL() {
    let file = servedFile(base + "HQ%202160p60/Arrival%20(2016).m4v?ferry=abc123", at: base, in: "/Users/hal/Movies/Downloads")
    #expect(file?.path == "/Users/hal/Movies/Downloads/HQ 2160p60/Arrival (2016).m4v")
    #expect(servedFile(base + "Ex%20Machina.m4v", at: base, in: "/Users/hal/Movies")?.path == "/Users/hal/Movies/Ex Machina.m4v")
    // Another source's, or one climbing out of the folder: none.
    #expect(servedFile("http://perihelion.local/Video/Ex%20Machina.m4v?ferry=abc", at: base, in: "/Users/hal/Movies") == nil)
    #expect(servedFile(base + "%2E%2E/secret?ferry=abc", at: base, in: "/Users/hal/Movies") == nil)
}

@Test func aDownloadHeldOnlyIfItsFileIsThere() throws {
    let dir = FileManager.default.temporaryDirectory.appending(path: "cinematheque-files-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir.appending(path: "HQ 1080p30"), withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = base + "HQ%201080p30/Alien%20(1979).m4v?ferry=abc123"
    #expect(heldFile(url, at: base, in: dir.path) == nil)
    try Data("x".utf8).write(to: dir.appending(path: "HQ 1080p30/Alien (1979).m4v"))
    #expect(heldFile(url, at: base, in: dir.path)?.lastPathComponent == "Alien (1979).m4v")
}
