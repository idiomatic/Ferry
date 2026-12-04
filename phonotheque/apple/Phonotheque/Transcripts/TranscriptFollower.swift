// What the Mac's and the iPhone's transcript views share (TranscriptView.swift,
// TranscriptView+iOS.swift): the word being spoken marked at the display's
// rate, followed by gliding, the place kept as the text changes, and a word
// played from; each view's coordinator saying how its text view lays out,
// scrolls, and colors a word.

#if os(macOS)
import AppKit
#else
import UIKit
#endif
import Observation

@MainActor
class TranscriptFollower: NSObject {
    let text: TranscriptText
    let player: Player
    private var link: CADisplayLink?
    /// The word at full color.
    private(set) var marked: NSRange?
    /// Following the speech is held off a while after one scrolls.
    private var heldUntil = Date.distantPast
    /// A glide under way: from and to a scroll position, from when; moved
    /// each frame by the display link, as AppKit's animator moves a clip
    /// view at once, not over time.
    var glide: (from: CGFloat, to: CGFloat, start: CFTimeInterval)?
    private static let glideSeconds: CFTimeInterval = 1
    private static let easing = CAMediaTimingFunction(name: .easeInEaseOut)

    /// A text view's layout as followed: its layout manager and container,
    /// where its container sits in it, the part of it in view, and the
    /// furthest it scrolls.
    struct Layout {
        let manager: NSLayoutManager
        let container: NSTextContainer
        let origin: CGPoint
        let visible: CGRect
        var maxOffset = CGFloat.greatestFiniteMagnitude
    }

    init(text: TranscriptText, player: Player) {
        self.text = text
        self.player = player
    }

    // MARK: What each view's coordinator says

    /// Its text view's layout; nil without one.
    var layout: Layout? { nil }

    /// A display link calling `step`; nil until there can be one.
    func makeLink() -> CADisplayLink? { nil }

    /// Scrolls its text view to `y`.
    func scroll(to y: CGFloat) {}

    /// Colors `old` as words not spoken and `new` as the word spoken.
    func recolor(unmarking old: NSRange?, marking new: NSRange?) {}

    // MARK: Following

    /// The text's changes told to it.
    func attach() {
        text.willChange = { [weak self] in self?.unmark() }
        text.keepingPlace = { [weak self] change in
            if let self { keepingPlace(change) } else { change() }
        }
    }

    func start() {
        guard link == nil, let link = makeLink() else { return }
        link.add(to: .main, forMode: .common)
        self.link = link
        watchPlayer()
    }

    func stop() {
        link?.invalidate()
        link = nil
        text.willChange = nil
        text.keepingPlace = nil
        NotificationCenter.default.removeObserver(self)
    }

    /// The display link woken as the player plays, pauses, or seeks: paused,
    /// it sleeps once the word's marked and any glide done, so an idle
    /// transcript draws nothing.
    private func watchPlayer() {
        withObservationTracking {
            _ = player.playing
            _ = player.positionMs
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.wake()
                self?.watchPlayer()
            }
        }
    }

    func wake() { link?.isPaused = false }

    /// One's own scrolling: a glide under way stopped where it is,
    /// following held off.
    @objc func userScrolled() {
        heldUntil = Date().addingTimeInterval(5)
        glide = nil
        wake()
    }

    func play(fromCharacter i: Int) {
        guard let ms = text.start(atCharacter: i) else { return }
        player.seek(to: ms)
        if !player.playing { player.toggle() }
        heldUntil = .distantPast
    }

    /// A change made, the first line shown kept where it was: its
    /// character, and how far above the view's top its line began.
    func keepingPlace(_ change: () -> Void) {
        guard let layout, text.text.length > 0 else { return change() }
        let top = layout.visible.minY
        let glyph = layout.manager.glyphIndex(for: CGPoint(x: 0, y: max(0, top - layout.origin.y)), in: layout.container)
        let char = layout.manager.characterIndexForGlyph(at: glyph)
        let before = lineRect(NSRange(location: char, length: 0))
        change()
        guard let before, let after = lineRect(NSRange(location: min(char, text.text.length - 1), length: 0)) else { return }
        glide = nil
        scroll(to: max(0, top + after.minY - before.minY))
    }

    /// Before the text changes: the marked word unmarked where it is.
    private func unmark() {
        if let m = marked, NSMaxRange(m) <= text.text.length { recolor(unmarking: m, marking: nil) }
        marked = nil
        // The changed text's word marked anew.
        wake()
    }

    @objc func step(_ link: CADisplayLink) {
        guard layout != nil else { return }
        advanceGlide(link.timestamp)
        let w = text.word(at: player.preciseMs())
        guard w?.range != marked else {
            if !player.playing, glide == nil { link.isPaused = true }
            return
        }
        recolor(unmarking: marked, marking: w?.range)
        marked = w?.range
        if let w, Date() >= heldUntil { follow(w.range, at: link.timestamp) }
    }

    private func advanceGlide(_ now: CFTimeInterval) {
        guard let g = glide else { return }
        let t = Float(min(1, (now - g.start) / Self.glideSeconds))
        scroll(to: g.from + (g.to - g.from) * CGFloat(Self.ease(t)))
        if t >= 1 { glide = nil }
    }

    /// The system's ease-in-ease-out at `t`: its cubic Bézier's y where its
    /// x is `t`, found by bisection.
    private static func ease(_ t: Float) -> Float {
        var p1: [Float] = [0, 0], p2: [Float] = [0, 0]
        easing.getControlPoint(at: 1, values: &p1)
        easing.getControlPoint(at: 2, values: &p2)
        func bezier(_ u: Float, _ a: Float, _ b: Float) -> Float {
            3 * (1 - u) * (1 - u) * u * a + 3 * (1 - u) * u * u * b + u * u * u
        }
        var lo: Float = 0, hi: Float = 1
        for _ in 0..<24 {
            let mid = (lo + hi) / 2
            if bezier(mid, p1[0], p2[0]) < t { lo = mid } else { hi = mid }
        }
        return bezier((lo + hi) / 2, p1[1], p2[1])
    }

    /// Keeps the marked word in view, moving at a sentence's end: a glide
    /// putting the line it ends on a third of the way down, so the next
    /// begins there; sooner if the word nears the view's foot; a jump if
    /// it's out of view (a seek).
    private func follow(_ range: NSRange, at now: CFTimeInterval) {
        guard let layout, let line = lineRect(range) else { return }
        let visible = layout.visible
        let target = min(layout.maxOffset, max(0, line.minY - visible.height / 3))
        if !visible.intersects(line), glide == nil {
            scroll(to: target)
            return
        }
        let word = (text.text.string as NSString).substring(with: range)
        let endsSentence = word.last.map { ".?!…".contains($0) } ?? false
        let nearFoot = line.maxY > visible.maxY - visible.height * 0.2
        guard endsSentence || nearFoot, glide == nil, abs(target - visible.minY) > line.height / 2 else { return }
        glide = (visible.minY, target, now)
    }

    /// The rect, in the text view, of the line holding `range`'s start,
    /// laid out first.
    func lineRect(_ range: NSRange) -> CGRect? {
        guard let layout, range.location < text.text.length else { return nil }
        let glyphs = layout.manager.glyphRange(forCharacterRange: NSRange(location: range.location, length: max(1, range.length)), actualCharacterRange: nil)
        layout.manager.ensureLayout(forGlyphRange: glyphs)
        let line = layout.manager.lineFragmentRect(forGlyphAt: glyphs.location, effectiveRange: nil)
        return line.offsetBy(dx: layout.origin.x, dy: layout.origin.y)
    }
}
