import Foundation

/// Everything the user can change lives in one JSON file they can edit:
/// ~/Library/Application Support/Murmur/settings.json
struct Settings: Codable, Equatable {
    /// "en", "fr", ... or "auto". "auto" costs ~2 s per dictation: Whisper runs an extra pass to detect the language.
    var language: String = "en"
    /// Whisper model file inside the models folder.
    var whisperModel: String = "ggml-large-v3-turbo-q5_0.bin"

    /// "rules": instant, rule-based (removes um/uh, stutters, "scratch that"); no extra memory.
    /// "ai":    rules plus a local Ollama model that fixes self-corrections ("Tuesday, no, Wednesday").
    ///          qwen3:0.6b needs ~0.4 GB while loaded; qwen2.5:3b is a little smarter but needs ~2 GB.
    /// "off":   exactly what Whisper heard.
    var cleanup: String = "rules"
    /// How long the AI model stays in memory after a dictation before Ollama unloads it.
    var aiKeepAlive: String = "5m"
    var ollamaModel: String = "qwen3:0.6b"
    var ollamaURL: String = "http://127.0.0.1:11434"

    /// Names and words Whisper should spell your way. Also given to the cleanup model.
    var vocabulary: [String] = ["Claude", "Murmur", "Wispr Flow", "Ollama"]
    /// Spoken phrase -> what gets typed. Matched as whole words, ignoring case.
    var replacements: [String: String] = ["new paragraph": "\n\n", "smiley face": ":)"]

    /// Style for each app, keyed by bundle id. Unlisted apps use `defaultStyle`.
    var appStyles: [String: String] = [
        "com.apple.MobileSMS": "casual",
        "net.whatsapp.WhatsApp": "casual",
        "com.tinyspeck.slackmacgap": "casual",
        "com.hnc.Discord": "casual",
        "com.apple.mail": "formal",
        "com.microsoft.Outlook": "formal",
        "com.google.Chrome": "neutral",
        "com.apple.Terminal": "verbatim",
        "com.googlecode.iterm2": "verbatim",
        "com.microsoft.VSCode": "verbatim",
    ]
    var defaultStyle: String = "neutral"
    /// What each style means, in plain words. Passed to the cleanup model.
    var styles: [String: String] = [
        "casual": "Casual chat message. Relaxed, lowercase start is fine, light punctuation; a final period may be dropped but keep question marks.",
        "formal": "Professional email. Full sentences, proper capitalization and punctuation, polite tone. Do not add greetings or sign-offs that were not spoken.",
        "neutral": "Clear, natural written text with correct punctuation and capitalization.",
        "verbatim": "Technical context. Keep wording exactly as spoken, only fix punctuation. Never rewrite commands, code or file names.",
    ]

    /// What you hold to dictate: modifiers alone ("fn", "⌃⌥") or modifiers plus a key ("⌃⌥Space").
    var shortcut: Shortcut = .fn

    /// Type words while you talk (Apple's live recognizer, macOS 26+), then swap them for
    /// Whisper's cleaned-up text when you let go. Off: everything is pasted at the end.
    var livePreview: Bool = false

    /// Hold shorter than this (seconds) counts as an accidental tap and is ignored.
    var minimumHold: Double = 0.3
    var playSounds: Bool = true
    /// Keep this many recent recordings (as .wav in the recordings folder) to test accuracy with. 0 = keep none.
    var keepRecordings: Int = 10

    /// Offer to take notes when a call starts (Zoom, Google Meet, Teams, FaceTime...).
    var meetingDetection: Bool = true
    /// Ollama model for meeting notes. Empty = the best one installed (see MeetingNotes.model).
    var meetingModel: String = ""
    /// Keep each meeting's audio (AAC, about 15 MB per hour per side) next to its notes.
    var keepMeetingAudio: Bool = true

    // MARK: - Storage

    static let folder: URL = {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Murmur", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()
    static let fileURL = folder.appendingPathComponent("settings.json")
    static let modelsFolder = folder.appendingPathComponent("models", isDirectory: true)
    static let recordingsFolder = folder.appendingPathComponent("recordings", isDirectory: true)

    /// The model offered for download in the Cleanup menu (chosen by benchmark, see README).
    static let recommendedAIModel = (name: "qwen3:0.6b", size: "0.5 GB")

    var useAI: Bool { cleanup == "ai" }
    var useRules: Bool { cleanup != "off" }

    var modelURL: URL { Settings.modelsFolder.appendingPathComponent(whisperModel) }

    static func load() -> Settings {
        guard let data = try? Data(contentsOf: fileURL) else {
            let fresh = Settings()
            fresh.save()
            return fresh
        }
        do {
            return try JSONDecoder().decode(Settings.self, from: data)
        } catch {
            NSLog("Murmur: settings.json is invalid (\(error)); using defaults")
            return Settings()
        }
    }

    func save() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        if let data = try? encoder.encode(self) {
            try? data.write(to: Settings.fileURL, options: .atomic)
        }
    }

    func style(forBundleID id: String?) -> (name: String, description: String) {
        let name = id.flatMap { appStyles[$0] } ?? defaultStyle
        return (name, styles[name] ?? styles[defaultStyle] ?? "")
    }
}

// Decode missing keys with defaults, so older settings files keep working.
extension Settings {
    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ current: T) -> T {
            (try? c.decodeIfPresent(T.self, forKey: key)) ?? current
        }
        language = read(.language, language)
        whisperModel = read(.whisperModel, whisperModel)
        cleanup = read(.cleanup, cleanup)
        aiKeepAlive = read(.aiKeepAlive, aiKeepAlive)
        ollamaModel = read(.ollamaModel, ollamaModel)
        ollamaURL = read(.ollamaURL, ollamaURL)
        vocabulary = read(.vocabulary, vocabulary)
        replacements = read(.replacements, replacements)
        appStyles = read(.appStyles, appStyles)
        defaultStyle = read(.defaultStyle, defaultStyle)
        styles = read(.styles, styles)
        shortcut = read(.shortcut, shortcut)
        livePreview = read(.livePreview, livePreview)
        if shortcut.problem != nil { shortcut = .fn }
        minimumHold = read(.minimumHold, minimumHold)
        playSounds = read(.playSounds, playSounds)
        keepRecordings = read(.keepRecordings, keepRecordings)
        meetingDetection = read(.meetingDetection, meetingDetection)
        meetingModel = read(.meetingModel, meetingModel)
        keepMeetingAudio = read(.keepMeetingAudio, keepMeetingAudio)
    }
}
