// A shelf's books, as rows with their covers and progress; on the iPhone,
// its title's menu: a list's downloads (ListDownloads.swift), Downloaded's
// list of them.

import SwiftUI
import FerryKit
import FreightKit

struct BookList: View {
    @Environment(Model.self) private var model
    let shelf: Shelf
    /// A list shown in place of the shelf.
    let list: UserList?
    let search: String
    /// A title of its own (the iPad's Search), not the shelf's or list's.
    var title: String?
    @Binding var selection: Book?
    /// Shows a list in place of the shelf.
    var showList: (String) -> Void = { _ in }
    /// A book to scroll to, by its key, once its row's there; then nil.
    @Binding var scrollingTo: String?
    /// What has the window's keys, the list's `.books(shown)` (the Mac's).
    var pane: FocusState<Pane?>.Binding
    /// A coming book whose download, an only copy in part, is asked to be
    /// stopped, deleting what's here.
    @State private var deleting: Book?
    #if os(macOS)
    /// Whether the window's key.
    @Environment(\.controlActiveState) private var activeState
    #endif

    /// The shelf or list shown.
    private var shown: SidebarItem { list.map { .list($0.id) } ?? .shelf(shelf) }

    private var books: [Book] { Self.books(model.books, shelf: shelf, list: list, search: search) }

    #if os(macOS)
    /// A row's height on the Mac: a two-line name's, or one beside a
    /// progress bar (its cover's alone, 48; measured in a VM).
    static let rowHeight: CGFloat = 55
    #endif

