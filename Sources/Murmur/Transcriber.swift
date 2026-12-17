import CWhisper
import Foundation

/// Runs Whisper locally through whisper.cpp (GPU via Metal on Apple Silicon).
/// The model is loaded once and kept in memory so each dictation starts instantly.
final class Transcriber {
    private var ctx: OpaquePointer?
    private let queue = DispatchQueue(label: "murmur.whisper", qos: .userInitiated)
    private(set) var loadedModel: URL?
    /// Shrink Whisper's 30 s window to the clip's length (faster, see `run`).
    var fitAudioContext = false

    var isReady: Bool { ctx != nil }
    /// When Whisper last ran (on the Whisper queue).
    private var lastRun = Date.distantPast

    /// Registers whisper.cpp's backends (built in here; a plugin build would load them from files)
    /// once before any model is opened.
    private static let backendsLoaded: Void = { ggml_backend_load_all() }()

    func load(model url: URL, completion: @escaping (Error?) -> Void) {
        queue.async {
            if self.loadedModel == url, self.ctx != nil { return DispatchQueue.main.async { completion(nil) } }
            if let old = self.ctx { whisper_free(old); self.ctx = nil }
            guard FileManager.default.fileExists(atPath: url.path) else {
                return DispatchQueue.main.async {
                    completion(NSError(domain: "Murmur", code: 2, userInfo: [NSLocalizedDescriptionKey: "Model not found: \(url.lastPathComponent)"]))
                }
            }
            _ = Transcriber.backendsLoaded
            var params = whisper_context_default_params()
            params.use_gpu = true
            params.flash_attn = true
            let ctx = whisper_init_from_file_with_params(url.path, params)
            self.ctx = ctx
            self.loadedModel = ctx == nil ? nil : url
            DispatchQueue.main.async {
                completion(ctx == nil ? NSError(domain: "Murmur", code: 3, userInfo: [NSLocalizedDescriptionKey: "Could not load \(url.lastPathComponent)"]) : nil)
            }
        }
    }

    /// Transcribe one clip. Runs on the Whisper queue; `completion` is called on the main thread.
    func transcribe(_ audio: [Float], language: String, vocabulary: [String], completion: @escaping (String) -> Void) {
        queue.async {
            let text = self.run(audio, language: language, vocabulary: vocabulary, previousText: "")
            DispatchQueue.main.async { completion(text) }
        }
    }

    /// Queue one piece of a dictation that is still being recorded. Pieces run in order
    /// on a single queue, and each sees the text of the pieces before it.
    func enqueue(_ audio: [Float], into session: TranscriptSession, language: String, vocabulary: [String]) {
        queue.async {
            guard !session.isCancelled, !Transcriber.isSilent(audio) else { return }
            let text = self.run(audio, language: language, vocabulary: vocabulary, previousText: session.text)
            session.append(text)
        }
    }

    /// After a minute or more idle, macOS may have moved the model out of fast memory, which made the
    /// next dictation seconds slower. A tiny run when you press the shortcut brings it back while you talk.
    func warmUp() {
        queue.async {
            guard Date().timeIntervalSince(self.lastRun) > 60, self.ctx != nil else { return }
            _ = self.runSegments([], language: "en", vocabulary: [], previousText: "", timestamps: false, quick: true)
        }
    }

    /// Called once the last piece is queued: hands back the whole text after every piece is done.
    func finish(_ session: TranscriptSession, completion: @escaping (String) -> Void) {
        queue.async {
            let text = session.text
            DispatchQueue.main.async { completion(text) }
        }
    }

    /// Transcribe a piece of a meeting. Returns each sentence-ish segment with its start and end
    /// (seconds from the start of `audio`). Runs on the same queue as dictation, one piece at a time.
    func transcribeTimed(_ audio: [Float], language: String, vocabulary: [String], previousText: String,
                         completion: @escaping ([TimedText]) -> Void) {
        queue.async {
            let parts = Transcriber.isSilent(audio) ? [] :
                self.runSegments(audio, language: language, vocabulary: vocabulary, previousText: previousText, timestamps: true)
            completion(parts)
        }
    }

    /// - Parameters:
    ///   - language: "auto" or a code such as "en".
    ///   - vocabulary: words to bias spelling toward.
    ///   - previousText: what was said just before this clip, so sentences continue naturally.
    private func run(_ audio: [Float], language: String, vocabulary: [String], previousText: String) -> String {
        let parts = runSegments(audio, language: language, vocabulary: vocabulary, previousText: previousText, timestamps: false)
        return Transcriber.stripNonSpeech(parts.map(\.text).joined())
    }

