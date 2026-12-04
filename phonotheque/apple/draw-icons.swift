// Draws Phonotheque's placeholder icons, as Cinematheque's are drawn: a
// deep indigo gradient, and in white the book.closed symbol with the
// headphones symbol small on its cover, on the Mac's icon grid and as
// iOS's square.
// Usage: swift draw-icons.swift OUTPUT_DIR, then copy the PNGs into
// Phonotheque/Assets.xcassets/AppIcon.appiconset, whose file names they
// keep.
import AppKit

guard CommandLine.arguments.count == 2 else {
    FileHandle.standardError.write(Data("usage: swift draw-icons.swift OUTPUT_DIR\n".utf8))
    exit(2)
}
let out = URL(fileURLWithPath: CommandLine.arguments[1])

enum Layer { case flat, mac }

/// The headphones' width, of the book's, and where on the book they're
/// centered (fractions of its width and height, from its lower left): the
/// cover's inside, as `book.closed` draws it, measured between its spine
/// and its right edge (30% to 81% across) and its top and its pages (32%
/// to 86% up).
let coverScale: CGFloat = 0.42
let coverCenter = NSPoint(x: 0.556, y: 0.592)

func draw(_ side: Int, _ layer: Layer, symbolScale: CGFloat = 0.55, to name: String) {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let w = CGFloat(side)
    // The Mac's icon grid: a rounded square 824 of 1024 across, centered,
    // so the system takes it as it is rather than setting it on a plate.
    var box = NSRect(x: 0, y: 0, width: w, height: w)
    if layer == .mac {
        let inset = w * 100 / 1024
        box = box.insetBy(dx: inset, dy: inset)
        NSBezierPath(roundedRect: box, xRadius: box.width * 0.225, yRadius: box.width * 0.225).addClip()
    }
    let gradient = NSGradient(colors: [
        NSColor(red: 0.26, green: 0.22, blue: 0.62, alpha: 1),
        NSColor(red: 0.10, green: 0.07, blue: 0.30, alpha: 1),
    ])!
    gradient.draw(in: box, angle: -90)
    // A closed book, and on its cover, small, headphones: a book listened
    // to. The cover's middle is right of the spine and above the pages'
    // edge, as `book.closed` draws them.
    let size = min(box.width, box.height) * symbolScale
    func white(_ name: String, _ points: CGFloat) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: points, weight: .regular).applying(.init(paletteColors: [.white])))
    }
    if let book = white("book.closed", size) {
        let s0 = book.size
        let scale = size / max(s0.width, s0.height)
        let s = NSSize(width: s0.width * scale, height: s0.height * scale)
        let rect = NSRect(x: box.minX + (box.width - s.width) / 2, y: box.minY + (box.height - s.height) / 2, width: s.width, height: s.height)
        book.draw(in: rect)
        if let phones = white("headphones", size * coverScale) {
            let p0 = phones.size
            let k = rect.width * coverScale / max(p0.width, p0.height)
            let p = NSSize(width: p0.width * k, height: p0.height * k)
            let center = NSPoint(x: rect.minX + rect.width * coverCenter.x, y: rect.minY + rect.height * coverCenter.y)
            phones.draw(in: NSRect(x: center.x - p.width / 2, y: center.y - p.height / 2, width: p.width, height: p.height))
        }
    }
    NSGraphicsContext.restoreGraphicsState()
    let file = out.appendingPathComponent(name)
    try! FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try! rep.representation(using: .png, properties: [:])!.write(to: file)
}

// macOS: on its icon grid.
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        draw(size * scale, .mac, to: "icon_\(size)x\(size)@\(scale)x.png")
    }
}
// iOS: one square, the gradient to its edges, as iOS rounds its corners.
draw(1024, .flat, to: "icon_1024x1024.png")
