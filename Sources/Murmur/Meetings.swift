import AVFoundation
import Foundation

/// One recorded call. Saved as ~/Library/Application Support/Murmur/Meetings/<id>/meeting.json,
/// with the audio of each side next to it (you.m4a, them.m4a) when "Keep meeting audio" is on.
struct Meeting: Codable, Identifiable, Hashable {
    /// "WhatsApp call · 17 Dec 2026 at 17:21", until the notes model names it.
    static func defaultTitle(app: String?, startedAt: Date) -> String {
        let name = app.map { app -> String in
            let lower = app.lowercased()
            return lower.hasSuffix("call") || lower.hasSuffix("meeting") || lower.hasSuffix("meet") ? app : "\(app) call"
        } ?? "Meeting"
        return "\(name) · \(startedAt.formatted(date: .abbreviated, time: .shortened))"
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
private final class MicStream {
    var onSamples: (([Float]) -> Void)?
    private let engine = AVAudioEngine()
    private var converter: AVAudioConverter?
    private let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: AudioRecorder.sampleRate,
                                       channels: 1, interleaved: false)!

    func start() throws {
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0 else { throw NSError(domain: "Murmur", code: 1, userInfo: [NSLocalizedDescriptionKey: "No microphone found"]) }
        converter = AVAudioConverter(from: format, to: target)
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { [weak self] buffer, _ in
            guard let self, let converter = self.converter else { return }
            let capacity = AVAudioFrameCount(Double(buffer.frameLength) * self.target.sampleRate / format.sampleRate) + 32
            guard let out = AVAudioPCMBuffer(pcmFormat: self.target, frameCapacity: capacity) else { return }
            var fed = false
            var error: NSError?
            converter.convert(to: out, error: &error) { _, status in
                if fed { status.pointee = .noDataNow; return nil }
                fed = true; status.pointee = .haveData; return buffer
            }
            guard error == nil, let data = out.floatChannelData?[0], out.frameLength > 0 else { return }
            self.onSamples?(Array(UnsafeBufferPointer(start: data, count: Int(out.frameLength))))
        }
        engine.prepare()
        try engine.start()
    }

    func stop() {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
    }
}

/// Records a call: your microphone ("You") and the Mac's audio ("Them") as two separate channels,
/// transcribed piece by piece while the call goes on, so notes are ready soon after it ends.
final class MeetingRecorder: ObservableObject {
    @Published private(set) var current: UUID?
    @Published private(set) var startedAt: Date?
    /// True when the Mac's audio couldn't be recorded (only your side is transcribed).
    @Published private(set) var micOnly = false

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
