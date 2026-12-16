#if os(macOS)
import AppKit
import SwiftUI

// A sidebar section's header with an add control, as Photos' Albums and
// Pinned have theirs (measured in macOS 27.2): its title, and at its
// trailing end, 6.5 points before the section's collapsing chevron
// (`Section(isExpanded:)`'s, the system's), a circled symbol 13 points
// across, centered on the title, shown only while the pointer's over the
// header's row, as the chevron is.

/// A sidebar section's header: its title, and an add control (`plus.circle`)
/// shown only while the pointer's over its row, before the section's
/// chevron. The control is there to VoiceOver while hidden, its title its
/// label and help.
public struct SidebarHeader: View {
    let title: String
    let addTitle: String
    let add: () -> Void
    @State private var hovering = false

    public init(_ title: String, add addTitle: String, action: @escaping () -> Void) {
        self.title = title
        self.addTitle = addTitle
        self.add = action
    }

    public var body: some View {
        HStack(spacing: 0) {
            Text(title)
            Spacer(minLength: 4)
            Button(addTitle, systemImage: "plus.circle", action: add)
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .font(.body)
                .help(addTitle)
                .padding(.trailing, 3)
                .opacity(hovering ? 1 : 0)
        }
        .background(RowHover { hovering = $0 })
    }
}

/// Whether the pointer's over the row a view is in, where the system's
/// chevron shows for it: the row less 10 points each side, where its
/// selection's drawn (measured in macOS 27.2); not the header's own frame,
/// which the chevron narrows as it shows, and which it covers.
private struct RowHover: NSViewRepresentable {
    let changed: (Bool) -> Void

    func makeNSView(context: Context) -> Probe { Probe() }

    func updateNSView(_ probe: Probe, context: Context) {
        probe.changed = changed
        probe.attach()
    }

    final class Probe: NSView {
        var changed: (Bool) -> Void = { _ in }
        private var area: NSTrackingArea?
        private weak var row: NSView?
        private var inside = false
        /// How far in from each side of its row the chevron shows.
        static let inset: CGFloat = 10

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            // The row may outlive this, and its area doesn't keep it.
            if newWindow == nil, let area {
                row?.removeTrackingArea(area)
                self.area = nil
                row = nil
            }
            super.viewWillMove(toWindow: newWindow)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            attach()
        }

        /// Tracks the pointer over the row this is in now (else over this
        /// view, the header's own frame), if it's moved.
        func attach() {
            guard window != nil else { return }
            var view = superview
            while let v = view, !(v is NSTableRowView) { view = v.superview }
            let target = view ?? self
            guard target !== row || area == nil else { return }
            if let area { row?.removeTrackingArea(area) }
            let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self)
            target.addTrackingArea(area)
            self.area = area
            row = target
            // Not during SwiftUI's update, which asked.
            DispatchQueue.main.async { [weak self] in self?.update() }
        }

        override func mouseEntered(with event: NSEvent) { update() }
        override func mouseMoved(with event: NSEvent) { update() }
        override func mouseExited(with event: NSEvent) { update() }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        /// Whether the pointer's in the row's part that shows the chevron,
        /// told as it changes.
        private func update() {
            guard let row, let window else { return }
            let part = row === self ? row.bounds : row.bounds.insetBy(dx: Self.inset, dy: 0)
            let now = part.contains(row.convert(window.mouseLocationOutsideOfEventStream, from: nil))
            guard now != inside else { return }
            inside = now
            changed(now)
        }
    }
}
#endif
