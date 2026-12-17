import Foundation

/// How every player's search matches a title: what's typed, without case,
/// accents, or the spaces around it, within its name or one of its details
/// (the core's: its genre, network, and credits' names), so "Tom Hanks"
/// finds his titles and not every Tom's. Folded by Foundation, which folds
/// every script's case (the core's `fold`, Latin letters' alone, sorts).
nonisolated enum Search {
    /// What a tile is found by: its name, then its details, a line each,
    /// folded once, as tiles are read.
    static func text(name: String, details: String = "") -> String {
        fold(details.isEmpty ? name : name + "\n" + details)
    }

    /// What's typed, as it's compared; one line, as each of `text`'s is
    /// compared alone.
    static func query(_ typed: String) -> String {
        fold(typed.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces))
    }

    /// Whether `query` is within one of `text`'s lines; any text, for none.
    static func matches(_ text: String, _ query: String) -> Bool {
        query.isEmpty || text.contains(query)
    }

    private static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }
}
