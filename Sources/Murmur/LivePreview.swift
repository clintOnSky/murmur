import AVFoundation

/// Live preview for one dictation: Apple's on-device recognizer listens alongside Whisper and
/// reports what it hears, for the floating bar to show. It never types anything; the text that
/// lands in your app is still Whisper's, cleaned up, after you let go.
final class LivePreview {
    private let stopRecognizer: () -> Void

    /// Nil when it can't run (before macOS 26, or Apple's model for the language isn't there).
    /// `onWords` runs on the main thread.
    static func begin(settings: Settings, recorder: AudioRecorder,
                      onWords: @escaping (_ settled: String, _ guess: String) -> Void) -> LivePreview? {
        guard #available(macOS 26.0, *) else { return nil }
        let live = LiveTranscriber()
        live.onUpdate = onWords
        recorder.onBuffer = { [weak live] buffer in live?.feed(buffer) }
        live.start(language: settings.language, vocabulary: settings.vocabulary)
        return LivePreview(stop: { live.stop() })
    }

    private init(stop: @escaping () -> Void) { stopRecognizer = stop }

    func stop() { stopRecognizer() }
}
