import AVFoundation

/// Records the default microphone into 16 kHz mono Float32, which is what Whisper wants.
final class AudioRecorder {
    static let sampleRate: Double = 16_000

    private let engine = AVAudioEngine()
    private let lock = NSLock()
    private var samples: [Float] = []
    private var converter: AVAudioConverter?
    private(set) var isRecording = false
    /// Gets each stretch of audio (16 kHz mono) as it's recorded, on the audio thread. Used by live typing.
    var onBuffer: ((AVAudioPCMBuffer) -> Void)? {
        get { lock.lock(); defer { lock.unlock() }; return _onBuffer }
        set { lock.lock(); _onBuffer = newValue; lock.unlock() }
    }
    private var _onBuffer: ((AVAudioPCMBuffer) -> Void)?
    /// Latest input loudness, 0...1, for the on-screen level meter.
    private(set) var level: Float = 0

    private let targetFormat = AVAudioFormat(
        commonFormat: .pcmFormatFloat32, sampleRate: AudioRecorder.sampleRate, channels: 1, interleaved: false
    )!

    static func requestPermission(_ done: @escaping (Bool) -> Void) {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: done(true)
        case .notDetermined: AVCaptureDevice.requestAccess(for: .audio) { ok in DispatchQueue.main.async { done(ok) } }
        default: done(false)
        }
    }

    func start() throws {
        guard !isRecording else { return }
        lock.lock(); samples.removeAll(keepingCapacity: true); lock.unlock()

        let input = engine.inputNode
        let inputFormat = input.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0 else { throw NSError(domain: "Murmur", code: 1, userInfo: [NSLocalizedDescriptionKey: "No microphone found"]) }
        converter = AVAudioConverter(from: inputFormat, to: targetFormat)

        input.installTap(onBus: 0, bufferSize: 1024, format: inputFormat) { [weak self] buffer, _ in
            self?.append(buffer)
        }
        engine.prepare()
        try engine.start()
        isRecording = true
    }

    /// Stops and returns everything recorded since `start()`.
    func stop() -> [Float] {
        guard isRecording else { return [] }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        onBuffer = nil
        isRecording = false
        level = 0
        lock.lock(); defer { lock.unlock() }
        return samples
    }

    /// How many samples have been recorded so far.
    var sampleCount: Int { lock.lock(); defer { lock.unlock() }; return samples.count }

    /// A copy of the recording between two sample positions.
    func slice(_ range: Range<Int>) -> [Float] {
        lock.lock(); defer { lock.unlock() }
        let r = range.clamped(to: 0..<samples.count)
        return Array(samples[r])
    }

    /// Where to cut the recording so far into a finished piece, or nil to keep waiting.
    /// Cuts in the middle of a pause, so no word is split. Searches back from the end,
    /// but never before `from`. If there's no pause after `force` seconds, cuts at the
    /// quietest moment of the last 5 seconds.
    func cutPoint(from: Int, minimumPiece: Double = 12, force: Double = 28, pause: Double = 0.4) -> Int? {
        lock.lock(); defer { lock.unlock() }
        return Self.cutPoint(in: samples, from: from, minimumPiece: minimumPiece, force: force, pause: pause)
    }

    static func cutPoint(in samples: [Float], from: Int, minimumPiece: Double = 12, force: Double = 28, pause: Double = 0.4) -> Int? {
        let rate = Int(Self.sampleRate)
        let end = samples.count
        guard end - from >= Int(minimumPiece * Double(rate)) else { return nil }

        let window = rate / 20 // 50 ms
        func loudness(_ start: Int) -> Float {
            var sum: Float = 0
            for i in start..<(start + window) { sum += samples[i] * samples[i] }
            return (sum / Float(window)).squareRoot()
        }
        // A pause is "close to the room's background noise", not a fixed level: real microphones
        // pick up hum and hiss that a fixed threshold mistakes for speech. The background level
        // is the quietest 5% of the recording so far.
        var levels: [Float] = []
        var w = 0
        while w + window <= end { levels.append(loudness(w)); w += window }
        let floor = levels.sorted()[levels.count / 20]
        let quiet = max(0.004, min(0.05, floor * 2.5))

        let needed = Int(pause * 20) // windows of quiet in a row
        var quietRun = 0
        var start = end - window
        let earliest = max(from + Int(minimumPiece * Double(rate)) / 2, end - 3 * rate)
        while start >= earliest {
            if loudness(start) < quiet {
                quietRun += 1
                if quietRun >= needed { return start + (needed * window) / 2 }
            } else {
                quietRun = 0
            }
            start -= window
        }
        guard end - from >= Int(force * Double(rate)) else { return nil }
        // No pause yet: cut in the middle of the quietest 200 ms in the last 5 s,
        // so the cut lands between words rather than inside one.
        var best = end - window
        var bestLevel = Float.greatestFiniteMagnitude
        var s = end - 4 * window
        while s >= max(from, end - 5 * rate) {
            let l = loudness(s) + loudness(s + window) + loudness(s + 2 * window) + loudness(s + 3 * window)
            if l < bestLevel { bestLevel = l; best = s + 2 * window }
            s -= window
        }
        return best
    }

    private func append(_ buffer: AVAudioPCMBuffer) {
        guard let converter else { return }
        let ratio = targetFormat.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 32
        guard let out = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: capacity) else { return }

        var fed = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if fed { status.pointee = .noDataNow; return nil }
            fed = true
            status.pointee = .haveData
            return buffer
        }
        guard error == nil, let data = out.floatChannelData?[0] else { return }
        let chunk = UnsafeBufferPointer(start: data, count: Int(out.frameLength))

        var sum: Float = 0
        for s in chunk { sum += s * s }
        let rms = chunk.isEmpty ? 0 : (sum / Float(chunk.count)).squareRoot()

        lock.lock()
        samples.append(contentsOf: chunk)
        let listener = _onBuffer
        lock.unlock()
        listener?(out)
        level = Self.meterLevel(rms)
    }

    /// Loudness for the level meter, on a decibel scale like hearing: −50 dB (room hush) is 0,
    /// −14 dB (talking close to the mic) is 1.
    static func meterLevel(_ rms: Float) -> Float {
        guard rms > 0 else { return 0 }
        return max(0, min(1, (20 * log10(rms) + 50) / 36))
    }
}

extension AudioRecorder {
    /// Save a dictation as a 16 kHz mono WAV in the recordings folder, keeping only the newest `keep`.
    static func saveRecording(_ samples: [Float], keep: Int) {
        guard keep > 0, !samples.isEmpty else { return }
        DispatchQueue.global(qos: .utility).async {
            let folder = Settings.recordingsFolder
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
            let url = folder.appendingPathComponent(formatter.string(from: Date()) + ".wav")
            var data = Data()
            func put<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
            let bytes = UInt32(samples.count * 2)
            data.append(contentsOf: Array("RIFF".utf8)); put(36 + bytes)
            data.append(contentsOf: Array("WAVEfmt ".utf8)); put(UInt32(16)); put(UInt16(1)); put(UInt16(1))
            put(UInt32(sampleRate)); put(UInt32(sampleRate * 2)); put(UInt16(2)); put(UInt16(16))
            data.append(contentsOf: Array("data".utf8)); put(bytes)
            for s in samples { put(Int16(max(-1, min(1, s)) * 32767)) }
            try? data.write(to: url)
            let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            for old in files.filter({ $0.pathExtension == "wav" }).sorted(by: { $0.lastPathComponent > $1.lastPathComponent }).dropFirst(keep) {
                try? FileManager.default.removeItem(at: old)
            }
        }
    }
}
