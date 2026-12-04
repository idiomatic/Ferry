// The book's gauge's geometry: a segment a chapter, a 1-point gap before
// each but the first, the gaps' width taken from the line first; each
// segment at least 2 points, the rest shared by the chapters' lengths.

import CoreGraphics

struct GaugeLayout {
    /// The gap between chapters' segments, and the least a segment is.
    static let gap: CGFloat = 1
    static let leastSegment: CGFloat = 2

    /// Chapters' starts, in ms into the book, in order.
    let starts: [Int64]
    /// Each chapter's length, in ms.
    private let durations: [Int64]
    /// Where each chapter's segment begins, past its gap, and its width.
    let lefts: [CGFloat]
    let widths: [CGFloat]
    /// Whether gaps are drawn: not where the chapters' 2-point segments and
    /// their gaps don't fit (a book of 200 chapters on a narrow window one
    /// line, its chapters by their lengths alone).
    let gapped: Bool

    init(width: CGFloat, durationMs: Int64, starts: [Int64]) {
        let starts = starts.isEmpty ? [0] : starts
        let n = starts.count
        let durations = starts.indices.map { i in max(0, (i + 1 < n ? starts[i + 1] : max(durationMs, starts[i])) - starts[i]) }
        let total = CGFloat(max(1, durations.reduce(0, +)))
        let room = width - CGFloat(n - 1) * Self.gap
        self.starts = starts
        self.durations = durations
        var widths: [CGFloat]
        if n > 1, room >= CGFloat(n) * Self.leastSegment {
            // Chapters too short for 2 points at the share each has are held
            // to 2, and the rest share what's left, until none more is.
            var held = Array(repeating: false, count: n)
            var scale = room / total
            while true {
                let short = durations.indices.filter { !held[$0] && CGFloat(durations[$0]) * scale < Self.leastSegment }
                if short.isEmpty { break }
                for i in short { held[i] = true }
                let free = durations.indices.filter { !held[$0] }.map { CGFloat(durations[$0]) }.reduce(0, +)
                let left = room - CGFloat(held.filter { $0 }.count) * Self.leastSegment
                scale = free > 0 ? left / free : 0
            }
            widths = durations.indices.map { held[$0] ? Self.leastSegment : CGFloat(durations[$0]) * scale }
            gapped = true
        } else {
            widths = durations.map { CGFloat($0) * max(0, width) / total }
            gapped = false
        }
        var lefts: [CGFloat] = []
        var at: CGFloat = 0
        for (i, w) in widths.enumerated() {
            if i > 0, gapped { at += Self.gap }
            lefts.append(at)
            at += w
        }
        self.lefts = lefts
        self.widths = widths
    }

    /// The chapter `ms` is in.
    func chapter(ms: Int64) -> Int {
        var lo = 0, hi = starts.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if starts[mid] <= ms { lo = mid } else { hi = mid - 1 }
        }
        return lo
    }

    /// Where `ms` falls on the line: within its chapter's segment, by its
    /// share of the chapter.
    func x(_ ms: Int64) -> CGFloat {
        let i = chapter(ms: ms)
        let into = durations[i] > 0 ? CGFloat(min(max(0, ms - starts[i]), durations[i])) / CGFloat(durations[i]) : 0
        return lefts[i] + into * widths[i]
    }

    /// Where each gap begins.
    var gaps: [CGFloat] {
        gapped ? lefts.dropFirst().map { $0 - Self.gap } : []
    }

    /// The chapter under `x`: a gap's half nearer a chapter its.
    func chapter(at x: CGFloat) -> Int {
        lefts.indices.last { x >= lefts[$0] - (gapped && $0 > 0 ? Self.gap / 2 : 0) } ?? 0
    }
}
