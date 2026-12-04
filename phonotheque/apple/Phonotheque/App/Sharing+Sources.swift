// Servers added, moved, and this Mac's folders changed, as Settings ›
// Sources' sheet asks, as Cinematheque's Library+Sources.swift does: each
// looked through at once.

import CFerry
import Foundation
import FreightKit

extension Sharing {
    /// Adds a server, skipping `skips`, and looks through it.
    func addServer(_ typed: String, skips: [String]) async {
        guard let url = webAddress(typed) else { return say("Couldn't add that server: it isn't a web address (http or https).") }
        change("add that server") { try library.addServer(url, skips: skips) }
        await refreshAfter()
    }

    /// Looks for new books once a look under way, if any, ends, so what
    /// was just added is looked through too.
    private func refreshAfter() async {
        while crawling { try? await Task.sleep(for: .milliseconds(250)) }
        await refresh()
    }

    /// Moves a server to another address, with these folders to skip: the
    /// new one added (refused if it's a source's already, saying so) and
    /// looked through, then the old one removed if the
    /// look reached it (its outcome, as the core notes each source's), an
    /// empty folder too, else the new one removed, the old kept, saying
    /// why.
    /// As Phonotheque's core crawls every source at once, not one, the
    /// look is a whole Look for New Books.
    func moveServer(_ source: Source, to typed: String, skips: [String]) async {
        guard let url = webAddress(typed) else { return say("Couldn't move it: that isn't a web address (http or https).") }
        do {
            try library.addMovedServer(source.id, to: url)
            try library.setSkips(url, skips)
        } catch let e as CoreError {
            return say("Couldn't move it: \(reason(e)).")
        } catch {
            return say("Couldn't move it: \(error.localizedDescription).")
        }
        await refreshAfter()
        guard let moved = library.sources().first(where: { $0.url == url }) else { return reread() }
        if moved.last == FREIGHT_LAST_CRAWLED {
            change("remove the old address") { try library.removeSource(source.id) }
        } else {
            change("remove the new address") { try library.removeSource(moved.id) }
            let why = moved.last == FREIGHT_LAST_FAILED ? "the new address couldn't be reached\(moved.lastCause.map { " (\($0))" } ?? "")" : "the new address wasn't looked through"
            say("Couldn't move it: \(why). It's kept where it was.")
        }
        changed?()
    }

    /// Serves a folder of this Mac's from where it is now (moved to a new
    /// drive, say), at the same address, so its books stay; and looks
    /// through it. Refused, saying why, as adding one is.
    func changeFolder(_ folder: Folder, to path: String) async {
        loadFolders()
        if let refusal = downloadsRefusal(path) { return say(refusal) }
        guard !folders.contains(where: { $0.prefix != folder.prefix && Self.overlap($0.path, path) }) else {
            return say("That folder is served already, or holds or is in one that is.")
        }
        guard let i = folders.firstIndex(where: { $0.prefix == folder.prefix }) else { return }
        folders[i] = Folder(prefix: folder.prefix, path: path, url: folder.url)
        saveFolders()
        serveFolders()
        await refreshAfter()
    }
    /// Removes a source from the library, on every device; a folder of this
    /// Mac's no longer served.
    func removeSource(_ source: Source) {
        if let folder = folder(of: source) {
            removeFolder(folder, source: source.id)
        } else {
            change("remove it") { try library.removeSource(source.id) }
        }
    }
}
