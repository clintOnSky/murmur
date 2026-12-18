import AppKit
import CoreAudio

/// Notices when a call starts or ends by watching which apps use the microphone (Core Audio's
/// process list, macOS 14+). For browsers, the window title says whether it's a call
/// (e.g. "Meet - abc-defg-hij"), read through Accessibility, which Murmur already has for pasting.
/// macOS only shows titles of windows on the desktop (Space) you're looking at, so a browser using
/// the mic with no readable call title still counts as a call, named after the browser.
/// Nothing is sent anywhere, and nothing joins the call.
final class MeetingDetector {
    struct Call: Equatable {
        let app: String       // "Google Meet", "Zoom", ...
        let bundleID: String  // the app that holds the microphone
        /// True when a browser holds the mic but no call site was seen in its window titles.
        var guessed = false
    }

    /// Called on the main thread when a call starts (with the call) or ends (nil).
    var onChange: ((Call?) -> Void)?
    private(set) var current: Call?
    private var timer: Timer?
    /// A guessed browser call waits one more check, so a readable title can name it first.
    private var waitingGuess: Call?
    private let queue = DispatchQueue(label: "murmur.detector", qos: .utility)

    /// Desktop meeting apps, by bundle id prefix.
    static let apps: [(prefix: String, name: String)] = [
        ("us.zoom.xos", "Zoom"), ("com.microsoft.teams", "Microsoft Teams"), ("com.apple.FaceTime", "FaceTime"),
        ("com.tinyspeck.slackmacgap", "Slack huddle"), ("com.hnc.Discord", "Discord"), ("com.cisco.webex", "Webex"),
        ("Cisco-Systems.Spark", "Webex"), ("com.skype", "Skype"), ("net.whatsapp.WhatsApp", "WhatsApp call"),
        ("com.loom.desktop", "Loom"), ("co.around", "Around"),
    ]
    /// Browsers, and what their window titles look like during a call.
    static let browsers = ["com.google.Chrome", "com.apple.Safari", "com.apple.WebKit", "company.thebrowser",
                           "com.microsoft.edgemac", "com.brave.Browser", "org.mozilla.firefox", "com.operasoftware",
                           "com.vivaldi", "app.zen-browser"]
    static let webCalls: [(match: String, name: String)] = [
        ("meet", "Google Meet"), ("zoom", "Zoom"), ("teams", "Microsoft Teams"), ("whereby", "Whereby"),
        ("jitsi", "Jitsi"), ("webex", "Webex"), ("huddle", "Slack huddle"), ("discord", "Discord"),
    ]

