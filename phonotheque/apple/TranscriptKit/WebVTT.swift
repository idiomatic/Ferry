// WebVTT as transcripts are written: a cue a sentence, each word after its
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

    public static func stamp(_ ms: Int64) -> String {
        String(format: "%02d:%02d:%02d.%03d", ms / 3_600_000, ms / 60000 % 60, ms / 1000 % 60, ms % 1000)
    }
}
