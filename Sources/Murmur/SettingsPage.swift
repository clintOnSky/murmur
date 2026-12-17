import AppKit
import SwiftUI

/// Every option in plain words, laid out like System Settings. Changes save and apply immediately.
struct SettingsPage: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        Form {
            DictationSection()
            CleanupSection()
            MeetingsSection()
            PermissionsSection()
            GeneralSection()
            Section {
            } footer: {
                Text("Murmur \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "") · speech by whisper.cpp · notes and cleanup by Ollama · everything runs on this Mac")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .safeAreaInset(edge: .top, spacing: 0) {
            PageHeader(title: "Settings")
                .padding(.horizontal, 38)
                .padding(.top, 36)
                .padding(.bottom, 4)
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity)
                .background(Color(nsColor: .textBackgroundColor))
        }
        .frame(maxWidth: 760)
        .frame(maxWidth: .infinity)
        .onAppear { state.refreshModels() }
    }
}

/// One setting: title and help on the left, the control on the right, as in System Settings.
private struct SettingRow<Control: View>: View {
    let title: String
    var detail: String = ""
    var detailIsProblem = false
    @ViewBuilder var control: Control

    var body: some View {
        LabeledContent {
            control.fixedSize()
        } label: {
            Text(title)
            if !detail.isEmpty {
                Text(detail).foregroundStyle(detailIsProblem ? Color.orange : Color.secondary)
            }
        }
    }
}

private struct SettingsCard<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        Section(title) { content }
    }
}

// MARK: - Shortcut

/// The dictation shortcut. Click the box, then press the keys: modifiers alone (fn, ⌃⌥) or with a key (⌃⌥Space).
private struct ShortcutRow: View {
    @EnvironmentObject var state: AppState
    @State private var recording = false
    @State private var held: [Shortcut.Modifier] = []
    @State private var note: (text: String, isProblem: Bool)?
    @State private var monitor: Any?
    @State private var fnDown = false
    @State private var peak: Set<Shortcut.Modifier> = []

    private var shortcut: Shortcut { state.settings.shortcut }

    private var detail: String {
        if recording { return "Hold the keys together, then let go. Esc cancels." }
        if let note { return note.text }
        return shortcut.key == nil
            ? "Hold, talk, let go. Pressing another key while holding cancels."
            : "Hold, talk, let go. Other apps won't see this shortcut while Murmur runs."
    }

    var body: some View {
        SettingRow(title: "Shortcut", detail: detail, detailIsProblem: note?.isProblem == true && !recording) {
            HStack(spacing: 6) {
                if shortcut != .fn && !recording {
                    Button { set(.fn) } label: { Image(systemName: "arrow.counterclockwise") }
                        .buttonStyle(.borderless).help("Back to fn")
                }
                Button { recording ? stop() : start() } label: { field }
                    .buttonStyle(.plain)
                    .help("Click, then press a new shortcut")
            }
        }
        .onDisappear { stop() }
    }

