import Foundation

/// How every player's search matches a title: what's typed, without case,
/// accents, or the spaces around it, within its name or one of its details
/// (the core's: its genre, network, and credits' names), so "Tom Hanks"
/// finds his titles and not every Tom's; and terms (`has:cover`,
/// `year:1990s`, `audio:"Surround 5.1"`), each narrowing it, as the core's
/// README's search table lists them. Folded by Foundation, which folds
/// every script's case (the core's `fold`, Latin letters' alone, sorts).
nonisolated enum Search {
    /// What a tile is found by, read once as tiles are: its name and the
    /// core's details (`cq_tile`'s, a line each, `<field> TAB <value>`).
    struct Index: Hashable {
        /// Its name and the details a phrase is found in, a line each,
        /// folded.
        let text: String
        /// Each detail field's values, folded (`cast`: its names; `audio`:
        /// its tracks, `<language> TAB <name>`).
        let fields: [String: [String]]
        let years: Set<Int>
        let hasCover: Bool
    }

    /// The fields a phrase is found in, beside the name.
    private static let phrased: Set<String> = ["genre", "network", "artist", "directors", "cast", "screenwriters", "producers"]

    static func text(name: String, details: String = "", cover: Bool = false) -> Index {
        var fields: [String: [String]] = [:]
        var years: Set<Int> = []
        var text = fold(name)
        for line in details.split(separator: "\n") {
            let parts = line.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
            let field = String(parts[0])
            var value = parts.count > 1 ? fold(String(parts[1])) : ""
            if field == "audio" || field == "subtitles" { value = track(value) }
            if field == "year", let year = Int(value) { years.insert(year) }
            fields[field, default: []].append(value)
            if phrased.contains(field) { text += "\n" + value }
        }
        return Index(text: text, fields: fields, years: years, hasCover: cover)
    }

    /// A track's line with its language's primary tag alone, two letters
    /// where it has them ("en-US", "eng": "en"), as a term's languages are.
    private static func track(_ line: String) -> String {
        let parts = line.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
        let primary = String(parts[0].split(separator: "-").first ?? "")
        let language = primary.isEmpty ? "" : Locale.LanguageCode(primary).identifier(.alpha2) ?? primary
        return language + "\t" + (parts.count > 1 ? parts[1] : "")
    }

    /// What's typed: its terms, and the rest, a phrase.
    struct Query {
        var phrase = ""
        var terms: [Term] = []
        /// A plain year in the phrase ("2001"), and the phrase without it:
        /// the title's year may match it instead of its name.
        var year: (Int, String)? = nil
    }

    enum Term: Equatable {
        /// `has:FIELD`, `missing:FIELD` (read and lacking it).
        case has(Field), missing(Field)
        /// `is:unread`: describing couldn't read its file.
        case unread
        /// `year:1999`, `year:1990-1999`, `year:1990s`, `year:<1970`.
        case year(ClosedRange<Int>)
        /// `genre:`, `cast:`, `director:`...: a phrase within one value.
        case within(String, String)
        /// `rating:R`: the whole rating.
        case rating(String)
        /// `audio:`, `subtitles:`: a language (its code or name, unquoted),
        /// else a phrase within a track's name.
        case track(String, languages: Set<String>, phrase: String)
    }

    /// What `has:` and `missing:` ask of.
    enum Field: String, CaseIterable {
        case cover, description, released, directors, cast, screenwriters, producers, artist, rating, genre, network, audio, subtitles
        /// Cover, description, release, and director, all.
        case details

        init?(term: String) {
            let plural = ["director": "directors", "screenwriter": "screenwriters", "producer": "producers"]
            guard let f = Field(rawValue: plural[term] ?? term) else { return nil }
            self = f
        }
    }

    /// What's typed, as it's compared: its terms (a known key, any case,
    /// then a value, quoted if it has spaces), the rest the phrase, folded.
    /// An unknown key or a value a key can't take is the phrase's, as
    /// typed; a key with no value yet, nothing.
    static func query(_ typed: String) -> Query {
        var q = Query()
        var words: [String] = []
        for token in tokens(typed.replacingOccurrences(of: "\n", with: " ")) {
            guard let colon = token.firstIndex(of: ":") else { words.append(token); continue }
            let key = token[..<colon].lowercased()
            var value = String(token[token.index(after: colon)...])
            let quoted = value.count >= 2 && value.hasPrefix("\"") && value.hasSuffix("\"")
            if quoted { value = String(value.dropFirst().dropLast()) }
            if keys.contains(key), value.isEmpty { continue }
            if let term = term(key, value, quoted: quoted) { q.terms.append(term) } else { words.append(token) }
        }
        q.phrase = fold(words.joined(separator: " "))
        if let i = words.firstIndex(where: { Int($0).map(plainYears.contains) == true && $0.count == 4 }) {
            q.year = (Int(words[i])!, fold(words.enumerated().filter { $0.offset != i }.map(\.element).joined(separator: " ")))
        }
        return q
    }

    /// The years a plain number is taken as one of.
    static let plainYears = 1000...2999

    private static let keys: Set<String> = ["has", "missing", "is", "year", "genre", "network", "rating", "artist", "director", "directors", "cast", "screenwriter", "screenwriters", "producer", "producers", "audio", "subtitles"]

    /// A key's term, its value as typed (a quoted one, a phrase alone).
    private static func term(_ key: String, _ value: String, quoted: Bool) -> Term? {
        switch key {
        case "has": return Field(term: value.lowercased()).map(Term.has)
        case "missing": return Field(term: value.lowercased()).map(Term.missing)
        case "is": return value.lowercased() == "unread" ? .unread : nil
        case "year": return years(value).map(Term.year)
        case "rating": return .rating(fold(value))
        case "audio", "subtitles":
            let languages = quoted ? [] : languages(value)
            return .track(key, languages: languages, phrase: languages.isEmpty ? fold(value) : "")
        default:
            guard let field = Field(term: key) else { return nil }
            return .within(field.rawValue, fold(value))
        }
    }

    /// `1999`, `1990-1999` (inclusive, the first not after the second),
    /// `1990s`, `<1970` and `>2020` (exclusive), `<=1970` and `>=2020`.
    static func years(_ v: String) -> ClosedRange<Int>? {
        let year = { (s: Substring) -> Int? in s.count == 4 ? Int(s).flatMap { $0 >= 0 ? $0 : nil } : nil }
        let s = Substring(v)
        for (prefix, range) in [("<=", { (y: Int) in Int.min...y }), (">=", { y in y...Int.max }), ("<", { y in Int.min...(y - 1) }), (">", { y in (y + 1)...Int.max })] as [(String, (Int) -> ClosedRange<Int>)] {
            if s.hasPrefix(prefix) { return year(s.dropFirst(prefix.count)).map(range) }
        }
        if s.hasSuffix("s"), let y = year(s.dropLast()), y % 10 == 0 { return y...(y + 9) }
        let parts = s.split(separator: "-", omittingEmptySubsequences: false)
        if parts.count == 2, let a = year(parts[0]), let b = year(parts[1]) { return a <= b ? a...b : nil }
        return year(s).map { $0...$0 }
    }

    /// The languages a value names: a code (ISO 639-1's two letters, or
    /// 639-2's three), or a language's name in English or the viewer's
    /// language; as two letters where they exist, else three.
    static func languages(_ value: String) -> Set<String> {
        let v = fold(value)
        guard v.count >= 2, v.allSatisfy({ $0.isLetter }) else { return [] }
        let known = Locale.LanguageCode.isoLanguageCodes
        if v.count <= 3, let code = known.first(where: { $0.identifier == v || $0.identifier(.alpha3) == v }) {
            return [code.identifier(.alpha2) ?? code.identifier]
        }
        let english = Locale(identifier: "en")
        let named = known.filter { code in
            [english, .current].contains { fold($0.localizedString(forLanguageCode: code.identifier) ?? "") == v }
        }
        return Set(named.map { $0.identifier(.alpha2) ?? $0.identifier })
    }

    /// Whether a tile's index has what's queried: the phrase (or a plain
    /// year in it), and every term.
    static func matches(_ index: Index, _ query: Query) -> Bool {
        let phrase = contains(index.text, query.phrase)
            || query.year.map { index.years.contains($0.0) && contains(index.text, $0.1) } == true
        return phrase && query.terms.allSatisfy { holds($0, index) }
    }

    private static func contains(_ text: String, _ phrase: String) -> Bool {
        phrase.isEmpty || text.contains(phrase)
    }

    private static func holds(_ term: Term, _ index: Index) -> Bool {
        switch term {
        case .has(let f): return has(f, index)
        // Read and lacking: a title whose file couldn't be read, or that
        // isn't described yet, lacks nothing it could say.
        case .missing(let f): return index.fields["read"] != nil && !has(f, index)
        case .unread: return index.fields["unread"] != nil
        case .year(let range): return index.years.contains { range.contains($0) }
        case .within(let field, let phrase): return (index.fields[field] ?? []).contains { $0.contains(phrase) }
        case .rating(let rating): return index.fields["rating"]?.contains(rating) == true
        case .track(let kind, let languages, let phrase):
            return (index.fields[kind] ?? []).contains { line in
                let parts = line.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
                return languages.isEmpty ? parts.count > 1 && parts[1].contains(phrase) : languages.contains(String(parts[0]))
            }
        }
    }

    private static func has(_ field: Field, _ index: Index) -> Bool {
        switch field {
        case .cover: index.hasCover
        case .details: [Field.cover, .description, .released, .directors].allSatisfy { has($0, index) }
        default: index.fields[field.rawValue] != nil
        }
    }

    /// Words split at spaces, but not within quotes.
    private static func tokens(_ s: String) -> [String] {
        var out: [String] = []
        var word = ""
        var quoted = false
        for c in s {
            if c == "\"" { quoted.toggle() }
            if c == " " && !quoted {
                if !word.isEmpty { out.append(word) }
                word = ""
            } else {
                word.append(c)
            }
        }
        if !word.isEmpty { out.append(word) }
        return out
    }

    private static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).trimmingCharacters(in: .whitespaces)
    }
}