    /// The books a shelf or list shows, as searched, in its order.
    static func books(_ books: [Book], shelf: Shelf, list: UserList?, search: String) -> [Book] {
        let all = books.filter {
            search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) || $0.authors.localizedCaseInsensitiveContains(search) || $0.series.localizedCaseInsensitiveContains(search)
        }
        // Listening by when last played, latest first; Books and lists by
        // name less its article; the rest as the core orders them (by
        // author, series, place, and name). Downloaded holds what's here and
        // what's coming (wanted: waiting its turn or for room, or under
        // way), the core's state saying which, from the moment it's asked
        // for until it's here or stopped; those coming sorted among the rest.
        if let list { return all.filter { list.books.contains($0.key) }.sorted(by: Book.byName) }
        switch shelf {
        case .listening: return all.filter(\.listening).sorted { $0.playedMs > $1.playedMs }
        case .series: return all.filter { !$0.series.isEmpty }
        case .downloaded: return all.filter { $0.download != .none }
        case .books: return all.sorted(by: Book.byName)
        case .authors: return all
        }
    }

    var body: some View {
        ScrollViewReader { proxy in
            content(proxy)
        }
    }

    private func content(_ proxy: ScrollViewProxy) -> some View {
        List(selection: $selection) {
            #if os(iOS)
            // Leaving Now atop Downloaded, as Cinematheque's iPhone has it.
            if shelf == .downloaded, list == nil { LeavingNowRows() }
            #endif
            // A list's books in one run, as Books' are.
            switch list == nil ? shelf : .books {
            case .authors:
                ForEach(grouped(\.authors), id: \.0) { name, books in
                    Section(name) { rows(books) }
                }
            case .series:
                ForEach(grouped(\.series, sortedBy: \.seriesSort), id: \.0) { name, books in
                    // A series by its books' places, whoever wrote each.
                    Section(name) { rows(books.sorted(by: Book.inSeries)) }
                }
            case .books, .listening, .downloaded:
                rows(books)
            }
        }
        #if os(macOS)
        // The keys (↑ and ↓ moving through the books) each list's as it
        // comes (the window opening, a shelf or list chosen, by a click as
        // Finder's and Music's sidebars leave them with what they show),
        // unless the sidebar's keys chose it, once it's in the window (a
        // task); within its identity (below), so each new one takes them.
        .focused(pane, equals: .books(shown))
        .task { if pane.wrappedValue != .sidebar { pane.wrappedValue = .books(shown) } }
        #endif
        // A list of its own for each shelf or list, as switching between
        // them changed one in place, AppKit's table resizing itself as it
        // measured the new rows ("reentrant operation in its NSTableView
        // delegate", whatever their heights; measured in a VM).
        .id(shown)
        #if os(macOS)
        // And a turn later, as a write in the update that let them go is
        // lost: as the window becomes key with nothing focused (opened
        // behind the player, brought forward by Reveal), and as the list
        // it replaced lets them go (Reveal's).
        .onChange(of: activeState) { _, now in
            if now == .key, pane.wrappedValue == nil { Task { pane.wrappedValue = .books(shown) } }
        }
        .onChange(of: pane.wrappedValue) { old, new in
            if new == nil, case .books(let other)? = old, other != shown { Task { pane.wrappedValue = .books(shown) } }
        }
        // Every row at least as tall as the tallest most are (a two-line
        // name, or a progress bar), which the table takes, too, for rows
        // it hasn't laid out yet (24 points, else), so its scroller's
        // thumb holds its size and place as they're laid out.
        .environment(\.defaultMinListRowHeight, Self.rowHeight)
        #endif
        .confirmingDeletingDownload($deleting, model)
        .overlay {
            if model.opening {
                ProgressView("Opening Library…")
            } else if books.isEmpty, model.books.isEmpty, let first = model.sharing?.firstSync, first.waiting {
                // A library just joined, on its way: not "No Books".
                GettingLibrary(first, app: "Phonotheque", bringing: model.sharing?.status?.carryPending ?? false)
            } else if books.isEmpty, let list {
                ContentUnavailableView("Nothing on This List", systemImage: Sidebar.symbol(list.mode), description: Text(list.editable ? "A book's page puts it on a list." : "Only \(list.ownerName ?? "its owner") changes this list."))
            } else if books.isEmpty {
                ContentUnavailableView(shelf == .listening ? "Nothing Begun" : shelf == .downloaded ? "Nothing Downloaded" : "No Books", systemImage: shelf.symbol)
            }
        }
        // A book revealed, scrolled to, its row centered, once the shelf
        // it's on has laid its rows out (the next turn of the run loop).
        .onChange(of: scrollingTo, initial: true) { _, key in
            guard let key else { return }
            DispatchQueue.main.async {
                proxy.scrollTo(key, anchor: .center)
                scrollingTo = nil
            }
        }
        // The window's title: the shelf's or list's.
        .navigationTitle(title ?? list?.shown ?? shelf.rawValue)
        #if os(iOS)
        .toolbarTitleMenu {
            if let list {
                ListDownloadsItems(list: list)
            } else if shelf == .downloaded {
                DownloadsListItem(show: showList)
            }
        }
        #endif
    }

    /// Whether a book's download is coming, on Downloaded (not a list
    /// shown in its place).
    private func comingOnShelf(_ b: Book) -> Bool {
        shelf == .downloaded && list == nil && b.download == .wanted
    }

    /// Books by a name, the groups in order by it, or by how it sorts.
    private func grouped(_ by: KeyPath<Book, String>, sortedBy: KeyPath<Book, String>? = nil) -> [(String, [Book])] {
        let sorting = sortedBy ?? by
        return Dictionary(grouping: books) { $0[keyPath: by] }
            .map { (name: $0.key, books: $0.value, sort: $0.value[0][keyPath: sorting]) }
            .sorted { $0.sort.localizedStandardCompare($1.sort) == .orderedAscending }
            .map { ($0.name, $0.books) }
    }


    private func rows(_ books: [Book]) -> some View {
        ForEach(books) { b in
            HStack(spacing: 10) {
                // On Downloaded, a book coming: its cover dimmed, its
                // download's ring over it (`BookRowCover`); its mark's
                // ring beside its name then left out, as this one says it.
                let coming = comingOnShelf(b)
                BookRowCover(book: b, coming: coming, deleting: $deleting)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(b.name).lineLimit(2)
                        // On a list, a yellow star.
                        if model.sharing?.listed.contains(b.key) == true {
                            Image(systemName: "star.fill").foregroundStyle(.yellow).font(.caption)
                        }
                        // Downloaded, a blue arrow; hollow while it waits,
                        // a ring filling as it comes, as its page's.
                        if b.download != .none, !coming {
                            DownloadRowMark(book: b, state: b.download)
                        }
                    }
                    Text(b.series.isEmpty ? b.authors : "\(b.authors) · \(b.series) \(b.place)")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    // Begun and not finished: the book loaded at the player's
                    // place as it moves, as its page shows it; the others at
                    // their saved place, read again as a book pauses.
                    let place = model.place(of: b)
                    if b.listening(at: place) {
                        ProgressView(value: Double(place), total: Double(b.durationMs)).controlSize(.mini)
                    }
                }
            }
            .tag(b)
            #if os(macOS)
            .contextMenu { BookRowMenu(book: b) }
            #endif
        }
    }
}

#if os(macOS)
/// A book's row's menu (its secondary click): Play or Resume, its Lists,
/// its transcript's items (`TranscriptItems`), and Refresh Cover and
/// Details; each only where it can act now, as a context menu hides what it
/// can't do.
struct BookRowMenu: View {
    @Environment(Model.self) private var model
    let book: Book