    private var field: some View {
        HStack(spacing: 4) {
            if recording {
                if held.isEmpty {
                    Text("Press keys…").font(.system(size: 12)).foregroundStyle(.secondary)
                } else {
                    ForEach(Shortcut(modifiers: held).keycaps, id: \.self) { Keycap(text: $0) }
                }
            } else {
                ForEach(shortcut.keycaps, id: \.self) { Keycap(text: $0) }
            }
        }
        .frame(minWidth: 120, minHeight: 26)
        .padding(.horizontal, 6)
        .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(recording ? 0.06 : 0.03)))
        .overlay(RoundedRectangle(cornerRadius: 7)
            .strokeBorder(recording ? Color.murmurAmber : Color.primary.opacity(0.15), lineWidth: recording ? 1.5 : 1))
        .contentShape(Rectangle())
    }

    private func start() {
        note = nil
        held = []
        peak = []
        fnDown = false
        recording = true
        state.pauseHotkey?(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown, .keyUp]) { event in
            handle(event)
            return nil // Don't let the window act on the keys being recorded.
        }
    }

    private func stop() {
        guard recording else { return }
        recording = false
        held = []
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        state.pauseHotkey?(false)
    }

    private func modifiers(_ flags: NSEvent.ModifierFlags) -> Set<Shortcut.Modifier> {
        var mods: Set<Shortcut.Modifier> = []
        if fnDown { mods.insert(.fn) }
        if flags.contains(.control) { mods.insert(.control) }
        if flags.contains(.option) { mods.insert(.option) }
        if flags.contains(.shift) { mods.insert(.shift) }
        if flags.contains(.command) { mods.insert(.command) }
        return mods
    }

    private func handle(_ event: NSEvent) {
        switch event.type {
        case .flagsChanged:
            // Arrow and F-keys also set the fn flag; only the fn key itself (63) counts.
            if event.keyCode == 63 { fnDown = event.modifierFlags.contains(.function) }
            let mods = modifiers(event.modifierFlags)
            peak.formUnion(mods)
            held = Array(mods)
            // Everything let go without another key: a modifier-only shortcut.
            if mods.isEmpty && !peak.isEmpty { finish(Shortcut(modifiers: Array(peak))) }
        case .keyDown:
            guard !event.isARepeat else { return }
            let mods = modifiers(event.modifierFlags)
            if event.keyCode == 53 && mods.isEmpty { stop(); return }
            let code = Int(event.keyCode)
            finish(Shortcut(modifiers: Array(mods), key: code,
                            keyName: Shortcut.name(forKey: code, characters: event.charactersIgnoringModifiers)))
        default:
            break
        }
    }

    private func finish(_ new: Shortcut) {
        stop()
        if let problem = new.problem {
            note = (problem, true)
        } else {
            set(new)
        }
    }

    private func set(_ new: Shortcut) {
        var new = new
        new.modifiers.sort { Shortcut.Modifier.allCases.firstIndex(of: $0)! < Shortcut.Modifier.allCases.firstIndex(of: $1)! }
        state.settings.shortcut = new
        note = new.warning.map { ($0, true) }
    }
}

private struct Keycap: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: 12, weight: .semibold, design: .rounded))
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.06)))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.primary.opacity(0.25)))
    }
}

/// Shows what you're saying in the floating bar while you talk.
private struct LivePreviewRow: View {
    @EnvironmentObject var state: AppState

    private var detail: String {
        switch state.live {
        case .unsupported: "Shows your words as you talk. Needs macOS 26, and a language Apple's live recognizer supports."
        case .needsDownload: "Shows your words as you talk. Needs Apple's speech model for this language, a one-time download."
        case .downloading(let p): "Downloading Apple's speech model… \(Int(p * 100))%"
        case .failed(let error): "The download didn't finish: \(error)"
        case .checking, .ready:
            "See your words in the floating bar as you talk (Apple's quick guess). When you let go, Whisper's cleaned-up text is typed as usual."
        }
    }

    var body: some View {
        SettingRow(title: "Live preview", detail: detail) {
            HStack(spacing: 10) {
                if state.live == .needsDownload || { if case .failed = state.live { return true }; return false }() {
                    Button("Download") { state.downloadLive() }
                }
                if case .downloading = state.live { ProgressView().controlSize(.small) }
                Toggle("", isOn: Binding(
                    get: { state.settings.livePreview },
                    set: { on in
                        state.settings.livePreview = on
                        if on, state.live == .needsDownload { state.downloadLive() }
                    }))
                    .labelsHidden().toggleStyle(.switch).controlSize(.small)
                    .disabled(state.live == .unsupported)
            }
        }
    }
}

// MARK: - Sections

private struct DictationSection: View {
    @EnvironmentObject var state: AppState

    private let languages: [(String, String)] = [
        ("en", "English"), ("auto", "Detect automatically (slower)"), ("fr", "French"), ("de", "German"),
        ("es", "Spanish"), ("it", "Italian"), ("pt", "Portuguese"), ("nl", "Dutch"), ("yo", "Yoruba"),
        ("ig", "Igbo"), ("ha", "Hausa"), ("zh", "Chinese"), ("ja", "Japanese"), ("ko", "Korean"), ("ar", "Arabic"), ("hi", "Hindi"),
    ]


