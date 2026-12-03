import FreightKit
import SwiftUI

/// Covers as video shows them: FreightKit's, in the app's caches
/// (`com.rbrian.cinematheque/covers`), 256 MB of them in memory and 500
/// MB on disk.
extension ArtCache {
    nonisolated static let shared = ArtCache(directory: "com.rbrian.cinematheque/covers", memoryBytes: 256 << 20, diskBytes: 500 << 20)

    /// The pixels a cover's scaled to, on its longer side.
    nonisolated enum Size: Int, CaseIterable {
        /// A grid tile's, at 2x.
        case tile = 480
        /// The inspector's.
        case large = 1200
    }

    /// The cover at `size`, from memory if it's there.
    nonisolated func cached(_ cover: Cover, _ size: Size) -> CGImage? { cached(cover, pixels: size.rawValue) }

    func image(_ cover: Cover, _ size: Size) async -> CGImage? { await image(cover, pixels: size.rawValue) }
}

/// A cover, on a color of its own until it's loaded (with its title, if
/// it has none), in a fixed frame, so the grid never waits on an image. A
/// cover fills its frame, cropped, unless `fit`, then it's whole and
/// centered in it (e.g., a season's cover of another shape in a square);
/// or, `shaped`, it takes its own shape within the frame, as large as
/// fits: the image's, else as the core read it, else a square.
struct CoverImage: View {
    let cover: Cover?
    let aspect: Double?
    let title: String
    let size: ArtCache.Size
    let fit: Bool
    let shaped: Bool
    /// The cover, once loaded: from memory at once when the view is made,
    /// so scrolling back shows no placeholder, else when it arrives.
    @State private var image: CGImage?

    init(cover: Cover?, aspect: Double? = nil, title: String, size: ArtCache.Size = .tile, fit: Bool = false, shaped: Bool = false) {
        self.cover = cover
        self.aspect = aspect
        self.title = title
        self.size = size
        self.fit = fit
        self.shaped = shaped
        _image = State(initialValue: cover.flatMap { ArtCache.shared.cached($0, size) })
    }

    var body: some View {
        Group {
            if shaped {
                Color.clear
                    .aspectRatio(shape, contentMode: .fit)
                    .overlay { framed }
            } else {
                framed
            }
        }
        .task(id: cover) {
            guard let cover else { return }
            if let cached = ArtCache.shared.cached(cover, size) {
                image = cached
                return
            }
            if let loaded = await ArtCache.shared.image(cover, size) { image = loaded }
        }
    }

    /// The placeholder and the cover, both always there, the cover shown
    /// once loaded: so its arriving adds no view, as one added while its
    /// tile moves (as a band opening slides) is drawn where it ends, not
    /// moved with it.
    private var framed: some View {
        let cover = Image(decorative: image ?? Self.blank, scale: 1).resizable()
        return ZStack {
            placeholder.opacity(image == nil ? 1 : 0)
            Group {
                if fit {
                    cover.aspectRatio(contentMode: .fit)
                } else {
                    Self.filling(cover)
                }
            }
            .opacity(image == nil ? 0 : 1)
        }
        .clipped()
    }

    /// A cover not loaded yet: a clear pixel.
    private static let blank: CGImage = {
        let context = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        return context.makeImage()!
    }()

    /// Width over height: the image's, else as the core read it, else 1.
    private var shape: CGFloat {
        if let image, image.height > 0 { return CGFloat(image.width) / CGFloat(image.height) }
        return Self.shape(aspect: aspect)
    }

    /// A cover's shape before it's loaded: as the core read it, else 1.
    static func shape(aspect: Double?) -> CGFloat { aspect.map { CGFloat($0) } ?? 1 }

    /// An image filling the frame offered, cropped to it: an image scaled
    /// to fill reports a size larger than its frame.
    private static func filling(_ image: Image) -> some View {
        Color.clear
            .overlay { image.aspectRatio(contentMode: .fill) }
            .clipped()
    }

    private var placeholder: some View {
        // Stable across launches, unlike hashValue.
        let hue = Double(title.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xffff } % 360) / 360
        return ZStack {
            Color(hue: hue, saturation: 0.35, brightness: 0.45)
            if cover == nil {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(.white.opacity(0.85))
                    .multilineTextAlignment(.center)
                    .padding(8)
            }
        }
    }
}
