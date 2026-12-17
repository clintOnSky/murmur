import Cocoa

/// Sends key presses (Murmur's ⌘V paste).
///
/// Every event Murmur sends carries `marker`, so Murmur's own shortcut watcher can tell them
/// apart from the user's keys.
enum Typer {
    static let marker: Int64 = 0x4D_52_4D_52 // "MRMR"

    private static let source = CGEventSource(stateID: .privateState)

    static func isOurs(_ event: CGEvent) -> Bool {
        event.getIntegerValueField(.eventSourceUserData) == marker
    }

    static func post(key: CGKeyCode, unicode: [UniChar] = [], flags: CGEventFlags = []) {
        for down in [true, false] {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: down) else { continue }
            if !unicode.isEmpty { event.keyboardSetUnicodeString(stringLength: unicode.count, unicodeString: unicode) }
            // Set the modifiers exactly: the user may still be holding the dictation shortcut (⌃⌥...).
            event.flags = flags
            event.setIntegerValueField(.eventSourceUserData, value: marker)
            event.post(tap: .cghidEventTap)
        }
    }
}
