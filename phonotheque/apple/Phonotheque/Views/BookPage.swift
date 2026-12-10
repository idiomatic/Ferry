// A book's page: its cover, names, marks (its download's among them), Play,
// details, and chapters, laid out as Cinematheque's inspector is, on
// FerryKit's and FreightKit's views (`PageHeading`, `pageCover`,
// `PageDownload`).

import SwiftUI
import FerryKit
import FreightKit

struct BookPage: View {
    @Environment(Model.self) private var model
    let selected: Book
    @State private var playable: Playable?
    @State private var cover: PlatformImage?
    /// The book whose cover `cover` is (see `RowCover.shown`).
    @State private var coverOf: String?
    /// Whether chapters show their lengths, not their starts, across books
    /// and launches.
    @AppStorage("chapterLengths") private var chapterLengths = false
    /// The book whose download, an only copy, is asked to be deleted.
    @State private var deleting: Book?
    /// The book asked to be marked unfinished, its place short of its end
    /// to be forgotten.
    @State private var unfinishing: Book?

    /// The book as last read, its place as saved since it was selected.
    private var book: Book { model.books.first { $0.key == selected.key } ?? selected }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                CoverView(image: cover, name: book.name)
                    .pageCover(aspect: 1)
                // Its marks at its name's trailing edge, as Cinematheque's
                // are.
                PageHeading(book.name, lines: [
                    book.authors.isEmpty ? "" : "by \(book.authors)",
                    book.narrators.isEmpty ? "" : "read by \(book.narrators)",
                    book.series.isEmpty ? "" : "\(book.series) \(book.place)",
                ]) {
                    ListsMenu(book: book.key)
                    FinishedToggle(finished: book.finished, words: .init(finished: "Finished", unfinished: "Unfinished")) {
                        if !book.finished {
                            model.markFinished(book)
                        } else if model.unfinishingForgets(book) {
                            unfinishing = book
                        } else {
                            model.markUnfinished(book)
                        }
                    }
                    .confirmingUnfinishing($unfinishing, model)
                    BookDownload(book: book, state: book.download, onDisk: book.onDisk, onlyCopy: book.onlyCopy, bytes: playable?.bytes, deleting: $deleting)
                }
                // Full width and prominent, as Cinematheque's; starting over
                // is choosing the first chapter.
                PlayBookButton(book: book, maxWidth: .infinity)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .keyboardShortcut(.defaultAction)
                if let p = playable {
                    // What it is, its size last (what downloading fetches, or
                    // has), and at its right edge its one ⋯: the book's other
                    // actions, its download's, its transcript's, and its
                    // chapters'.
                    HStack {
                        OneLine([Encoding.shown(p.encoding), "\(p.tracks.count) \(p.tracks.count == 1 ? "track" : "tracks")", ItemLength.string(ms: p.durationMs), p.bytes > 0 ? ByteCount.string(p.bytes) : nil].compactMap { $0 }.joined(separator: " · "))
                            .foregroundStyle(.secondary)
                        Spacer()
                        moreMenu(p)
                    }
                }
                BookDownloadProblem(book: book, state: book.download)
                BookRefreshStatus(book: book.key)
                if let p = playable {
                    Divider()
                    chapters(p)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            #if os(macOS)
            .unfocusesOnClick()
            #endif
        }
        // The cover sized from the page's whole width, not what a scroller
        // leaves, so it can't flip.
        .pageCoverWidth(inset: 32)
        .confirmingDeletingDownload($deleting, model)
        .task(id: "\(book.key) \(book.download) \(model.chaptersChanged) \(model.covers?.art(book.key) ?? "")") {
            let cached = model.covers?.cached(book.key)
            if coverOf != book.key || cached != nil {
                cover = cached
                coverOf = book.key
            }
            playable = try? model.library?.playable(book.key)
            cover = await model.covers?.image(book.key)
        }
    }
}

