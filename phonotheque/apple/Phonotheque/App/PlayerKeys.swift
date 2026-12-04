// The Mac's player keys without modifiers: Space plays or pauses, ← goes
// back 15 seconds and → ahead 30 (as ⌘← and ⌘→ do), wherever focus is
// but where text is typed. A menu item's plain key reaches it only when
// the first responder passes the key on, and a list, focused (the books',
// at launch), takes Space itself; so the window's keys are looked at
// first, as a player's are, before anything focused.

#if os(macOS)
import AppKit

@MainActor
enum PlayerKeys {
    private static var monitor: Any?

    private static let space: UInt16 = 49
    private static let left: UInt16 = 123
    private static let right: UInt16 = 124

    /// Watches the app's key presses for the player's keys, once.
    static func install(_ model: Model) {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak model] event in
            guard [space, left, right].contains(event.keyCode),
                  event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
                  let player = model?.player, player.playable != nil,
                  !typing(in: event.window) else { return event }
            switch event.keyCode {
            case space: player.toggle()
            case left: player.skip(-15)
            default: player.skip(30)
            }
            return nil
        }
    }

    /// Whether text is being typed in `window`: its first responder an
    /// editable text view (a field's editor among them).
    private static func typing(in window: NSWindow?) -> Bool {
        guard let text = window?.firstResponder as? NSTextView else { return false }
        return text.isEditable
    }
}
#endif
