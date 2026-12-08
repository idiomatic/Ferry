// Draws mock-library.sh's covers: for each line of stdin (an output JPEG,
// its side in pixels, top and bottom colors as hex, a motif, a title, its
// author, and a line above the title or nothing, tab-separated), a square
// cover: the colors' gradient, the motif drawn over it in pale lines, the
// title set large in a serif, the author along the foot. The motifs:
// `waves`, `rings`, `meridians`, `stars`, `sun`, `orchard`, `gears`, and
// `lighthouse`. The same every run, as each is drawn from its title alone.
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

func color(_ hex: Substring, alpha: CGFloat = 1) -> CGColor {
    let v = UInt32(hex, radix: 16) ?? 0
    return CGColor(srgbRed: CGFloat(v >> 16 & 0xff) / 255, green: CGFloat(v >> 8 & 0xff) / 255, blue: CGFloat(v & 0xff) / 255, alpha: alpha)
}

/// The first face a Mac has of `names`.
func face(_ names: [String], else fallback: String) -> String {
    names.first { CTFontCopyPostScriptName(CTFontCreateWithName($0 as CFString, 12, nil)) as String == $0 } ?? fallback
}
let serif = face(["Baskerville-SemiBold", "Georgia-Bold", "TimesNewRomanPS-BoldMT"], else: "Times-Bold")
let sans = face(["AvenirNext-DemiBold", "HelveticaNeue-Medium"], else: "Helvetica")

func text(_ s: String, font: String, size: CGFloat, kern: CGFloat = 0, alpha: CGFloat = 1) -> NSAttributedString {
    var align = CTTextAlignment.center
    let style = withUnsafeBytes(of: &align) { bytes in
        [CTParagraphStyleSetting(spec: .alignment, valueSize: MemoryLayout<CTTextAlignment>.size, value: bytes.baseAddress!)].withUnsafeBufferPointer {
            CTParagraphStyleCreate($0.baseAddress!, 1)
        }
    }
    return NSAttributedString(string: s, attributes: [
        NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName(font as CFString, size, nil),
        NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 1, alpha: alpha),
        NSAttributedString.Key(kCTKernAttributeName as String): kern,
        NSAttributedString.Key(kCTParagraphStyleAttributeName as String): style,
    ])
}

/// Draws `s` centered in `box`, as large as fits (at most `largest`) with
/// no word broken; `top` sets it at the box's top, else its middle.
func draw(_ s: String, font: String, in box: CGRect, largest: CGFloat, kern: CGFloat = 0, alpha: CGFloat = 1, top: Bool, on context: CGContext) {
    var size = largest
    while size > 8 {
        let t = text(s, font: font, size: size, kern: kern, alpha: alpha)
        let widest = s.split(separator: " ").map { CTLineGetTypographicBounds(CTLineCreateWithAttributedString(text(String($0), font: font, size: size, kern: kern)), nil, nil, nil) }.max() ?? 0
        let setter = CTFramesetterCreateWithAttributedString(t)
        let fits = CTFramesetterSuggestFrameSizeWithConstraints(setter, CFRange(), nil, CGSize(width: box.width, height: .greatestFiniteMagnitude), nil)
        if widest <= box.width, fits.height <= box.height {
            let y = top ? box.maxY - fits.height : box.midY - fits.height / 2
            let frame = CGRect(x: box.minX, y: y, width: box.width, height: fits.height)
            CTFrameDraw(CTFramesetterCreateFrame(setter, CFRange(), CGPath(rect: frame, transform: nil), nil), context)
            return
        }
        size -= 2
    }
}

/// A generator seeded by `s`, the same every run (FNV-1a, then xorshift).
struct Seeded {
    var state: UInt64
    init(_ s: String) {
        var h: UInt64 = 0xcbf29ce484222325
        for b in s.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        state = h | 1
    }
    mutating func next() -> CGFloat {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return CGFloat(state % 10_000) / 10_000
    }
}

