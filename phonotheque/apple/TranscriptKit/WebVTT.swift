// WebVTT as transcripts are written, and read back: a cue a sentence, each word after its
// inline timestamp, in a class span of its confidence where it's known
// (`<c.c40>word</c>`: 40% sure), which other readers show as plain text.

import Foundation

public enum WebVTT {
    /// `words`, each a start in ms, its text, and its confidence (0 to 1)
    /// if known, as WebVTT: a cue ending at each word that ends a sentence,
    /// and at a pause of two seconds.
    public static func make(_ words: [(ms: Int64, text: String, confidence: Double?)]) -> String {
        var out = "WEBVTT\n\n"
        var cue: [(ms: Int64, text: String, confidence: Double?)] = []
        func flush(until end: Int64) {
            guard let first = cue.first else { return }
            out += "\(stamp(first.ms)) --> \(stamp(max(end, first.ms + 1)))\n"
            out += cue.map { w in
                w.confidence.map { "<\(stamp(w.ms))><c.\(confidenceClass($0))>\(w.text)</c>" } ?? "<\(stamp(w.ms))>\(w.text)"
            }.joined(separator: " ")
            out += "\n\n"
            cue.removeAll()
        }
        for (i, w) in words.enumerated() {
            if let last = cue.last, w.ms - last.ms >= 2000 { flush(until: last.ms + 500) }
            cue.append(w)
            let next = i + 1 < words.count ? words[i + 1].ms : w.ms + 500
            if w.text.last.map({ ".?!".contains($0) }) == true { flush(until: next) }
        }
        flush(until: (words.last?.ms ?? 0) + 500)
        return out
    }

    /// A confidence's class: `c` and its percent (`c40`).
    public static func confidenceClass(_ confidence: Double) -> String {
        "c\(Int((min(max(confidence, 0), 1) * 100).rounded()))"
    }

    /// A class's confidence, 0 to 1, if it's one (`c40`).
    public static func confidence(ofClass name: Substring) -> Double? {
        guard name.first == "c", let n = Int(name.dropFirst()), (0...100).contains(n) else { return nil }
        return Double(n) / 100
    }

    /// A transcript's words, in order, each with its start in ms and its
    /// confidence if known: `<00:00:00.480>Audible <00:00:01.080><c.c40>Studios</c> …`,
    /// a timestamp, then a word, in a class span of its confidence or not;
    /// other tags, and words after no timestamp, passed over.
    public static func words(_ vtt: String) -> [(ms: Int64, text: String, confidence: Double?)] {
        var out: [(ms: Int64, text: String, confidence: Double?)] = []
        for line in vtt.split(separator: "\n", omittingEmptySubsequences: true) where line.hasPrefix("<") {
            var at: Int64?
            var confidence: Double?
            for piece in line.split(separator: "<") {
                guard let close = piece.firstIndex(of: ">") else { continue }
                let tag = piece[..<close]
                if let ms = ms(tag) {
                    at = ms
                    confidence = nil
                } else if tag.hasPrefix("c.") {
                    confidence = tag.dropFirst(2).split(separator: ".").lazy.compactMap(Self.confidence(ofClass:)).first
                }
                let word = piece[piece.index(after: close)...].trimmingCharacters(in: .whitespaces)
                if let ms = at, !word.isEmpty {
                    out.append((ms: ms, text: word, confidence: confidence))
                    at = nil
                }
            }
        }
        return out
    }

    /// `hh:mm:ss.mmm` in ms, its ms three digits, as WebVTT writes them
    /// (`.48` isn't 48 ms); nil for a part out of its range (hours past
    /// 1,000,000, minutes or seconds past 59, or any below 0), so a
    /// transcript's time can't pass an `Int64`'s.
    static func ms(_ s: Substring) -> Int64? {
        let parts = s.split(separator: ":")
        guard parts.count == 3, let h = Int64(parts[0]), let m = Int64(parts[1]) else { return nil }
        let sec = parts[2].split(separator: ".")
        guard sec.count == 2, sec[1].count == 3, let s0 = Int64(sec[0]), let frac = Int64(sec[1]) else { return nil }
        guard (0...1_000_000).contains(h), (0..<60).contains(m), (0..<60).contains(s0), (0..<1000).contains(frac) else { return nil }
        return ((h * 60 + m) * 60 + s0) * 1000 + frac
    }

    public static func stamp(_ ms: Int64) -> String {
        String(format: "%02d:%02d:%02d.%03d", ms / 3_600_000, ms / 60000 % 60, ms / 1000 % 60, ms % 1000)
    }
}
