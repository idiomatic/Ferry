// A transcript's text as it's shown: blocks of words on the book's
// timeline, in order, added as they're transcribed (or all at once from a
// file). What joins a block to the one before it is its lead: nothing for
// the first, a space where it carries on, a paragraph's break where speech
// pauses or a chapter begins, `⋯` where blocks between are still to come;
// worked out again for the block after as one arrives.

import Foundation
import SwiftUI

struct TimedWord: Sendable {
    let ms: Int64
    let text: String
    /// How sure the speech model was of it, 0 to 1; nil where unknown (a
    /// transcript made before it was kept).
    var confidence: Double? = nil
}

@MainActor
final class TranscriptText {
    /// Words not being spoken: at 0.6 of the text's color, 5.7:1 or more
    /// against the background in light and dark mode (half, 4:1 in light,
    /// is under body text's 4.5), the word spoken at full; following the
    /// mode as it changes, as the word spoken does.
    static let dimmed = PlatformColor.text.translucent(0.6)
    /// Behind words the speech model was unsure of, as much as it was.
    static let doubtful = PlatformColor.systemYellow
    /// A pause this long begins a paragraph.
    static let pauseMs: Int64 = 2000

    /// The whole text, mirrored into the view's storage once attached.
    let text = NSMutableAttributedString()
    /// Called before the text changes, so a marked word can be unmarked
    /// where it is.
    var willChange: (() -> Void)?
    /// Wraps a change laid out again, so the view keeps its place (its
    /// first line shown where it was).
    var keepingPlace: ((() -> Void) -> Void)?
    private var blocks: [Block] = []
    private weak var storage: NSTextStorage?
    private let chapters: [Chapter]
    private var style = Style()
    /// Whether words the speech model was less sure of are highlighted,
    /// as the person chose (View › Highlight Uncertain Words; the iPhone's
    /// Settings); the text built again as it changes, its place kept.
    var showsConfidence = TranscriptText.showsConfidenceByDefault {
        didSet { if showsConfidence != oldValue { restyle() } }
    }
    /// Where that choice is kept, on this device.
    static let showsConfidenceKey = "showsConfidence"
    /// Uncertain words aren't highlighted until a person turns it on.
    static let showsConfidenceByDefault = false

    init(chapters: [Chapter]) { self.chapters = chapters }

    var wordCount: Int { blocks.reduce(0) { $0 + $1.starts.count } }

    func attach(_ storage: NSTextStorage) {
        self.storage = storage
        storage.setAttributedString(text)
    }

    /// Adds the words between `startMs` and `endMs` as a block, in order.
    func add(startMs: Int64, endMs: Int64, words: [TimedWord]) {
        guard !words.isEmpty else { return }
        let at = blocks.firstIndex { $0.startMs >= startMs } ?? blocks.count
        let built = build(words, startMs: startMs)
        let location = at < blocks.count ? blocks[at].location : text.length
        willChange?()
        replace(NSRange(location: location, length: 0), with: built.body)
        blocks.insert(Block(startMs: startMs, endMs: endMs, words: words, starts: built.starts, ranges: built.ranges, location: location, lead: 0, body: built.body.length, heading: built.heading), at: at)
        shift(from: at + 1, by: built.body.length)
        relead(at)
        if at + 1 < blocks.count { relead(at + 1) }
    }

    /// Set again at the user's text size, as it changed: every block built
    /// again, replacing the view's text whole, its place kept.
    func restyle() {
        style = Style()
        let old = blocks
        willChange?()
        let attached = storage
        storage = nil
        blocks = []
        text.setAttributedString(NSAttributedString())
        for b in old { add(startMs: b.startMs, endMs: b.endMs, words: b.words) }
        storage = attached
        guard let attached else { return }
        let change = { attached.setAttributedString(self.text) }
        if let keepingPlace { keepingPlace(change) } else { change() }
    }

    /// The word being spoken at `ms`: its place in the text and its start.
    func word(at ms: Int64) -> (range: NSRange, start: Int64)? {
        guard let b = lastIndex(blocks.map(\.startMs), atMost: ms) else { return nil }
        let block = blocks[b]
        guard ms <= block.endMs, let w = lastIndex(block.starts, atMost: ms) else { return nil }
        let r = block.ranges[w]
        return (NSRange(location: block.location + block.lead + r.location, length: r.length), block.starts[w])
    }

    /// The start of the word at a character of the text.
    func start(atCharacter i: Int) -> Int64? {
        guard let b = lastIndex(blocks.map(\.location), atMost: i) else { return nil }
        let block = blocks[b]
        let body = block.location + block.lead
        guard let w = lastIndex(block.ranges.map { body + $0.location }, atMost: i) else { return nil }
        return block.starts[w]
    }

    // MARK: Blocks

    private struct Block {
        let startMs: Int64
        let endMs: Int64
        /// Its words, so it can be built again (at another text size).
        let words: [TimedWord]
        /// Each word's start and place, relative to the body, for following
        /// the voice.
        let starts: [Int64]
        let ranges: [NSRange]
        /// Where its lead begins, the lead's length, and the body's.
        var location: Int
        var lead: Int
        let body: Int
        /// Whether it opens with a chapter's heading.
        let heading: Bool
    }

    /// Sets block `i`'s lead as what's before it now calls for.
    private func relead(_ i: Int) {
        let lead = leadFor(i)
        let old = NSRange(location: blocks[i].location, length: blocks[i].lead)
        guard text.attributedSubstring(from: old).string != lead.string else { return }
        replace(old, with: lead)
        blocks[i].lead = lead.length
        shift(from: i + 1, by: lead.length - old.length)
    }