    var body: some View {
        SettingsCard(title: "Dictation") {
            ShortcutRow()
            LivePreviewRow()
            SettingRow(title: "Language") {
                Picker("", selection: $state.settings.language) {
                    ForEach(languages, id: \.0) { Text($0.1).tag($0.0) }
                    if !languages.contains(where: { $0.0 == state.settings.language }) {
                        Text(state.settings.language).tag(state.settings.language)
                    }
                }
                .labelsHidden()
            }
            SettingRow(title: "Speech model", detail: "Larger is more accurate but slower. Add others to the models folder.") {
                Picker("", selection: $state.settings.whisperModel) {
                    ForEach(WhisperModels.choices, id: \.self) { file in
                        let size = WhisperModels.isDownloaded(file) ? "" : WhisperModels.model(file).map { " · download \($0.megabytes) MB" } ?? ""
                        Text(Self.describe(file) + size).tag(file)
                    }
                }
                .labelsHidden()
            }
            SettingRow(title: "Sounds", detail: "A soft click when recording starts and text is typed.") {
                Toggle("", isOn: $state.settings.playSounds).labelsHidden().toggleStyle(.switch).controlSize(.small)
            }
        }
    }

    static func describe(_ file: String) -> String {
        switch file {
        case let f where f.contains("large-v3-turbo"): "Large Turbo (best)"
        case let f where f.contains("small"): "Small (faster)"
        case let f where f.contains("base"): "Base (fastest)"
        case let f where f.contains("medium"): "Medium"
        default: file.replacingOccurrences(of: "ggml-", with: "").replacingOccurrences(of: ".bin", with: "")
        }
    }
}

private struct CleanupSection: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        SettingsCard(title: "Cleanup") {
            SettingRow(title: "Clean up what I say", detail: detail) {
                Picker("", selection: $state.settings.cleanup) {
                    Text("Rules").tag("rules")
                    Text("AI").tag("ai")
                    Text("Off").tag("off")
                }
                .pickerStyle(.segmented).labelsHidden()
            }
            if state.settings.useAI {
                if !state.ollamaRunning {
                    SettingRow(title: "Ollama isn't running", detail: "AI cleanup uses Ollama, a free app that runs models on this Mac.") {
                        Button("Get Ollama") { NSWorkspace.shared.open(URL(string: "https://ollama.com/download")!) }
                    }
                } else {
                    SettingRow(title: "AI model", detail: "Smaller models are faster and use less memory.") {
                        ModelPicker(selection: $state.settings.ollamaModel)
                    }
                    RecommendedDownload()
                    SettingRow(title: "Keep model loaded", detail: "Longer means faster first dictation, but memory stays in use.") {
                        Picker("", selection: $state.settings.aiKeepAlive) {
                            Text("1 minute").tag("1m")
                            Text("5 minutes").tag("5m")
                            Text("30 minutes").tag("30m")
                            Text("Always").tag("-1")
                        }
                        .labelsHidden()
                    }
                }
            }
        }
    }

    private var detail: String {
        switch state.settings.cleanup {
        case "ai": "Rules, plus a local AI that fixes corrections like “Tuesday, no, Wednesday” and matches each app's style."
        case "off": "Types exactly what Whisper heard."
        default: "Instantly removes um, uh, repeats and “scratch that”. No extra memory."
        }
    }
}

private struct ModelPicker: View {
    @EnvironmentObject var state: AppState
    @Binding var selection: String
    var automatic: String?

    var body: some View {
        Picker("", selection: $selection) {
            if let automatic { Text(automatic).tag("") }
            ForEach(state.models, id: \.name) { model in
                Text("\(model.name) · \(AIModels.memory(model.bytes))").tag(model.name)
            }
            if !selection.isEmpty, !state.models.contains(where: { $0.name == selection }) {
                Text("\(selection) (not installed)").tag(selection)
            }
        }
        .labelsHidden()
    }
}

private struct RecommendedDownload: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        let recommended = Settings.recommendedAIModel
        if !state.models.contains(where: { $0.name == recommended.name }) {
            SettingRow(title: "Recommended: \(recommended.name)", detail: "\(recommended.size) download. Fast enough to feel instant on this Mac.") {
                DownloadButton(name: recommended.name) { state.settings.ollamaModel = recommended.name }
            }
        }
    }
}

private struct DownloadButton: View {
    @EnvironmentObject var state: AppState
    let name: String
    let then: () -> Void

    var body: some View {
        if state.downloading == name {
            HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Downloading…").font(.system(size: 12)) }
        } else {
            Button("Download") { state.download(name, then: then) }.disabled(state.downloading != nil)
        }
    }
}

