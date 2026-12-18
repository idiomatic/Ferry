import Foundation
import Testing
@testable import FreightKit

@Test func freeSpaceIsReadFromTheNearestFolderThere() {
    let there = FreeSpace.available(atPath: NSTemporaryDirectory())
    #expect((there ?? 0) > 0)
    // A downloads folder not made yet: its volume's, by its parent.
    #expect(FreeSpace.available(atPath: NSTemporaryDirectory() + "\(UUID().uuidString)/Downloads") != nil)
}
