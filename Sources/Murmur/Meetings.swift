import AVFoundation
import Foundation

/// One recorded call. Saved as ~/Library/Application Support/Murmur/Meetings/<id>/meeting.json,
/// with the audio of each side next to it (you.m4a, them.m4a) when "Keep meeting audio" is on.
struct Meeting: Codable, Identifiable, Hashable {
    /// "WhatsApp call · 17 Dec 2026 at 17:21", until the notes model names it.
    static func defaultTitle(app: String?, startedAt: Date) -> String {
        "\(app.map(callName) ?? "Meeting") · \(startedAt.formatted(date: .abbreviated, time: .shortened))"
    }

    /// "Zoom" -> "Zoom call", but "WhatsApp call", "Google Meet" and "Slack huddle" stay as they are.
    static func callName(_ app: String) -> String {
        let lower = app.lowercased()
        let done = ["call", "meeting", "meet", "huddle"].contains { lower.hasSuffix($0) }
        return done ? app : "\(app) call"
    }

    enum Status: String, Codable { case recording, transcribing, summarizing, done, failed }

    var id = UUID()
    var title: String
    /// The app the call was in, e.g. "Google Meet" or "Zoom".
    var app: String?
    var startedAt = Date()
    var endedAt: Date?
    var status: Status = .recording
    var segments: [MeetingSegment] = []
    /// AI meeting notes in Markdown (empty until summarized, or if no AI model is installed).
    var summary = ""
    /// The user's own notes.
    var notes = ""
    var summaryModel: String?
    var problem: String?

    var duration: TimeInterval { (endedAt ?? Date()).timeIntervalSince(startedAt) }
    var folder: URL { MeetingStore.folder.appendingPathComponent(id.uuidString, isDirectory: true) }

    /// Transcript as plain text with speaker labels, for the AI model and for copying.
    var transcriptText: String {
        segments.map { "[\(Self.clock($0.start))] \($0.speaker.label): \($0.text)" }.joined(separator: "\n")
    }

    /// Segments in time order, with "You" lines that only echo "Them" removed.
    static func sortedWithoutEcho(_ segments: [MeetingSegment]) -> [MeetingSegment] {
        MeetingRecorder.removeEcho(segments.sorted { $0.start < $1.start })
    }

    var markdown: String {
        var md = "# \(title)\n\n_\(startedAt.formatted(date: .complete, time: .shortened))"
        if let app { md += " · \(app)" }
        md += " · \(Self.clock(duration))_\n\n"
        if !summary.isEmpty { md += summary + "\n\n" }
        if !notes.isEmpty { md += "## My notes\n\n\(notes)\n\n" }
        md += "## Transcript\n\n" + segments.map { "**\($0.speaker.label)** (\(Self.clock($0.start))): \($0.text)" }.joined(separator: "\n\n")
        return md
    }

