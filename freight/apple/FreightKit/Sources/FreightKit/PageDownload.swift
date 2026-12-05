import FerryKit
import SwiftUI

// An item's download on its page (the Mac's inspector, a book's page), alike
// in every app: one round control among the marks at its name's trailing
// edge, saying where it is by its face and acting on it, as the App Store's
// does: an arrow to download; a ring spinning while it waits, filling as it
// comes, a square inside to stop it; a filled arrow once it's here. Its size
// is the details line's, Show in Finder and Delete the page's ⋯ menu's, and
// what went wrong a line in orange beneath its details (`DownloadProblem`),
// each the app's to place.

/// Where an item's download is.
public enum DownloadStatus: Equatable, Sendable {
    /// Not here: Download.
    case available
    /// In this device's own folders on its own disks: nothing to download.
    case onDisk
    /// Coming: how far (0 to 1), and the bytes here, if known.
    case coming(progress: Double, here: Int64?)
    /// Downloaded.
    case held
}

/// What a download's control shows for its status, and what pressing it
/// does.
public enum DownloadFace: Equatable, Sendable {
    /// `arrow.down.circle`: downloads.
    case download
    /// An empty ring, spinning, till any comes (its turn, or room): cancels.
    case waiting
    /// A ring filling as it comes (0 to 1), a stop square inside: stops.
    case downloading(Double)
    /// `arrow.down.circle.fill`, in the accent color: a mark.
    case downloaded
    /// `arrow.down.circle`, dimmed: a mark.
    case onDisk

    public init(_ status: DownloadStatus) {
        switch status {
        case .available: self = .download
        case .onDisk: self = .onDisk
        case .held: self = .downloaded
        case .coming(let progress, let here):
            // Nothing come yet: waiting.
            self = progress > 0 || (here ?? 0) > 0 ? .downloading(min(max(progress, 0), 1)) : .waiting
        }
    }

    /// Its symbol, if it's drawn by one, not a ring.
    public var symbol: String? {
        switch self {
        case .download, .onDisk: "arrow.down.circle"
        case .downloaded: "arrow.down.circle.fill"
        case .waiting, .downloading: nil
        }
    }

    /// Its help: what pressing it does, or, for a mark, what it says;
    /// `name`, what it downloads, after Download.
    @MainActor public func help(name: String? = nil) -> String {
        switch self {
        case .download: ["Download", name].compactMap { $0 }.joined(separator: " ")
        case .waiting: "Waiting to Download (click to cancel)"
        case .downloading: "Stop Downloading"
        case .downloaded: "Downloaded"
        case .onDisk: "Already on this \(ThisDevice.kind)"
        }
    }

    /// What VoiceOver says of it: its state, and how far it's come.
    @MainActor public func accessibilityLabel(name: String? = nil) -> String {
        switch self {
        case .waiting: "Waiting to Download"
        case .downloading(let progress): "Downloading, \(progress.formatted(.percent.precision(.fractionLength(0))))"
        case .download, .downloaded, .onDisk: help(name: name)
        }
    }

    /// Whether pressing it acts.
    public var acts: Bool {
        switch self {
        case .download, .waiting, .downloading: true
        case .downloaded, .onDisk: false
        }
    }
}

/// An item's download, as a round control among its page's marks
/// (`PageHeading`'s): its face (`DownloadFace`) by its status; pressing it
/// downloads, cancels what waits, or stops what comes. Orange, `help`
/// saying why, if what isn't here yet wouldn't fit; `menu`, its context
/// menu while it can be downloaded (another quality, say).
public struct PageDownload<Menu: View>: View {
    let status: DownloadStatus
    /// Whether what isn't here yet fits in the space for downloads.
    let fits: Bool
    /// What it downloads, said after Download in its help (a version's
    /// name).
    let name: String?
    /// More to say, after its help ("More than the 3.2 GB available").
    let help: String?
    let download: () -> Void
    let cancel: () -> Void
    let menu: Menu

