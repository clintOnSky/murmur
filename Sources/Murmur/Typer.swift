import Cocoa

/// Types text as keystrokes (no clipboard), for live dictation.
///
/// Every event Murmur sends carries `marker`, so Murmur's own shortcut watcher and its
/// "did the user type something?" check can tell them apart from real keys.
enum Typer {
    static let marker: Int64 = 0x4D_52_4D_52 // "MRMR"

    private static let source = CGEventSource(stateID: .privateState)
    /// Tests: receives what would be typed ("⌫" per backspace) instead of sending keys.
    static var dryRun: ((String) -> Void)?

    static func isOurs(_ event: CGEvent) -> Bool {
        event.getIntegerValueField(.eventSourceUserData) == marker
    }

    /// Types `text` character by character. Newlines are sent as Return.
    static func type(_ text: String) {
        if let dryRun { return dryRun(text) }
        var run = ""
        func flush() {
            guard !run.isEmpty else { return }
            // A few characters per event: fast, and every app reads them correctly.
            var units = Array(run.utf16)
            while !units.isEmpty {
                var count = min(units.count, 8)
                // Never split a surrogate pair (emoji) across two events.
                if count < units.count, UTF16.isLeadSurrogate(units[count - 1]) { count -= 1 }
                let chunk = Array(units.prefix(count))
                units.removeFirst(count)
                post(key: 0, unicode: chunk)
            }
            run = ""
        }
        for ch in text {
            if ch == "\n" || ch == "\r\n" { flush(); post(key: 36) } else { run.append(ch) }
        }
        flush()
    }

    static func backspace(_ count: Int) {
        if let dryRun { return dryRun(String(repeating: "⌫", count: max(0, count))) }
        for _ in 0..<max(0, count) { post(key: 51) }
    }

    static func post(key: CGKeyCode, unicode: [UniChar] = [], flags: CGEventFlags = []) {
        for down in [true, false] {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: down) else { continue }
            if !unicode.isEmpty { event.keyboardSetUnicodeString(stringLength: unicode.count, unicodeString: unicode) }
            // Clear the modifiers: the user may still be holding the dictation shortcut (⌃⌥...),
            // and the typed letters must not turn into shortcuts.
            event.flags = flags
            event.setIntegerValueField(.eventSourceUserData, value: marker)
            event.post(tap: .cghidEventTap)
        }
    }
}

/// Where the text cursor is, read through Accessibility. Used to check it's safe to replace
/// live-typed text: same app, same text box, and the typed words still sit right before the cursor.
struct FocusSnapshot {
    let pid: pid_t
    let element: AXUIElement?

    static func current() -> FocusSnapshot? {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        let system = AXUIElementCreateSystemWide()
        var focused: CFTypeRef?
        let element: AXUIElement? = AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused) == .success
            ? (focused as! AXUIElement) : nil
        return FocusSnapshot(pid: app.processIdentifier, element: element)
    }

    func sameTarget(as other: FocusSnapshot?) -> Bool {
        guard let other, other.pid == pid else { return false }
        // Some apps (terminals, games, many web views) don't say which text box has focus.
        guard let a = element, let b = other.element else { return element == nil && other.element == nil }
        return CFEqual(a, b)
    }

    /// The text box's contents and cursor, when the app shares them (most native apps do).
    var textAndCursor: (text: String, cursor: Int, selected: Int)? {
        guard let element else { return nil }
        var value: CFTypeRef?
        var range: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &value) == .success,
              let text = value as? String,
              AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &range) == .success,
              let range, CFGetTypeID(range) == AXValueGetTypeID() else { return nil }
        var cf = CFRange()
        guard AXValueGetValue(range as! AXValue, .cfRange, &cf) else { return nil }
        return (text, cf.location, cf.length)
    }

    /// Selects the `length` UTF-16 characters before the cursor (so a paste replaces them).
    func selectBeforeCursor(_ length: Int, cursor: Int) -> Bool {
        guard let element else { return false }
        var cf = CFRange(location: cursor - length, length: length)
        guard cf.location >= 0, let value = AXValueCreate(.cfRange, &cf) else { return false }
        return AXUIElementSetAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, value) == .success
    }
}
