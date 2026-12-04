// A book's page: its cover, names, play buttons, and chapters.

import SwiftUI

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

    /// The book as last read, its place as saved since it was selected.
    private var book: Book { model.books.first { $0.key == selected.key } ?? selected }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                CoverView(image: cover, name: book.name)
                    .frame(width: 240, height: 240)
                Text(book.name).font(.largeTitle.bold())
                Text("by \(book.authors)").font(.title3)
                if !book.narrators.isEmpty { Text("read by \(book.narrators)").foregroundStyle(.secondary) }
                if !book.series.isEmpty { Text("\(book.series) \(book.place)").foregroundStyle(.secondary) }
                if let p = playable {
                    Text("\(Encoding.shown(p.encoding)) · \(p.tracks.count) tracks · \(clock(p.durationMs))").font(.callout).foregroundStyle(.secondary)
                }
                HStack {
                    PlayBookButton(book: book)
                        .keyboardShortcut(.defaultAction)
                    if book.positionMs > 0 {
                        Button("Start Over") { model.play(book, from: 0) }
                    }
                    ListsMenu(book: book.key)
                }
                DownloadRow(book: book, state: book.download, onDisk: book.onDisk, bytes: playable?.bytes, files: playable?.tracks.map(\.url).filter(\.isFileURL) ?? [])
                #if os(macOS)
                TranscribingStatus(book: book)
                #endif
                BookRefreshStatus(book: book.key)
                if let p = playable {
                    Divider()
                    chapters(p)
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
            #if os(macOS)
            .unfocusesOnClick()
            #endif
        }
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
    /// the one playing marked.
    @ViewBuilder func chapters(_ p: Playable) -> some View {
        HStack {
            // Its options by it, then what finding them says; the times'
            // switch at the end, over their column.
            Text("Chapters").font(.headline)
            chaptersMenu(p)
            chaptersNote(p)
            Spacer()
            Button(chapterLengths ? "Length" : "Start") { chapterLengths.toggle() }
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
                    Text(c.title)
                    Spacer()
                    Text(clock(chapterLengths ? max(0, p.end(ofChapter: i) - c.startMs) : c.startMs)).monospacedDigit().foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .fontWeight(model.player?.playable?.book.key == book.key && model.player?.chapter == c ? .semibold : .regular)
            .contextMenu { chapterMenu(p, i) }
        }
    }

    /// The chapters' options, by their heading: Find Chapters (Again,
    /// once found or set), and Use Tracks' Chapters once found or set.
    func chaptersMenu(_ p: Playable) -> some View {
        let cant = model.cantFindChapters(p)
        return Menu {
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
        .help("Chapters")
        .accessibilityLabel("Chapters' Options")
    }

    /// What finding chapters says, after the menu: a survey's progress, or
    /// what it found, or how they were found; nothing for its tracks'.
    @ViewBuilder func chaptersNote(_ p: Playable) -> some View {
        let survey = model.survey.flatMap { $0.variant == p.variantKey ? $0 : nil }
        if let s = survey, s.outcome == nil {
            ProgressView(value: Double(s.read), total: Double(max(1, s.total))).frame(width: 80)
            Text("Finding chapters… \(s.read) of \(s.total) tracks heard").font(.caption).foregroundStyle(.secondary).monospacedDigit()
        } else if let outcome = survey?.outcome {
            Text(outcome).font(.caption).foregroundStyle(.secondary).lineLimit(2)
        } else if p.chaptersBy != .tracks {
            Text(p.chaptersBy == .hand ? "Set by hand" : "Found by what's said").font(.caption).foregroundStyle(.secondary)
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

#if os(macOS)
/// Where Transcribe Book is with a book: under way (with how far through
/// the whole book, the track under way's share counted), waiting its turn,
/// or stopped by a failure; else, with no transcript to save, that it has
/// none, as File › Save Transcript… is off for it; nothing otherwise.
struct TranscribingStatus: View {
    @Environment(Model.self) private var model
    let book: Book

    var body: some View {
        if let status {
            VStack(alignment: .leading, spacing: 4) {
                Text(status).font(.callout).foregroundStyle(.secondary)
                if let t = model.bookTranscriptions?.current, t.key == book.key, t.total > 0 {
                    ProgressView(value: (Double(t.done) + Double(t.percent) / 100) / Double(t.total))
                        .frame(maxWidth: 240)
                }
            }
        }
    }

    private var status: String? {
        if let t = model.bookTranscriptions?.current, t.key == book.key {
            return t.total > 0 ? "Transcribing track \(min(t.done + 1, t.total)) of \(t.total)…" : "Getting ready to transcribe…"
        }
        if let i = (model.bookTranscriptions?.queue ?? []).firstIndex(where: { $0.key == book.key }) {
            return i == 0 ? "Waiting to transcribe, next" : "Waiting to transcribe, \(i + 1) in line"
        }
        if let why = model.bookTranscriptions?.failures[book.key] { return "Couldn't transcribe: \(why)" }
        return model.canSaveTranscript(book) ? nil : "No transcript yet"
    }
}
#endif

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

/// Play, Resume, or Pause: playing the book, or pausing it while it plays.
struct PlayBookButton: View {
    @Environment(Model.self) private var model
    let book: Book

    var body: some View {
        let playing = model.player?.playing == true && model.player?.playable?.book.key == book.key
        Button(playing ? "Pause" : book.positionMs > 0 ? "Resume" : "Play", systemImage: playing ? "pause.fill" : "play.fill") {
            if playing { model.player?.toggle() } else { model.play(book) }
        }
    }
}

/// The lists a book can be put on (this person's, and others'
/// collaborative ones), each checked while it's on it, the star filled if
/// it's on any; named Lists whatever it's on, so nothing beside it moves.
struct ListsMenu: View {
    @Environment(Model.self) private var model
    let book: String

    var body: some View {
        if let sharing = model.sharing, sharing.hasLibrary {
            let lists = sharing.lists.filter(\.editable)
            Menu {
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
            } label: {
                Label("Lists", systemImage: sharing.lists.contains { $0.books.contains(book) } ? "star.fill" : "star")
            }
            .fixedSize()
            .tint(.yellow)
        }
    }
}