    static func clock(_ seconds: Double) -> String {
        let s = Int(seconds.rounded())
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
}

struct MeetingSegment: Codable, Hashable, Identifiable {
    enum Speaker: String, Codable {
        case you, them
        var label: String { self == .you ? "You" : "Them" }
    }
    var id = UUID()
    var speaker: Speaker
    var start: Double
    var end: Double
    var text: String
}

/// All meetings, newest first. Each lives in its own folder, so one damaged file can't lose the rest.
final class MeetingStore: ObservableObject {
    static let folder: URL = {
        let url = Settings.folder.appendingPathComponent("Meetings", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    @Published private(set) var meetings: [Meeting] = []

    init() {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let folders = (try? FileManager.default.contentsOfDirectory(at: Self.folder, includingPropertiesForKeys: nil)) ?? []
        meetings = folders.compactMap { (folder: URL) -> Meeting? in
            guard let data = try? Data(contentsOf: folder.appendingPathComponent("meeting.json")) else { return nil }
            return try? decoder.decode(Meeting.self, from: data)
        }
        .map { (m: Meeting) -> Meeting in
            // A meeting left "in progress" means Murmur quit mid-call; keep what was transcribed.
            var m = m
            // Older notes models titled every meeting "Meeting Summary"; show the app and time instead.
            m.title = m.title.replacingOccurrences(of: " call call · ", with: " call · ")
            if MeetingNotes.isGeneric(m.title) { m.title = Meeting.defaultTitle(app: m.app, startedAt: m.startedAt) }
            if m.status != .done && m.status != .failed {
                m.status = m.segments.isEmpty ? .failed : .done
                if m.endedAt == nil { m.endedAt = m.startedAt.addingTimeInterval(m.segments.last?.end ?? 0) }
                if m.segments.isEmpty { m.problem = "Murmur quit before anything was transcribed." }
            }
            return m
        }
        .sorted { $0.startedAt > $1.startedAt }
    }

    func meeting(_ id: UUID?) -> Meeting? { meetings.first { $0.id == id } }

    /// Insert or replace, then save to disk in the background.
    func update(_ meeting: Meeting) {
        if let i = meetings.firstIndex(where: { $0.id == meeting.id }) { meetings[i] = meeting }
        else { meetings.insert(meeting, at: 0) }
        save(meeting)
    }

    func edit(_ id: UUID, _ change: (inout Meeting) -> Void) {
        guard var m = meeting(id) else { return }
        change(&m)
        update(m)
    }

    func delete(_ id: UUID) {
        guard let m = meeting(id) else { return }
        meetings.removeAll { $0.id == id }
        io.async { try? FileManager.default.removeItem(at: m.folder) } // after any save still queued

    }

    private let io = DispatchQueue(label: "murmur.meetings.io", qos: .utility)

    /// Waits until every change is on disk (before quitting).
    func flush() { io.sync {} }

    private func save(_ meeting: Meeting) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        // One queue, in order: an older copy of a meeting can never overwrite a newer one.
        io.async {
            try? FileManager.default.createDirectory(at: meeting.folder, withIntermediateDirectories: true)
            if let data = try? encoder.encode(meeting) {
                try? data.write(to: meeting.folder.appendingPathComponent("meeting.json"), options: .atomic)
            }
        }
    }
}

/// One side of the call (your mic, or the Mac's audio). Collects 16 kHz audio from a capture thread,
/// hands finished stretches of speech to Whisper at pauses, and saves the audio as AAC.
final class Channel {
    let speaker: MeetingSegment.Speaker
    private let lock = NSLock()
    private var pending: [Float] = []
    /// Position of pending[0], in samples from the start of the meeting.
    private var base = 0
    private var file: AVAudioFile?
    private let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: AudioRecorder.sampleRate,
                                       channels: 1, interleaved: false)!
    private(set) var lastText = ""
    private(set) var heardSomething = false

    init(speaker: MeetingSegment.Speaker, saveTo url: URL?) {
        self.speaker = speaker
        if let url {
            let settings: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: AudioRecorder.sampleRate,
                                           AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 32_000]
            file = try? AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        }
    }

    func append(_ samples: [Float]) {
        lock.lock()
        pending.append(contentsOf: samples)
        lock.unlock()
        if let file, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)) {
            buffer.frameLength = AVAudioFrameCount(samples.count)
            samples.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
            try? file.write(from: buffer)
        }
    }

    /// The next finished piece and where it starts (seconds), or nil to keep listening.
    /// With `flush`, whatever is left.
    func takePiece(flush: Bool) -> (audio: [Float], offset: Double)? {
        lock.lock(); defer { lock.unlock() }
        let cut = flush ? (pending.isEmpty ? nil : pending.count)
                        : AudioRecorder.cutPoint(in: pending, from: 0, minimumPiece: 20, force: 30, pause: 0.5)
        guard let cut else { return nil }
        let piece = Array(pending[..<cut])
        pending.removeFirst(cut)
        let offset = Double(base) / AudioRecorder.sampleRate
        base += cut
        return (piece, offset)
    }

    func remember(_ text: String) {
        guard !text.isEmpty else { return }
        heardSomething = true
        lastText = String((lastText + " " + text).suffix(300))
    }

    func close() { file = nil } // finishes the .m4a file
}

/// Streams the microphone as 16 kHz mono, separately from dictation's recorder.
/// Your microphone during a meeting, as 16 kHz mono.
///
/// While a call app (WhatsApp, FaceTime, Zoom...) holds the mic in Apple's voice-processing mode,
/// macOS can give a plain recording nothing but silence. So by default the mic is read through
/// MurmurMic, a small helper bundled with Murmur that opens it in voice-processing mode too (and so
/// also drops the other person's voice coming out of the speakers). It has to be its own process:
/// voice processing inside Murmur stops Murmur hearing the Mac's audio. If the helper is missing or
/// fails, Murmur records the mic directly, as before.
final class MicStream {
    var onSamples: (([Float]) -> Void)?
    /// Called once, on the main thread, when the mic has given nothing but exact silence for a while.
    var onSilent: (() -> Void)?
    /// Whether the voice-processing helper is the one recording.
    private(set) var usingHelper = false
    private(set) var wentSilent = false