    public init(status: DownloadStatus, fits: Bool = true, name: String? = nil, help: String? = nil,
                download: @escaping () -> Void, cancel: @escaping () -> Void, @ViewBuilder menu: () -> Menu) {
        self.status = status
        self.fits = fits
        self.name = name
        self.help = help
        self.download = download
        self.cancel = cancel
        self.menu = menu()
    }

    public var body: some View {
        let face = DownloadFace(status)
        let label = Label {
            Text(face.accessibilityLabel(name: name))
        } icon: {
            icon(face)
        }
        let said = [face.help(name: name), face == .download ? help : nil].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ": ")
        if face.acts {
            Button(action: face == .download ? download : cancel) { label }
                .help(said)
                .contextMenu { if face == .download { menu } }
        } else {
            label.help(said)
        }
    }

    /// Its face, a symbol's size whatever it shows, so the marks beside
    /// it don't move as it changes.
    @ViewBuilder private func icon(_ face: DownloadFace) -> some View {
        switch face {
        case .download:
            Image(systemName: "arrow.down.circle")
                .foregroundStyle(fits ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange))
        case .onDisk:
            Image(systemName: "arrow.down.circle").foregroundStyle(.tertiary)
        case .downloaded:
            Image(systemName: "arrow.down.circle.fill").foregroundStyle(.tint)
        case .waiting:
            Image(systemName: "circle").hidden().overlay { DownloadRing(progress: nil) }
        case .downloading(let progress):
            Image(systemName: "circle").hidden().overlay {
                DownloadRing(progress: progress)
                    .overlay {
                        GeometryReader { space in
                            // A stop square, as the App Store's, in the accent color.
                            RoundedRectangle(cornerRadius: 1)
                                .fill(.tint)
                                .frame(width: space.size.width * 0.3, height: space.size.width * 0.3)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
            }
        }
    }
}

extension PageDownload where Menu == EmptyView {
    public init(status: DownloadStatus, fits: Bool = true, name: String? = nil, help: String? = nil,
                download: @escaping () -> Void, cancel: @escaping () -> Void) {
        self.init(status: status, fits: fits, name: name, help: help, download: download, cancel: cancel) { EmptyView() }
    }
}

/// A download's ring, as large as where it's put (a hidden symbol's frame,
/// so it lines up with symbols beside it): filling as it comes, in the
/// accent color over a faint track, from twelve o'clock, as the App
/// Store's; or, `progress` nil, an open ring spinning while it waits. Drawn,
/// not the system's circular `ProgressView`, which keeps its own size
/// whatever the frame. Redrawn only as its progress changes, but while it
/// spins.
public struct DownloadRing: View {
    let progress: Double?
    @State private var turned = false

    public init(progress: Double?) {
        self.progress = progress
    }

    public var body: some View {
        GeometryReader { space in
            // As large as a symbol's circle within its frame (26 of 30
            // pixels across, measured at 13 points), and as heavy.
            let side = min(space.size.width, space.size.height)
            let width = max(1, side * 0.08)
            let inset = side * 2 / 30 + width / 2
            ZStack {
                if let progress {
                    Circle().inset(by: inset).stroke(.quaternary, lineWidth: width)
                    Circle().inset(by: inset)
                        .trim(from: 0, to: min(max(progress, 0), 1))
                        .stroke(.tint, style: StrokeStyle(lineWidth: width, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                } else {
                    Circle().inset(by: inset)
                        .trim(from: 0, to: 0.75)
                        .stroke(.secondary, style: StrokeStyle(lineWidth: width, lineCap: .round))
                        .rotationEffect(.degrees(turned ? 360 : 0))
                        .animation(.linear(duration: 1).repeatForever(autoreverses: false), value: turned)
                        .onAppear { turned = true }
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// What went wrong with a download, said in orange beneath its page's
/// details ("Not enough space to download").
public struct DownloadProblem: View {
    let text: String

    public init(_ text: String) {
        self.text = text
    }

    public var body: some View {
        Text(text).font(.caption).foregroundStyle(.orange)
    }
}