    var body: some View {
        PlayBookButton(book: book)
        ListsMenu(book: book.key)
        if TranscriptItems.shows(book, model) { Divider() }
        TranscriptItems(book: book)
        if model.canRefresh(book) {
            Divider()
            Button("Refresh Cover and Details", systemImage: "arrow.clockwise") { model.refresh(book) }
                .help("Read its tracks' tags and cover again from its sources, though their files look unchanged")
        }
    }
}

/// A book's transcript's items: Transcribe Book (Again, once it has a
/// transcript; Stop Transcribing while it's under way; Don't Transcribe
/// while it waits), then Save Transcript…; each only where it can act now.
struct TranscriptItems: View {
    @Environment(Model.self) private var model
    let book: Book

    /// Whether it shows any.
    static func shows(_ book: Book, _ model: Model) -> Bool {
        item(book, model) != nil || model.canSaveTranscript(book)
    }

    var body: some View {
        switch Self.item(book, model) {
        case .stop:
            Button("Stop Transcribing", systemImage: "stop") { model.bookTranscriptions?.stop() }
        case .dontTranscribe:
            Button("Don't Transcribe", systemImage: "xmark") { model.bookTranscriptions?.remove(book.key) }
        case .transcribe:
            Button(book.transcript ? "Transcribe Book Again" : "Transcribe Book", systemImage: "text.bubble") { model.bookTranscriptions?.add(book) }
                .help(transcribeHelp)
        case nil:
            EmptyView()
        }
        // Save Transcript…, as the File menu's, for this book.
        if model.canSaveTranscript(book) { SaveTranscriptButton(model: model, book: book) }
    }

    /// The transcribing item the book's state offers, if any.
    private enum Item { case stop, dontTranscribe, transcribe }

    private static func item(_ book: Book, _ model: Model) -> Item? {
        if model.bookTranscriptions?.current?.key == book.key { return .stop }
        if (model.bookTranscriptions?.queue ?? []).contains(where: { $0.key == book.key }) { return .dontTranscribe }
        return model.canTranscribe ? .transcribe : nil
    }

    /// What Transcribe Book does, and when.
    private var transcribeHelp: String {
        if let t = model.bookTranscriptions?.current { return "Transcribe the whole book, for the library's devices, once “\(t.name)”\((model.bookTranscriptions?.queue ?? []).isEmpty ? " is" : " and the books waiting are") done" }
        return "Transcribe the whole book, for the library's devices"
    }
}
#endif

/// A book's row's cover: a spinner over it while its cover and details
/// are read again; `coming` (on Downloaded), dimmed, its download's ring
/// over it, stopping it, as the Home Screen shows an app coming, reading
/// how far it's come itself, so its progress redraws it alone.
private struct BookRowCover: View {
    @Environment(Model.self) private var model
    let book: Book
    let coming: Bool
    @Binding var deleting: Book?

    var body: some View {
        RowCover(covers: model.covers, key: book.key)
            // Refresh Cover and Details under way: a spinner over its
            // cover, kept as it was until its new one comes.
            .overlay {
                if model.refreshing.contains(book.key) {
                    ProgressView().controlSize(.small).help("Reading its cover and details again…")
                }
            }
            .comingDownload(coming ? book.downloadStatus(.wanted, model.sharing?.downloads) : nil, side: 20) {
                if let sharing = model.sharing { book.deleteDownload(sharing, asking: $deleting) }
            }
    }
}

/// A book's row's download mark: a blue arrow once it's here; hollow while
/// it waits; a ring filling as it comes, as its page's (FreightKit's
/// `DownloadRing`), a symbol's size.
private struct DownloadRowMark: View {
    @Environment(Model.self) private var model
    let book: Book
    let state: DownloadState

    var body: some View {
        let downloads = model.sharing?.downloads
        let w = state == .wanted ? downloads?.of(book.key) : nil
        let done = book.downloaded(w, downloads)
        Group {
            if let w, done > 0 {
                let progress = Double(done) / Double(max(1, w.bytes))
                Image(systemName: "circle").hidden()
                    .overlay { DownloadRing(progress: progress) }
                    .accessibilityLabel("Downloading, \(progress.formatted(.percent.precision(.fractionLength(0))))")
            } else {
                Image(systemName: state == .held ? "arrow.down.circle.fill" : "arrow.down.circle")
                    .foregroundStyle(.blue)
                    .accessibilityLabel(state == .held ? "Downloaded" : "Waiting to Download")
            }
        }
        .font(.caption)
        .tint(.blue)
    }
}