    private var engine: AVAudioEngine?
    private var converter: AVAudioConverter?
    private let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: AudioRecorder.sampleRate,
                                       channels: 1, interleaved: false)!
    private var helper: Process?
    private var helperInput: Pipe?
    private var helperRestarts = 0
    private var lastRestart = Date.distantPast
    private var watchdog: Timer?
    private var configObserver: NSObjectProtocol?
    private var stopped = false
    private var startedAt = Date()
    private let lock = NSLock()
    private var delivered = 0          // samples handed on so far
    private var lastSamplesAt = Date()
    private var silentRun = 0          // exact-zero samples in a row

    static var helperURL: URL? {
        guard let url = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("MurmurMic"),
              FileManager.default.isExecutableFile(atPath: url.path) else { return nil }
        return url
    }

    func start(useHelper: Bool = true) throws {
        stopped = false
        startedAt = Date()
        lastSamplesAt = startedAt
        helperRestarts = 0
        if !(useHelper && startHelper()) { try startDirect() }
        // The microphone can stop mid-call (another app changes its settings, a headset is plugged in...).
        // If nothing arrives for a few seconds, start it again.
        watchdog = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.checkFlowing() }
    }

    func stop() {
        stopped = true
        watchdog?.invalidate()
        watchdog = nil
        stopHelper()
        stopDirect()
    }

    private func stopHelper() {
        if let helper {
            try? helperInput?.fileHandleForWriting.close()   // the helper quits when its input closes
            if helper.isRunning {
                helper.terminate()
                let pid = helper.processIdentifier
                DispatchQueue.global().asyncAfter(deadline: .now() + 1) {   // a hung helper ignores SIGTERM
                    if helper.isRunning { kill(pid, SIGKILL) }
                }
            }
        }
        helper = nil
        helperInput = nil
    }

    private func stopDirect() {
        if let configObserver { NotificationCenter.default.removeObserver(configObserver) }
        configObserver = nil
        if let engine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        engine = nil
    }

    private func checkFlowing() {
        guard !stopped else { return }
        lock.lock(); let quiet = Date().timeIntervalSince(lastSamplesAt); lock.unlock()
        guard quiet > 4 else { return }
        NSLog("Murmur: no microphone audio for %.0f s; restarting it", quiet)
        lock.lock(); lastSamplesAt = Date(); lock.unlock()   // give the restart time to begin
        restart()
    }

    /// Starts the microphone again: the helper (a few times), then the direct way.
    private func restart() {
        guard !stopped else { return }
        stopHelper()
        stopDirect()
        if Date().timeIntervalSince(lastRestart) > 60 { helperRestarts = 0 }   // count only restarts close together
        lastRestart = Date()
        helperRestarts += 1
        if helperRestarts <= 5, startHelper() { return }
        usingHelper = false
        do { try startDirect() } catch { NSLog("Murmur: microphone restart failed: %@", error.localizedDescription) }
    }

    /// Hands samples on, first padding with silence for any startup delay so "You" stays in step with
    /// "Them", and watches for a mic that gives exact zeros.
    private func deliver(_ samples: [Float]) {
        guard !samples.isEmpty else { return }
        lock.lock()
        var out = samples
        lastSamplesAt = Date()
        // Fill a startup delay or a gap (a restart) with silence, keeping "You" in step with "Them".
        let due = Int(Date().timeIntervalSince(startedAt) * target.sampleRate) - samples.count
        if due - delivered > (delivered == 0 ? 0 : Int(target.sampleRate)) {
            out = [Float](repeating: 0, count: due - delivered) + samples
        }
        delivered += out.count
        var silentNow = false
        if samples.contains(where: { $0 != 0 }) { silentRun = 0 } else {
            silentRun += samples.count
            if !wentSilent, silentRun >= Int(target.sampleRate * 12) { wentSilent = true; silentNow = true }
        }
        lock.unlock()
        onSamples?(out)
        if silentNow { DispatchQueue.main.async { self.onSilent?() } }
    }

    private func startHelper() -> Bool {
        guard let url = Self.helperURL else { return false }
        let process = Process()
        process.executableURL = url
        let input = Pipe(), output = Pipe(), errors = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors

        var leftover = Data()
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard let self, !data.isEmpty else { handle.readabilityHandler = nil; return }
            leftover.append(data)
            let whole = leftover.count / 4 * 4
            guard whole > 0 else { return }
            let samples = leftover.prefix(whole).withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
            leftover.removeFirst(whole)
            self.deliver(samples)
        }
        errors.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty else { handle.readabilityHandler = nil; return }
            if let text = String(data: data, encoding: .utf8) {
                NSLog("Murmur mic helper: %@", text.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }
        process.terminationHandler = { [weak self] p in
            DispatchQueue.main.async {
                guard let self, !self.stopped, self.helper === p else { return }
                NSLog("Murmur: mic helper exited (%d); starting the mic again", p.terminationStatus)
                self.helper = nil
                self.helperInput = nil
                self.restart()
            }
        }
        do { try process.run() } catch {
            NSLog("Murmur: couldn't start the mic helper: %@", error.localizedDescription)
            return false
        }
        helper = process
        helperInput = input
        usingHelper = true
        return true
    }

    private func startDirect() throws {
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0 else { throw NSError(domain: "Murmur", code: 1, userInfo: [NSLocalizedDescriptionKey: "No microphone found"]) }
        let converter = AVAudioConverter(from: format, to: target)
        self.converter = converter
        let target = self.target
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { [weak self] buffer, _ in
            guard let self, let converter else { return }
            let capacity = AVAudioFrameCount(Double(buffer.frameLength) * target.sampleRate / format.sampleRate) + 32
            guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return }
            var fed = false
            var error: NSError?
            converter.convert(to: out, error: &error) { _, status in
                if fed { status.pointee = .noDataNow; return nil }
                fed = true; status.pointee = .haveData; return buffer
            }
            guard error == nil, let data = out.floatChannelData?[0], out.frameLength > 0 else { return }
            self.deliver(Array(UnsafeBufferPointer(start: data, count: Int(out.frameLength))))
        }
        engine.prepare()
        try engine.start()
        self.engine = engine
        usingHelper = false
        // macOS stops the engine when the mic's settings change; the watchdog then restarts it,
        // but restarting at once loses less.
        configObserver = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine,
                                                                queue: .main) { [weak self] _ in
            guard let self, !self.stopped else { return }
            NSLog("Murmur: microphone settings changed; restarting it")
            self.stopDirect()
            do { try self.startDirect() } catch { NSLog("Murmur: microphone restart failed: %@", error.localizedDescription) }
        }
    }
}