/// The motif, in pale lines over the lower two thirds of a cover `w` wide.
func motif(_ kind: Substring, _ w: CGFloat, _ r: inout Seeded, _ c: CGContext) {
    c.setStrokeColor(CGColor(gray: 1, alpha: 0.32))
    c.setFillColor(CGColor(gray: 1, alpha: 0.18))
    c.setLineWidth(w / 220)
    switch kind {
    case "waves":
        for i in 0..<9 {
            let y = w * (0.08 + 0.055 * CGFloat(i))
            let phase = r.next() * .pi * 2
            c.move(to: CGPoint(x: 0, y: y))
            for x in stride(from: 0, through: w, by: w / 120) {
                c.addLine(to: CGPoint(x: x, y: y + sin(x / w * .pi * 5 + phase) * w * 0.018))
            }
            c.strokePath()
        }
    case "rings":
        let center = CGPoint(x: w * (0.35 + 0.3 * r.next()), y: w * 0.34)
        for i in 1...12 {
            c.addEllipse(in: CGRect(x: center.x - CGFloat(i) * w * 0.035, y: center.y - CGFloat(i) * w * 0.035, width: CGFloat(i) * w * 0.07, height: CGFloat(i) * w * 0.07))
        }
        c.strokePath()
    case "meridians":
        let center = CGPoint(x: w / 2, y: w * 0.36)
        let radius = w * 0.2
        c.addEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        for i in 1..<8 {
            let rx = radius * abs(cos(CGFloat(i) * .pi / 8))
            c.addEllipse(in: CGRect(x: center.x - rx, y: center.y - radius, width: rx * 2, height: radius * 2))
        }
        for i in 1..<6 {
            let y = center.y - radius + CGFloat(i) * radius / 3
            let half = sqrt(max(0, radius * radius - (y - center.y) * (y - center.y)))
            c.move(to: CGPoint(x: center.x - half, y: y))
            c.addLine(to: CGPoint(x: center.x + half, y: y))
        }
        c.strokePath()
    case "stars":
        for _ in 0..<70 {
            let s = w * (0.003 + 0.007 * r.next())
            c.fillEllipse(in: CGRect(x: r.next() * w, y: r.next() * w * 0.62, width: s, height: s))
        }
        c.addArc(center: CGPoint(x: w * 0.72, y: w * 0.36), radius: w * 0.09, startAngle: 0, endAngle: .pi * 2, clockwise: false)
        c.strokePath()
    case "sun":
        let center = CGPoint(x: w / 2, y: w * 0.1)
        c.fillEllipse(in: CGRect(x: center.x - w * 0.2, y: center.y - w * 0.2, width: w * 0.4, height: w * 0.4))
        for i in 0..<24 {
            let a = CGFloat(i) / 24 * .pi
            c.move(to: CGPoint(x: center.x + cos(a) * w * 0.25, y: center.y + sin(a) * w * 0.25))
            c.addLine(to: CGPoint(x: center.x + cos(a) * w * 0.48, y: center.y + sin(a) * w * 0.48))
        }
        c.strokePath()
    case "orchard":
        for row in 0..<4 {
            for col in 0..<6 {
                let x = w * (0.1 + 0.16 * CGFloat(col) + (row % 2 == 0 ? 0 : 0.08))
                let y = w * (0.08 + 0.13 * CGFloat(row))
                let s = w * (0.05 + 0.02 * r.next())
                c.fillEllipse(in: CGRect(x: x - s / 2, y: y, width: s, height: s))
                c.move(to: CGPoint(x: x, y: y))
                c.addLine(to: CGPoint(x: x, y: y - w * 0.03))
            }
        }
        c.strokePath()
    case "gears":
        for (cx, cy, rad) in [(0.36, 0.3, 0.16), (0.64, 0.2, 0.1), (0.66, 0.43, 0.07)] as [(CGFloat, CGFloat, CGFloat)] {
            let center = CGPoint(x: w * cx, y: w * cy)
            let teeth = Int(rad * 120)
            for i in 0..<teeth * 2 {
                let a = CGFloat(i) / CGFloat(teeth * 2) * .pi * 2
                let rr = w * rad * (i % 2 == 0 ? 1 : 0.86)
                let p = CGPoint(x: center.x + cos(a) * rr, y: center.y + sin(a) * rr)
                if i == 0 { c.move(to: p) } else { c.addLine(to: p) }
            }
            c.closePath()
            c.addEllipse(in: CGRect(x: center.x - w * rad * 0.3, y: center.y - w * rad * 0.3, width: w * rad * 0.6, height: w * rad * 0.6))
        }
        c.strokePath()
    case "lighthouse":
        let base = w * 0.5
        // Standing on the water, above the author.
        c.move(to: CGPoint(x: base - w * 0.06, y: w * 0.17))
        c.addLine(to: CGPoint(x: base - w * 0.035, y: w * 0.46))
        c.addLine(to: CGPoint(x: base + w * 0.035, y: w * 0.46))
        c.addLine(to: CGPoint(x: base + w * 0.06, y: w * 0.17))
        c.closePath()
        c.fillPath()
        for side: CGFloat in [-1, 1] {
            c.move(to: CGPoint(x: base, y: w * 0.56))
            c.addLine(to: CGPoint(x: base + side * w * 0.5, y: w * 0.56))
            c.addLine(to: CGPoint(x: base + side * w * 0.5, y: w * 0.44))
            c.closePath()
        }
        c.fillPath()
        for i in 0..<5 {
            let y = w * (0.15 + 0.012 * CGFloat(i))
            c.move(to: CGPoint(x: 0, y: y))
            c.addLine(to: CGPoint(x: w, y: y))
        }
        c.strokePath()
    default:
        break
    }
}