    private func runSegments(_ audio: [Float], language: String, vocabulary: [String], previousText: String,
                             timestamps: Bool, quick: Bool = false) -> [TimedText] {
        dispatchPrecondition(condition: .onQueue(queue))
        guard let ctx else { return [] }
        defer { lastRun = Date() }
        // Whisper wants at least ~1 s of audio; pad short clips with silence.
        var samples = audio
        let minimum = Int(AudioRecorder.sampleRate * 1.1)
        if samples.count < minimum { samples += [Float](repeating: 0, count: minimum - samples.count) }

        var params = whisper_full_default_params(WHISPER_SAMPLING_GREEDY)
        params.n_threads = Int32(max(2, min(8, ProcessInfo.processInfo.activeProcessorCount - 2)))
        params.translate = false
        params.no_context = true
        params.no_timestamps = !timestamps
        params.single_segment = false
        params.print_special = false
        params.print_progress = false
        params.print_realtime = false
        params.print_timestamps = false
        params.suppress_blank = true
        params.suppress_nst = true
        params.temperature = 0
        // Whisper always works on a 30 s window, padding short clips with silence.
        // Shrinking the window to the clip's length (plus margin) makes short dictations ~5x faster.
        let seconds = Double(samples.count) / AudioRecorder.sampleRate
        if fitAudioContext, seconds < 29 { params.audio_ctx = Int32(min(1500, Int(seconds / 30 * 1500) + 128)) }
        if quick { params.audio_ctx = 64; params.max_tokens = 1 }
        let lang = strdup(language.isEmpty ? "auto" : language)
        let prompt = strdup(Transcriber.prompt(vocabulary: vocabulary, previousText: previousText))
        defer { free(lang); free(prompt) }
        params.language = UnsafePointer(lang)
        params.initial_prompt = UnsafePointer(prompt)

        let status = samples.withUnsafeBufferPointer { buf in
            whisper_full(ctx, params, buf.baseAddress, Int32(buf.count))
        }
        var parts: [TimedText] = []
        if status == 0 {
            for i in 0..<whisper_full_n_segments(ctx) {
                guard let seg = whisper_full_get_segment_text(ctx, i) else { continue }
                // Whisper counts time in hundredths of a second.
                parts.append(TimedText(start: Double(whisper_full_get_segment_t0(ctx, i)) / 100,
                                       end: Double(whisper_full_get_segment_t1(ctx, i)) / 100,
                                       text: String(cString: seg)))
            }
        }
        if timestamps {
            parts = parts.map { TimedText(start: $0.start, end: $0.end, text: Transcriber.stripNonSpeech($0.text)) }
                .filter { !$0.text.isEmpty }
        }
        return parts
    }

    /// Whisper's "prompt" is text it treats as what came just before. Writing it with
    /// "um"s makes Whisper transcribe filler sounds as "um" (which cleanup removes) instead of
    /// guessing a real word like "arms". It also carries vocabulary spellings and the previous chunk.
    static func prompt(vocabulary: [String], previousText: String) -> String {
        var p = "Um, so, uh, I was talking about"
        if !vocabulary.isEmpty { p += " " + vocabulary.joined(separator: ", ") }
        p += "."
        let tail = previousText.suffix(300)
        if !tail.isEmpty { p += " " + tail }
        return p
    }

    /// Whisper marks silence and noise with tags like "[BLANK_AUDIO]" or "(music)"; drop them.
    static func stripNonSpeech(_ text: String) -> String {
        var t = text.replacingOccurrences(of: #"\[[^\]]*\]|\([^)]*(music|noise|silence|applause|laughs?)[^)]*\)|♪+"#,
                                          with: "", options: [.regularExpression, .caseInsensitive])
        t = t.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// True when the clip is basically silence. Whisper tends to invent
    /// "Thank you." for silent audio, so those clips are skipped instead.
    /// How many seconds actually sound like someone talking: 20 ms frames clearly louder than the
    /// room's own noise (the quietest fifth of the clip). A click or a bump of the desk is loud
    /// but brief, so it counts for very little.
    static func speechSeconds(_ samples: [Float]) -> Double {
        let window = Int(AudioRecorder.sampleRate / 50)
        guard samples.count >= window else { return 0 }
        var frames: [Float] = []
        frames.reserveCapacity(samples.count / window)
        var i = 0
        while i + window <= samples.count {
            var sum: Float = 0
            for j in i..<(i + window) { sum += samples[j] * samples[j] }
            frames.append((sum / Float(window)).squareRoot())
            i += window
        }
        // Background noise is the quietest 5% (a 20% cut counted the gaps between words as
        // background in long dictations, and so missed most of the speech).
        let floor = frames.sorted()[frames.count / 20]
        let threshold = max(0.004, floor * 3)
        return Double(frames.filter { $0 > threshold }.count) / 50
    }

    /// Less than this much speech: nothing is typed (an accidental press, a cough, a click).
    /// Calibrated on real recordings: an accidental tap measured 0.30 s, a quick "Hello." 1.1 s.
    static let minimumSpeech = 0.35

    /// Words Whisper invents from near-silence. Dropped when the clip held under half a second of speech.
    static func isPhantom(_ text: String, speech: Double) -> Bool {
        guard speech < 0.5 else { return false }
        let words = text.lowercased().filter { $0.isLetter || $0 == " " }.trimmingCharacters(in: .whitespaces)
        let phantoms: Set<String> = ["", "what", "you", "thank you", "thanks", "thank you very much", "thanks for watching",
                                     "bye", "okay", "ok", "oh", "hmm", "mm", "uh", "um", "so", "the", "i", "yeah", "huh"]
        return phantoms.contains(words)
    }

    static func isSilent(_ samples: [Float]) -> Bool {
        guard !samples.isEmpty else { return true }
        // Loudness of the loudest 100 ms window.
        let window = Int(AudioRecorder.sampleRate / 10)
        var peak: Float = 0
        var i = 0
        while i < samples.count {
            let end = min(samples.count, i + window)
            var sum: Float = 0
            for j in i..<end { sum += samples[j] * samples[j] }
            peak = max(peak, (sum / Float(end - i)).squareRoot())
            i = end
        }
        return peak < 0.01
    }

    deinit { if let ctx { whisper_free(ctx) } }
}

/// A stretch of speech and when it was said, in seconds.
struct TimedText: Codable, Hashable {
    var start: Double
    var end: Double
    var text: String
}

/// The text of one dictation, built up piece by piece. Safe to use from any thread.
final class TranscriptSession {
    private let lock = NSLock()
    private var parts: [String] = []
    private var cancelled = false

    var text: String { lock.lock(); defer { lock.unlock() }; return parts.joined(separator: " ") }
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }

    func append(_ part: String) {
        guard !part.isEmpty else { return }
        lock.lock(); parts.append(part); lock.unlock()
    }

    func cancel() { lock.lock(); cancelled = true; lock.unlock() }
}