/// Records a call: your microphone ("You") and the Mac's audio ("Them") as two separate channels,
/// transcribed piece by piece while the call goes on, so notes are ready soon after it ends.
final class MeetingRecorder: ObservableObject {
    @Published private(set) var current: UUID?
    @Published private(set) var startedAt: Date?
    /// True when the Mac's audio couldn't be recorded (only your side is transcribed).
    @Published private(set) var micOnly = false
    /// Called on the main thread if your microphone gives only silence during a meeting.
    var onMicSilent: (() -> Void)?
    private var micWentSilent = false

    private let store: MeetingStore
    private let transcriber: Transcriber
    private var settings: () -> Settings
    private var mic: MicStream?
    private var system: AnyObject?
    private var channels: [Channel] = []
    private var timer: Timer?
    private var inFlight = 0
    private var stopping = false
    private var onFinished: ((UUID) -> Void)?

    var isRecording: Bool { current != nil }

    init(store: MeetingStore, transcriber: Transcriber, settings: @escaping () -> Settings) {
        self.store = store
        self.transcriber = transcriber
        self.settings = settings
    }

    /// Starts recording. `app` is the meeting app's name when Murmur detected the call.
    func start(app: String?) throws {
        guard current == nil else { return }
        let settings = settings()
        var meeting = Meeting(title: "", app: app)
        meeting.title = Meeting.defaultTitle(app: app, startedAt: meeting.startedAt)
        try? FileManager.default.createDirectory(at: meeting.folder, withIntermediateDirectories: true)

        let you = Channel(speaker: .you, saveTo: settings.keepMeetingAudio ? meeting.folder.appendingPathComponent("you.m4a") : nil)
        let them = Channel(speaker: .them, saveTo: settings.keepMeetingAudio ? meeting.folder.appendingPathComponent("them.m4a") : nil)

        let mic = MicStream()
        mic.onSamples = { you.append($0) }
        micWentSilent = false
        mic.onSilent = { [weak self] in
            guard let self, self.isRecording, !self.stopping else { return }
            self.micWentSilent = true
            self.onMicSilent?()
        }
        try mic.start()
        self.mic = mic

        micOnly = true
        if #available(macOS 14.2, *) {
            let tap = SystemAudioTap()
            tap.onSamples = { them.append($0) }
            do { try tap.start(); system = tap; micOnly = false }
            catch { NSLog("Murmur: %@", error.localizedDescription) }
        }