    func start() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in self?.check() }
        check()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        current = nil
        waitingGuess = nil
    }

    private func check() {
        let keeping = current
        queue.async { [weak self] in
            let call = Self.findCall(keeping: keeping)
            DispatchQueue.main.async {
                guard let self, self.timer != nil else { return }
                let step = Self.decide(current: self.current, waiting: self.waitingGuess, found: call)
                self.current = step.current
                self.waitingGuess = step.waiting
                if step.announce { self.onChange?(step.current) }
            }
        }
    }

    /// One check's outcome: the call now, a guess still waiting, and whether to tell the app (offer
    /// notes, or say the call ended).
    static func decide(current: Call?, waiting: Call?, found: Call?) -> (current: Call?, waiting: Call?, announce: Bool) {
        if let found, found.guessed, current == nil, waiting != found {
            return (nil, found, false)   // seen once: wait for the next check before offering
        }
        if let old = current, let new = found, old.bundleID == new.bundleID {
            // Same call; a guessed name can become the real one without asking again.
            return (old.guessed && !new.guessed ? new : old, nil, false)
        }
        return (found, nil, found != current)
    }

    /// The call in progress, if an app that makes calls is using the microphone right now.
    /// A call already found stays found while its app keeps the mic, even if the user
    /// switches browser tabs (which changes the window title).
    static func findCall(keeping: Call? = nil) -> Call? {
        let own = getpid()
        let holders = processObjects().compactMap { process -> String? in
            guard read(UInt32.self, process, kAudioProcessPropertyIsRunningInput) == 1,
                  read(pid_t.self, process, kAudioProcessPropertyPID) != own,
                  let bundle = readString(process, kAudioProcessPropertyBundleID), !bundle.isEmpty else { return nil }
            return bundle
        }
        if let keeping, !keeping.guessed, holders.contains(keeping.bundleID) { return keeping }
        var guess: Call?
        for bundle in holders {
            if let app = apps.first(where: { bundle.hasPrefix($0.prefix) }) {
                return Call(app: app.name, bundleID: bundle)
            }
            if browsers.contains(where: { bundle.hasPrefix($0) }) {
                if let name = browserCall(for: bundle) { return Call(app: name, bundleID: bundle) }
                if guess == nil, let name = browserName(for: bundle) { guess = Call(app: name, bundleID: bundle, guessed: true) }
            }
        }
        return guess
    }

    /// Looks at the browser's window titles for a call site.
    private static func browserCall(for bundle: String) -> String? {
        // The mic is often held by a helper process ("com.google.Chrome.helper", "com.apple.WebKit.GPU");
        // the titles belong to the main app.
        let main = bundle.hasPrefix("com.apple.WebKit") ? "com.apple.Safari" : bundle
        let candidates = NSWorkspace.shared.runningApplications.filter {
            guard let id = $0.bundleIdentifier, $0.activationPolicy == .regular else { return false }
            return main.hasPrefix(id) || (bundle.hasPrefix("com.apple.WebKit") && id == "com.apple.Safari")
        }
        for app in candidates {
            for title in windowTitles(app.processIdentifier) {
                let text = title.lowercased()
                if let call = webCalls.first(where: { text.contains($0.match) }) { return call.name }
            }
        }
        return nil
    }

    /// The browser's name as people know it, e.g. "Brave Browser" or "Safari"; nil when the mic is held
    /// by something that isn't a browser window people use (e.g. a WebKit view in another app).
    private static func browserName(for bundle: String) -> String? {
        let main = bundle.hasPrefix("com.apple.WebKit") ? "com.apple.Safari" : bundle
        let app = NSWorkspace.shared.runningApplications.first {
            guard let id = $0.bundleIdentifier, $0.activationPolicy == .regular else { return false }
            return main.hasPrefix(id)
        }
        return app?.localizedName
    }

    private static func windowTitles(_ pid: pid_t) -> [String] {
        let element = AXUIElementCreateApplication(pid)
        var windows: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXWindowsAttribute as CFString, &windows) == .success,
              let list = windows as? [AXUIElement] else { return [] }
        return list.map { window in
            var title: CFTypeRef?
            AXUIElementCopyAttributeValue(window, kAXTitleAttribute as CFString, &title)
            return title as? String ?? ""
        }
    }

    /// What the detector sees right now, for `Murmur --callcheck`.
    static func report() -> String {
        var lines = ["accessibility allowed: \(AXIsProcessTrusted())"]
        let own = getpid()
        for process in processObjects() {
            guard let bundle = readString(process, kAudioProcessPropertyBundleID), !bundle.isEmpty,
                  read(pid_t.self, process, kAudioProcessPropertyPID) != own else { continue }
            let input = read(UInt32.self, process, kAudioProcessPropertyIsRunningInput) == 1
            if input || browsers.contains(where: { bundle.hasPrefix($0) }) {
                lines.append("audio process \(bundle): using mic = \(input)")
            }
        }
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            guard let id = app.bundleIdentifier, browsers.contains(where: { id.hasPrefix($0) }) else { continue }
            lines.append("browser \(id) (pid \(app.processIdentifier)) window titles:")
            for title in windowTitles(app.processIdentifier) { lines.append("   \"\(title)\"") }
        }
        lines.append("call found now: \(findCall().map { "\($0.app) via \($0.bundleID)" } ?? "none")")
        return lines.joined(separator: "\n")
    }

    // MARK: - Core Audio

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }

    private static func processObjects() -> [AudioObjectID] {
        var addr = address(kAudioHardwarePropertyProcessObjectList)
        var size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &addr, 0, nil, &size) == noErr, size > 0 else { return [] }
        var list = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &addr, 0, nil, &size, &list) == noErr else { return [] }
        return list
    }

    private static func read<T>(_ type: T.Type, _ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> T? {
        var addr = address(selector)
        var size = UInt32(MemoryLayout<T>.size)
        let value = UnsafeMutablePointer<T>.allocate(capacity: 1)
        defer { value.deallocate() }
        guard AudioObjectGetPropertyData(object, &addr, 0, nil, &size, value) == noErr else { return nil }
        return value.pointee
    }

    private static func readString(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var addr = address(selector)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(object, &addr, 0, nil, &size, &value) == noErr, let value else { return nil }
        return value.takeRetainedValue() as String
    }
}
