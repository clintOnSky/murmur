import Cocoa

/// The dictation shortcut: modifier keys held together ("fn", "⌃⌥"), or modifiers plus one key ("⌃⌥Space").
struct Shortcut: Codable, Equatable {
    enum Modifier: String, Codable, CaseIterable {
        case fn, control, option, shift, command

        var symbol: String {
            switch self {
            case .fn: "fn"
            case .control: "⌃"
            case .option: "⌥"
            case .shift: "⇧"
            case .command: "⌘"
            }
        }
        var cgFlag: CGEventFlags {
            switch self {
            case .fn: .maskSecondaryFn
            case .control: .maskControl
            case .option: .maskAlternate
            case .shift: .maskShift
            case .command: .maskCommand
            }
        }
        /// Key codes of the modifier keys themselves (left and right).
        var keyCodes: Set<Int64> {
            switch self {
            case .fn: [63]
            case .control: [59, 62]
            case .option: [58, 61]
            case .shift: [56, 60]
            case .command: [55, 54]
            }
        }
    }

    var modifiers: [Modifier]
    /// Key code of the non-modifier key, or nil for a modifier-only shortcut.
    var key: Int?
    /// How the key is shown, e.g. "Space" or "D".
    var keyName: String?

    static let fn = Shortcut(modifiers: [.fn])

    var modifierSet: Set<Modifier> { Set(modifiers) }

    /// "fn", "⌃⌥", "⌃⌥Space", "fn ⌃Space": modifiers in Apple's order.
    var display: String {
        let symbols = [Modifier.control, .option, .shift, .command].filter(modifierSet.contains).map(\.symbol).joined()
        let rest = symbols + (keyName ?? "")
        guard modifierSet.contains(.fn) else { return rest }
        return rest.isEmpty ? "fn" : "fn " + rest
    }

    /// Each key on its own, for drawing keycaps.
    var keycaps: [String] {
        let order: [Modifier] = [.fn, .control, .option, .shift, .command]
        return order.filter(modifierSet.contains).map(\.symbol) + (keyName.map { [$0] } ?? [])
    }

    /// Why this shortcut can't be used, or nil if it can.
    var problem: String? {
        if let key {
            if modifiers.isEmpty && !Self.functionKeys.contains(key) {
                return "Add at least one of fn, ⌃, ⌥ or ⌘, or it would trigger while you type."
            }
            if modifierSet == [.shift] { return "⇧ plus a key types a capital letter. Add ⌃, ⌥ or ⌘." }
            return nil
        }
        if modifiers.count == 1 && modifiers[0] != .fn {
            return "Holding \(modifiers[0].symbol) alone is part of other shortcuts and typing. Hold two together, like ⌃⌥."
        }
        return modifiers.isEmpty ? "Press at least one key." : nil
    }

    /// A clash worth warning about (the shortcut still works, the other one stops working).
    var warning: String? {
        let mods = modifierSet
        if let key {
            if mods == [.command] && key == 49 { return "⌘Space opens Spotlight." }
            if mods == [.control] && key == 49 { return "⌃Space switches input sources." }
            if mods == [.command, .option] && key == 49 { return "⌥⌘Space opens a Finder search window." }
            if mods == [.command] || mods == [.command, .shift] {
                return "Many apps use \(display). Murmur takes it over everywhere, so it stops working in those apps."
            }
            return nil
        }
        if mods == [.command, .shift] || mods == [.command, .option] || mods == [.command, .control] {
            return "Many shortcuts start with \(display). Murmur cancels when you press another key, but it may briefly start listening."
        }
        return nil
    }

    static let functionKeys: Set<Int> = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 64, 79, 80, 90]

    static func name(forKey code: Int, characters: String?) -> String {
        let names: [Int: String] = [
            49: "Space", 36: "Return", 48: "Tab", 51: "Delete", 53: "Esc", 117: "⌦", 123: "←", 124: "→", 125: "↓", 126: "↑",
            115: "Home", 119: "End", 116: "Page Up", 121: "Page Down", 76: "Enter",
            122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9", 109: "F10",
            103: "F11", 111: "F12", 105: "F13", 107: "F14", 113: "F15", 106: "F16", 64: "F17", 79: "F18", 80: "F19", 90: "F20",
        ]
        if let name = names[code] { return name }
        let text = (characters ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return text.isEmpty ? "Key \(code)" : text
    }
}