while let line = readLine() {
    let f = line.split(separator: "\t", omittingEmptySubsequences: false)
    guard f.count == 8, let side = Int(f[1]) else { continue }
    let w = CGFloat(side)
    guard let c = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { continue }
    let gradient = CGGradient(colorsSpace: nil, colors: [color(f[2]), color(f[3])] as CFArray, locations: [0, 1])!
    c.drawLinearGradient(gradient, start: CGPoint(x: 0, y: w), end: CGPoint(x: 0, y: 0), options: [])
    var r = Seeded(String(f[5]))
    // Above the author, whose line it would cross.
    c.saveGState()
    c.clip(to: CGRect(x: 0, y: w * 0.15, width: w, height: w))
    motif(f[4], w, &r, c)
    c.restoreGState()
    // A rule between the title and the author.
    c.setStrokeColor(CGColor(gray: 1, alpha: 0.7))
    c.setLineWidth(w / 300)
    c.move(to: CGPoint(x: w * 0.42, y: w * 0.115))
    c.addLine(to: CGPoint(x: w * 0.58, y: w * 0.115))
    c.strokePath()
    if !f[7].isEmpty {
        draw(f[7].uppercased(), font: sans, in: CGRect(x: w * 0.1, y: w * 0.86, width: w * 0.8, height: w * 0.06), largest: w * 0.034, kern: w * 0.004, alpha: 0.85, top: false, on: c)
    }
    draw(f[5].replacingOccurrences(of: "'", with: "\u{2019}"), font: serif, in: CGRect(x: w * 0.09, y: w * 0.5, width: w * 0.82, height: w * 0.36), largest: w * 0.13, top: false, on: c)
    draw(f[6].uppercased(), font: sans, in: CGRect(x: w * 0.1, y: w * 0.035, width: w * 0.8, height: w * 0.065), largest: w * 0.04, kern: w * 0.006, alpha: 0.92, top: false, on: c)
    guard let image = c.makeImage(), let out = CGImageDestinationCreateWithURL(URL(fileURLWithPath: String(f[0])) as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { continue }
    CGImageDestinationAddImage(out, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
    CGImageDestinationFinalize(out)
}
