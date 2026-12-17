// Sets screenshots of one size in a grid on a clear ground: `grid OUT.png
// COLUMNS GAP WIDTH IN.png...`, rows of COLUMNS, a shorter last row
// centered, GAP pixels between them across and down; at their own size,
// or scaled down (alike, the gap kept) to fit WIDTH pixels. For
// tools/screenshots.sh's Settings, a pane a window.
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let args = CommandLine.arguments
guard args.count >= 6, let columns = Int(args[2]), columns > 0, let gap = Int(args[3]), let most = Int(args[4]) else {
    FileHandle.standardError.write(Data("usage: grid OUT.png COLUMNS GAP WIDTH IN.png...\n".utf8))
    exit(2)
}
let images = args[5...].map { path -> CGImage in
    guard let source = CGImageSourceCreateWithURL(URL(filePath: path) as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
        FileHandle.standardError.write(Data("error: can't read \(path)\n".utf8))
        exit(1)
    }
    return image
}
let across = min(columns, images.count)
let rows = (images.count + columns - 1) / columns
// Each cell's size in whole pixels, so every gap is the same.
let scale = min(1, Double(most - gap * (across - 1)) / Double(images[0].width * across))
let w = Int((Double(images[0].width) * scale).rounded(.down))
let h = Int((Double(images[0].height) * scale).rounded(.down))
let width = w * across + gap * (across - 1)
let height = h * rows + gap * (rows - 1)
guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { exit(1) }
context.interpolationQuality = .high
for (i, image) in images.enumerated() {
    let row = i / columns
    let inRow = min(columns, images.count - row * columns)
    let left = (width - (w * inRow + gap * (inRow - 1))) / 2
    // Core Graphics' origin is at the foot.
    let frame = CGRect(x: left + (i % columns) * (w + gap), y: height - (row + 1) * h - row * gap, width: w, height: h)
    context.draw(image, in: frame)
}
guard let image = context.makeImage(),
      let dest = CGImageDestinationCreateWithURL(URL(filePath: args[1]) as CFURL, UTType.png.identifier as CFString, 1, nil) else { exit(1) }
CGImageDestinationAddImage(dest, image, nil)
exit(CGImageDestinationFinalize(dest) ? 0 : 1)
