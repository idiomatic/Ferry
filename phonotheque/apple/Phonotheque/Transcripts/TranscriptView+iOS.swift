// A book's transcript on the iPhone, as the Mac's (TranscriptView.swift),
// but in TextKit 1, the word being spoken at full color and the rest dimmed,
// marked at the display's rate and glided to at a sentence's end; tapping a
// word plays from it; a long press selects, to copy. UIKit's layout manager
// has no temporary attributes, so the word's color is set in the text: in TextKit 1 that relays its
// glyphs in place, the same size, moving nothing.

#if os(iOS)
import SwiftUI
import UIKit

struct TranscriptView: UIViewRepresentable {
    let text: TranscriptText
    let player: Player
    /// Whether uncertain words are highlighted.
    var showsConfidence = TranscriptText.showsConfidenceByDefault

    func makeCoordinator() -> Coordinator { Coordinator(text: text, player: player) }

    func makeUIView(context: Context) -> UITextView {
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        layout.allowsNonContiguousLayout = true
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: CGSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        layout.addTextContainer(container)
        let view = UITextView(frame: .zero, textContainer: container)
        view.isEditable = false
        view.isSelectable = true
        view.textContainerInset = UIEdgeInsets(top: 20, left: 16, bottom: 20, right: 16)
        view.backgroundColor = .systemBackground
        text.attach(storage)
        let c = context.coordinator
        c.textView = view
        view.delegate = c
        c.attach()
        let tap = UITapGestureRecognizer(target: c, action: #selector(Coordinator.tapped(_:)))
        tap.delegate = c
        view.addGestureRecognizer(tap)
        NotificationCenter.default.addObserver(c, selector: #selector(Coordinator.textSizeChanged), name: UIContentSizeCategory.didChangeNotification, object: nil)
        c.start()
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        text.showsConfidence = showsConfidence
    }

    static func dismantleUIView(_ view: UITextView, coordinator: Coordinator) {
        coordinator.stop()
    }

    final class Coordinator: TranscriptFollower, UITextViewDelegate, UIGestureRecognizerDelegate {
        weak var textView: UITextView?

        override var viewport: Viewport? {
            guard let view = textView else { return nil }
            return Viewport(visible: CGRect(origin: view.contentOffset, size: view.bounds.size),
                            maxOffset: max(0, view.contentSize.height - view.bounds.height))
        }

        private var origin: CGPoint {
            CGPoint(x: textView?.textContainerInset.left ?? 0, y: textView?.textContainerInset.top ?? 0)
        }

        override func lineRect(_ range: NSRange) -> CGRect? {
            guard let view = textView, range.location < text.text.length else { return nil }
            let manager = view.layoutManager
            let glyphs = manager.glyphRange(forCharacterRange: NSRange(location: range.location, length: max(1, range.length)), actualCharacterRange: nil)
            manager.ensureLayout(forGlyphRange: glyphs)
            let line = manager.lineFragmentRect(forGlyphAt: glyphs.location, effectiveRange: nil)
            return line.offsetBy(dx: origin.x, dy: origin.y)
        }

        override func firstShownCharacter() -> Int? {
            guard let view = textView else { return nil }
            let top = CGPoint(x: 0, y: max(0, view.contentOffset.y - origin.y))
            let glyph = view.layoutManager.glyphIndex(for: top, in: view.textContainer)
            return view.layoutManager.characterIndexForGlyph(at: glyph)
        }

        override func makeLink() -> CADisplayLink? { CADisplayLink(target: self, selector: #selector(step)) }

        override func scroll(to y: CGFloat) { textView?.contentOffset.y = y }

        override func recolor(unmarking old: NSRange?, marking new: NSRange?) {
            guard let storage = textView?.textStorage else { return }
            storage.beginEditing()
            if let old { storage.addAttribute(.foregroundColor, value: TranscriptText.dimmed, range: old) }
            if let new { storage.addAttribute(.foregroundColor, value: PlatformColor.text, range: new) }
            storage.endEditing()
        }

        /// The user's text size changed: the text set again at it.
        @objc func textSizeChanged() { text.restyle() }

        func scrollViewWillBeginDragging(_ scrollView: UIScrollView) { userScrolled() }

        /// A tap plays, beside the text view's own taps.
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

        @objc func tapped(_ g: UITapGestureRecognizer) {
            guard let view = textView else { return }
            // A tap with words selected lets go of them.
            if view.selectedRange.length > 0 {
                view.selectedRange = NSRange(location: 0, length: 0)
                return
            }
            var p = g.location(in: view)
            p.x -= view.textContainerInset.left
            p.y -= view.textContainerInset.top
            play(fromCharacter: view.layoutManager.characterIndex(for: p, in: view.textContainer, fractionOfDistanceBetweenInsertionPoints: nil))
        }
    }
}
#endif
