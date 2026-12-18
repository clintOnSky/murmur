import AppKit
import SwiftUI
import AVFoundation

/// `Murmur --selftest file.wav ...` plays each recording through the real pipeline at
/// real-time speed (as if someone were talking) and reports how long after "letting go"
/// the text is ready. Used to measure speed without holding Fn.
enum SelfTest {
    static func run(_ paths: [String]) {
        let settings = Settings.load()
        let transcriber = Transcriber()
        let env = ProcessInfo.processInfo.environment
        transcriber.fitAudioContext = env["MURMUR_FITCTX"] == "1"
        let chunking = env["MURMUR_NOCHUNK"] != "1"
        let loaded = DispatchSemaphore(value: 0)
        let started = Date()
        transcriber.load(model: settings.modelURL) { error in
            if let error { print("load failed: \(error)") }
            loaded.signal()
        }
        waitPumpingMain(loaded)
        print(String(format: "model: %@ (loaded in %.1fs), language: %@, cleanup: %@",
                     settings.whisperModel, Date().timeIntervalSince(started), settings.language, settings.cleanup))

        for path in paths {
            guard let audio = read(path) else { print("can't read \(path)"); continue }
            let rate = Int(AudioRecorder.sampleRate)
            let session = TranscriptSession()
            var sent = 0, pieces = 0
            var heard = 0
            // As the app does when you press the shortcut.
            transcriber.warmUp()
            if settings.useAI { Cleanup.prepareModel(settings) }
            // Feed the audio in 0.3 s steps, in real time.
            while heard < audio.count {
                heard = min(audio.count, heard + rate * 3 / 10)
                if chunking, let cut = AudioRecorder.cutPoint(in: Array(audio[0..<heard]), from: sent) {
                    transcriber.enqueue(Array(audio[sent..<cut]), into: session, language: settings.language, vocabulary: settings.vocabulary)
                    print(String(format: "  cut at %.1fs", Double(cut) / Double(rate)))
                    sent = cut; pieces += 1
                }
                Thread.sleep(forTimeInterval: 0.3)
            }
            let released = Date()
            if sent < audio.count {
                transcriber.enqueue(Array(audio[sent...]), into: session, language: settings.language, vocabulary: settings.vocabulary)
                pieces += 1
            }
            let done = DispatchSemaphore(value: 0)
            var raw = ""
            transcriber.finish(session) { raw = $0; done.signal() }
            waitPumpingMain(done)
            let latency = Date().timeIntervalSince(released)
            var cleaned = RuleCleaner.clean(raw, style: "neutral")
            let polishStarted = Date()
            if settings.useAI {
                let polished = DispatchSemaphore(value: 0)
                Cleanup.polish(cleaned, settings: settings, appName: nil, bundleID: nil) { text, _ in cleaned = text; polished.signal() }
                waitPumpingMain(polished)
            }
            print(String(format: "\n%@: %.1fs of speech in %d piece(s) -> whisper done %.2fs after release, cleanup +%.2fs",
                         (path as NSString).lastPathComponent, Double(audio.count) / Double(rate), pieces, latency,
                         Date().timeIntervalSince(polishStarted)))
            let speech = Transcriber.speechSeconds(audio)
            let typed = speech >= Transcriber.minimumSpeech && !Transcriber.isPhantom(raw, speech: speech)
            print(String(format: "  speech:  %.2fs -> %@", speech, typed ? "typed" : "nothing typed"))
            print("  heard:   \(raw)")
            print("  cleaned: \(cleaned)")
        }
    }

