import Foundation
import Testing
@testable import TranscriptKit

@Suite struct SavedNameTests {
    let dir = URL(filePath: "/tmp/saved/")

    func saved(_ typed: String) -> String {
        let url = SavedName.of(dir.appending(path: typed))
        #expect(url.deletingLastPathComponent().path == dir.path)
        return url.lastPathComponent
    }

    @Test func endsVttGz() {
        #expect(saved("foo") == "foo.vtt.gz")
        #expect(saved("foo.vtt") == "foo.vtt.gz")
        #expect(saved("foo.gz") == "foo.vtt.gz")
        #expect(saved("foo.vtt.gz") == "foo.vtt.gz")
    }

    @Test func anyCaseAndRepeats() {
        #expect(saved("foo.GZ") == "foo.vtt.gz")
        #expect(saved("foo.VTT.Gz") == "foo.vtt.gz")
        #expect(saved("foo.vtt.gz.gz.vtt") == "foo.vtt.gz")
    }

    @Test func otherExtensionsKept() {
        #expect(saved("foo.txt") == "foo.txt.vtt.gz")
        #expect(saved("The Martian Transcript") == "The Martian Transcript.vtt.gz")
    }

    @Test func neverToNothing() {
        #expect(saved(".gz") == ".gz.vtt.gz")
        #expect(saved(".vtt") == ".vtt.vtt.gz")
    }
}
