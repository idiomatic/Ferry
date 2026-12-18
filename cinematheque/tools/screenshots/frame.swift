// Makes a window's shot's rounded corners clear, as macOS's own window
// screenshots have them: `frame IN.png OUT.png RADIUS SCALE`, IN a shot
// cropped to the window (`terrarium shot --crop`), RADIUS in points, SCALE
// the shot's pixels a point. For tools/screenshots.sh, as screencapture
// can't capture a window in a VM without Screen Recording permission.
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let args = CommandLine.arguments
guard args.count == 5, let radius = Double(args[3]), let scale = Double(args[4]),
      let source = CGImageSourceCreateWithURL(URL(filePath: args[1]) as CFURL, nil),
      let window = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
    FileHandle.standardError.write(Data("usage: frame IN.png OUT.png RADIUS SCALE\n".utf8))
    exit(2)
}
guard let context = CGContext(data: nil, width: window.width, height: window.height, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { exit(1) }
let bounds = CGRect(x: 0, y: 0, width: window.width, height: window.height)
context.addPath(CGPath(roundedRect: bounds, cornerWidth: radius * scale, cornerHeight: radius * scale, transform: nil))
context.clip()
context.draw(window, in: bounds)
guard let image = context.makeImage(),
      let dest = CGImageDestinationCreateWithURL(URL(filePath: args[2]) as CFURL, UTType.png.identifier as CFString, 1, nil) else { exit(1) }
CGImageDestinationAddImage(dest, image, nil)
exit(CGImageDestinationFinalize(dest) ? 0 : 1)