/// Watches the dictation shortcut system-wide and reports press / release.
///
/// A Quartz event tap, as in Wispr Flow's helper. Modifier-only shortcuts (fn, ⌃⌥) are seen in
/// `flagsChanged`; pressing another key while they're held marks the hold as some other shortcut
/// (fn+F1, ⌃⌥→ ...) and cancels it. A shortcut with a key (⌃⌥Space) is swallowed, so the app in
/// front never sees it and its own shortcuts can't clash.
final class HotkeyMonitor {
    var onPress: () -> Void = {}
    var onRelease: (_ cancelled: Bool) -> Void = { _ in }

    var shortcut: Shortcut = .fn {
        didSet { if shortcut != oldValue { reset() } }
    }
    /// While true (the user is recording a new shortcut), nothing is reported.
    var paused = false {
        didSet { if paused { reset() } }
    }

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var active = false
    private var chorded = false

    /// Returns false when macOS has not granted Input Monitoring yet.
    @discardableResult
    func start() -> Bool {
        guard tap == nil else { return true }
        if !CGPreflightListenEventAccess() {
            CGRequestListenEventAccess()
        }
        let mask = (1 << CGEventType.flagsChanged.rawValue) | (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        let callback: CGEventTapCallBack = { _, type, event, refcon in
            guard let refcon else { return Unmanaged.passUnretained(event) }
            let monitor = Unmanaged<HotkeyMonitor>.fromOpaque(refcon).takeUnretainedValue()
            return monitor.handle(type, event) ? nil : Unmanaged.passUnretained(event)
        }
        // A tap that may swallow keys needs Accessibility (which pasting needs anyway); without it,
        // listen only: the shortcut still works, but the app in front also sees its key.
        let created = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                        eventsOfInterest: CGEventMask(mask), callback: callback, userInfo: refcon)
            ?? CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
                                 eventsOfInterest: CGEventMask(mask), callback: callback, userInfo: refcon)
        guard let tap = created else { return false }
        self.tap = tap
        source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    private func reset() {
        if active { active = false; report { $0.onRelease(true) } }
        chorded = false
    }

    /// Starting the microphone takes a moment; do it after the tap returns, so typing never stalls.
    private func report(_ action: @escaping (HotkeyMonitor) -> Void) {
        DispatchQueue.main.async { [weak self] in if let self { action(self) } }
    }

    private func heldModifiers(_ flags: CGEventFlags) -> Set<Shortcut.Modifier> {
        Set(Shortcut.Modifier.allCases.filter { flags.contains($0.cgFlag) })
    }

    /// Returns true to swallow the event.
    private func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            // macOS switches slow taps off; switch it back on.
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        }
        // Keys Murmur types itself (live typing, ⌘V) are never the user's.
        guard !paused, !Typer.isOurs(event) else { return false }
        if shortcut.key != nil { return handleKeyShortcut(type, event) }
        handleModifierShortcut(type, event)
        return false
    }

    /// fn, ⌃⌥ ...: starts when exactly these modifiers are held, ends when one is let go.
    private func handleModifierShortcut(_ type: CGEventType, _ event: CGEvent) {
        switch type {
        case .keyDown:
            if active { chorded = true }
        case .flagsChanged:
            let code = event.getIntegerValueField(.keyboardEventKeycode)
            // Only real modifier key presses count: arrow and F-keys also set the fn flag.
            guard Shortcut.Modifier.allCases.contains(where: { $0.keyCodes.contains(code) }) else { return }
            let held = heldModifiers(event.flags)
            let wanted = shortcut.modifierSet
            if !active {
                if held == wanted {
                    active = true
                    chorded = false
                    report { $0.onPress() }
                }
            } else if !held.isSuperset(of: wanted) {
                active = false
                let cancelled = chorded
                report { $0.onRelease(cancelled) }
            } else if held != wanted {
                chorded = true // another modifier joined in: some other shortcut
            }
        default:
            break
        }
    }

    /// ⌃⌥Space ...: starts on the key with exactly these modifiers, ends when the key is let go.
    private func handleKeyShortcut(_ type: CGEventType, _ event: CGEvent) -> Bool {
        guard let key = shortcut.key else { return false }
        let code = Int(event.getIntegerValueField(.keyboardEventKeycode))
        switch type {
        case .keyDown where active && code != key:
            chorded = true // typing while holding (Esc included) cancels
            return false
        case .keyDown where code == key:
            if active { return true } // key repeat
            var held = heldModifiers(event.flags)
            // Arrow and F-keys report fn by themselves; ignore it unless the shortcut asks for it.
            if !shortcut.modifierSet.contains(.fn) { held.remove(.fn) }
            guard held == shortcut.modifierSet else { return false }
            active = true
            chorded = false
            report { $0.onPress() }
            return true
        case .keyUp where code == key:
            guard active else { return false }
            active = false
            let cancelled = chorded
            report { $0.onRelease(cancelled) }
            return true
        default:
            return false
        }
    }
}
