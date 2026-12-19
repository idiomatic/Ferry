import Foundation

/// A role and its names, in its file's order (the core stores each role's
/// a line), labeled as the TV app's and Music's info label theirs. Only
/// the Mac and iPhone show them, so the rule of which it shows is here, not the
/// core's; tested apart (CinemathequeTests).
nonisolated struct Credit: Identifiable, Hashable {
    let field: String
    let names: [String]
    /// "Director" for one, "Directors" for more; "Cast" either way.
    let label: String
    /// What a search finds each name's titles with: the name itself, or
    /// a track's term (`Track.term`); none for a track that says nothing.
    var terms: [String?] = []
    /// Each name's episodes, in a column after it (a series' crew's); none
    /// for a movie's.
    var counts: [Int] = []
    var id: String { field }

    private static let roles: [(field: String, one: String, more: String)] = [
        ("artist", "Artist", "Artists"),
        ("directors", "Director", "Directors"),
        ("cast", "Cast", "Cast"),
        ("screenwriters", "Screenwriter", "Screenwriters"),
        ("producers", "Producer", "Producers"),
    ]

    /// The roles `fields` names, in order; its artist left out where it's
    /// its directors (`sameNames`), as many taggers write the director as
    /// a movie's artist.
    static func of(_ fields: [String: String]) -> [Credit] {
        let all = roles.compactMap { role in
            let names = (fields[role.field] ?? "").split(separator: "\n").map(String.init)
            return names.isEmpty ? nil : Credit(field: role.field, names: names, label: names.count == 1 ? role.one : role.more, terms: names)
        }
        guard let artist = all.first(where: { $0.field == "artist" }),
              let directors = all.first(where: { $0.field == "directors" }),
              sameNames(artist.names, directors.names) else { return all }
        return all.filter { $0.field != "artist" }
    }

    /// Whether two lists name the same people: each name split where a
    /// tagger joined several ("A, B", "A & B", "A and B"), compared as sets,
    /// ignoring case, accents, and surrounding space.
    static func sameNames(_ a: [String], _ b: [String]) -> Bool {
        let one = people(a)
        return !one.isEmpty && one == people(b)
    }

    private static func people(_ names: [String]) -> Set<String> {
        Set(names.flatMap { $0.split(separator: /\s*(?:,|&|\band\b)\s*/.ignoresCase()) }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
            .filter { !$0.isEmpty })
    }
}