    /// `Murmur --meetingtest you.wav them.wav` runs a pretend call through the meeting pipeline:
    /// both sides chunked at pauses, transcribed with timestamps, echo removed, then notes written
    /// by the local model. Prints the transcript, the notes and the timings. Saves nothing.
    static func meeting(you youPath: String, them themPath: String) {
        let settings = Settings.load()
        let transcriber = Transcriber()
        let loaded = DispatchSemaphore(value: 0)
        transcriber.load(model: settings.modelURL) { error in
            if let error { print("load failed: \(error)") }
            loaded.signal()
        }
        waitPumpingMain(loaded)
        guard let you = read(youPath), let them = read(themPath) else { print("can't read the audio"); return }
        let rate = Int(AudioRecorder.sampleRate)
        print(String(format: "you: %.0fs, them: %.0fs", Double(you.count) / Double(rate), Double(them.count) / Double(rate)))

        var meeting = Meeting(title: "Test call", app: "Test")
        let started = Date()
        var segments: [MeetingSegment] = []
        let lock = NSLock()
        let group = DispatchGroup()
        for (speaker, audio) in [(MeetingSegment.Speaker.you, you), (.them, them)] {
            let channel = Channel(speaker: speaker, saveTo: nil)
            var fed = 0
            func send(flush: Bool) {
                while let piece = channel.takePiece(flush: flush) {
                    print(String(format: "  %@ piece at %.1fs, %.1fs long", speaker.label, piece.offset, Double(piece.audio.count) / Double(rate)))
                    group.enter()
                    let previous = channel.lastText
                    transcriber.transcribeTimed(piece.audio, language: settings.language, vocabulary: settings.vocabulary,
                                                previousText: previous) { parts in
                        lock.lock()
                        segments += parts.map { MeetingSegment(speaker: speaker, start: piece.offset + $0.start, end: piece.offset + $0.end, text: $0.text) }
                        lock.unlock()
                        channel.remember(parts.map(\.text).joined(separator: " "))
                        group.leave()
                    }
                    if !flush { break }
                }
            }
            while fed < audio.count {
                let next = min(audio.count, fed + rate)
                channel.append(Array(audio[fed..<next]))
                fed = next
                send(flush: false)
            }
            send(flush: true)
        }
        let done = DispatchSemaphore(value: 0)
        group.notify(queue: .global()) { done.signal() }
        waitPumpingMain(done)
        meeting.segments = Meeting.sortedWithoutEcho(segments)
        print(String(format: "\ntranscribed in %.1fs, %d lines (%d before echo removal)\n", Date().timeIntervalSince(started),
                     meeting.segments.count, segments.count))
        print(meeting.transcriptText)

        let models = DispatchSemaphore(value: 0)
        AIModels.refresh(settings) { models.signal() }
        waitPumpingMain(models)
        guard let model = MeetingNotes.model(settings, installed: AIModels.installed) else { print("\nno Ollama model for notes"); return }
        print("\nwriting notes with \(model)…")
        let notesStarted = Date()
        let written = DispatchSemaphore(value: 0)
        MeetingNotes.write(for: meeting, settings: settings, model: model) { result in
            switch result {
            case .success(let notes):
                print("title: \(notes.title)\n\(notes.notes)")
                if ProcessInfo.processInfo.environment["MURMUR_SAVE"] == "1" {
                    meeting.title = notes.title
                    meeting.summary = notes.notes
                    meeting.summaryModel = model
                    meeting.status = .done
                    meeting.endedAt = meeting.startedAt.addingTimeInterval(Double(you.count) / Double(rate))
                    let store = MeetingStore()
                    store.update(meeting)
                    store.flush()
                    print("saved to \(meeting.folder.path)")
                }
            case .failure(let error): print("failed: \(error)")
            }
            written.signal()
        }
        waitPumpingMain(written)
        print(String(format: "\nnotes took %.1fs", Date().timeIntervalSince(notesStarted)))
    }

