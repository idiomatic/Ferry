// A transcript as plain text, to save or share: the book's name and
// authors at the top, then its words as sentences in paragraphs, each
// chapter's under its title, in full; no times.

import Foundation

public enum PlainText {
    /// A pause this long after a sentence's end begins a paragraph, as the
    /// transcript's view breaks one (TranscriptText.pauseMs).
    public static let pauseMs: Int64 = 2000

    /// `words`, in order on the book's timeline, as text: the name, "by"
    /// its authors (none where it names none), then paragraphs a blank line
    /// apart, a chapter's title before its first word (chapters by start,
    /// those holding no words passed over; none, no titles).
    public static func transcript(name: String, authors: String, chapters: [(title: String, startMs: Int64)], words: [(ms: Int64, text: String)]) -> String {
        var blocks = [authors.isEmpty ? name : "\(name)\nby \(authors)"]
        var paragraph = ""
        func endParagraph() {
            if !paragraph.isEmpty { blocks.append(paragraph) }
            paragraph = ""
        }
        var next = 0
        for (i, w) in words.enumerated() {
            if next < chapters.count, w.ms >= chapters[next].startMs {
                while next + 1 < chapters.count, w.ms >= chapters[next + 1].startMs { next += 1 }
                endParagraph()
                if !chapters[next].title.isEmpty { blocks.append(chapters[next].title) }
                next += 1
            } else if i > 0, w.ms - words[i - 1].ms >= pauseMs, endsSentence(words[i - 1].text) {
                endParagraph()
            }
            paragraph += paragraph.isEmpty ? w.text : " \(w.text)"
        }
        endParagraph()
        return blocks.joined(separator: "\n\n") + "\n"
    }

    /// Whether a word ends a sentence: its last letter but closing quotes
    /// and brackets a period, question mark, or exclamation mark.
    static func endsSentence(_ word: String) -> Bool {
        guard let last = word.last(where: { !"\"'”’)]".contains($0) }) else { return false }
        return ".?!…".contains(last)
    }
}
