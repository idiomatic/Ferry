#if os(tvOS)
import CoreImage
import FreightKit
import SwiftUI

/// A season's neighbors in its page's top corner, by name with a chevron;
/// at the series' end, the chevron alone, dimmed, focus moving to the
/// other, as a dimmed button kept it.
struct Neighbors: View {
    let back: Tile?
    let forward: Tile?
    let go: (Int?) -> Void
    @FocusState private var focus: Direction?

    var body: some View {
        Neighbor(season: back, direction: .back, go: go)
            .focused($focus, equals: .back)
        Neighbor(season: forward, direction: .forward, go: go)
            .focused($focus, equals: .forward)
            .onChange(of: [back, forward]) {
                if focus == .forward, forward == nil { focus = .back }
                if focus == .back, back == nil { focus = .forward }
            }
    }
}

private enum Direction: Hashable { case back, forward }

/// The season before or after, by name, with a chevron, or the chevron
/// alone, dimmed.
private struct Neighbor: View {
    let season: Tile?
    let direction: Direction
    let go: (Int?) -> Void

    var body: some View {
        Button { go(season?.season) } label: {
            switch (direction, season?.seasonName) {
            case (.back, let name?): HStack(spacing: 12) { Image(systemName: "chevron.backward"); Text(name) }
            case (.forward, let name?): HStack(spacing: 12) { Text(name); Image(systemName: "chevron.forward") }
            case (.back, nil): Image(systemName: "chevron.backward").accessibilityLabel("Previous Season")
            case (.forward, nil): Image(systemName: "chevron.forward").accessibilityLabel("Next Season")
            }
        }
        .disabled(season == nil)
    }
}

/// A title's cover, blurred, behind its page: blurred once, in the
/// background, from a small copy (which a blur this wide can't tell from
/// the whole), and drawn as an image. A live blur of the whole screen was
/// drawn again whenever anything over it changed, a menu closing over the
/// page taking a second or two.
struct Backdrop: View {
    let tile: Tile
    @State private var blurred: CGImage?

    init(tile: Tile) {
        self.tile = tile
        _blurred = State(initialValue: tile.cover.flatMap(BlurredCovers.shared.cached))
    }

    var body: some View {
        Color.clear
            .overlay {
                if let blurred {
                    Image(decorative: blurred, scale: 1).resizable().aspectRatio(contentMode: .fill)
                }
            }
            .clipped()
            .opacity(0.35)
            .ignoresSafeArea()
            .task(id: tile.cover) {
                guard let cover = tile.cover else { return blurred = nil }
                blurred = await BlurredCovers.shared.image(cover)
            }
    }
}

/// Covers blurred for backdrops, the last few kept, as a season's page
/// moves to its neighbors and back.
@MainActor final class BlurredCovers {
    static let shared = BlurredCovers()
    private var kept: [(cover: Cover, image: CGImage)] = []
    private static let most = 6
    /// The width blurred at, the backdrop's blur scaled to it: of a
    /// 1920-point screen, 60 points' blur.
    nonisolated private static let width = 240.0
    nonisolated private static let radius = 60.0 * width / 1920

    func cached(_ cover: Cover) -> CGImage? { kept.first { $0.cover == cover }?.image }

    func image(_ cover: Cover) async -> CGImage? {
        if let image = cached(cover) { return image }
        guard let source = await ArtCache.shared.image(cover, .tile) else { return nil }
        let made = await Task.detached(priority: .userInitiated) { Self.blur(source) }.value
        guard let made else { return nil }
        kept.removeAll { $0.cover == cover }
        kept.insert((cover, made), at: 0)
        if kept.count > Self.most { kept.removeLast() }
        return made
    }

    /// `source` made `width` wide and blurred, its edges clamped so the
    /// blur doesn't fade them to clear.
    nonisolated private static func blur(_ source: CGImage) -> CGImage? {
        let scale = width / Double(source.width)
        let image = CIImage(cgImage: source).transformed(by: .init(scaleX: scale, y: scale))
        let extent = image.extent
        let blurred = image.clampedToExtent().applyingGaussianBlur(sigma: radius).cropped(to: extent)
        return CIContext().createCGImage(blurred, from: extent)
    }
}

/// A placeholder's page: a title not in the library yet, on a list by
/// name, as the Mac's inspector shows one (the command-line app adds and
/// removes them).
struct WantedPage: View {
    let key: String
    @Environment(Library.self) private var library

    var body: some View {
        let fields = library.wanted(key).map(Wanting.init) ?? .init()
        SettingsPage(title: fields.name, explanation: "Not in the library yet. It takes this place on its list as it comes, if its file is named as this is.") {
            Form {
                Section {
                    ValueLabel(title: "Kind", value: fields.kind == .series ? "Series" : "Movie")
                    if let year = fields.year { ValueLabel(title: "Year", value: String(year)) }
                    if fields.kind == .series { ValueLabel(title: "Season", value: String(fields.season ?? 1)) }
                    if !fields.note.isEmpty { ValueLabel(title: "Note", value: fields.note) }
                }
                .listRowInsets(SettingsView.rowInsets)
            }
            .scrollClipDisabled()
        }
    }
}

#endif
