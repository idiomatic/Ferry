import Foundation

/// A video's audio or subtitle track, as the core stores each a line
/// (`<language> TAB <name>`, either perhaps empty), said as the TV app's
/// info says its languages: "English (Surround 5.1)", the language in
/// the viewer's own words. Only the Mac shows them; tested apart
/// (CinemathequeTests).
nonisolated struct Track: Equatable {
    let language: String
    let name: String

    /// "English (Surround 5.1)", "English", "Surround 5.1", or "Unknown".
    func said(in locale: Locale = .current) -> String {
        let spoken = language.isEmpty ? nil : locale.localizedString(forIdentifier: language) ?? language
        switch (spoken, name.isEmpty) {
        case let (spoken?, false): return "\(spoken) (\(name))"
        case let (spoken?, true): return spoken
        case (nil, false): return name
        case (nil, true): return "Unknown"
        }
    }

    /// The tracks a field's lines give.
    static func of(_ field: String?) -> [Track] {
        (field ?? "").split(separator: "\n", omittingEmptySubsequences: true).map { line in
            let parts = line.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
            return Track(language: String(parts[0]), name: parts.count > 1 ? String(parts[1]) : "")
        }
    }

    /// A title's or item's tracks as labeled rows, as its credits are
    /// (`Credit`): Audio, then Subtitles, those it has.
    static func rows(_ fields: [String: String], in locale: Locale = .current) -> [Credit] {
        [("audio", "Audio"), ("subtitles", "Subtitles")].compactMap { field, label in
            let said = of(fields[field]).map { $0.said(in: locale) }
            return said.isEmpty ? nil : Credit(field: field, names: said, label: label)
        }
    }
}
