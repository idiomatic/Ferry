// This person's lists, and other members' shared and collaborative ones,
// through Ferry's interface (ferry.h): an entry is a book's key, `1` while
// it's on the list.

import CFerry
import CPhonotheque
import Foundation

struct UserList: Identifiable, Equatable {
    /// Who sees it, and who changes it.
    enum Mode: Equatable {
        /// Its owner's alone.
        case `private`
        /// Every member's to see; its owner's to change.
        case shared
        /// Every member's to change the books of.
        case collaborative
    }

    /// Its ID; another member's, `<owner>/<id>`.
    let id: String
    let name: String
    /// Another member's name, for a list of theirs.
    let ownerName: String?
    let mine: Bool
    let mode: Mode
    /// The books on it, by key.
    let books: Set<String>

    /// Whether this person puts books on it and takes them off.
    var editable: Bool { mine || mode == .collaborative }

    /// As the sidebar shows it: another member's by their name too ("Avery's
    /// Road Trip").
    var shown: String {
        guard !mine else { return name }
        return ownerName.map { "\($0)'s \(name)" } ?? name
    }
}

extension Library {
    /// The lists, this person's first; a mode this build doesn't know left
    /// out, not taken for another.
    func lists() -> [UserList] {
        guard let c = collection, let r = ferry_lists(c) else { return [] }
        defer { ferry_free(r) }
        return UnsafeBufferPointer(start: r.pointee.items, count: r.pointee.count).compactMap { l in
            let mode: UserList.Mode
            switch l.mode {
            case FERRY_MODE_PRIVATE: mode = .private
            case FERRY_MODE_SHARED: mode = .shared
            case FERRY_MODE_COLLABORATIVE: mode = .collaborative
            default: return nil
            }
            let books = UnsafeBufferPointer(start: l.entries, count: l.entry_count).map { String(cString: $0.key) }
            return UserList(
                id: String(cString: l.id),
                name: String(cString: l.name),
                ownerName: l.owner_name.map { String(cString: $0) },
                mine: l.mine,
                mode: mode,
                books: Set(books)
            )
        }
    }

    /// Makes a list, empty; its ID.
    func createList(_ name: String) throws -> String {
        guard let c = collection, let id = ferry_create_list(c, name) else { throw CoreError() }
        defer { ferry_free(id) }
        return String(cString: id)
    }

    func renameList(_ id: String, _ name: String) throws {
        guard let c = collection, ferry_rename_list(c, id, name) == 0 else { throw CoreError() }
    }

    func removeList(_ id: String) throws {
        guard let c = collection, ferry_remove_list(c, id) == 0 else { throw CoreError() }
    }

    func setListMode(_ id: String, _ mode: UserList.Mode) throws {
        let m: FerryMode = switch mode {
        case .private: FERRY_MODE_PRIVATE
        case .shared: FERRY_MODE_SHARED
        case .collaborative: FERRY_MODE_COLLABORATIVE
        }
        guard let c = collection, ferry_set_list_mode(c, id, m) == 0 else { throw CoreError() }
    }

    /// Puts a book on a list.
    func addToList(_ id: String, _ book: String) throws {
        guard let c = collection, ferry_set_list_entry(c, id, book, "1") == 0 else { throw CoreError() }
    }

    /// Takes a book off a list.
    func removeFromList(_ id: String, _ book: String) throws {
        guard let c = collection, ferry_set_list_entry(c, id, book, "") == 0 else { throw CoreError() }
    }
}
