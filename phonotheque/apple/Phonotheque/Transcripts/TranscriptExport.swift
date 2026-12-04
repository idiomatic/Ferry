// A book's transcript as it's saved (the Mac's File › Save Transcript…, a
// book's row's menu) or shared (the iPhone's full player): its file, as
// its view would read it (this device's own, else the book's, downloaded
// or a source's), saved as gzipped WebVTT, its bytes as stored (or
// fetched), its confidence classes kept, or shared as plain text
// (PlainText.swift). A transcript made as it plays has no file, so
// there's none to save until a Mac's Transcribe Book makes one.

import Foundation
import SwiftUI
#if os(macOS)
import AppKit
#endif

struct TranscriptExport: Sendable {
    /// What it's saved as, less its extension: "<book> Transcript", less
    /// what a file's name can't hold.
    let fileName: String
    /// The file's bytes as read, gzipped WebVTT: not unzipped and zipped
    /// again, so what's saved is what's stored.
    let gzippedWebVTT: Data

    /// Where `book`'s transcript file is, as its view would read it: this
    /// device's own, else the book's (`p`'s, downloaded or a source's
    /// reached now); nil with none.
    static func file(of book: Book, _ p: Playable?) -> URL? {
        Transcript.exists(for: book.key) ? Transcript.url(for: book.key) : p?.transcriptURL
    }

    /// Whether `book` has a transcript file to save, as far as this device
    /// knows without reaching for it: its own, or a source's (`<book>/t`).
    @MainActor static func has(_ book: Book) -> Bool {
        Transcript.exists(for: book.key) || book.transcript
    }

    /// The file at `url` read (fetched, if it's a source's), its bytes
    /// checked to unzip as a transcript does.
    static func read(_ url: URL, book: Book) async throws -> TranscriptExport {
        let gzipped = try await Transcript.data(url)
        _ = try Transcript.vtt(gzipped: gzipped)
        let name = "\(book.name) Transcript".replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        return TranscriptExport(fileName: name, gzippedWebVTT: gzipped)
    }

    /// As plain text: `book`'s name and authors, then its words in
    /// paragraphs under `chapters`' titles.
    func plainText(of book: Book, chapters: [Chapter]) throws -> Data {
        let vtt = try Transcript.vtt(gzipped: gzippedWebVTT)
        let text = PlainText.transcript(
            name: book.name, authors: book.authors,
            chapters: chapters.map { (title: $0.title, startMs: $0.startMs) },
            words: WebVTT.words(vtt).map { (ms: $0.ms, text: $0.text) })
        return Data(text.utf8)
    }
}

#if os(macOS)
extension Model {
    /// The book Save Transcript… acts on: the one selected, else the one
    /// loaded in the player; as the library last read it.
    var transcriptBook: Book? {
        guard let key = selected?.key ?? player?.playable?.book.key else { return nil }
        return books.first { $0.key == key } ?? selected ?? player?.playable?.book
    }

    /// Whether `book` has a transcript to save.
    func canSaveTranscript(_ book: Book?) -> Bool {
        book.map(TranscriptExport.has) ?? false
    }

    /// Reads `book`'s transcript, then asks where to save it; what fails
    /// said in an alert (`transcriptSaveFailure`).
    func saveTranscript(_ book: Book) {
        let p = player?.playable?.book.key == book.key ? player?.playable : try? library?.playable(book.key)
        guard let url = TranscriptExport.file(of: book, p) else {
            transcriptSaveFailure = "“\(book.name)”'s transcript is on a source that can't be reached now. Try again once it can, or download the book, which brings its transcript."
            return
        }
        Task {
            let read = await Task.detached { () -> Result<TranscriptExport, Error> in
                do { return .success(try await TranscriptExport.read(url, book: book)) } catch { return .failure(error) }
            }.value
            switch read {
            case .success(let export): askWhere(export)
            case .failure(let e): transcriptSaveFailure = "Couldn't read “\(book.name)”'s transcript: \(Transcript.reason(e))."
            }
        }
    }

