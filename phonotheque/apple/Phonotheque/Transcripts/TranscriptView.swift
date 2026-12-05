// A book's transcript as text (TextKit 1), the word being spoken at full
// color and the rest dimmed, marked at the display's rate, kept in view
// unless one has just scrolled; clicking a word plays from it. Its text may
// grow as it's transcribed; dragging or Shift-clicking selects, to copy.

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
    var showsConfidence = true
    /// Told where the text's column is in the view, as it's laid out: its
    /// text's left and right, and the width it's centered in (the view's
    /// less its scroller), so its edges are drawn where the text is.
    var onColumn: ((TranscriptColumnEdges) -> Void)?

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
        // TextKit 1: its temporary attributes mark a word without editing
        // the text, so its layout never moves; TextKit 2 redraws no
        // rendering attribute, and an edit to mark a word lays its paragraph
        // out again, shifting the text below as estimated heights settle.
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        layout.allowsNonContiguousLayout = true
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        layout.addTextContainer(container)
        let view = WordTextView(frame: .zero, textContainer: container)
        view.isEditable = false
        view.isSelectable = true
        view.drawsBackground = true
        view.textContainerInset = NSSize(width: 32, height: 24)
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.autoresizingMask = [.width]
        view.minSize = .zero
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        text.attach(storage)
        scroll.documentView = view
        let c = context.coordinator
        c.textView = view
        c.attach()
        view.onClick = { [weak c] i in c?.play(fromCharacter: i) }
        // The display link once it's on a screen, at that display's rate.
        view.onWindow = { [weak c] in c?.start() }
        NotificationCenter.default.addObserver(c, selector: #selector(Coordinator.userScrolled), name: NSScrollView.willStartLiveScrollNotification, object: scroll)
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
        context.coordinator.applyMargins()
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

        private var clip: NSClipView? { textView?.enclosingScrollView?.contentView }

        override var layout: Layout? {
            guard let textView, let manager = textView.layoutManager, let container = textView.textContainer, let clip else { return nil }
            return Layout(manager: manager, container: container, origin: textView.textContainerOrigin, visible: clip.documentVisibleRect)
        }

        override func makeLink() -> CADisplayLink? {
            guard let textView, textView.window != nil else { return nil }
            return textView.displayLink(target: self, selector: #selector(step))
        }

        override func scroll(to y: CGFloat) {
            guard let clip else { return }
            clip.scroll(to: NSPoint(x: 0, y: y))
            clip.enclosingScrollView?.reflectScrolledClipView(clip)
        }

        /// Its full color as it's drawn, the text unedited.
        override func recolor(unmarking old: NSRange?, marking new: NSRange?) {
            guard let layout = textView?.layoutManager else { return }
            if let old { layout.removeTemporaryAttribute(.foregroundColor, forCharacterRange: old) }
            if let new { layout.addTemporaryAttribute(.foregroundColor, value: NSColor.textColor, forCharacterRange: new) }
        }

        @objc func resized() { applyMargins() }

        /// Centers the column in the view, its margins what its width
        /// leaves (TranscriptColumn.margin at least), the word being spoken
        /// kept where it was on the screen as the text is laid out again.
        func applyMargins() {
            guard let textView, let clip else { return }
            let side = TranscriptColumn.side(in: clip.bounds.width, column: columnWidth)
            reportColumn(side, clip.bounds.width, textView)
            guard abs(textView.textContainerInset.width - side) >= 1 else { return }
            let anchor = marked.flatMap { lineRect($0) }.map { $0.minY - clip.bounds.minY }
            textView.textContainerInset = NSSize(width: side, height: 24)
            // Its container's width set too, so the text reflows as the
            // column's dragged: tracking the view's width, AppKit sets it
            // only as the view's frame changes, not its inset.
            textView.textContainer?.size = NSSize(width: max(0, textView.bounds.width - 2 * side), height: CGFloat.greatestFiniteMagnitude)
            textView.needsDisplay = true
            glide = nil
            if let anchor, let m = marked, let line = lineRect(m) {
                scroll(to: max(0, line.minY - anchor))
            }
        }

        /// Tells where the text is: inside the inset by the container's
        /// line padding, in the width it's centered in.
        private func reportColumn(_ side: CGFloat, _ width: CGFloat, _ textView: NSTextView) {
            let padding = textView.textContainer?.lineFragmentPadding ?? 0
            let edges = TranscriptColumnEdges(left: side + padding, right: width - side - padding, width: width, padding: padding)
            guard edges != reported else { return }
            reported = edges
            // Not while SwiftUI updates the view.
            DispatchQueue.main.async { [weak self] in self?.onColumn?(edges) }
        }
    }
}

/// A text view telling which character a click lands on: a click plays,
/// and a drag or Shift-click selects. In the player's panel, a click acts
/// on its first and leaves focus where it was; selecting makes the panel
/// key, so ⌘C copies.
final class WordTextView: NSTextView {
    var onClick: ((Int) -> Void)?
    var onWindow: (() -> Void)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var needsPanelToBecomeKey: Bool { false }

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

    /// Selects as the text view does, its window made key and this its
    /// first responder, so the selection's copied.
    private func select(_ event: NSEvent) {
        window?.makeKey()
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

    override func resetCursorRects() {
        addCursorRect(visibleRect, cursor: .pointingHand)
    }
}
#endif
