// Searching the books, by the list it filters: on the Mac a search field
// floating at the list's top, the list scrolling beneath it (AppKit's own,
// one clear button, Escape clearing it; ⌘F, Edit ▸ Find, focusing it;
// not focused as the app launches), as
// `.searchable` puts its field in the window's toolbar, over the book's
// page; on the iPhone the system's, in the list's drawer, always shown.

import SwiftUI
#if os(macOS)
import AppKit
#endif

extension View {
    /// The books' search, `text`, beside the list showing them; the Mac's
    /// field, focused, `focus`'s `.search`.
    func bookSearch(_ text: Binding<String>, focus: FocusState<Pane?>.Binding) -> some View {
        #if os(macOS)
        safeAreaInset(edge: .top, spacing: 0) {
            SearchField(text: text, prompt: "Search")
                .focused(focus, equals: .search)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(.bar)
        }
        #else
        searchable(text: text, placement: .navigationBarDrawer(displayMode: .always))
        #endif
    }
}

#if os(macOS)
extension View {
    /// A click on this view's background (nothing in it taking the click)
    /// takes focus from a field, as clicking away from one does.
    func unfocusesOnClick() -> some View {
        background {
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { NSApp.keyWindow?.makeFirstResponder(nil) }
        }
    }
}

/// AppKit's search field, its text bound, focused by ⌘F (Edit ▸ Find, the
/// model's `findAsked`).
struct SearchField: NSViewRepresentable {
    @Environment(Model.self) private var model
    @Binding var text: String
    let prompt: String

    func makeNSView(context: Context) -> UnfocusedAtLaunch {
        let field = UnfocusedAtLaunch()
        field.placeholderString = prompt
        field.sendsSearchStringImmediately = true
        field.delegate = context.coordinator
        return field
    }

    func updateNSView(_ field: UnfocusedAtLaunch, context: Context) {
        if field.stringValue != text { field.stringValue = text }
        context.coordinator.text = $text
        // Asked to find: focused, once per asking.
        if model.findAsked != context.coordinator.found {
            context.coordinator.found = model.findAsked
            DispatchQueue.main.async {
                field.ready = true
                field.window?.makeFirstResponder(field)
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    /// A search field that refuses the focus a window gives its first
    /// key view as it first becomes key, so the app launches with nothing
    /// focused (the player's keys free) and nothing drawn and undone; once
    /// its window's been key, a click, ⌘F, or Tab focuses it as ever.
    final class UnfocusedAtLaunch: NSSearchField {
        /// Whether it takes focus yet.
        var ready = false
        private var watching: NSObjectProtocol?

        override var acceptsFirstResponder: Bool { ready && super.acceptsFirstResponder }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window, watching == nil, !ready else { return }
            if window.isKeyWindow {
                DispatchQueue.main.async { [weak self] in self?.ready = true }
                return
            }
            // Ready only after its window's first becoming key, when it
            // picks its first key view.
            watching = NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    DispatchQueue.main.async { self?.ready = true }
                    if let w = self?.watching { NotificationCenter.default.removeObserver(w) }
                }
            }
        }

        /// A click focuses it, whenever.
        override func mouseDown(with event: NSEvent) {
            ready = true
            window?.makeFirstResponder(self)
            super.mouseDown(with: event)
        }
    }

    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var text: Binding<String>
        /// The asking to find last focused for.
        var found = 0

        init(text: Binding<String>) { self.text = text }

        func controlTextDidChange(_ note: Notification) {
            guard let field = note.object as? NSSearchField else { return }
            text.wrappedValue = field.stringValue
        }

        /// Escape clears it, as a search field's does; empty, it leaves it,
        /// so the player's keys work again.
        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard selector == #selector(NSResponder.cancelOperation(_:)), let field = control as? NSSearchField else { return false }
            if field.stringValue.isEmpty {
                field.window?.makeFirstResponder(nil)
            } else {
                field.stringValue = ""
                text.wrappedValue = ""
            }
            return true
        }
    }
}
#endif