    /// The save panel, over the library's window, named "<book>
    /// Transcript.vtt.gz" before it shows and given no type, so it keeps
    /// the name as set (a type has one extension, and the panel rewrites
    /// `.vtt.gz` to its last, `.gz`), its extension shown, as the panel
    /// would hide `.gz`; a name typed without `.vtt.gz` gets it as it's
    /// saved (`savedName`).
    private func askWhere(_ export: TranscriptExport) {
        let panel = NSSavePanel()
        panel.title = "Save Transcript"
        panel.nameFieldStringValue = export.fileName + Model.transcriptSuffix
        panel.isExtensionHidden = false
        let window = NSApp.keyWindow ?? NSApp.mainWindow
        let done: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .OK, let chosen = panel.url else { return }
            let url = Model.savedName(chosen)
            if url != chosen, FileManager.default.fileExists(atPath: url.path) {
                self?.confirmReplacing(url, over: window) { self?.save(export, to: url) }
            } else {
                self?.save(export, to: url)
            }
        }
        if let window {
            panel.beginSheetModal(for: window, completionHandler: done)
        } else {
            panel.begin(completionHandler: done)
        }
    }

    /// Asks, as the save panel would have, before replacing a file whose
    /// name the panel didn't see: its extension added after.
    private func confirmReplacing(_ url: URL, over window: NSWindow?, then replace: @escaping () -> Void) {
        let alert = NSAlert()
        alert.messageText = "“\(url.lastPathComponent)” already exists. Do you want to replace it?"
        alert.informativeText = "A file with the same name already exists in “\(url.deletingLastPathComponent().lastPathComponent)”. Replacing it will overwrite its current contents."
        alert.addButton(withTitle: "Replace").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        if let window {
            alert.beginSheetModal(for: window) { if $0 == .alertFirstButtonReturn { replace() } }
        } else if alert.runModal() == .alertFirstButtonReturn {
            replace()
        }
    }

    private func save(_ export: TranscriptExport, to url: URL) {
        do {
            try export.gzippedWebVTT.write(to: url, options: .atomic)
        } catch {
            transcriptSaveFailure = "Couldn't save “\(url.lastPathComponent)”: \(error.localizedDescription)"
        }
    }

    /// Every saved transcript's whole extension.
    private static let transcriptSuffix = ".vtt.gz"

    /// `url` as saved: ending `.vtt.gz` whatever was typed (`foo`,
    /// `foo.vtt`, `foo.gz`), less those extensions it ends with (any case,
    /// each as often as it's there), never to nothing.
    private static func savedName(_ url: URL) -> URL {
        var name = url.lastPathComponent
        while let suffix = [".gz", ".vtt"].first(where: { name.lowercased().hasSuffix($0) && name.count > $0.count }) {
            name.removeLast(suffix.count)
        }
        return url.deletingLastPathComponent().appendingPathComponent(name + transcriptSuffix)
    }
}

/// File › Save Transcript… (⇧⌘S), for the book selected, else the one
/// loaded. A view's, so it follows the selection (`Commands` aren't
/// redrawn as what they read changes).
struct SaveTranscriptItem: View {
    let model: Model

    var body: some View {
        SaveTranscriptButton(model: model, book: model.transcriptBook)
            .keyboardShortcut("s", modifiers: [.command, .shift])
    }
}

/// Save Transcript…, the File menu's and a book's row's: off with no
/// transcript to save, its title alone (the user's choice over the
/// agentic rules' reason in the title: the row's Transcribe Book beside
/// it, and the book's page, say where a transcript stands).
struct SaveTranscriptButton: View {
    let model: Model
    let book: Book?

    var body: some View {
        Button("Save Transcript…") {
            if let book { model.saveTranscript(book) }
        }
        .disabled(!model.canSaveTranscript(book))
    }
}
#endif

#if os(iOS)
/// The playing book's transcript, ready to share as plain text, or why it
/// isn't (the iPhone's full player's Share Transcript).
enum TranscriptShare {
    case reading
    /// Its plain text, written to a file named as it's shared.
    case ready(URL)
    case unavailable(String)

    var unavailable: String? {
        if case .unavailable(let why) = self { return why }
        return nil
    }

    /// `p`'s transcript file read, its plain text written to the temporary
    /// folder's `Shared Transcripts` as "<book> Transcript.txt".
    @MainActor static func prepare(_ p: Playable) async -> TranscriptShare {
        guard let url = TranscriptExport.file(of: p.book, p) else {
            return .unavailable(TranscriptExport.has(p.book)
                ? "Its transcript's source can't be reached now, so there's nothing to share."
                : "Nothing to share yet: a Mac's Transcribe Book makes this book's transcript file.")
        }
        let book = p.book, chapters = p.chapters
        let written = await Task.detached { () -> Result<URL, Error> in
            do {
                let export = try await TranscriptExport.read(url, book: book)
                let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Shared Transcripts", isDirectory: true)
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let file = dir.appendingPathComponent("\(export.fileName).txt")
                try export.plainText(of: book, chapters: chapters).write(to: file, options: .atomic)
                return .success(file)
            } catch {
                return .failure(error)
            }
        }.value
        switch written {
        case .success(let file): return .ready(file)
        case .failure(let e): return .unavailable("Couldn't read its transcript to share: \(Transcript.reason(e)).")
        }
    }
}
#endif

