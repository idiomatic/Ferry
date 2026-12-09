// A book's transcript as text (TextKit 2), the word being spoken at full
// color and the rest dimmed, marked at the display's rate, kept in view
// unless one has just scrolled; clicking a word plays from it. Its text may
// grow as it's transcribed; dragging or Shift-clicking selects, to copy.
// TextKit 2 lays out only what's in view, so the text reflows at once as
// the window's resized, the line being spoken held where it was. Public
// API alone: no subview of AppKit's own is looked into.

#if os(macOS)
import AppKit
import FerryKit
import SwiftUI

struct TranscriptView: NSViewRepresentable {
    let text: TranscriptText
    let player: Player
    /// The text's column's width, centered, its margins what's left (the
    /// text 16 points from the view's edges at least: TranscriptColumn's
    /// `margin`).
    var columnWidth: CGFloat = 640
    /// Whether uncertain words are highlighted.
    var showsConfidence = TranscriptText.showsConfidenceByDefault
    /// Told where the text's column is in the view, as it's laid out: its
    /// text's left and right, and the width it's centered in (the view's
    /// less its scroller), so its edges are drawn where the text is.
    var onColumn: ((TranscriptColumnEdges) -> Void)?
    /// Whether the column's edge is being dragged, the cursor across
    /// wherever it goes till it's let go, as a resize's is.
    var resizingColumn = false

