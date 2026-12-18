import AppKit
import SwiftUI

/// Hold Fn → record → release → Whisper (local) → cleanup (local) → paste.
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let hotkey = HotkeyMonitor()
    private let recorder = AudioRecorder()
    private let transcriber = Transcriber()
    private let history = HistoryStore()
    private let overlay = OverlayController()
    private let meetings = MeetingStore()
    private let detector = MeetingDetector()
    private let card = CardController()
    private var state: AppState!
    private var meetingRecorder: MeetingRecorder!
    private var window: MainWindowController!

    /// The window edits these; every change is saved and applied in `settingsChanged`.
    private var settings: Settings {
        get { state.settings }
        set { state.settings = newValue }
    }
    private var statusLine: String {
        get { state.status }
        set { state.status = newValue }
    }

    private var statusItem: NSStatusItem!
    private var hotkeyRetry: Timer?
    private var meetingClock: Timer?

    private var pressedAt: Date?
    private var targetApp: NSRunningApplication?
    private var busy = false
    /// Set while live typing a dictation.
    private var live: LivePreview?

    // MARK: - Launch

    func applicationDidFinishLaunching(_ note: Notification) {
        meetingRecorder = MeetingRecorder(store: meetings, transcriber: transcriber) { [unowned self] in self.settings }
        state = AppState(settings: Settings.load(), history: history, meetings: meetings, recorder: meetingRecorder)
        state.onSettingsChange = { [weak self] old, new in self?.settingsChanged(from: old, to: new) }
        state.startMeeting = { [weak self] in self?.startMeeting(app: nil) }
        state.stopMeeting = { [weak self] in self?.stopMeeting() }
        state.summarize = { [weak self] id in self?.writeNotes(for: id) }
        window = MainWindowController(state: state)

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.imagePosition = .imageLeading
        setIcon(recording: false)
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        hotkey.shortcut = settings.shortcut
        state.pauseHotkey = { [weak self] paused in self?.hotkey.paused = paused }
        hotkey.onPress = { [weak self] in self?.startDictation() }
        hotkey.onRelease = { [weak self] cancelled in self?.finishDictation(cancelled: cancelled) }

        AudioRecorder.requestPermission { [weak self] ok in
            if !ok { self?.statusLine = "Microphone access is off (System Settings → Privacy → Microphone)" }
        }
        Paster.ensureAccessibility(prompt: true)
        startHotkey()
        loadModel()
        warmUpCleanupModel()
        state.refreshModels()
        state.refreshLive()

        detector.onChange = { [weak self] call in self?.callChanged(call) }
        if settings.meetingDetection { detector.start() }
        // `open --env MURMUR_SHOW_PAGE=meetings Murmur.app` opens the window on a page (for screenshots).
        if let name = ProcessInfo.processInfo.environment["MURMUR_SHOW_PAGE"], let page = AppState.Page(rawValue: name) {
            window.show(page)
        }
        if ProcessInfo.processInfo.environment["MURMUR_SHOW_CARD"] == "1" {
            callChanged(MeetingDetector.Call(app: "Google Meet", bundleID: "com.google.Chrome"))
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        window.show()
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard meetingRecorder.isRecording else { return .terminateNow }
        // Don't lose the end of a meeting: finish its transcript first (notes can be written later).
        meetingRecorder.stop { _ in NSApp.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        meetings.flush()
    }

    private var readyLine: String { "Ready. Hold \(settings.shortcut.display) and talk." }

    private func settingsChanged(from old: Settings, to new: Settings) {
        if new.language != old.language || new.livePreview != old.livePreview { state.refreshLive() }
        if new.shortcut != old.shortcut {
            hotkey.shortcut = new.shortcut
            if statusLine.hasPrefix("Ready.") { statusLine = readyLine }
        }
        if new.modelURL != old.modelURL { loadModel() }
        if new.cleanup != old.cleanup || new.ollamaModel != old.ollamaModel || new.aiKeepAlive != old.aiKeepAlive {
            if old.useAI && (!new.useAI || old.ollamaModel != new.ollamaModel) { Cleanup.unload(old) }
            warmUpCleanupModel()
        }
        if new.meetingDetection != old.meetingDetection {
            if new.meetingDetection { detector.start() } else { detector.stop(); card.hide() }
        }
    }

    private func startHotkey() {
        if hotkey.start() { hotkeyRetry?.invalidate(); return }
        statusLine = "Allow Murmur in Privacy & Security → Input Monitoring"
        // Keep trying until the user grants Input Monitoring.
        hotkeyRetry?.invalidate()
        hotkeyRetry = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            guard let self, self.hotkey.start() else { return }
            self.hotkeyRetry?.invalidate()
            if self.transcriber.isReady { self.statusLine = readyLine }
        }
    }

    private func loadModel() {
        let file = settings.whisperModel
        if !WhisperModels.isDownloaded(file), let model = WhisperModels.model(file) {
            statusLine = "Downloading the speech model (\(model.megabytes) MB)…"
            WhisperModels.download(model, progress: { [weak self] fraction in
                guard let self, self.settings.whisperModel == file else { return }
                self.statusLine = "Downloading the speech model: \(Int(fraction * 100))% of \(model.megabytes) MB"
            }, done: { [weak self] error in
                guard let self, self.settings.whisperModel == file else { return }
                if let error {
                    self.statusLine = "Couldn't download the speech model (\(error.localizedDescription)). Press your shortcut to try again."
                } else {
                    self.loadModel()
                }
            })
            return
        }
        statusLine = "Loading speech model…"
        transcriber.load(model: settings.modelURL) { [weak self] error in
            guard let self else { return }
            if let error {
                self.statusLine = error.localizedDescription
            } else if self.hotkeyRetry?.isValid != true {
                self.statusLine = readyLine
            }
        }
    }

    /// Load the AI model ahead of time when AI cleanup is on; free its memory when it's not.
    private func warmUpCleanupModel() { Cleanup.prepareModel(settings) }

    // MARK: - Meetings

    /// A call started (`call` set) or ended (nil). Offer to take notes, or offer to stop.
    private func callChanged(_ call: MeetingDetector.Call?) {
        if let call {
            guard !meetingRecorder.isRecording else { return }
            card.show(symbol: "person.2.wave.2", title: "Take notes for this \(Meeting.callName(call.app))?",
                      detail: "Murmur transcribes on this Mac. Let people know you're taking notes.",
                      actions: [.init(title: "Not now", primary: false, run: {}),
                                .init(title: "Take notes", primary: true, run: { [weak self] in self?.startMeeting(app: call.app) })],
                      seconds: 20)
            if settings.playSounds { NSSound(named: "Purr")?.play() }
        } else if meetingRecorder.isRecording, autoStarted {
            card.show(symbol: "phone.down", title: "Call ended?", detail: "Notes stop recording in a few seconds.",
                      actions: [.init(title: "Keep recording", primary: false, run: { [weak self] in self?.autoStarted = false }),
                                .init(title: "Stop now", primary: true, run: { [weak self] in self?.stopMeeting() })],
                      seconds: 15, showCountdown: true, timeout: { [weak self] in self?.stopMeeting() })
        } else {
            card.hide()
        }
    }

    /// True when recording began from a detected call, so it can also end with the call.
    private var autoStarted = false

    private func startMeeting(app: String?) {
        guard !meetingRecorder.isRecording else { return }
        do {
            try meetingRecorder.start(app: app)
        } catch {
            overlay.show(.message("Couldn't start recording: \(error.localizedDescription)"), hideAfter: 3)
            return
        }
        autoStarted = app != nil
        state.selectedMeeting = meetingRecorder.current
        meetingRecorder.onMicSilent = { [weak self] in
            self?.card.show(symbol: "mic.slash", title: "Your microphone is silent",
                            detail: "Murmur hears the other side but nothing from your mic. Check that the call isn't muted and that the right microphone is selected in System Settings › Sound.",
                            actions: [.init(title: "OK", primary: true, run: {})], seconds: 12)
        }
        if meetingRecorder.micOnly {
            card.show(symbol: "speaker.slash", title: "Recording your mic only",
                      detail: "Murmur can't hear the Mac's audio. Allow System Audio Recording in Settings › Permissions.",
                      actions: [.init(title: "OK", primary: true, run: {})], seconds: 10)
        }
        if settings.playSounds { NSSound(named: "Tink")?.play() }
        updateMeetingClock()
        meetingClock = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.updateMeetingClock() }
    }

    private func stopMeeting() {
        guard meetingRecorder.isRecording else { return }
        autoStarted = false
        meetingClock?.invalidate()
        meetingClock = nil
        card.hide()
        if settings.playSounds { NSSound(named: "Pop")?.play() }
        let stoppedID = meetingRecorder.current
        meetingRecorder.stop { [weak self] id in
            guard let self else { return }
            self.updateMeetingClock()
            if self.meetings.meeting(id)?.status != .failed { self.writeNotes(for: id) }
            else { self.meetingCard(id, symbol: "exclamationmark.triangle", title: "Nothing to transcribe") }
        }
        updateMeetingClock()
        // One click to the meeting straight away; it fills in as the transcript and notes finish.
        if let stoppedID {
            meetingCard(stoppedID, symbol: "checkmark.circle", title: "Meeting saved",
                        detail: "Finishing the transcript. Open it to watch the notes come in.")
        }
    }

    /// A card for a meeting with Open (the meeting in Murmur) and Show files (its folder).
    private func meetingCard(_ id: UUID, symbol: String, title: String, detail: String? = nil) {
        guard let meeting = meetings.meeting(id) else { return }
        var actions: [CardModel.Action] = []
        let hasAudio = ["you.m4a", "them.m4a"].contains {
            FileManager.default.fileExists(atPath: meeting.folder.appendingPathComponent($0).path)
        }
        if hasAudio {
            actions.append(.init(title: "Show files", primary: false, run: {
                NSWorkspace.shared.activateFileViewerSelecting([meeting.folder])
            }))
        }
        actions.append(.init(title: "Open", primary: true, run: { [weak self] in self?.openMeeting(id) }))
        card.show(symbol: symbol, title: title, detail: detail ?? meeting.title, actions: actions, seconds: 25)
    }

    private func openMeeting(_ id: UUID) {
        state.selectedMeeting = id
        window.show(.meetings)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func updateMeetingClock() {
        guard let button = statusItem.button else { return }
        if let start = meetingRecorder.startedAt {
            button.title = " " + Meeting.clock(Date().timeIntervalSince(start))
            button.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
            button.contentTintColor = .systemRed
        } else {
            button.title = ""
            button.contentTintColor = nil
        }
    }

    /// Writes summary and action items with the local model. Without one, the transcript is kept as is.
    private func writeNotes(for id: UUID) {
        guard let meeting = meetings.meeting(id), !meeting.segments.isEmpty else { return }
        AIModels.refresh(settings) { [weak self] in
            guard let self else { return }
            guard AIModels.ollamaRunning, let model = MeetingNotes.model(self.settings, installed: AIModels.installed) else {
                self.meetings.edit(id) {
                    $0.status = .done
                    $0.problem = "No notes: install Ollama and a model (Settings › Meetings) to get a summary. The transcript is below."
                }
                self.notesReady(id, title: "Transcript ready")
                return
            }
            // The cleanup model isn't needed while notes are written; free its memory for the bigger one.
            if self.settings.useAI, model != self.settings.ollamaModel { Cleanup.unload(self.settings) }
            self.meetings.edit(id) { $0.status = .summarizing; $0.problem = nil }
            MeetingNotes.write(for: meeting, settings: self.settings, model: model) { [weak self] result in
                guard let self else { return }
                switch result {
                case .success(let notes):
                    self.meetings.edit(id) { m in
                        m.summary = notes.notes
                        m.summaryModel = model
                        m.status = .done
                        if !notes.title.isEmpty, m.app == nil || m.title.hasSuffix(m.startedAt.formatted(date: .abbreviated, time: .shortened)) {
                            m.title = notes.title
                        }
                    }
                    self.notesReady(id, title: "Notes ready")
                case .failure(let error):
                    self.meetings.edit(id) { $0.status = .done; $0.problem = "Couldn't write notes: \(error.localizedDescription)" }
                    self.notesReady(id, title: "Transcript ready")
                }
                if self.settings.useAI { self.warmUpCleanupModel() }
            }
        }
    }

    private func notesReady(_ id: UUID, title: String) {
        meetingCard(id, symbol: "doc.text", title: title)
    }

    // MARK: - Dictation

    private var session: TranscriptSession?
    private var sentUpTo = 0           // samples already handed to Whisper
    private var chunkTimer: Timer?

    private func startDictation() {
        guard !busy else { return }
        guard transcriber.isReady else {
            if statusLine.hasPrefix("Couldn't download") { loadModel() }
            overlay.show(.message(statusLine), hideAfter: 2)
            return
        }
        targetApp = NSWorkspace.shared.frontmostApplication
        do {
            try recorder.start()
        } catch {
            overlay.show(.message("Mic error: \(error.localizedDescription)"), hideAfter: 2.5)
            return
        }
        pressedAt = Date()
        session = TranscriptSession()
        sentUpTo = 0
        // Get both models ready while you talk, so nothing loads after you let go.
        transcriber.warmUp()
        if settings.useAI { Cleanup.prepareModel(settings) }
        // While you talk, hand each finished stretch of speech to Whisper at a pause,
        // so only the last few seconds are left when you let go.
        chunkTimer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { [weak self] _ in self?.sendFinishedPiece() }
        if settings.playSounds { NSSound(named: "Tink")?.play() }
        setIcon(recording: true)
        overlay.show(.listening, levelSource: { [weak self] in self?.recorder.level ?? 0 })
        if settings.livePreview, state.live == .ready {
            live = LivePreview.begin(settings: settings, recorder: recorder) { [weak self] settled, guess in
                self?.overlay.showLive(settled: settled, guess: guess)
            }
        }
    }

    private func sendFinishedPiece() {
        guard recorder.isRecording, let session, let cut = recorder.cutPoint(from: sentUpTo) else { return }
        let piece = recorder.slice(sentUpTo..<cut)
        sentUpTo = cut
        transcriber.enqueue(piece, into: session, language: settings.language, vocabulary: settings.vocabulary)
    }

    private func finishDictation(cancelled: Bool) {
        guard recorder.isRecording, let pressedAt, let session else { return }
        chunkTimer?.invalidate()
        let samples = recorder.stop()
        live?.stop()
        live = nil
        self.pressedAt = nil
        self.session = nil
        setIcon(recording: false)
        let held = Date().timeIntervalSince(pressedAt)

        if cancelled || held < settings.minimumHold {
            session.cancel()
            overlay.hide()
            return
        }
        // No real speech (an accidental press, a click, a cough): type nothing.
        let speech = Transcriber.speechSeconds(samples)
        if Transcriber.isSilent(samples) || speech < Transcriber.minimumSpeech {
            session.cancel()
            overlay.show(.message("Didn't catch that"), hideAfter: 1.2)
            return
        }

        AudioRecorder.saveRecording(samples, keep: settings.keepRecordings)
        busy = true
        overlay.show(.working)
        let releasedAt = Date()
        let app = targetApp
        let seconds = Double(samples.count) / AudioRecorder.sampleRate
        let settings = self.settings
        let style = settings.style(forBundleID: app?.bundleIdentifier).name

        if sentUpTo < samples.count {
            transcriber.enqueue(Array(samples[sentUpTo...]), into: session, language: settings.language, vocabulary: settings.vocabulary)
        }
        transcriber.finish(session) { [weak self] raw in
            guard let self else { return }
            guard !raw.isEmpty, !Transcriber.isPhantom(raw, speech: speech) else {
                self.busy = false
                self.overlay.show(.message("Didn't catch that"), hideAfter: 1.2)
                return
            }
            let ruled = settings.useRules ? RuleCleaner.clean(raw, style: style) : raw
            Cleanup.polish(ruled, settings: settings, appName: app?.localizedName, bundleID: app?.bundleIdentifier) { polished, usedAI in
                // Rules run again after AI, in case the model left a filler in.
                let final = settings.useRules && usedAI ? RuleCleaner.clean(polished, style: style) : polished
                let text = Cleanup.applyReplacements(final, settings.replacements)
                self.deliver(text, to: app)
                let latency = Date().timeIntervalSince(releasedAt)
                NSLog("Murmur: %.1fs of speech, typed %.2fs after release (cleanup: %@)", seconds, latency, usedAI ? "ai" : settings.cleanup)
                self.history.add(HistoryEntry(app: app?.localizedName, raw: raw, text: text, seconds: seconds,
                                              cleaned: settings.useRules || usedAI, latency: latency))
                self.busy = false
            }
        }
    }

    private func deliver(_ text: String, to app: NSRunningApplication?) {
        overlay.hide()
        guard !text.isEmpty else { return }
        // If focus moved while transcribing, bring the original app back first.
        if let app, NSWorkspace.shared.frontmostApplication?.processIdentifier != app.processIdentifier {
            app.activate()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { Paster.paste(text) }
        } else {
            Paster.paste(text)
        }
        if settings.playSounds { NSSound(named: "Pop")?.play() }
    }

    // MARK: - Menu bar

    private func setIcon(recording: Bool) {
        if recording {
            statusItem.button?.image = NSImage(systemSymbolName: "waveform.circle.fill", accessibilityDescription: "Murmur")
        } else {
            statusItem.button?.image = Self.menuBarIcon
        }
    }

    private static let menuBarIcon: NSImage? = {
        let image = Bundle.main.image(forResource: "MenuBarIcon")
            ?? NSImage(systemSymbolName: "waveform", accessibilityDescription: "Murmur")
        image?.isTemplate = true
        image?.size = NSSize(width: 18, height: 18)
        return image
    }()

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let status = NSMenuItem(title: statusLine, action: nil, keyEquivalent: "")
        status.isEnabled = false
        menu.addItem(status)
        menu.addItem(.separator())

        menu.addItem(item("Open Murmur…", #selector(openWindow), key: ","))
        if meetingRecorder.isRecording {
            menu.addItem(item("Stop Meeting Notes", #selector(stopMeetingFromMenu)))
        } else {
            menu.addItem(item("Take Meeting Notes", #selector(startMeetingFromMenu)))
        }
        menu.addItem(.separator())

        let hasLast = history.entries.first != nil
        menu.addItem(item("Paste Last Dictation", #selector(pasteLast), enabled: hasLast))
        menu.addItem(item("Copy Last Dictation", #selector(copyLast), enabled: hasLast))
        menu.addItem(.separator())

        let cleanupMenu = NSMenu()
        for (mode, title) in [("rules", "Rules"), ("ai", "AI (\(settings.ollamaModel))"), ("off", "Off")] {
            let option = item(title, #selector(setCleanup(_:)))
            option.representedObject = mode
            option.state = settings.cleanup == mode ? .on : .off
            cleanupMenu.addItem(option)
        }
        let cleanup = NSMenuItem(title: "Cleanup", action: nil, keyEquivalent: "")
        cleanup.submenu = cleanupMenu
        menu.addItem(cleanup)
        menu.addItem(item("Settings…", #selector(openSettings)))
        menu.addItem(.separator())
        menu.addItem(item("Quit Murmur", #selector(quit), key: "q"))
    }

    private func item(_ title: String, _ action: Selector, enabled: Bool = true, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: enabled ? action : nil, keyEquivalent: key)
        item.target = self
        item.isEnabled = enabled
        return item
    }

    @objc private func openWindow() { window.show() }
    @objc private func openSettings() { window.show(.settings) }
    @objc private func startMeetingFromMenu() { startMeeting(app: detector.current?.app) }
    @objc private func stopMeetingFromMenu() { stopMeeting() }

    @objc private func pasteLast() {
        guard let text = history.entries.first?.text else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { Paster.paste(text) }
    }

    @objc private func copyLast() {
        if let text = history.entries.first?.text { Paster.copy(text) }
    }

    @objc private func setCleanup(_ sender: NSMenuItem) {
        guard let mode = sender.representedObject as? String else { return }
        settings.cleanup = mode // saved and applied by settingsChanged
    }

    @objc private func quit() { NSApp.terminate(nil) }
}
