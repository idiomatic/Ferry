#if os(macOS)
import AppKit
#endif
import FerryKit
import SwiftUI

// An item's download on its page (the Mac's inspector, a book's page), alike
// in every app: one round control among the marks at its name's trailing
// edge, saying where it is by its face and acting on it, as the App Store's
// does: an arrow to download; a ring spinning while it waits, filling as it
// comes, a square inside to stop it; a filled arrow once it's here, opening
// a menu that deletes it. Its size is the details line's, Show in Finder
// the page's ⋯ menu's, and what went wrong a line in orange beneath its
// details (`DownloadProblem`), each the app's to place.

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
    /// `arrow.down.circle.fill`, in the accent color: opens a menu deleting
    /// it.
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
        case .downloaded: "Downloaded (click to delete)"
        case .onDisk: "Already on this \(ThisDevice.kind)"
        }
    }

    /// What VoiceOver says of it: its state, and how far it's come.
    @MainActor public func accessibilityLabel(name: String? = nil) -> String {
        switch self {
        case .waiting: "Waiting to Download"
        case .downloading(let progress): "Downloading, \(progress.formatted(.percent.precision(.fractionLength(0))))"
        case .downloaded: "Downloaded"
        case .download, .onDisk: help(name: name)
        }
    }

    /// Where it is, in words, for a chooser's help (`PageDownloadChooser`),
    /// whose pressing always opens its choices.
    @MainActor public var state: String {
        switch self {
        case .download: "Not Downloaded"
        case .waiting: "Waiting to Download"
        case .downloading: "Downloading"
        case .downloaded: "Downloaded"
        case .onDisk: "Already on this \(ThisDevice.kind)"
        }
    }

    /// Whether pressing it acts.
    public var acts: Bool {
        switch self {
        case .download, .waiting, .downloading, .downloaded: true
        case .onDisk: false
        }
    }
}

/// A command in a download control's menu (Delete Download, say), its
/// title the app's ("Delete Only Copy…" where it asks first).
public struct DownloadAction {
    public let title: String
    public let run: () -> Void

    public init(_ title: String, run: @escaping () -> Void) {
        self.title = title
        self.run = run
    }
}

/// An item's download, as a round control among its page's marks
/// (`PageHeading`'s): its face (`DownloadFace`) by its status; pressing it
/// downloads, cancels what waits, or stops what comes, and once it's here
/// opens a menu holding `delete` (on the Mac an AppKit menu under the
/// pointer, as `PageDownloadChooser`'s, so its face is drawn live); without
/// one (a shelf's coming cover, which never shows it here), a mark. Orange,
/// `help` saying why, if what isn't here yet wouldn't fit; `menu`, its
/// context menu while it can be downloaded (another quality, say).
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
    let delete: DownloadAction?
    let menu: Menu

    public init(status: DownloadStatus, fits: Bool = true, name: String? = nil, help: String? = nil,
                download: @escaping () -> Void, cancel: @escaping () -> Void, delete: DownloadAction? = nil,
                @ViewBuilder menu: () -> Menu) {
        self.status = status
        self.fits = fits
        self.name = name
        self.help = help
        self.download = download
        self.cancel = cancel
        self.delete = delete
        self.menu = menu()
    }

    public var body: some View {
        let face = DownloadFace(status)
        let label = Label {
            Text(face.accessibilityLabel(name: name))
        } icon: {
            DownloadIcon(face: face, fits: fits)
        }
        let said = [face.help(name: name), face == .download ? help : nil].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ": ")
        switch face {
        case .download, .waiting, .downloading:
            Button(action: face == .download ? download : cancel) { label }
                .help(said)
                .contextMenu { if face == .download { menu } }
        case .downloaded:
            if let delete {
            #if os(macOS)
                Button { DownloadMenu.popUp([], actions: [delete], note: nil) } label: { label }
                    .help(said)
                    .accessibilityHint(delete.title)
            #else
                SwiftUI.Menu {
                    Button(delete.title, role: .destructive, action: delete.run)
                } label: { label }
                    .accessibilityHint(delete.title)
            #endif
            } else {
                label.help(face.state)
            }
        case .onDisk:
            label.help(said)
        }
    }
}

/// A download control's face, a symbol's size whatever it shows, so the
/// marks beside it don't move as it changes.
private struct DownloadIcon: View {
    let face: DownloadFace
    let fits: Bool

    var body: some View {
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
                download: @escaping () -> Void, cancel: @escaping () -> Void, delete: DownloadAction? = nil) {
        self.init(status: status, fits: fits, name: name, help: help, download: download, cancel: cancel, delete: delete) { EmptyView() }
    }
}

/// A choice in a `PageDownloadChooser`'s menu: its title (with its size),
/// checked if it's the one chosen, a warning symbol if what it doesn't
/// have here yet wouldn't fit (menus can't be colored).
public struct DownloadOption: Identifiable {
    public let title: String
    public let chosen: Bool
    public let fits: Bool
    /// Whether a divider comes before it, starting a group.
    public let separated: Bool
    public let choose: () -> Void
    public var id: String { title }