        channels = [you, them]
        current = meeting.id
        startedAt = meeting.startedAt
        stopping = false
        store.update(meeting)
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.sendPieces(flush: false) }
    }

    /// Stops recording; transcribes what's left, then calls `finished` (on the main thread).
    func stop(finished: @escaping (UUID) -> Void) {
        guard let id = current, !stopping else { return }
        stopping = true
        timer?.invalidate()
        mic?.stop(); mic = nil
        if #available(macOS 14.2, *) { (system as? SystemAudioTap)?.stop() }
        system = nil
        onFinished = finished
        store.edit(id) { $0.endedAt = Date(); $0.status = .transcribing }
        sendPieces(flush: true)
        channels.forEach { $0.close() }
        checkDone()
    }

    private func sendPieces(flush: Bool) {
        guard let id = current else { return }
        let settings = settings()
        for channel in channels {
            while let piece = channel.takePiece(flush: flush) {
                inFlight += 1
                transcriber.transcribeTimed(piece.audio, language: settings.language, vocabulary: settings.vocabulary,
                                            previousText: channel.lastText) { [weak self] parts in
                    DispatchQueue.main.async {
                        guard let self else { return }
                        self.inFlight -= 1
                        let segments = parts.map {
                            MeetingSegment(speaker: channel.speaker, start: piece.offset + $0.start, end: piece.offset + $0.end, text: $0.text)
                        }
                        channel.remember(parts.map(\.text).joined(separator: " "))
                        if !segments.isEmpty {
                            self.store.edit(id) { m in
                                m.segments.append(contentsOf: segments)
                                m.segments.sort { $0.start < $1.start }
                            }
                        }
                        self.checkDone()
                    }
                }
                if !flush { break }
            }
        }
    }

    private func checkDone() {
        guard stopping, inFlight == 0, let id = current else { return }
        store.edit(id) { m in
            m.segments = Self.removeEcho(m.segments)
            if m.segments.isEmpty {
                m.status = .failed
                m.problem = self.micOnly ? "Nothing was heard. Murmur couldn't record the Mac's audio, so only your microphone was used."
                                         : "Nothing was heard during this recording."
            } else if self.micWentSilent, !m.segments.contains(where: { $0.speaker == .you }) {
                m.problem = "Your microphone gave only silence, so only the other side was recorded. Another app may have been holding the microphone."
            }
        }
        current = nil
        startedAt = nil
        channels = []
        let done = onFinished
        onFinished = nil
        done?(id)
    }

    /// On speakers, your mic also hears the other people. Drop "You" lines that repeat what
    /// "Them" said at about the same time, so their words aren't put in your mouth.
    static func removeEcho(_ segments: [MeetingSegment]) -> [MeetingSegment] {
        func words(_ s: String) -> Set<String> {
            Set(s.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.count > 2 })
        }
        let theirs = segments.filter { $0.speaker == .them }
        return segments.filter { seg in
            guard seg.speaker == .you else { return true }
            let mine = words(seg.text)
            guard mine.count >= 3 else { return true }
            // Whisper may join two of their sentences into one line on your side (or split one),
            // so compare against everything they said around the same time.
            let nearby = theirs.filter { $0.end > seg.start - 8 && $0.start < seg.end + 8 }
                .reduce(into: Set<String>()) { $0.formUnion(words($1.text)) }
            return Double(mine.intersection(nearby).count) / Double(mine.count) < 0.6
        }
    }
}
