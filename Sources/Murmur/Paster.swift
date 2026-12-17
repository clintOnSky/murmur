import Cocoa

/// Types text into whatever app has focus.
///
/// Like Wispr Flow: save everything on the clipboard (text, images, rich text...),
/// put the transcript there, press ⌘V for the user, then put the old clipboard back.
enum Paster {
    static func paste(_ text: String) {
        let board = NSPasteboard.general
        let saved: [[NSPasteboard.PasteboardType: Data]] = (board.pasteboardItems ?? []).map { item in
            var copy: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types { if let data = item.data(forType: type) { copy[type] = data } }
            return copy
        }

        board.clearContents()
        board.setString(text, forType: .string)
        let ours = board.changeCount

        pressCommandV()

        // Give the target app time to read the clipboard, then restore it,
        // unless something else has written to the clipboard in the meantime.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            guard board.changeCount == ours else { return }
            board.clearContents()
            let items = saved.map { entry -> NSPasteboardItem in
                let item = NSPasteboardItem()
                for (type, data) in entry { item.setData(data, forType: type) }
                return item
            }
            if !items.isEmpty { board.writeObjects(items) }
        }
    }

    /// Copy to the clipboard without pasting (used by "Copy last dictation").
    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private static func pressCommandV() {
        Typer.post(key: 9, flags: .maskCommand) // V
    }

    /// Pasting needs Accessibility permission. Asks macOS to show the prompt if missing.
    @discardableResult
    static func ensureAccessibility(prompt: Bool) -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        return AXIsProcessTrustedWithOptions([key: prompt] as CFDictionary)
    }
}
