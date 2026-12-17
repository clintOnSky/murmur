import AppKit
import AVFoundation
import ServiceManagement
import SwiftUI

/// What the window shows and the menu bar app does, in one place. The window edits `settings`
/// directly; every change is saved at once and applied (models loaded or freed) by AppDelegate.
final class AppState: ObservableObject {
    enum Page: String, CaseIterable, Identifiable {
        case home, meetings, dictionary, styles, settings
        var id: String { rawValue }
        var title: String {
            switch self {
            case .home: "Home"
            case .meetings: "Meetings"
            case .dictionary: "Dictionary"
            case .styles: "Styles"
            case .settings: "Settings"
            }
        }
        var symbol: String {
            switch self {
            case .home: "house"
            case .meetings: "person.2.wave.2"
            case .dictionary: "character.book.closed"
            case .styles: "textformat"
            case .settings: "gearshape"
            }
        }
    }

    @Published var settings: Settings {
        didSet {
            guard settings != oldValue else { return }
            settings.save()
            onSettingsChange?(oldValue, settings)
        }
    }
    @Published var status = "Loading speech model…"
    @Published var page: Page = .home
    @Published var selectedMeeting: UUID?
    @Published private(set) var models: [AIModels.Model] = []
    @Published private(set) var ollamaRunning = true
    @Published var downloading: String?

    enum LiveAvailability: Equatable { case checking, unsupported, needsDownload, downloading(Double), ready, failed(String) }
    /// Whether Apple's live recognizer can run for the chosen language.
    @Published var live: LiveAvailability = .checking

    let history: HistoryStore
    let meetings: MeetingStore
    let recorder: MeetingRecorder

    /// Set by AppDelegate.
    var onSettingsChange: ((Settings, Settings) -> Void)?
    var startMeeting: (() -> Void)?
    var stopMeeting: (() -> Void)?
    var summarize: ((UUID) -> Void)?
    /// Stops the dictation shortcut while a new one is being recorded.
    var pauseHotkey: ((Bool) -> Void)?

    init(settings: Settings, history: HistoryStore, meetings: MeetingStore, recorder: MeetingRecorder) {
        self.settings = settings
        self.history = history
        self.meetings = meetings
        self.recorder = recorder
    }

    func refreshModels() {
        AIModels.refresh(settings) { [weak self] in
            self?.models = AIModels.installed
            self?.ollamaRunning = AIModels.ollamaRunning
        }
    }

    func download(_ name: String, then use: @escaping () -> Void = {}) {
        downloading = name
        AIModels.pull(name, settings: settings) { [weak self] ok in
            self?.downloading = nil
            self?.refreshModels()
            if ok { use() }
        }
    }

    // MARK: - Live typing

    func refreshLive() {
        guard #available(macOS 26.0, *) else { live = .unsupported; return }
        let language = settings.language
        Task {
            let status = await LiveTranscriber.status(language: language)
            await MainActor.run {
                if case .downloading = self.live { return }
                switch status {
                case .ready: self.live = .ready; LiveTranscriber.prewarm(language: language)
                case .needsDownload: self.live = .needsDownload
                case .unsupported: self.live = .unsupported
                }
            }
        }
    }

    /// Fetch Apple's speech model for the chosen language (macOS stores it; other apps share it).
    func downloadLive() {
        guard #available(macOS 26.0, *) else { return }
        let language = settings.language
        live = .downloading(0)
        Task {
            do {
                try await LiveTranscriber.download(language: language) { fraction in
                    DispatchQueue.main.async { if case .downloading = self.live { self.live = .downloading(fraction) } }
                }
                await MainActor.run { self.live = .checking; self.refreshLive() }
            } catch {
                await MainActor.run { self.live = .failed(error.localizedDescription) }
            }
        }
    }

    // MARK: - Login item

    var opensAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            objectWillChange.send()
            if newValue { try? SMAppService.mainApp.register() } else { try? SMAppService.mainApp.unregister() }
        }
    }
}

/// Murmur's colours, taken from the icon: night indigo and the amber text cursor.
extension Color {
    static let murmurIndigo = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.56, green: 0.58, blue: 1.0, alpha: 1)
            : NSColor(srgbRed: 0.26, green: 0.28, blue: 0.66, alpha: 1)
    })
    static let murmurAmber = Color(nsColor: NSColor(srgbRed: 1.0, green: 0.62, blue: 0.27, alpha: 1))
}

/// Permission checks for the Settings page.
enum Permissions {
    static var microphone: Bool { AVCaptureDevice.authorizationStatus(for: .audio) == .authorized }
    static var accessibility: Bool { AXIsProcessTrusted() }
    static var inputMonitoring: Bool { CGPreflightListenEventAccess() }

    static func open(_ pane: String) {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
    }
}
