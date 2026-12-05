import FerryKit
import SwiftUI

// An item's download on its page (the Mac's inspector, a book's page), alike
// in every app: on the left, a bordered button saying where it is and
// acting on it (Download with its size; its progress as it comes, stopping
// it; Downloaded with its size; Already on this Mac, dimmed); on the right,
// the Mac's Show in Finder and Delete, by symbol, each with its help.
// Deleting an only copy is the app's to confirm, as its `delete` does.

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

/// The Mac's Show in Finder beside Delete (or the app's like, Open in
/// Browser): by its symbol, `title` its help; dimmed without an `action`,
/// `unavailable` saying why.
public struct DownloadReveal {
    public var title: String
    public var symbol: String
    public var unavailable: String
    public var action: (() -> Void)?

    public init(title: String = "Show in Finder", symbol: String = "folder", unavailable: String, action: (() -> Void)?) {
        self.title = title
        self.symbol = symbol
        self.unavailable = unavailable
        self.action = action
    }
}

public struct PageDownload<Menu: View, RevealMenu: View>: View {
    let status: DownloadStatus
    /// What it comes to, all its files'.
    let size: Int64?
    /// Whether what isn't here yet fits in the space for downloads: if not,
    /// Download is orange, `help` saying so.
    let fits: Bool
    /// What it downloads, after "Download" (a version's name, a quality
    /// dimmed).
    let name: Text?
    /// Download's help, if it has more to say than its words.
    let help: String?
    /// What went wrong, said in orange beneath.
    let problem: String?
    let deleteHelp: String
    let reveal: DownloadReveal?
    let download: () -> Void
    let cancel: () -> Void
    let delete: () -> Void
    /// Download's context menu (another quality), and Show in Finder's
    /// (every place that holds it).
    let menu: Menu
    let revealMenu: RevealMenu

    public init(status: DownloadStatus, size: Int64?, fits: Bool = true, name: Text? = nil, help: String? = nil, problem: String? = nil,
                deleteHelp: String = "Delete the download", reveal: DownloadReveal? = nil,
                download: @escaping () -> Void, cancel: @escaping () -> Void, delete: @escaping () -> Void,
                @ViewBuilder menu: () -> Menu, @ViewBuilder revealMenu: () -> RevealMenu) {
        self.status = status
        self.size = size
        self.fits = fits
        self.name = name
        self.help = help
        self.problem = problem
        self.deleteHelp = deleteHelp
        self.reveal = reveal
        self.download = download
        self.cancel = cancel
        self.delete = delete
        self.menu = menu()
        self.revealMenu = revealMenu()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                // Its words where they fit, else its symbol and size, the
                // words its help: a button's title doesn't shrink, so a long
                // one would set the column's least width.
                ViewThatFits(in: .horizontal) {
                    button(words: true)
                    button(words: false)
                }
                .layoutPriority(1)
                Spacer(minLength: 0)
                #if os(macOS)
                if let reveal {
                    Button(reveal.title, systemImage: reveal.symbol) { reveal.action?() }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .disabled(reveal.action == nil)
                        .help(reveal.action == nil ? reveal.unavailable : reveal.title)
                        .contextMenu { revealMenu }
                }
                #endif
                Button("Delete Download", systemImage: "trash", action: delete)
                    .labelStyle(.iconOnly)
                    #if !os(tvOS)
                    .buttonStyle(.borderless)
                    #endif
                    .disabled(status != .held)
                    .help(trashHelp)
            }
            if let problem {
                Text(problem).font(.caption).foregroundStyle(.orange)
            }
        }
    }

    private var sized: String { size.map { " " + ByteCount.string($0) } ?? "" }

    /// The button, `words` and all, or its symbol and size alone.
    private func button(words: Bool) -> some View {
        Button(action: act) {
            Label {
                if words { title } else { Text(sized.trimmingCharacters(in: .whitespaces)) }
            } icon: {
                icon
            }
        }
        #if !os(tvOS)
        .buttonStyle(.bordered)
        #endif
        .foregroundStyle(status == .available && !fits ? AnyShapeStyle(.orange) : AnyShapeStyle(.foreground))
        .disabled(status == .held || status == .onDisk)
        .help(words ? buttonHelp : [Self.plain(status, size: size), buttonHelp].filter { !$0.isEmpty }.joined(separator: ": "))
        .contextMenu { if status == .available { menu } }
    }

    private func act() {
        switch status {
        case .available: download()
        case .coming: cancel()
        case .onDisk, .held: break
        }
    }

    private var title: Text {
        switch status {
        case .available:
            Text("Download") + (name.map { Text(" ") + $0 } ?? Text("")) + Text(sized)
        case .onDisk:
            Text("Already on this \(ThisDevice.kind)")
        case .coming:
            Text(Self.plain(status, size: size))
        case .held:
            Text("Downloaded" + sized)
        }
    }

    @ViewBuilder private var icon: some View {
        switch status {
        case .available, .onDisk:
            Image(systemName: "arrow.down.circle")
        case .coming(let progress, _):
            // A ring of how far it's come around a square that stops it, as
            // the App Store's.
            ProgressView(value: min(max(progress, 0), 1))
                .progressViewStyle(.circular)
                .controlSize(.mini)
                .overlay { RoundedRectangle(cornerRadius: 1).frame(width: 4, height: 4) }
        case .held:
            Image(systemName: "arrow.down.circle.fill").foregroundStyle(.blue)
        }
    }

    /// The button's words, plain, as its help gives them when it's narrowed
    /// to its symbol: "Downloading 1.2 GB of 7.08 GB".
    static func plain(_ status: DownloadStatus, size: Int64?) -> String {
        let sized = size.map { " " + ByteCount.string($0) } ?? ""
        switch status {
        case .available: return "Download" + sized
        case .onDisk: return "Already on this \(ThisDevice.kind)"
        case .coming(let progress, let here):
            // Nothing come yet: waiting (its turn, or room).
            guard progress > 0 || (here ?? 0) > 0 else { return "Waiting to Download" + sized }
            if let here, let size { return "Downloading \(ByteCount.string(here)) of \(ByteCount.string(size))" }
            return "Downloading" + sized
        case .held: return "Downloaded" + sized
        }
    }

    private var buttonHelp: String {
        switch status {
        case .available: help ?? ""
        case .onDisk: "Already on this \(ThisDevice.kind), in its folders"
        case .coming: "Stop downloading"
        case .held: "Downloaded to this \(ThisDevice.kind)"
        }
    }

    private var trashHelp: String {
        switch status {
        case .held: deleteHelp
        case .coming: "Nothing downloaded yet: the download button stops it"
        case .available, .onDisk: "Nothing downloaded"
        }
    }
}

extension PageDownload where Menu == EmptyView, RevealMenu == EmptyView {
    public init(status: DownloadStatus, size: Int64?, fits: Bool = true, name: Text? = nil, help: String? = nil, problem: String? = nil,
                deleteHelp: String = "Delete the download", reveal: DownloadReveal? = nil,
                download: @escaping () -> Void, cancel: @escaping () -> Void, delete: @escaping () -> Void) {
        self.init(status: status, size: size, fits: fits, name: name, help: help, problem: problem, deleteHelp: deleteHelp, reveal: reveal,
                  download: download, cancel: cancel, delete: delete, menu: { EmptyView() }, revealMenu: { EmptyView() })
    }
}