private extension BookPage {
    /// The chapters' heading, then each chapter, its start or its length,
    /// the one playing marked; a title cut short before its time, whose
    /// column stays whole.
    @ViewBuilder func chapters(_ p: Playable) -> some View {
        HStack {
            // Its options by it, then what finding them says, cut short
            // first; the times' switch at the end, over their column.
            Text("Chapters").font(.headline).fixedSize()
            chaptersNote(p)
            Spacer()
            Button(chapterLengths ? "Length" : "Start") { chapterLengths.toggle() }
                .fixedSize()
                .buttonStyle(.plain)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
                .help(chapterLengths ? "Show when each chapter starts" : "Show how long each chapter is")
        }
        ForEach(Array(p.chapters.enumerated()), id: \.element.id) { i, c in
            Button {
                model.play(book, from: c.startMs)
            } label: {
                HStack {
                    OneLine(c.title)
                    Spacer()
                    Text(clock(chapterLengths ? max(0, p.end(ofChapter: i) - c.startMs) : c.startMs)).monospacedDigit().foregroundStyle(.secondary).fixedSize()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .fontWeight(model.player?.playable?.book.key == book.key && model.player?.chapter == c ? .semibold : .regular)
            .contextMenu { chapterMenu(p, i) }
        }
    }

    /// The book's one ⋯, at its details' right edge: its download's items
    /// (the Mac's Show in Finder, once it's here); on
    /// the Mac, its transcript's items (Transcribe Book and the rest, Save Transcript…,
    /// each only where it can act); then its chapters' (Find Chapters, Again
    /// once found or set; Use Tracks' Chapters once found or set).
    func moreMenu(_ p: Playable) -> some View {
        let cant = model.cantFindChapters(p)
        return Menu {
            let files = p.tracks.map(\.url).filter(\.isFileURL)
            if BookDownloadItems.shows(book.download, files: files) {
                BookDownloadItems(book: book, state: book.download, files: files)
                Divider()
            }
            #if os(macOS)
            if TranscriptItems.shows(book, model) {
                TranscriptItems(book: book)
                Divider()
            }
            #endif
            Button(p.chaptersBy == .tracks ? "Find Chapters" : "Find Chapters Again") { model.findChapters(p) }
                .disabled(cant != nil)
                .help(cant ?? "Find its chapters by what its tracks say first")
            if p.chaptersBy != .tracks {
                Button("Use Tracks' Chapters") { model.useTracksChapters(p) }
                    .help("Its tracks' chapters again, as their titles name them")
            }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .foregroundStyle(.secondary)
        .help("More")
        .accessibilityLabel("More")
    }

    /// What finding chapters says, after the menu: a survey's progress, or
    /// what it found, or how they were found; nothing for its tracks'.
    @ViewBuilder func chaptersNote(_ p: Playable) -> some View {
        let survey = model.survey.flatMap { $0.variant == p.variantKey ? $0 : nil }
        if let s = survey, s.outcome == nil {
            ProgressView(value: Double(s.read), total: Double(max(1, s.total))).frame(minWidth: 24, maxWidth: 80)
            OneLine("Finding chapters… \(s.read) of \(s.total) tracks heard").font(.caption).foregroundStyle(.secondary).monospacedDigit()
        } else if let outcome = survey?.outcome {
            OneLine(outcome).font(.caption).foregroundStyle(.secondary)
        } else if p.chaptersBy != .tracks {
            OneLine(p.chaptersBy == .hand ? "Set by hand" : "Found by what's said").font(.caption).foregroundStyle(.secondary)
        }
    }

    /// A chapter's menu: joined with the one before, but the first's;
    /// split at the place playing, if it's in it; nothing else, so the
    /// first chapter, the place elsewhere, has none.
    @ViewBuilder func chapterMenu(_ p: Playable, _ i: Int) -> some View {
        if i > 0 {
            Button("Join with Previous Chapter") { model.joinWithPrevious(p, i) }
        }
        let playing = model.player?.playable?.variantKey == p.variantKey ? model.player?.positionMs : nil
        if let ms = playing, ms > p.chapters[i].startMs, ms < p.end(ofChapter: i) {
            Button("Split at \(clock(ms))") { model.split(p, i, at: ms) }
        }
    }
}

extension View {
    /// Confirms marking `book` unfinished while it's set, as its place
    /// (short of its end) is forgotten.
    func confirmingUnfinishing(_ book: Binding<Book?>, _ model: Model) -> some View {
        confirming(book, title: { _ in "Mark as Unfinished?" },
                   message: { "Its place, \(clock(model.place(of: $0))), is forgotten, so it plays from the beginning." },
                   action: "Mark as Unfinished") { model.markUnfinished($0) }
    }
}

/// Where Refresh Cover and Details is with a book: under way, or what
/// failed, naming the source; nothing otherwise.
struct BookRefreshStatus: View {
    @Environment(Model.self) private var model
    let book: String

    var body: some View {
        if model.refreshing.contains(book) {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Reading its cover and details again…").font(.callout).foregroundStyle(.secondary)
            }
        } else if let why = model.refreshFailures[book] {
            Label {
                Text(why).font(.callout)
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor)
            }
        }
    }
}

/// Play, Resume, or Pause: playing the book, or pausing it while it plays;
/// its label as wide as `maxWidth` (the page's, its column's).
struct PlayBookButton: View {
    @Environment(Model.self) private var model
    let book: Book
    var maxWidth: CGFloat? = nil

    var body: some View {
        let playing = model.player?.playing == true && model.player?.playable?.book.key == book.key
        Button {
            if playing { model.player?.toggle() } else { model.play(book) }
        } label: {
            Label(playing ? "Pause" : book.positionMs > 0 ? "Resume" : "Play", systemImage: playing ? "pause.fill" : "play.fill")
                .frame(maxWidth: maxWidth)
        }
    }
}

/// The lists a book can be put on (this person's, and others'
/// collaborative ones), each checked while it's on it, as FerryKit's
/// `ListsStar`: its star filled yellow if it's on any; named Lists
/// whatever it's on, so nothing beside it moves.
struct ListsMenu: View {
    @Environment(Model.self) private var model
    let book: String

    var body: some View {
        if let sharing = model.sharing, sharing.hasLibrary {
            let lists = sharing.lists.filter(\.editable)
            ListsStar(on: sharing.lists.filter { $0.books.contains(book) }.map(\.shown)) {
                // A toggle each, checked as menus check an item (an image
                // of a checkmark isn't shown in the Mac's).
                ForEach(lists) { list in
                    Toggle(list.shown, isOn: Binding(
                        get: { list.books.contains(book) },
                        set: { on in
                            if on { sharing.addToList(list.id, book) } else { sharing.removeFromList(list.id, book) }
                        }))
                }
                if lists.isEmpty {
                    Text("No lists yet: the sidebar's Lists makes one.")
                }
            }
        }
    }
}
