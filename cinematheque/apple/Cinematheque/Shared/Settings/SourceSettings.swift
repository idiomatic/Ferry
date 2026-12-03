import FreightKit
import SwiftUI

// A source's settings, as the Mac's sheet and the iPhone's and Apple TV's
// pages show them.

/// Where a source's files' quality comes from, and the name, if named; a
/// newer version's setting kept unless another is chosen. `submit` saves a
/// name typed.
struct SourceQualityPicker: View {
    @Binding var from: Source.QualityFrom
    @Binding var name: String
    var submit: () -> Void = {}

    private var choices: [(name: String, value: Source.QualityFrom)] {
        [("From Names and Folders", .path), ("Named", .named)] + (from == .unknown ? [("Set by a Newer Version", .unknown)] : [])
    }

    var body: some View {
        #if os(macOS)
        Picker("Quality", selection: $from) {
            ForEach(choices, id: \.value) { Text($0.name).tag($0.value) }
        }
        // Only for a name, as Settings show a choice's details.
        if from == .named {
            TextField("Name", text: $name, prompt: Text("4K HDR"))
                .onSubmit(submit)
        }
        #else
        ChoiceRow(title: "Quality", choices: choices, selection: $from)
            .explained()
        if from == .named {
            TextRow(title: "Name", text: $name, prompt: "4K HDR", input: .verbatim, submit: submit)
                .explained()
        }
        #endif
    }
}

/// A source's unavailable folders (as a drive unplugged leaves them), each
/// with its videos removable (on the Apple TV, by pressing it); nothing if
/// it has none.
struct UnavailableFolders: View {
    let source: Source
    @Environment(Library.self) private var library

    private static let header = "Unavailable"
    private static let footer = "Folders that are empty now, as when a drive is unplugged. Their videos stay, dimmed, so nothing's lost while it's away; remove them if it's gone for good. After a year, they go on their own."

    var body: some View {
        if !source.unavailable.isEmpty {
            #if os(macOS)
            Section { folders } header: { Text(Self.header) } footer: { Text(Self.footer) }
            #else
            SettingsSection(header: Self.header, footer: Self.footer) { folders }
            #endif
        }
    }

    private var folders: some View {
        ForEach(source.unavailable, id: \.dir) { gone in
            let since = "Since \(gone.date.formatted(date: .abbreviated, time: .omitted))"
            #if os(macOS)
            LabeledContent {
                Button("Remove Videos", systemImage: "minus.circle") { library.removeUnavailable(source.id, gone.dir) }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .help("Remove its videos; they return if the folder does")
            } label: {
                Label(gone.name, systemImage: "externaldrive.badge.questionmark")
                Text(since)
            }
            #elseif os(tvOS)
            Button { library.removeUnavailable(source.id, gone.dir) } label: { RowLabel(title: gone.name, value: since) }
                .explained("Press to remove its videos; they return if the folder does.")
            #else
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(gone.name)
                    Text(since).font(.footnote).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Remove Videos", role: .destructive) { library.removeUnavailable(source.id, gone.dir) }
                    .buttonStyle(.borderless)
            }
            #endif
        }
    }
}

// How a source's last crawl here went, as Mail shows an account's: a
// failure by its source, the reason in words a look away (help, a tap, a
// row's explanation); away, dimmed, no failure. Nothing global to dismiss.

extension Source {
    /// Its row's status: "Couldn't be reached", "Not looked through"
    /// (declined), "Away", else none.
    var status: String? { failure != nil ? "Couldn't be reached" : declined != nil ? "Not looked through" : away ? "Away" : nil }

    /// Why its last crawl here failed, whole: "Couldn't be reached: the
    /// server has nothing at that address."
    var failureText: String? { failure.map { "Couldn't be reached: \(Library.reason($0))." } }

    /// What its status means, said whole: the failure, why it was
    /// declined ("Not looked through: a newer device set its quality:
    /// update this one."), or away's.
    var statusText: String? {
        if let failureText { return failureText }
        if let declined { return "Not looked through: \(Library.reason(Failure(named: declined)))." }
        return away ? "Its device hasn't said where it serves it, or didn't answer: it's looked through again once it's back." : nil
    }
}

/// A source as FreightKit's views list it.
extension Source: ListedSource {
    var isDownloads: Bool { managed }
    var shownName: String { displayName }
    var unavailableCount: Int { unavailable.count }

    var lastCrawl: LastCrawlKind? {
        switch last?.outcome {
        case .crawled: .crawled
        case .away: .away
        case .failed: .failed
        case .declined: .declined
        case nil: nil
        }
    }
}

extension Library {
    /// When this device last refreshed, as of `now`, and how many sources
    /// couldn't be reached (away aside): "Updated 5 minutes ago · 1 source
    /// couldn't be reached".
    func updatedText(at now: Date) -> String {
        let when = refreshed.map { now.timeIntervalSince($0) < 60 ? "Updated just now" : "Updated \(Self.ago.localizedString(for: $0, relativeTo: now))" } ?? "Not updated yet"
        let failed = sources.filter { !$0.managed && $0.failure != nil }.count
        return failed == 0 ? when : "\(when) · \(failed == 1 ? "1 source" : "\(failed) sources") couldn't be reached"
    }

    private static let ago = RelativeDateTimeFormatter()
}

/// What Refresh Library's section says: what a refresh is doing while one
/// runs, else when this device last refreshed (kept current each minute).
struct RefreshStatus: View {
    @Environment(Library.self) private var library

    var body: some View {
        TimelineView(.everyMinute) { context in
            Text(library.activity.map { $0 + "…" } ?? library.updatedText(at: context.date))
        }
    }
}
