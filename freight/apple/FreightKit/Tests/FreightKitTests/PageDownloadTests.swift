import SwiftUI
import FerryKit
import Testing
@testable import FreightKit

// A page's download button's words, as its help gives them narrowed: one
// size format, no separator, in either app.
@MainActor @Test func aDownloadsWordsSayItsState() {
    let size = ByteCount.string(Int64(7_080_000_000))
    #expect(PageDownload<EmptyView, EmptyView>.plain(.available, size: 7_080_000_000) == "Download \(size)")
    #expect(PageDownload<EmptyView, EmptyView>.plain(.held, size: 7_080_000_000) == "Downloaded \(size)")
    #expect(PageDownload<EmptyView, EmptyView>.plain(.coming(progress: 0, here: nil), size: nil) == "Waiting to Download")
    #expect(PageDownload<EmptyView, EmptyView>.plain(.coming(progress: 0, here: 0), size: 7_080_000_000) == "Waiting to Download \(size)")
    #expect(PageDownload<EmptyView, EmptyView>.plain(.coming(progress: 0.5, here: 3_540_000_000), size: 7_080_000_000) == "Downloading \(ByteCount.string(Int64(3_540_000_000))) of \(size)")
    #expect(PageDownload<EmptyView, EmptyView>.plain(.onDisk, size: 1).hasPrefix("Already on this "))
}