private struct MeetingsSection: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        SettingsCard(title: "Meetings") {
            SettingRow(title: "Offer to take notes on calls",
                       detail: "When Zoom, Meet, Teams, FaceTime, Slack or similar starts using your mic, Murmur asks first. It never joins the call.") {
                Toggle("", isOn: $state.settings.meetingDetection).labelsHidden().toggleStyle(.switch).controlSize(.small)
            }
            if state.ollamaRunning {
                SettingRow(title: "Notes model", detail: "A 3–4B model writes much better summaries. It loads only after the call and is freed right after.") {
                    ModelPicker(selection: $state.settings.meetingModel, automatic: "Best installed")
                }
                if !state.models.contains(where: { $0.name.hasPrefix("qwen2.5:3b") }) {
                    SettingRow(title: "Recommended: qwen2.5:3b", detail: "1.9 GB download, needs about 2.5 GB of memory while writing notes.") {
                        DownloadButton(name: "qwen2.5:3b") {}
                    }
                }
            } else {
                SettingRow(title: "Notes need Ollama", detail: "Without it you still get the full transcript.") {
                    Button("Get Ollama") { NSWorkspace.shared.open(URL(string: "https://ollama.com/download")!) }
                }
            }
            SettingRow(title: "Keep meeting audio", detail: "About 30 MB an hour, saved next to the notes.") {
                Toggle("", isOn: $state.settings.keepMeetingAudio).labelsHidden().toggleStyle(.switch).controlSize(.small)
            }
            SettingRow(title: "Meetings folder") {
                Button("Show in Finder") { NSWorkspace.shared.open(MeetingStore.folder) }
            }
        }
    }
}

private struct PermissionsSection: View {
    var body: some View {
        SettingsCard(title: "Permissions") {
            PermissionRow(title: "Microphone", detail: "To hear you.", granted: { Permissions.microphone }, pane: "Privacy_Microphone")
            PermissionRow(title: "Input Monitoring", detail: "To notice when you hold your shortcut.", granted: { Permissions.inputMonitoring }, pane: "Privacy_ListenEvent")
            PermissionRow(title: "Accessibility", detail: "To type into other apps.", granted: { Permissions.accessibility }, pane: "Privacy_Accessibility")
            PermissionRow(title: "System Audio Recording", detail: "To hear the other people on a call. macOS asks the first time you record a meeting.",
                          granted: { nil }, pane: "Privacy_ScreenCapture")
        }
    }
}

private struct PermissionRow: View {
    let title: String
    let detail: String
    let granted: () -> Bool?
    let pane: String

    var body: some View {
        TimelineView(.periodic(from: .now, by: 2)) { _ in
            let granted = granted()
            SettingRow(title: title, detail: detail) {
                HStack(spacing: 10) {
                    switch granted {
                case true?: Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.secondary)
                case false?: Label("Off", systemImage: "exclamationmark.circle.fill").foregroundStyle(.orange)
                case nil: EmptyView()
                }
                    if granted != true { Button("Open") { Permissions.open(pane) } }
                }
            }
        }
    }
}

private struct GeneralSection: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        SettingsCard(title: "General") {
            SettingRow(title: "Open at login") {
                Toggle("", isOn: Binding(get: { state.opensAtLogin }, set: { state.opensAtLogin = $0 }))
                    .labelsHidden().toggleStyle(.switch).controlSize(.small)
            }
            SettingRow(title: "Keep recent recordings", detail: "Your last few dictations as audio, for checking accuracy.") {
                Picker("", selection: $state.settings.keepRecordings) {
                    Text("None").tag(0)
                    Text("10").tag(10)
                    Text("50").tag(50)
                    if ![0, 10, 50].contains(state.settings.keepRecordings) {
                        Text("\(state.settings.keepRecordings)").tag(state.settings.keepRecordings)
                    }
                }
                .labelsHidden()
            }
            SettingRow(title: "Settings file", detail: "Every option, including ones not shown here, as editable JSON.") {
                HStack {
                    Button("Edit…") {
                        state.settings.save()
                        NSWorkspace.shared.open([Settings.fileURL], withApplicationAt: URL(fileURLWithPath: "/System/Applications/TextEdit.app"),
                                                configuration: NSWorkspace.OpenConfiguration())
                    }
                    Button("Reload") { state.settings = Settings.load() }
                }
            }
            SettingRow(title: "Data folder") {
                Button("Show in Finder") { NSWorkspace.shared.open(Settings.folder) }
            }
        }
    }
}
