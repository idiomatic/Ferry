// Prints each window on screen, tab-separated: its ID, its owner, its
// layer, and its bounds in points (x y width height); then the screen's
// size in points, and in pixels. Run in a macOS guest by
// tools/screenshots.sh (by the monorepo's tools/mac-vm.zsh), to find the
// app's window and the Local Network prompt; it needs no permission.
// `windows --wait OWNER [COUNT]` first waits, checking every tenth of a
// second, for COUNT (1 if not given) or more of OWNER's windows in the
// normal layer (0) to be there and hold still (their IDs and bounds alike
// for half a second), or fewer, but one, for 3 seconds (as a launch that
// may open two windows opens one), exiting 1 if none does within a
// minute; one run in the guest, rather than one a poll.
import CoreGraphics
import Foundation

func windows() -> [(id: Int, owner: String, layer: Int, bounds: [String: Double])] {
    let list = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]) ?? []
    return list.compactMap { w in
        guard let id = w[kCGWindowNumber as String] as? Int, let owner = w[kCGWindowOwnerName as String] as? String,
              let b = w[kCGWindowBounds as String] as? [String: Double], let layer = w[kCGWindowLayer as String] as? Int else { return nil }
        return (id, owner, layer, b)
    }
}

let args = CommandLine.arguments
var found = true
if (3...4).contains(args.count), args[1] == "--wait", let count = args.count == 4 ? Int(args[3]) : 1 {
    let deadline = Date().addingTimeInterval(60)
    var last = "", since = Date()
    found = false
    while !found && Date() < deadline {
        let mine = windows().filter { $0.owner == args[2] && $0.layer == 0 }
        let now = mine.map { "\($0.id) \($0.bounds)" }.joined(separator: ";")
        if now != last { last = now; since = Date() }
        let held = Date().timeIntervalSince(since)
        found = mine.count >= max(count, 1) && held >= 0.5 || !mine.isEmpty && held >= 3
        if !found { Thread.sleep(forTimeInterval: 0.1) }
    }
} else if args.count != 1 {
    FileHandle.standardError.write(Data("usage: windows [--wait OWNER [COUNT]]\n".utf8))
    exit(2)
}
for w in windows() {
    let b = w.bounds
    print("\(w.id)\t\(w.owner)\t\(w.layer)\t\(Int(b["X"]!)) \(Int(b["Y"]!)) \(Int(b["Width"]!)) \(Int(b["Height"]!))")
}
let display = CGMainDisplayID()
let s = CGDisplayBounds(display)
print("screen\t\(Int(s.width)) \(Int(s.height))")
if let mode = CGDisplayCopyDisplayMode(display) {
    print("pixels\t\(mode.pixelWidth) \(mode.pixelHeight)")
}
exit(found ? 0 : 1)
