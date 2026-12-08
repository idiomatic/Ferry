// Sets a Mac window's shot and an iPhone's screen into one picture, the
// iPhone's in front of the window's lower right, as a phone set beside it,
// so the first look says "your audiobooks, on the Mac and the phone":
// `hero OUT.png MAC.png PHONE.png`, on a clear ground. The phone is 0.78
// of the window's height, most of it past the window's edge, in a thin black bezel with its screen's rounded
// corners (an iPhone 17's, 55 of its 402 points), over a soft shadow. For
// tools/screenshots.sh.
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let args = CommandLine.arguments
guard args.count == 4 else {
    FileHandle.standardError.write(Data("usage: hero OUT.png MAC.png PHONE.png\n".utf8))
    exit(2)
}
func load(_ path: String) -> CGImage {
    guard let source = CGImageSourceCreateWithURL(URL(filePath: path) as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
        FileHandle.standardError.write(Data("error: can't read \(path)\n".utf8))
        exit(1)
    }
    return image
}
let mac = load(args[2]), phone = load(args[3])
let w = Double(mac.width), h = Double(mac.height)
// The phone's screen, its bezel, how far it reaches past the window, and
// the margin its shadow falls in.
let screenHeight = h * 0.78
let screenWidth = screenHeight * Double(phone.width) / Double(phone.height)
let bezel = screenWidth * 0.035
let radius = screenWidth * 55 / 402
let past = (x: screenWidth * 0.62, y: h * 0.1)
let margin = w * 0.03
let width = w + past.x + margin, height = h + past.y + margin
guard let context = CGContext(data: nil, width: Int(width), height: Int(height), bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { exit(1) }
// Core Graphics' origin is the lower left: the window at the top left.
context.draw(mac, in: CGRect(x: 0, y: past.y + margin, width: w, height: h))
let set = CGRect(x: width - margin - screenWidth - 2 * bezel, y: margin, width: screenWidth + 2 * bezel, height: screenHeight + 2 * bezel)
context.saveGState()
context.setShadow(offset: CGSize(width: 0, height: -w * 0.006), blur: w * 0.025, color: CGColor(gray: 0, alpha: 0.55))
context.addPath(CGPath(roundedRect: set, cornerWidth: radius + bezel, cornerHeight: radius + bezel, transform: nil))
context.setFillColor(CGColor(gray: 0.04, alpha: 1))
context.fillPath()
context.restoreGState()
context.saveGState()
let screen = set.insetBy(dx: bezel, dy: bezel)
context.addPath(CGPath(roundedRect: screen, cornerWidth: radius, cornerHeight: radius, transform: nil))
context.clip()
context.draw(phone, in: screen)
context.restoreGState()
guard let image = context.makeImage(),
      let dest = CGImageDestinationCreateWithURL(URL(filePath: args[1]) as CFURL, UTType.png.identifier as CFString, 1, nil) else { exit(1) }
CGImageDestinationAddImage(dest, image, nil)
exit(CGImageDestinationFinalize(dest) ? 0 : 1)