    /// `Murmur --livetest a.wav ...` plays each recording into Apple's live recognizer in real time and
    /// prints what the live preview shows as it goes (settled words, then the guess in brackets).
    /// `--overlaydemo a.wav` also shows it in the floating bar, as during a dictation.
    static func live(_ paths: [String], overlay: OverlayController? = nil) {
        guard #available(macOS 26.0, *) else { print("live preview needs macOS 26"); return }
        let settings = Settings.load()
        let sem = DispatchSemaphore(value: 0)
        var status = LiveTranscriber.Status.unsupported
        Task { status = await LiveTranscriber.status(language: settings.language); sem.signal() }
        waitPumpingMain(sem)
        print("status: \(status)")
        if status == .needsDownload {
            print("downloading Apple's speech model…")
            Task {
                do { try await LiveTranscriber.download(language: settings.language) { print(String(format: "  %.0f%%", $0 * 100)) } }
                catch { print("download failed: \(error)") }
                sem.signal()
            }
            waitPumpingMain(sem)
        }
        for path in paths {
            guard let audio = read(path) else { print("can't read \(path)"); continue }
            print("\n\((path as NSString).lastPathComponent): \(String(format: "%.1f", Double(audio.count) / AudioRecorder.sampleRate))s")
            let live = LiveTranscriber()
            let started = Date()
            var first: Double?
            var level: Float = 0
            live.onUpdate = { settled, guess in
                let t = Date().timeIntervalSince(started)
                if first == nil { first = t }
                print(String(format: "  %5.2fs  %@ [%@]", t, settled, guess))
                overlay?.showLive(settled: settled, guess: guess)
            }
            overlay?.show(.listening, levelSource: { level })
            live.start(language: settings.language, vocabulary: settings.vocabulary)
            let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: AudioRecorder.sampleRate, channels: 1, interleaved: false)!
            let step = Int(AudioRecorder.sampleRate / 10)
            var i = 0
            while i < audio.count {
                let n = min(step, audio.count - i)
                let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n))!
                buffer.frameLength = AVAudioFrameCount(n)
                audio.withUnsafeBufferPointer { src in buffer.floatChannelData![0].update(from: src.baseAddress! + i, count: n) }
                live.feed(buffer)
                let chunk = audio[i..<(i + n)]
                level = AudioRecorder.meterLevel((chunk.map { $0 * $0 }.reduce(0, +) / Float(n)).squareRoot())
                i += n
                RunLoop.main.run(until: Date().addingTimeInterval(0.1))
                if let overlay, let dir = ProcessInfo.processInfo.environment["MURMUR_SHOTS"], (i / step) % 10 == 0 {
                    shoot(overlay, to: "\(dir)/\(i / step).png")
                }
            }
            print(String(format: "  first words after %.2fs", first ?? -1))
            if let overlay {
                overlay.show(.working)
                RunLoop.main.run(until: Date().addingTimeInterval(1.5))
                if let dir = ProcessInfo.processInfo.environment["MURMUR_SHOTS"] { shoot(overlay, to: "\(dir)/working.png") }
                overlay.hide()
                RunLoop.main.run(until: Date().addingTimeInterval(0.6))
            }
            live.stop()
        }
    }

    static func snapshots(to dir: String) {
        let history = HistoryStore()
        let meetings = MeetingStore()
        let recorder = MeetingRecorder(store: meetings, transcriber: Transcriber()) { Settings.load() }
        let state = AppState(settings: Settings.load(), history: history, meetings: meetings, recorder: recorder)
        state.status = "Ready. Hold \(state.settings.shortcut.display) and talk."
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 680),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: MainView().environmentObject(state))
        window.center()
        window.orderFrontRegardless()
        for (name, look) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            window.appearance = NSAppearance(named: look)
            for page in AppState.Page.allCases {
                state.page = page
                let tall = page == .settings
                window.setContentSize(NSSize(width: 1000, height: tall ? 1300 : 680))
                RunLoop.main.run(until: Date().addingTimeInterval(0.8))
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                p.arguments = ["-x", "-o", "-l", String(window.windowNumber), "\(dir)/\(page.rawValue)-\(name).png"]
                try? p.run()
                p.waitUntilExit()
            }
        }
    }

    private static func shoot(_ overlay: OverlayController, to path: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        p.arguments = ["-x", "-o", "-l", String(overlay.windowNumber), path]
        try? p.run()
        p.waitUntilExit()
    }

    private static func waitPumpingMain(_ sem: DispatchSemaphore) {
        while sem.wait(timeout: .now()) == .timedOut {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
    }

    private static func read(_ path: String) -> [Float]? {
        guard let file = try? AVAudioFile(forReading: URL(fileURLWithPath: path)),
              let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: AudioRecorder.sampleRate, channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: file.processingFormat, to: format),
              let input = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
              (try? file.read(into: input)) != nil,
              let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(Double(file.length) * format.sampleRate / file.processingFormat.sampleRate) + 1024)
        else { return nil }
        var fed = false
        converter.convert(to: output, error: nil) { _, status in
            if fed { status.pointee = .endOfStream; return nil }
            fed = true; status.pointee = .haveData; return input
        }
        return Array(UnsafeBufferPointer(start: output.floatChannelData![0], count: Int(output.frameLength)))
    }
}

// MARK: - Meeting microphone check

