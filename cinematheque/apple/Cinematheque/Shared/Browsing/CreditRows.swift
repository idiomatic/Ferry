#if !os(tvOS)
import FerryKit
import SwiftUI

/// A movie's credits under its description, then its audio and subtitle
/// tracks, as the TV app's Information lists them: each role's label in
/// secondary text (none if empty), then its names (or tracks), every one,
/// a line each, labels and names on one leading edge, so a name has its
/// column's whole width, cut short with "…" only if wider; each name a
/// link searching for it (`SearchLink`); a fact (a series' or season's, a gap)
/// wrapped. A series' crew's episodes are a column at the trailing edge,
/// as a Finder list's Size: bare numbers, whole, its unit named once at
/// the label's line's end, each read aloud with the name ("Ken Okada, 107 episodes"). Under a `heading`, as a
/// series' and a season's blocks are, a `note` in secondary text under
/// it; nothing for a role it doesn't name. The Mac's inspector's and the
/// iPhone's page's alike, the roles in `CreditColumns`.
struct CreditRows: View {
    let credits: [Credit]
    var heading: String?
    var note: String?

    var body: some View {
        if !credits.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                if let heading { Text(heading).font(.headline) }
                CreditColumns {
                    ForEach(credits) { CreditBlock(credit: $0) }
                }
                if let note { Text(note).foregroundStyle(.secondary) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Blocks of rows (a role's, a quality's): on the Mac, one above another
/// in the inspector's one column; on the iPhone, a column each as wide as
/// the page holds, the TV app's Information's on an iPad, one on an iPhone.
private struct CreditColumns<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        #if os(macOS)
        VStack(alignment: .leading, spacing: 10) { content }
        #else
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 280), spacing: 32, alignment: .topLeading)], alignment: .leading, spacing: 20) {
            content
        }
        #endif
    }
}

/// A block's label, and its column's heading (a unit) at its line's end.
private struct BlockLabel: View {
    let label: String
    var column: String?

    var body: some View {
        HStack {
            Text(label)
            Spacer()
            if let column { Text(column).fixedSize() }
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(.secondary)
    }
}

/// Between a block's rows: tight under the Mac's pointer, apart enough on
/// the iPhone for a finger to pick one link.
private let rowSpacing: CGFloat = {
    #if os(macOS)
    2
    #else
    10
    #endif
}()

/// One role's, or a track kind's, or a fact's.
private struct CreditBlock: View {
    let credit: Credit

    var body: some View {
        VStack(alignment: .leading, spacing: rowSpacing) {
            if !credit.label.isEmpty {
                BlockLabel(label: credit.label, column: credit.counts.isEmpty ? nil : SeriesSummary.countsHeading)
            }
            ForEach(Array(credit.names.enumerated()), id: \.offset) { i, name in
                HStack(spacing: 8) {
                    if let term = credit.terms.indices.contains(i) ? credit.terms[i] : nil {
                        SearchLink(name, term: term)
                    } else {
                        // A fact, wrapped: cut, it hid "(from 9 of 15)".
                        Text(name).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    }
                    if let count = credit.counts.indices.contains(i) ? credit.counts[i] : nil {
                        Spacer(minLength: 0)
                        Text(count.formatted())
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .fixedSize()
                            .help(SeriesSummary.episodes(count))
                            .accessibilityLabel(SeriesSummary.episodes(count))
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// A series' whole below its seasons, or a season's below its episodes,
/// as the TV app's show page ends: its facts (years, counts, running
/// time), under no heading; its size in each quality;
/// Gaps, episodes missing by number, if any; and Cast & Crew
/// (`SeriesSummary`, worded as it's read). On the Mac, a block under
/// another; on the iPhone, the facts, sizes, and gaps in columns as the
/// crew's are, Gaps labeled as a column's block.
struct SummaryRows: View {
    let summary: SeriesSummary

    var body: some View {
        #if os(macOS)
        CreditRows(credits: summary.information)
        sizes
        if !summary.gaps.isEmpty {
            CreditRows(credits: [Credit(field: "gaps", names: summary.gaps, label: "")], heading: "Gaps")
        }
        #else
        CreditColumns {
            ForEach(summary.information) { CreditBlock(credit: $0) }
            sizes
            if !summary.gaps.isEmpty { CreditBlock(credit: Credit(field: "gaps", names: summary.gaps, label: "Gaps")) }
        }
        #endif
        CreditRows(credits: summary.castAndCrew, heading: "Cast & Crew", note: summary.castNote)
    }

    /// As the crew's rows: "Quality" leading and the size column's heading,
    /// naming its unit, trailing; one unit and precision down it, so sizes
    /// line up on the decimal point; a quality some episodes lack says how
    /// many hold it.
    @ViewBuilder
    private var sizes: some View {
        if !summary.sizes.isEmpty {
            let column = ByteColumn(largest: summary.sizes.map(\.size).max() ?? 0)
            VStack(alignment: .leading, spacing: rowSpacing) {
                BlockLabel(label: "Quality", column: column.heading)
                ForEach(summary.sizes, id: \.label) { size in
                    let partial = size.episodes < summary.held
                    HStack(spacing: 8) {
                        OneLine(Text(size.short) + Text(partial ? " (\(size.episodes) of \(summary.held))" : "").foregroundStyle(.secondary),
                                whole: size.short)
                        Spacer(minLength: 0)
                        Text(column.shown(size.size)).monospacedDigit().fixedSize()
                    }
                    .help(partial ? "\(size.short): \(size.episodes) of \(summary.held) episodes" : size.short)
                    .accessibilityElement(children: .combine)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// A detail (a credit's name, a genre, a network) as a link searching the
/// library for it, as the window that shows it does (`searchLibrary`): in
/// the link color; on the Mac, underlined under the pointer, which points,
/// reached by Tab with keyboard navigation on; its context menu Search for
/// “…” and Copy. On one line, cut short with "…" where narrow.
struct SearchLink: View {
    let label: String
    /// What it searches for: its label, or a term (`year:1979`).
    let term: String
    @Environment(\.searchLibrary) private var search
    @State private var hovering = false

    init(_ label: String, term: String? = nil) {
        self.label = label
        self.term = term ?? label
    }

    var body: some View {
        Button { search?(term) } label: {
            Text(label).underline(hovering).lineLimit(1)
        }
        #if os(macOS)
        .buttonStyle(.link)
        .pointerStyle(.link)
        .onHover { hovering = $0 }
        #else
        .buttonStyle(.borderless)
        #endif
        .disabled(search == nil)
        .help("Search for \(term)")
        .contextMenu {
            #if os(macOS)
            Button("Search for “\(term)”") { search?(term) }
            Button("Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(label, forType: .string)
            }
            #else
            Button("Search for “\(term)”", systemImage: "magnifyingglass") { search?(term) }
            Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = label }
            #endif
        }
    }
}

/// Searches the library for a detail, from a title's details: on the Mac,
/// its window's, on its shelf; on the iPhone, its Search tab. Compared by
/// the window and shelf it's for, as a closure can't be, so the views
/// reading it aren't redrawn on every update (as `WindowAction`).
struct SearchAction: Equatable {
    let window: UUID
    let series: Bool
    let perform: (String) -> Void

    func callAsFunction(_ term: String) { perform(term) }

    static func == (a: SearchAction, b: SearchAction) -> Bool { a.window == b.window && a.series == b.series }
}

extension EnvironmentValues {
    @Entry var searchLibrary: SearchAction? = nil
}
#endif
