#if os(macOS)
import Testing
@testable import FerryKit

// What a status bar says.

@Test func progressIsKeptWithinItsBar() {
    #expect(StatusActivity("", progress: 1.5).progress == 1)
    #expect(StatusActivity("", progress: -1).progress == 0)
    #expect(StatusActivity("").progress == nil)
}
#endif