    func makeCoordinator() -> Coordinator { Coordinator(text: text, player: player) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = true
        // Room for the status bar over its foot, so the last line scrolls
        // clear of it; the scroller still the view's height, through the
        // column the bar leaves it.
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: StatusBar.height, right: 0)
        scroll.scrollerInsets = NSEdgeInsets(top: 0, left: 0, bottom: -StatusBar.height, right: 0)
        // TextKit 2, laying out only what's in view, so the text reflows at
        // once as the column's width changes (TextKit 1 laid out from the
        // top to the line in view, 200 ms deep in a long book). The word
        // spoken is drawn over the text by a view of its own
        // (SpokenWordView), the text never edited nor drawn again to mark
        // it, as TextKit 2 redraws no rendering attribute (spike 4). The
        // container's width is set by applyMargins alone, not tracking the
        // view's, so the text reflows only once the line to hold still has
        // been found.
        let content = NSTextContentStorage()
        let layout = NSTextLayoutManager()
        content.addTextLayoutManager(layout)
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = false
        layout.textContainer = container
        let view = WordTextView(frame: .zero, textContainer: container)
        view.isEditable = false
        view.isSelectable = true
        view.drawsBackground = true
        view.textContainerInset = NSSize(width: 32, height: 24)
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        // As wide as the widest screen, never narrower (WordTextView's
        // `leastWidth`): as the window's live-resized, AppKit's text view in
        // TextKit 2 sizes the views it draws its text in only as the resize
        // ends, so they'd clip the reflowed text at the width it began with.
        // The column's centered in the clip view's width instead, which
        // never scrolls sideways (FixedClipView).
        view.leastWidth = TranscriptView.textViewWidth
        view.autoresizingMask = [.width]
        view.minSize = .zero
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        if let storage = content.textStorage { text.attach(storage) }
        scroll.contentView = FixedClipView()
        scroll.documentView = view
        let c = context.coordinator
        c.textView = view
        c.attach()
        let spoken = SpokenWordView()
        view.addSubview(spoken)
        c.spoken = spoken
        view.onClick = { [weak c] i in c?.play(fromCharacter: i) }
        view.onLiveResizeStart = { [weak c] in c?.fitHeight() }
        view.onLiveResizeEnd = { [weak c] end in
            if let c { c.endingLiveResize(end) } else { end() }
        }
        // The display link once it's on a screen, at that display's rate.
        view.onWindow = { [weak c] in c?.start() }
        NotificationCenter.default.addObserver(c, selector: #selector(Coordinator.userScrolled), name: NSScrollView.willStartLiveScrollNotification, object: scroll)
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(c, selector: #selector(Coordinator.clipMoved), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        // Its margins set again as the view's width changes.
        scroll.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(c, selector: #selector(Coordinator.resized), name: NSView.frameDidChangeNotification, object: scroll)
        c.columnWidth = columnWidth
        return scroll
    }

    func updateNSView(_ view: NSScrollView, context: Context) {
        text.showsConfidence = showsConfidence
        context.coordinator.columnWidth = columnWidth
        context.coordinator.onColumn = onColumn
        (view.documentView as? WordTextView)?.resizingColumn = resizingColumn
        context.coordinator.applyMargins()
    }

    /// The text view's width: the widest screen's, so no window's wider.
    static var textViewWidth: CGFloat {
        NSScreen.screens.map(\.frame.width).max() ?? 4096
    }

    static func dismantleNSView(_ view: NSScrollView, coordinator: Coordinator) {
        coordinator.stop()
    }

    final class Coordinator: TranscriptFollower {
        weak var textView: WordTextView?
        /// The column's width, as the person set it.
        var columnWidth: CGFloat = 640
        var onColumn: ((TranscriptColumnEdges) -> Void)?
        private var reported: TranscriptColumnEdges?
        /// The word drawn at full color, and the view drawing it.
        private var shown: NSRange?
        weak var spoken: SpokenWordView?
        /// The line held still as the text reflows: a character on it, and
        /// how far below the view's top it is; held until the text's
        /// scrolled otherwise, so it can't drift as each step of a resize
        /// rounds.
        private var held: (character: Int, y: CGFloat)?
        /// Whether the text's being scrolled here, so a held line's kept.
        private var moving = false
        /// The width the text was last laid out in.
        private var laidWidth: CGFloat = 0

        private var clip: NSClipView? { textView?.enclosingScrollView?.contentView }
        private var layoutManager: NSTextLayoutManager? { textView?.textLayoutManager }
        private var content: NSTextContentManager? { layoutManager?.textContentManager }

        override var viewport: Viewport? {
            guard let clip, textView != nil else { return nil }
            return Viewport(visible: clip.documentVisibleRect)
        }

        /// The text's location at character `i`.
        private func location(_ i: Int) -> NSTextLocation? {
            guard let content else { return nil }
            return content.location(content.documentRange.location, offsetBy: i)
        }

        private func textRange(_ r: NSRange) -> NSTextRange? {
            guard let start = location(r.location), let end = content?.location(start, offsetBy: r.length) else { return nil }
            return NSTextRange(location: start, end: end)
        }

        override func lineRect(_ range: NSRange) -> CGRect? {
            guard let textView, let layoutManager, let content, range.location < text.text.length, let at = location(range.location) else { return nil }
            layoutManager.ensureLayout(for: NSTextRange(location: at))
            guard let fragment = layoutManager.textLayoutFragment(for: at), let start = fragment.textElement?.elementRange?.location else { return nil }
            let within = content.offset(from: start, to: at)
            let lines = fragment.textLineFragments
            guard let line = lines.first(where: { NSLocationInRange(within, $0.characterRange) }) ?? lines.last else { return nil }
            let frame = fragment.layoutFragmentFrame, origin = textView.textContainerOrigin
            return line.typographicBounds.offsetBy(dx: frame.minX + origin.x, dy: frame.minY + origin.y)
        }

        override func firstShownCharacter() -> Int? {
            guard let textView, let layoutManager, let content, let clip else { return nil }
            let top = max(0, clip.bounds.minY - textView.textContainerOrigin.y)
            guard let fragment = layoutManager.textLayoutFragment(for: CGPoint(x: 0, y: top)), let start = fragment.textElement?.elementRange?.location else { return nil }
            let y = top - fragment.layoutFragmentFrame.minY
            let line = fragment.textLineFragments.first { $0.typographicBounds.maxY > y } ?? fragment.textLineFragments.last
            return content.offset(from: content.documentRange.location, to: start) + (line?.characterRange.location ?? 0)
        }

        override func makeLink() -> CADisplayLink? {
            guard let textView, textView.window != nil else { return nil }
            return textView.displayLink(target: self, selector: #selector(step))
        }

        /// Following's scrolling, which lets go of a line held still.
        override func scroll(to y: CGFloat) {
            held = nil
            move(to: y)
        }

        private func move(to y: CGFloat) {
            guard let clip else { return }
            let was = moving
            moving = true
            defer { moving = was }
            clip.scroll(to: NSPoint(x: 0, y: y))
            clip.enclosingScrollView?.reflectScrolledClipView(clip)
        }

        /// Scrolled other than here: by the person (a mouse's wheel, which
        /// starts no live scroll, or its scroller's track), so the line held
        /// is let go of and following's held off; else by AppKit's own text
        /// view, laying out, as the window's live-resized.
        @objc func clipMoved() {
            guard !moving else { return }
            if textView?.window?.inLiveResize == false {
                held = nil
                userScrolled()
            }
            showSpoken()
        }

        override func show(character i: Int, at y: CGFloat) {
            held = nil
            place(i, at: y)
        }

        /// The line holding character `i` placed `y` below the view's top,
        /// then placed again as what's in view is laid out around it, until
        /// it holds still: TextKit 2 knows where a line is only once the
        /// lines above it in view are laid out, those it hasn't being
        /// estimated. Whether it laid out what's in view (as it scrolled).
        @discardableResult
        private func place(_ i: Int, at y: CGFloat) -> Bool {
            guard let clip, let layoutManager else { return false }
            // Laying out what's in view may scroll too.
            let was = moving
            moving = true
            defer {
                moving = was
                showSpoken()
            }
            var laidOut = false
            for _ in 0..<4 {
                guard let line = lineRect(NSRange(location: i, length: 0)) else { break }
                let to = max(0, line.minY - y)
                guard abs(to - clip.bounds.minY) >= 0.5 else { break }
                move(to: to)
                layoutManager.textViewportLayoutController.layoutViewport()
                laidOut = true
            }
            return laidOut
        }

        /// The word being spoken drawn at full color over its dimmed self,
        /// by a view of its own, so the text's views never draw again as it
        /// moves on, and the text's never edited, so its layout never moves.
        override func recolor(unmarking old: NSRange?, marking new: NSRange?) {
            shown = new
            showSpoken()
        }

        /// The spoken word's view put over it, where it's laid out now:
        /// as it changes, and as the text's laid out again or scrolled.
        func showSpoken() {
            guard let textView, let spoken else { return }
            guard let m = shown, NSMaxRange(m) <= text.text.length, let layoutManager, let r = textRange(m) else {
                spoken.isHidden = true
                return
            }
            var segment: (frame: CGRect, baseline: CGFloat)?
            layoutManager.enumerateTextSegments(in: r, type: .standard, options: .rangeNotRequired) { _, frame, baseline, _ in
                segment = (frame, baseline)
                return false
            }
            guard let segment else {
                spoken.isHidden = true
                return
            }
            let o = textView.textContainerOrigin
            spoken.show(text.text.attributedSubstring(from: m), in: segment.frame.offsetBy(dx: o.x, dy: o.y), baseline: segment.baseline)
        }

        @objc func resized() { applyMargins() }

        /// A live resize ended: the text view, sized again, scrolls back to
        /// where it reckons its first line was (by estimated heights, so
        /// thousands of points off, deep in a long book); the held line
        /// placed again after.
        func endingLiveResize(_ end: () -> Void) {
            let anchor = held
            moving = true
            end()
            moving = false
            applyMargins()
            guard let anchor else { return }
            place(anchor.character, at: anchor.y)
            held = anchor
        }

        /// Centers the column in the view, its margins what its width
        /// leaves (TranscriptColumn.margin at least), the line being spoken
        /// (else the first in view) kept where it was on the screen as the
        /// text is laid out again.
        func applyMargins() {
            guard let textView, let clip else { return }
            let side = TranscriptColumn.side(in: clip.bounds.width, column: columnWidth)
            reportColumn(side, clip.bounds.width, textView)
            textView.leastWidth = max(textView.leastWidth, clip.bounds.width)
            let width = max(0, clip.bounds.width - 2 * side)
            guard abs(textView.textContainerInset.width - side) >= 1 || abs(width - laidWidth) >= 0.5 else { return }
            laidWidth = width
            let anchor = held ?? lineToHold()
            textView.textContainerInset = NSSize(width: side, height: 24)
            // Where the text begins, at once: AppKit's text view works it out
            // again only as it's sized, which waits for a live resize's end.
            textView.invalidateTextContainerOrigin()
            // The text reflows only now, its container's width set here
            // alone, so the line held was found as it was shown.
            textView.textContainer?.size = NSSize(width: width, height: CGFloat.greatestFiniteMagnitude)
            glide = nil
            var laidOut = false
            if let anchor {
                laidOut = place(anchor.character, at: anchor.y)
                held = anchor
            }
            // What's in view laid out again, at its new place, where placing
            // the line didn't (it was there already, the column's width
            // unchanged as its margins moved).
            if !laidOut {
                moving = true
                layoutManager?.textViewportLayoutController.layoutViewport()
                moving = false
            }
            if textView.window?.inLiveResize != true { fitHeight() }
            showSpoken()
        }

        /// The text view at least as tall as what's laid out: as its
        /// container's width changes, AppKit shrinks it to what's in view
        /// and doesn't size it again, leaving the text unseen; it grows on
        /// its own as more's laid out. Also as a live resize begins, as the
        /// views it draws its text in take its height for the resize.
        func fitHeight() {
            guard let textView, let clip, let layoutManager else { return }
            let used = layoutManager.usageBoundsForTextContainer.maxY + 2 * textView.textContainerInset.height
            let height = max(textView.frame.height, clip.bounds.height, used)
            if height > textView.frame.height { textView.setFrameSize(NSSize(width: textView.frame.width, height: height)) }
        }

        /// The line to hold still: the word being spoken's, if it's in
        /// view, else the first in view.
        private func lineToHold() -> (character: Int, y: CGFloat)? {
            guard let clip else { return nil }
            let visible = clip.documentVisibleRect
            if let m = marked, let line = lineRect(m), visible.intersects(line) {
                return (m.location, line.minY - visible.minY)
            }
            guard let first = firstShownCharacter(), let line = lineRect(NSRange(location: first, length: 0)) else { return nil }
            return (first, line.minY - visible.minY)
        }

        /// Tells where the text is: inside the inset by the container's
        /// line padding, in the width it's centered in.
        private func reportColumn(_ side: CGFloat, _ width: CGFloat, _ textView: NSTextView) {
            let padding = textView.textContainer?.lineFragmentPadding ?? 0
            let edges = TranscriptColumnEdges(left: side + padding, right: width - side - padding, width: width, padding: padding)
            guard edges != reported else { return }
            reported = edges
            (textView as? WordTextView)?.grips = TranscriptColumn.grips(edges)
            // Not while SwiftUI updates the view.
            DispatchQueue.main.async { [weak self] in self?.onColumn?(edges) }
        }
    }
}

/// A text view telling which character a click lands on: a click plays,
/// and a drag or Shift-click selects, so ⌘C copies. A click acts on its
/// first, as the player's controls do, while it brings the window forward.
final class WordTextView: NSTextView {
    var onClick: ((Int) -> Void)?
    var onWindow: (() -> Void)?
    /// The least it's ever as wide as, whatever its scroll view asks.
    var leastWidth: CGFloat = 0
    /// Told as a live resize begins, before AppKit's text view sizes the
    /// views it draws its text in, for the resize.
    var onLiveResizeStart: (() -> Void)?

    /// Never narrower than `leastWidth`; never shorter while a live resize
    /// lasts, as AppKit's text view in TextKit 2 shrinks itself to what's
    /// in view as its text's laid out again each step, leaving the views it
    /// draws its text in outside it, undrawn.
    override func setFrameSize(_ newSize: NSSize) {
        var size = NSSize(width: max(newSize.width, leastWidth), height: newSize.height)
        if inLiveResize { size.height = max(size.height, frame.height) }
        super.setFrameSize(size)
    }

    /// Wraps the end of a live resize: AppKit's, then what follows it.
    var onLiveResizeEnd: ((() -> Void) -> Void)?

    override func viewWillStartLiveResize() {
        onLiveResizeStart?()
        super.viewWillStartLiveResize()
    }

    override func viewDidEndLiveResize() {
        guard let onLiveResizeEnd else { return super.viewDidEndLiveResize() }
        onLiveResizeEnd { super.viewDidEndLiveResize() }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        onWindow?()
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if !event.modifierFlags.intersection([.shift, .control]).isEmpty {
            select(event)
            return
        }
        // A drag selects, as the text view tracks it; a click plays.
        if let next = window?.nextEvent(matching: [.leftMouseUp, .leftMouseDragged]), next.type == .leftMouseDragged {
            select(event)
            return
        }
        setSelectedRange(NSRange(location: 0, length: 0))
        onClick?(characterIndexForInsertion(at: point))
    }

    /// Selects as the text view does, this its window's first responder,
    /// so the selection's copied.
    private func select(_ event: NSEvent) {
        window?.makeFirstResponder(self)
        super.mouseDown(with: event)
    }

    /// Keys without modifiers go on to the window (Space to the player's
    /// Play), as the text isn't typed in; Escape lets go of a selection.
    override func keyDown(with event: NSEvent) {
        guard event.modifierFlags.intersection([.command, .option, .control]).isEmpty else { return super.keyDown(with: event) }
        if event.keyCode == 53 { setSelectedRange(NSRange(location: 0, length: 0)) }
        nextResponder?.keyDown(with: event)
    }

    /// Whether the column's edge is being dragged: the cursor across
    /// wherever it is, over the text too, till it's let go.
    var resizingColumn = false {
        didSet {
            guard resizingColumn != oldValue else { return }
            window?.invalidateCursorRects(for: self)
            if resizingColumn { NSCursor.resizeLeftRight.set() }
        }
    }

    /// Where the column's edges are grabbed, across (TranscriptColumn's).
    var grips: [ClosedRange<CGFloat>] = [] {
        didSet { if grips != oldValue { window?.invalidateCursorRects(for: self) } }
    }

    /// The cursor over the whole transcript, as the text view's own would
    /// otherwise be an I-beam over the edges it lies beneath: across over
    /// them, a pointing hand over the text, as a click plays.
    private func cursor(at point: NSPoint) -> NSCursor {
        resizingColumn || grips.contains { $0.contains(point.x) } ? .resizeLeftRight : .pointingHand
    }

    override func resetCursorRects() {
        let visible = visibleRect
        guard !resizingColumn else { return addCursorRect(visible, cursor: .resizeLeftRight) }
        var x = visible.minX
        for grip in grips.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            let start = max(grip.lowerBound, visible.minX), end = min(grip.upperBound, visible.maxX)
            guard end > start else { continue }
            if start > x { addCursorRect(NSRect(x: x, y: visible.minY, width: start - x, height: visible.height), cursor: .pointingHand) }
            addCursorRect(NSRect(x: start, y: visible.minY, width: end - start, height: visible.height), cursor: .resizeLeftRight)
            x = end
        }
        if visible.maxX > x { addCursorRect(NSRect(x: x, y: visible.minY, width: visible.maxX - x, height: visible.height), cursor: .pointingHand) }
    }

    // Not the text view's own, which sets an I-beam wherever it's selectable.
    override func cursorUpdate(with event: NSEvent) {
        cursor(at: convert(event.locationInWindow, from: nil)).set()
    }

    override func mouseMoved(with event: NSEvent) {
        cursor(at: convert(event.locationInWindow, from: nil)).set()
    }
}

/// The word being spoken, at full color, over its dimmed self: the word
/// alone, drawn on its line's baseline where TextKit 2 lays it out (its
/// glyphs as the line's, a word being one run), its highlight and other
/// attributes left to the text beneath; padded, so no glyph's clipped.
final class SpokenWordView: NSView {
    private var word: NSAttributedString?
    private var baseline: CGFloat = 0
    private static let pad: CGFloat = 4

    override var isFlipped: Bool { true }

    /// Clicks, the cursor, and tooltips go to the text beneath.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// `word` drawn in `frame` (its segment, in the text view), its
    /// baseline `baseline` below the frame's top.
    func show(_ word: NSAttributedString, in frame: CGRect, baseline: CGFloat) {
        let font = word.length > 0 ? word.attribute(.font, at: 0, effectiveRange: nil) : nil
        let plain = NSAttributedString(string: word.string, attributes: [.font: font ?? NSFont.preferredFont(forTextStyle: .title2), .foregroundColor: NSColor.textColor])
        let padded = frame.insetBy(dx: -Self.pad, dy: -Self.pad)
        isHidden = false
        guard plain != self.word || baseline != self.baseline || padded.size != self.frame.size else {
            if padded.origin != self.frame.origin { self.frame.origin = padded.origin }
            return
        }
        self.word = plain
        self.baseline = baseline
        self.frame = padded
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        // With no line-fragment origin, the point's the first line's
        // baseline.
        word?.draw(with: NSRect(x: Self.pad, y: Self.pad + baseline, width: bounds.width, height: 0), options: [], context: nil)
    }
}

/// A clip view that never scrolls sideways, as the transcript's text view
/// is wider than it (TranscriptView's `textViewWidth`).
final class FixedClipView: NSClipView {
    override func constrainBoundsRect(_ proposed: NSRect) -> NSRect {
        var r = super.constrainBoundsRect(proposed)
        r.origin.x = 0
        return r
    }
}
#endif
