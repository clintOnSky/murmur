import AVFoundation
import Speech

/// Words while you talk, from Apple's on-device recognizer (macOS 26 and later).
///
/// Apple's model gives a quick guess for the last few words and keeps changing it, then settles each
/// phrase. Murmur types what it settles on (and guesses that stay the same twice in a row); Whisper
/// and cleanup still write the final text after you let go.
@available(macOS 26.0, *)
final class LiveTranscriber: @unchecked Sendable {
    enum Status { case unsupported, needsDownload, ready }

    /// Main thread: the text Apple has settled on so far, and its current guess for what follows.
    var onUpdate: ((_ settled: String, _ guess: String) -> Void)?

    private let lock = NSLock()
    private var raw: AsyncStream<Buffer>.Continuation?
    private var analyzer: SpeechAnalyzer?
    private var tasks: [Task<Void, Never>] = []
    private var settled = ""
    private var guess = ""
    private var finished = false

    /// AVAudioPCMBuffer isn't Sendable; each one is made fresh by the recorder and never touched again.
    private struct Buffer: @unchecked Sendable { let pcm: AVAudioPCMBuffer }

    // MARK: - Language

    /// Apple's closest supported match for Murmur's language setting ("en", "fr", "auto"...).
    static func locale(for language: String) async -> Locale? {
        let current = Locale.current
        if language == "auto" || current.language.languageCode?.identifier == language,
           let match = await SpeechTranscriber.supportedLocale(equivalentTo: current) {
            return match
        }
        guard language != "auto" else { return nil }
        return await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: language))
    }

    private static func module(_ locale: Locale) -> SpeechTranscriber {
        // fastResults: guesses come sooner; volatileResults: show the guesses at all.
        SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults, .fastResults],
                          attributeOptions: [])
    }

    static func status(language: String) async -> Status {
        guard SpeechTranscriber.isAvailable, let locale = await locale(for: language) else { return .unsupported }
        switch await AssetInventory.status(forModules: [module(locale)]) {
        case .installed: return .ready
        case .unsupported: return .unsupported
        default: return .needsDownload
        }
    }

    /// Downloads Apple's speech model for this language (macOS keeps it, shared with other apps).
    static func download(language: String, progress: @escaping @Sendable (Double) -> Void) async throws {
        guard let locale = await locale(for: language) else { return }
        guard let request = try await AssetInventory.assetInstallationRequest(supporting: [module(locale)]) else { return }
        let watch = request.progress.observe(\.fractionCompleted) { p, _ in progress(p.fractionCompleted) }
        defer { watch.invalidate() }
        try await request.downloadAndInstall()
    }

    // MARK: - One dictation

    /// Starts at once: audio fed before Apple's model is ready waits in a queue, so no word is lost.
    func start(language: String, vocabulary: [String]) {
        let (rawStream, rawInput) = AsyncStream.makeStream(of: Buffer.self)
        let (stream, input) = AsyncStream.makeStream(of: AnalyzerInput.self)
        lock.lock(); raw = rawInput; lock.unlock()

        let setup = Task { [weak self] in
            guard let locale = await Self.locale(for: language) else { return }
            let module = Self.module(locale)
            let analyzer = SpeechAnalyzer(modules: [module],
                                          options: .init(priority: .userInitiated, modelRetention: .processLifetime))
            guard let self else { return }
            self.lock.withLock { self.analyzer = analyzer }

            let results = Task { [weak self] in
                do {
                    for try await result in module.results {
                        self?.received(String(result.text.characters), final: result.isFinal)
                    }
                } catch {}
            }
            self.lock.withLock { self.tasks.append(results) }

            let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module])
            if !vocabulary.isEmpty {
                let context = AnalysisContext()
                context.contextualStrings[.general] = vocabulary
                try? await analyzer.setContext(context)
            }
            do {
                try await analyzer.prepareToAnalyze(in: format)
                try await analyzer.start(inputSequence: stream)
            } catch {
                NSLog("Murmur: live transcription didn't start: \(error)")
                return
            }
            // Convert the recorder's 16 kHz float audio to the format Apple's model wants.
            var converter: AVAudioConverter?
            for await buffer in rawStream {
                guard let format, buffer.pcm.format != format else { input.yield(AnalyzerInput(buffer: buffer.pcm)); continue }
                if converter == nil { converter = AVAudioConverter(from: buffer.pcm.format, to: format) }
                if let converted = Self.convert(buffer.pcm, with: converter, to: format) { input.yield(AnalyzerInput(buffer: converted)) }
            }
            input.finish()
        }
        lock.lock(); tasks.append(setup); lock.unlock()
    }

    /// From the recorder's audio thread.
    func feed(_ buffer: AVAudioPCMBuffer) {
        lock.lock(); let raw = self.raw; lock.unlock()
        raw?.yield(Buffer(pcm: buffer))
    }

    var parts: (settled: String, guess: String) {
        lock.lock(); defer { lock.unlock() }
        return (settled, guess)
    }

    /// Load Apple's model ahead of the first dictation (it then stays loaded while Murmur runs).
    static func prewarm(language: String) {
        Task.detached(priority: .utility) {
            guard await status(language: language) == .ready, let locale = await locale(for: language) else { return }
            let module = module(locale)
            let analyzer = SpeechAnalyzer(modules: [module], options: .init(priority: .utility, modelRetention: .processLifetime))
            try? await analyzer.prepareToAnalyze(in: await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module]))
            await analyzer.cancelAndFinishNow()
        }
    }

    /// Everything heard so far: the settled text and the current guess.
    var text: String {
        lock.lock(); defer { lock.unlock() }
        return Self.join(settled, guess)
    }

    /// Stop listening now, without waiting for Apple to settle the last words.
    func stop() {
        lock.lock()
        finished = true
        raw?.finish(); raw = nil
        let analyzer = self.analyzer, tasks = self.tasks
        self.analyzer = nil; self.tasks = []
        lock.unlock()
        Task {
            await analyzer?.cancelAndFinishNow()
            tasks.forEach { $0.cancel() }
        }
    }

    /// For tests: let Apple settle every word, then return the text.
    func finish() async -> String {
        let tasks: [Task<Void, Never>] = lock.withLock { raw?.finish(); raw = nil; return self.tasks }
        // The setup task ends once all audio is handed over; then finalize.
        if let setup = tasks.first { await setup.value }
        let (analyzer, all) = lock.withLock { (self.analyzer, self.tasks) }
        try? await analyzer?.finalizeAndFinishThroughEndOfInput()
        for task in all.dropFirst() { await task.value }
        return text
    }

    private func received(_ text: String, final: Bool) {
        lock.lock()
        guard !finished else { lock.unlock(); return }
        if final { settled = Self.join(settled, text); guess = "" } else { guess = text }
        let (s, g) = (settled, guess)
        lock.unlock()
        DispatchQueue.main.async { [weak self] in self?.onUpdate?(s, g) }
    }

    static func join(_ a: String, _ b: String) -> String {
        let b = b.trimmingCharacters(in: .whitespaces)
        if a.isEmpty { return b }
        if b.isEmpty { return a }
        return a.hasSuffix(" ") ? a + b : a + " " + b
    }

    private static func convert(_ buffer: AVAudioPCMBuffer, with converter: AVAudioConverter?, to format: AVAudioFormat) -> AVAudioPCMBuffer? {
        guard let converter else { return nil }
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * format.sampleRate / buffer.format.sampleRate) + 32
        guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return nil }
        var fed = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if fed { status.pointee = .noDataNow; return nil }
            fed = true
            status.pointee = .haveData
            return buffer
        }
        return error == nil && out.frameLength > 0 ? out : nil
    }
}