extension SelfTest {
    /// Records the mic and the Mac's audio the way a meeting does, plays a spoken line through the
    /// speakers, and writes how loud each side was, second by second, to `path`. Saves no audio.
    /// Call detection's decisions over a few made-up sequences of checks (3 s apart).
    static func detectorCheck() -> Bool {
        typealias C = MeetingDetector.Call
        let brave = C(app: "Brave Browser", bundleID: "com.brave.Browser.helper", guessed: true)
        let meet = C(app: "Google Meet", bundleID: "com.brave.Browser.helper")
        let zoom = C(app: "Zoom", bundleID: "us.zoom.xos")
        func run(_ checks: [C?]) -> [String] {
            var current: C?, waiting: C?, said: [String] = []
            for found in checks {
                let step = MeetingDetector.decide(current: current, waiting: waiting, found: found)
                current = step.current; waiting = step.waiting
                if step.announce { said.append(step.current?.app ?? "ended") }
            }
            return said
        }
        let cases: [(String, [C?], [String])] = [
            ("browser on mic, title unreadable: offered once, after a second check", [brave, brave, brave, brave, nil], ["Brave Browser", "ended"]),
            ("browser on mic for one check only: nothing", [brave, nil, nil], []),
            ("Meet title readable straight away", [meet, meet, nil], ["Google Meet", "ended"]),
            ("title becomes readable during the wait: offered as Google Meet", [brave, meet, meet], ["Google Meet"]),
            ("guess offered, title read later: no second offer", [brave, brave, meet, brave, nil], ["Brave Browser", "ended"]),
            ("Zoom app: offered at once", [zoom, zoom, nil], ["Zoom", "ended"]),
        ]
        var ok = true
        for (name, checks, expected) in cases {
            let got = run(checks)
            print((got == expected ? "ok   " : "FAIL ") + name + (got == expected ? "" : "  got \(got), expected \(expected)"))
            ok = ok && got == expected
        }
        return ok
    }

    static func micCheck(to path: String) {
        var lines: [String] = []
        func note(_ s: String) { lines.append(s); try? lines.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8) }

        func deviceName(_ selector: AudioObjectPropertySelector) -> String {
            var id = AudioObjectID(kAudioObjectUnknown)
            var size = UInt32(MemoryLayout<AudioObjectID>.size)
            var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id)
            var name: Unmanaged<CFString>?
            size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            address.mSelector = kAudioObjectPropertyName
            AudioObjectGetPropertyData(id, &address, 0, nil, &size, &name)
            return (name?.takeRetainedValue() as String?) ?? "unknown"
        }
        note("input: \(deviceName(kAudioHardwarePropertyDefaultInputDevice))")
        note("output: \(deviceName(kAudioHardwarePropertyDefaultOutputDevice))")
        note("mic permission: \(AVCaptureDevice.authorizationStatus(for: .audio).rawValue) (3 = allowed)")

        let lock = NSLock()
        var mic: [Float] = [], sys: [Float] = []
        let micStream = MicStream()
        micStream.onSamples = { s in lock.lock(); mic += s; lock.unlock() }
        do { try micStream.start() } catch { note("mic failed: \(error.localizedDescription)") }
        note("mic path: \(micStream.usingHelper ? "voice-processing helper" : "direct")")

        var tap: AnyObject?
        func level(_ s: [Float]) -> String {
            guard !s.isEmpty else { return "  no audio          " }
            let rms = sqrt(s.reduce(0) { $0 + $1 * $1 } / Float(s.count))
            let zeros = s.filter { $0 == 0 }.count * 100 / s.count
            return String(format: "%9.5f (%3d%% zero)", rms, zeros)
        }
        func say(_ text: String) {
            let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/say"); p.arguments = [text]; try? p.run()
        }
        note("sec   mic rms   mac rms   (mic only for 4 s, then with the Mac-audio tap like a meeting)")
        let seconds = Int(ProcessInfo.processInfo.environment["MURMUR_MICCHECK_SECONDS"] ?? "") ?? 14
        for second in 0..<seconds {
            if second == 4, #available(macOS 14.2, *) {
                let t = SystemAudioTap()
                t.onSamples = { s in lock.lock(); sys += s; lock.unlock() }
                do { try t.start(); tap = t } catch { note("tap failed: \(error.localizedDescription)") }
            }
            if second == 1 || second == 6 { say("Testing the meeting microphone, one two three.") }
            RunLoop.main.run(until: Date().addingTimeInterval(1))
            lock.lock(); let m = mic, s = sys; mic = []; sys = []; lock.unlock()
            note(String(format: "%3d  ", second) + level(m) + " " + level(s))
        }
        note("still helper at the end: \(micStream.usingHelper), went silent: \(micStream.wentSilent)")
        micStream.stop()
        if #available(macOS 14.2, *) { (tap as? SystemAudioTap)?.stop() }
        note("done")
    }
}
