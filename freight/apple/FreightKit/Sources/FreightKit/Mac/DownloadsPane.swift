#if os(macOS)
import AppKit
import FerryKit
import SwiftUI
import UniformTypeIdentifiers

/// A row of Settings' Downloads: an app's own type (a movie or season, a
/// book), saying what its row shows.
public protocol DownloadListing: Identifiable where ID == String {
    var name: String { get }
    /// What's under its name (its quality, a season's episodes, a book's
    /// authors), if anything.
    var detail: String { get }
    /// Its SF Symbol.
    var symbol: String { get }
    /// Bytes here, and what all of it comes to (more while it comes).
    var here: Int64 { get }
    var total: Int64 { get }
    /// While any comes, how far it's come, 0 to 1.
    var progress: Double? { get }
    /// Whether deleting it loses an only copy, so it asks first.
    var onlyCopy: Bool { get }
    /// Whether any file of it is here, to show in Finder.
    var hasFiles: Bool { get }
    /// How many downloads it is (a season's episodes), so Delete says
    /// one or many; one unless it says.
    var downloads: Int { get }
}

public extension DownloadListing {
    var downloads: Int { 1 }
}

/// An app's words for its downloads, as Settings' Downloads says them.
public struct DownloadWords: Sendable {
    /// The list's heading over its names ("Title").
    public var heading: String
    /// What the foot counts, one and many ("video", "videos").
    public var one: String
    public var many: String
    /// What − and the menu's Delete do, for a row of one download and of
    /// several ("Delete Download", "Delete Downloads").
    public var deleteOne: String
    public var deleteMany: String
    /// −'s help, with none selected, and with a row of one download and of
    /// several selected.
    public var select: String
    public var deleteHelpOne: String
    public var deleteHelpMany: String
    /// How to download, under Nothing Downloaded, if the list doesn't say.
    public var empty: String?

    /// Words alike for a row of one download and of several, where its
    /// rows are always one (a book).
    public init(heading: String, one: String, many: String, delete: String, select: String, deleteHelp: String, empty: String? = nil) {
        self.init(heading: heading, one: one, many: many, deleteOne: delete, deleteMany: delete, select: select, deleteHelpOne: deleteHelp, deleteHelpMany: deleteHelp, empty: empty)
    }

    public init(heading: String, one: String, many: String, deleteOne: String, deleteMany: String, select: String, deleteHelpOne: String, deleteHelpMany: String, empty: String? = nil) {
        self.heading = heading
        self.one = one
        self.many = many
        self.deleteOne = deleteOne
        self.deleteMany = deleteMany
        self.select = select
        self.deleteHelpOne = deleteHelpOne
        self.deleteHelpMany = deleteHelpMany
        self.empty = empty
    }

    /// Delete's title for a row.
    func delete(_ row: some DownloadListing) -> String { row.downloads > 1 ? deleteMany : deleteOne }

    /// −'s help for what's selected, if anything.
    func deleteHelp(_ row: (some DownloadListing)?) -> String {
        guard let row else { return select }
        return row.downloads > 1 ? deleteHelpMany : deleteHelpOne
    }
}

/// Settings' Downloads: where this Mac keeps downloads (Change…), and what
/// they are: a list of the app's rows with anything downloaded or coming,
/// as Settings' other lists (Login Items'), a gauge on each while it
/// comes, and what they hold and the space free at its foot; under it,
/// what the app has to say of downloading (`note`: waiting for space).
public struct DownloadsPane<Row: DownloadListing, Note: View>: View {
    let folder: String?
    /// The folder's footer: what downloads are, and what's kept free.
    let about: String
    let changeFolder: (String) -> Void
    let rows: [Row]
    let words: DownloadWords
    /// What's held (as the app counts them), the bytes they take, and the
    /// disk's free space, if known.
    let held: Int
    let used: Int64
    let free: Int64?
    let delete: (Row) -> Void
    let show: (Row) -> Void
    let reveal: (Row.ID) -> Void
    let note: Note
    @State private var choosing = false
    @State private var selection: Row.ID?

