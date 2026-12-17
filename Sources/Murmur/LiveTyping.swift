import Cocoa

/// Live typing for one dictation: types Apple's live words into the focused app while you talk,
/// then, after you let go, swaps them for Whisper's cleaned-up text.
///
/// Words are only ever added while you talk, never corrected: the one correction is the swap at
/// the end, and it only happens when it's safe (same text box, nothing typed or clicked meanwhile,
/// and, where the app shares its text, the live words still right before the cursor).
final class LiveTyping {
    private(set) var typed = ""
    private let target: FocusSnapshot?
    private var phraseWords = 0         // words typed from guesses for the phrase Apple hasn't settled yet
    private var settledLength = 0       // how much of Apple's settled text is already handled
    private var lastGuess: [Substring] = []
    private var typing = true
    private var userActed = false
    private var monitor: Any?
    private let stopRecognizer: () -> Void
    private let currentParts: () -> (settled: String, guess: String)

    /// Nil when live typing can't run (before macOS 26, or Apple's model for the language isn't there).
    static func begin(settings: Settings, recorder: AudioRecorder) -> LiveTyping? {
        guard #available(macOS 26.0, *) else { return nil }
        let live = LiveTranscriber()
        let typing = LiveTyping(stop: { live.stop() }, parts: { live.parts })
        live.onUpdate = { [weak typing] settled, guess in typing?.update(settled: settled, guess: guess) }
        recorder.onBuffer = { [weak live] buffer in live?.feed(buffer) }
        live.start(language: settings.language, vocabulary: settings.vocabulary)
        return typing
    }

    /// Tests: drive live typing from a recognizer fed by a file (pair with `Typer.dryRun`).
    @available(macOS 26.0, *)
    static func test(_ live: LiveTranscriber) -> LiveTyping {
        let typing = LiveTyping(stop: { live.stop() }, parts: { live.parts })
        live.onUpdate = { [weak typing] settled, guess in typing?.update(settled: settled, guess: guess) }
        return typing
    }

    private init(stop: @escaping () -> Void, parts: @escaping () -> (settled: String, guess: String)) {
        target = FocusSnapshot.current()
        stopRecognizer = stop
        currentParts = parts
        // Any real key press or click from now on means the cursor may have moved: no swap then.
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
            if event.type == .keyDown, let cg = event.cgEvent, Typer.isOurs(cg) { return }
            self?.userActed = true
        }
    }

    deinit { if let monitor { NSEvent.removeMonitor(monitor) } }

    // MARK: - While talking

    private func update(settled: String, guess: String) {
        guard typing else { return }
        guard !userActed, NSWorkspace.shared.frontmostApplication?.processIdentifier == target?.pid else { typing = false; return }

        // A phrase Apple settled: type any of its words the guesses hadn't reached.
        if settled.count > settledLength {
            let phrase = settled.dropFirst(settledLength).split(whereSeparator: \.isWhitespace)
            if phrase.count > phraseWords { type(phrase[phraseWords...]) }
            settledLength = settled.count
            phraseWords = 0
            lastGuess = []
        }
        // Guesses: type words that two guesses in a row agree on, but never the last word
        // (it's often half a word, like "tri" before "trigger").
        let words = guess.split(whereSeparator: \.isWhitespace)
        var agreed = phraseWords
        while agreed < words.count - 1, agreed < lastGuess.count, words[agreed] == lastGuess[agreed] { agreed += 1 }
        if agreed > phraseWords {
            type(words[phraseWords..<agreed])
            phraseWords = agreed
        }
        lastGuess = words
    }

    private func type<S: Sequence>(_ words: S) where S.Element == Substring {
        var text = ""
        for word in words { text += (typed.isEmpty && text.isEmpty ? "" : " ") + word }
        guard !text.isEmpty else { return }
        Typer.type(text)
        typed += text
    }

    /// You let go: type the last words heard, and stop listening.
    func finishTyping() {
        if typing, !userActed, NSWorkspace.shared.frontmostApplication?.processIdentifier == target?.pid {
            let parts = currentParts()
            update(settled: parts.settled, guess: "")
            let words = parts.guess.split(whereSeparator: \.isWhitespace)
            if words.count > phraseWords { type(words[phraseWords...]) }
        }
        typing = false
        stopRecognizer()
    }

    /// Cancelled (Esc, another key): stop, and leave what's typed alone.
    func abandon() {
        typing = false
        stopRecognizer()
        end()
    }

    // MARK: - After talking

    enum Outcome { case replaced, unchanged, copied }

    /// Swap the live words for `final`, if it's safe; otherwise put `final` on the clipboard.
    func replace(with final: String) -> Outcome {
        defer { end() }
        guard !typed.isEmpty else {
            if !final.isEmpty { Paster.paste(final) }
            return .replaced
        }
        if final == typed { return .unchanged }
        guard !userActed, let now = FocusSnapshot.current(), now.sameTarget(as: target) else { return copy(final) }

        let length = typed.utf16.count
        if let field = now.textAndCursor {
            // The app shares its text: check the live words are still right before the cursor.
            guard field.selected == 0, field.cursor >= length,
                  Self.loosely((field.text as NSString).substring(with: NSRange(location: field.cursor - length, length: length)))
                    == Self.loosely(typed) else { return copy(final) }
            if now.selectBeforeCursor(length, cursor: field.cursor) {
                if final.isEmpty { Typer.backspace(1) } else { Paster.paste(final) }
                return .replaced
            }
        }
        Typer.backspace(typed.count)
        if !final.isEmpty { Paster.paste(final) }
        return .replaced
    }

    private func copy(_ final: String) -> Outcome {
        if !final.isEmpty { Paster.copy(final) }
        return .copied
    }

    private func end() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    /// Apps may turn ' into ’ or capitalise as you type; that still counts as the same text.
    private static func loosely(_ s: String) -> String {
        s.lowercased()
            .replacingOccurrences(of: "’", with: "'").replacingOccurrences(of: "‘", with: "'")
            .replacingOccurrences(of: "“", with: "\"").replacingOccurrences(of: "”", with: "\"")
    }
}
