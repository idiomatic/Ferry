// A book's own words, which transcribing is steered toward (Speech's
// contextual strings): its names (title, authors, narrators, series), its
// chapters' titles but numbered ones, and its words list beside its
// transcript (`<title>.words`: a word or phrase a line, `#` a comment), as
// names its tags don't hold ("Stratt", "Eridian").

import Foundation

public enum Vocabulary {
    /// The most given: contextual strings steer, and too many dilute.
    public static let limit = 100

    /// A words list's entries.
    public static func read(_ url: URL) -> [String] {
        guard let s = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return s.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && !$0.hasPrefix("#") }
    }

    /// The words list for a transcript at `transcript` (`<title>.vtt.gz`):
    /// `<title>.words` beside it.
    public static func listURL(beside transcript: URL) -> URL {
        transcript.deletingPathExtension().deletingPathExtension().appendingPathExtension("words")
    }

    /// A book's words: its list's first, then its names, then its chapters'
    /// titles, but those that are only numbered ("Chapter 12", "Part 3"),
    /// without repeats, at most `limit`.
    public static func of(list: [String], names: [String], chapters: [String]) -> [String] {
        let generic = try! NSRegularExpression(pattern: #"^(chapter|part|book|disc|track|section)?\s*[\divxlc]+\.?$|^(intro|outro|prologue|epilogue|introduction|opening credits|end credits|credits)$"#, options: [.caseInsensitive])
        var seen = Set<String>()
        var out: [String] = []
        for w in list + names.flatMap(split) + chapters {
            let t = w.trimmingCharacters(in: .whitespaces)
            guard !t.isEmpty, generic.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)) == nil,
                  seen.insert(t.lowercased()).inserted else { continue }
            out.append(t)
            if out.count == limit { break }
        }
        return out
    }

    /// Names joined in a tag ("Vikas Adam, Stephen Hoye, and Stefan Rudnicki").
    static func split(_ names: String) -> [String] {
        names.replacingOccurrences(of: " and ", with: ",").replacingOccurrences(of: ";", with: ",")
            .split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
    }
}