    public init(folder: String?, about: String, changeFolder: @escaping (String) -> Void, rows: [Row], words: DownloadWords, held: Int, used: Int64, free: Int64?,
                delete: @escaping (Row) -> Void, show: @escaping (Row) -> Void, reveal: @escaping (Row.ID) -> Void, @ViewBuilder note: () -> Note) {
        self.folder = folder
        self.about = about
        self.changeFolder = changeFolder
        self.rows = rows
        self.words = words
        self.held = held
        self.used = used
        self.free = free
        self.delete = delete
        self.show = show
        self.reveal = reveal
        self.note = note()
    }

    public var body: some View {
        Form {
            if let folder {
                Section {
                    FolderRow(path: folder) { choosing = true }
                } footer: {
                    Text(about).foregroundStyle(.secondary)
                }
            }
            Section {
                // One unit and precision down the column, named in its heading.
                let column = ByteColumn(largest: rows.map { max($0.here, $0.total) }.max() ?? 0)
                ListBox(heading: ListHeading(leading: words.heading, trailing: column.heading)) {
                    if rows.isEmpty {
                        ListEmpty(text: "Nothing Downloaded", detail: words.empty)
                    } else {
                        SelectableList(selection: $selection, order: rows.map(\.id), delete: { id in rows.first { $0.id == id }.map(delete) }, open: reveal) {
                            ForEach(rows) { row in
                                DownloadRowView(row: row, column: column)
                                    .selectableRow(row.id) { reveal(row.id) }
                                    .contextMenu {
                                        // Show in Finder only once a file of it is here, as a
                                        // context menu hides what it can't do.
                                        if row.hasFiles {
                                            Button("Show in Finder") { show(row) }
                                            Divider()
                                        }
                                        Button(row.onlyCopy ? "\(words.delete(row))…" : words.delete(row)) { delete(row) }
                                    }
                            }
                        }
                    }
                } footer: {
                    ListFooter {
                        let selected = rows.first { $0.id == selection }
                        FooterButton(title: selected.map(words.delete) ?? words.deleteMany, systemImage: "minus", help: words.deleteHelp(selected)) {
                            if let selected { delete(selected) }
                        }
                        .disabled(selected == nil)
                    } trailing: {
                        Text(summary).monospacedDigit()
                    }
                }
            } footer: {
                note
            }
        }
        .formStyle(.grouped)
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result { changeFolder(url.path) }
        }
        .fileDialogMessage("Choose where to keep downloads.")
        .fileDialogConfirmationLabel("Choose")
    }

    /// What the downloads hold, and the disk's free space, short: "3
    /// videos, 2.1 GB · 310 GB free".
    private var summary: String {
        let free = free.map { " · \(ByteCount.string($0)) free" } ?? ""
        return "\(held == 1 ? "1 \(words.one)" : "\(held.formatted()) \(words.many)"), \(ByteCount.string(used))\(free)"
    }
}

/// A download's row: its symbol, its name and under it its detail; at its
/// end, a gauge while it comes, and its size in the list's unit.
private struct DownloadRowView<Row: DownloadListing>: View {
    let row: Row
    /// Its size's unit and precision, the list's.
    let column: ByteColumn
    /// Increased on a selected row's accent, where the gauge is white.
    @Environment(\.backgroundProminence) private var prominence

    var body: some View {
        HStack {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.name).lineLimit(1).truncationMode(.middle)
                    if !row.detail.isEmpty {
                        Text(row.detail).font(.callout).foregroundStyle(.listSecondary).lineLimit(1)
                    }
                }
            } icon: {
                Image(systemName: row.symbol).listSymbol()
            }
            .labelStyle(.listRow)
            Spacer()
            if let progress = row.progress {
                DownloadGauge(value: progress)
                    .tint(prominence == .increased ? .white : nil)
            }
            // A column of its own, so the gauges beside it line up.
            Text(row.progress == nil ? column.shown(row.here) : column.shown(row.here, of: row.total))
                .monospacedDigit()
                .foregroundStyle(.listSecondary)
                .frame(minWidth: 110, alignment: .trailing)
        }
    }
}
#endif