    /// Nothing for the first block; `⋯` where blocks between are still to
    /// come; a line's end before a heading; a paragraph's break where
    /// speech paused; else a space.
    private func leadFor(_ i: Int) -> NSAttributedString {
        guard i > 0 else { return NSAttributedString() }
        let prev = blocks[i - 1], b = blocks[i]
        let lead: String
        if prev.endMs < b.startMs {
            lead = "\n⋯\n"
        } else if b.heading {
            lead = "\n"
        } else if let last = prev.starts.last, let first = b.starts.first, first - last >= Self.pauseMs {
            lead = "\n"
        } else {
            lead = " "
        }
        return NSAttributedString(string: lead, attributes: style.bodyAttributes)
    }

    private func shift(from i: Int, by delta: Int) {
        guard delta != 0, i < blocks.count else { return }
        for j in i..<blocks.count { blocks[j].location += delta }
    }

    private func replace(_ range: NSRange, with s: NSAttributedString) {
        text.replaceCharacters(in: range, with: s)
        storage?.replaceCharacters(in: range, with: s)
    }

    private func lastIndex(_ sorted: [some BinaryInteger], atMost v: some BinaryInteger) -> Int? {
        var lo = 0, hi = sorted.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if Int64(sorted[mid]) <= Int64(v) { lo = mid + 1 } else { hi = mid }
        }
        return lo == 0 ? nil : lo - 1
    }

    private struct Built {
        let body: NSAttributedString
        let starts: [Int64]
        let ranges: [NSRange]
        let heading: Bool
    }

    /// A block's body: a paragraph where speech pauses, a heading where a
    /// chapter begins (and whether it opens with one).
    private func build(_ words: [TimedWord], startMs: Int64) -> Built {
        let out = NSMutableAttributedString()
        var starts: [Int64] = []
        var ranges: [NSRange] = []
        var opensWithHeading = false
        var next = chapters.firstIndex { $0.startMs >= startMs } ?? chapters.count
        func append(_ s: String, _ a: [NSAttributedString.Key: Any]) {
            out.append(NSAttributedString(string: s, attributes: a))
        }
        for (i, w) in words.enumerated() {
            if next < chapters.count, w.ms >= chapters[next].startMs {
                while next + 1 < chapters.count, w.ms >= chapters[next + 1].startMs { next += 1 }
                if out.length > 0 { append("\n", style.bodyAttributes) } else { opensWithHeading = true }
                append(chapters[next].title + "\n", style.headingAttributes)
                next += 1
            } else if i > 0 {
                append(w.ms - words[i - 1].ms >= Self.pauseMs ? "\n" : " ", style.bodyAttributes)
            }
            ranges.append(NSRange(location: out.length, length: w.text.utf16.count))
            starts.append(w.ms)
            append(w.text, showsConfidence ? style.word(w.confidence) : style.bodyAttributes)
        }
        return Built(body: out, starts: starts, ranges: ranges, heading: opensWithHeading)
    }

    // MARK: Style

    /// How the text is set: the platform's text styles at the user's size
    /// (the Mac's Title 2 and Title 1, as its Body is too small to read at
    /// length; the iPhone's Body and Title 3), its spacing scaled with them.
    @MainActor private struct Style {
        /// A word's attributes: the body's, and behind a word the speech
        /// model was less sure of, a highlight, stronger as it's less sure
        /// (none at 93% or more, 45% of the highlight's color at none),
        /// the Mac's tooltip saying how sure, so the color isn't alone.
        func word(_ confidence: Double?) -> [NSAttributedString.Key: Any] {
            guard let c = confidence else { return bodyAttributes }
            let strength = 0.45 * (1 - min(max(c, 0), 1))
            guard strength >= 0.03 else { return bodyAttributes }
            var a = bodyAttributes
            a[.backgroundColor] = TranscriptText.doubtful.translucent(strength)
            #if os(macOS)
            a[.toolTip] = "Heard with \(Int((c * 100).rounded()))% confidence"
            #endif
            return a
        }

        let bodyAttributes: [NSAttributedString.Key: Any]
        let headingAttributes: [NSAttributedString.Key: Any]

        init() {
            #if os(macOS)
            let body = NSFont.preferredFont(forTextStyle: .title2)
            let h = NSFont.preferredFont(forTextStyle: .title1)
            let heading = NSFont(descriptor: h.fontDescriptor.withSymbolicTraits(.bold), size: h.pointSize) ?? h
            #else
            let body = UIFont.preferredFont(forTextStyle: .body)
            let h = UIFont.preferredFont(forTextStyle: .title3)
            let heading = h.fontDescriptor.withSymbolicTraits(.traitBold).map { UIFont(descriptor: $0, size: 0) } ?? h
            #endif
            let scale = body.pointSize / 17
            let p = NSMutableParagraphStyle()
            p.lineSpacing = 4 * scale
            p.paragraphSpacing = 12 * scale
            // `⋯` as unspoken words are, told apart by what it is.
            bodyAttributes = [.font: body, .foregroundColor: TranscriptText.dimmed, .paragraphStyle: p]
            let hp = NSMutableParagraphStyle()
            hp.paragraphSpacingBefore = 18 * scale
            hp.paragraphSpacing = 8 * scale
            headingAttributes = [.font: heading, .foregroundColor: TranscriptText.dimmed, .paragraphStyle: hp]
        }
    }
}