    public init(_ title: String, chosen: Bool, fits: Bool = true, separated: Bool = false, choose: @escaping () -> Void) {
        self.title = title
        self.chosen = chosen
        self.fits = fits
        self.separated = separated
        self.choose = choose
    }
}

/// A download that's a choice of what to keep (a season's next episodes,
/// say), not one item: `PageDownload`'s face among the page's marks, but
/// pressing it, whatever its face, opens its choices as a menu, the one
/// chosen checked, then after a divider `actions` (Delete Season's
/// Downloads, say; only those that can act now), then `note` (the space
/// available), dimmed, last. Its help says where it is, then `prompt`.
public struct PageDownloadChooser: View {
    let status: DownloadStatus
    let prompt: String
    let options: [DownloadOption]
    let actions: [DownloadAction]
    let note: String?

    public init(status: DownloadStatus, prompt: String, options: [DownloadOption], actions: [DownloadAction] = [], note: String? = nil) {
        self.status = status
        self.prompt = prompt
        self.options = options
        self.actions = actions
        self.note = note
    }

    public var body: some View {
        let face = DownloadFace(status)
        let label = Label {
            Text(face.chooserLabel)
        } icon: {
            DownloadIcon(face: face, fits: true)
        }
        #if os(macOS)
        // A button popping an AppKit menu, as a SwiftUI menu's label on macOS
        // is drawn once as a template image: no ring could spin or fill.
        Button { DownloadMenu.popUp(options, actions: actions, note: note) } label: { label }
            .help("\(face.state): \(prompt)")
            .accessibilityHint(prompt)
        #else
        Menu {
            ForEach(options) { option in
                if option.separated { Divider() }
                Button(action: option.choose) {
                    if option.chosen { Label(option.title, systemImage: "checkmark") } else if !option.fits { Label(option.title, systemImage: "exclamationmark.triangle") } else { Text(option.title) }
                }
            }
            if !actions.isEmpty {
                Divider()
                ForEach(actions.indices, id: \.self) { i in
                    Button(actions[i].title, role: .destructive, action: actions[i].run)
                }
            }
            if let note {
                Divider()
                Text(note)
            }
        } label: { label }
            .accessibilityHint(prompt)
        #endif
    }
}

extension DownloadFace {
    /// What VoiceOver says of a chooser: how far it's come while it comes,
    /// else where it is.
    @MainActor var chooserLabel: String {
        switch self {
        case .waiting, .downloading: accessibilityLabel()
        case .download, .downloaded, .onDisk: state
        }
    }
}

#if os(macOS)
/// A download control's menu, under the pointer, the one chosen beneath it,
/// as a pop-up button's: its choices, then its actions, then its note, each
/// group after a divider.
@MainActor enum DownloadMenu {
    static func popUp(_ options: [DownloadOption], actions: [DownloadAction], note: String?) {
        let (menu, chosen) = make(options, actions: actions, note: note)
        menu.popUp(positioning: chosen, at: NSEvent.mouseLocation, in: nil)
    }

    /// The menu, and its item chosen, if any.
    static func make(_ options: [DownloadOption], actions: [DownloadAction], note: String?) -> (NSMenu, NSMenuItem?) {
        let menu = NSMenu()
        menu.autoenablesItems = false
        var chosen: NSMenuItem?
        for option in options {
            if option.separated { menu.addItem(.separator()) }
            let item = NSMenuItem(title: option.title, action: #selector(Target.choose(_:)), keyEquivalent: "")
            item.target = Target.shared
            item.representedObject = Choice(option.choose)
            item.state = option.chosen ? .on : .off
            if !option.fits {
                item.image = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: "Wouldn't fit")
                // Else hidden, from macOS 27.
                if #available(macOS 27, *) { item.preferredImageVisibility = .visible }
            }
            if option.chosen { chosen = item }
            menu.addItem(item)
        }
        if !options.isEmpty, !actions.isEmpty { menu.addItem(.separator()) }
        for action in actions {
            let item = NSMenuItem(title: action.title, action: #selector(Target.choose(_:)), keyEquivalent: "")
            item.target = Target.shared
            item.representedObject = Choice(action.run)
            menu.addItem(item)
        }
        if let note {
            menu.addItem(.separator())
            let item = NSMenuItem(title: note, action: nil, keyEquivalent: "")
            item.isEnabled = false
            menu.addItem(item)
        }
        return (menu, chosen)
    }

    /// A choice's action, carried by its item.
    @MainActor final class Choice: NSObject {
        let run: () -> Void
        init(_ run: @escaping () -> Void) { self.run = run }
    }

    @MainActor final class Target: NSObject {
        static let shared = Target()
        @objc func choose(_ item: NSMenuItem) { (item.representedObject as? Choice)?.run() }
    }
}
#endif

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
