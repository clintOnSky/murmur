import AppKit
import CoreAudio

/// Notices when a call starts or ends by watching which apps use the microphone (Core Audio's
/// process list, macOS 14+). For browsers, the window title says whether it's a call
/// (e.g. "Meet - abc-defg-hij"), read through Accessibility, which Murmur already has for pasting.
/// Nothing is sent anywhere, and nothing joins the call.
final class MeetingDetector {
    struct Call: Equatable {
        let app: String       // "Google Meet", "Zoom", ...
        let bundleID: String  // the app that holds the microphone
    }

    /// Called on the main thread when a call starts (with the call) or ends (nil).
    var onChange: ((Call?) -> Void)?
    private(set) var current: Call?
    private var timer: Timer?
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
    }

    private func check() {
        let keeping = current
        queue.async { [weak self] in
            let call = Self.findCall(keeping: keeping)
            DispatchQueue.main.async {
                guard let self, self.timer != nil, call != self.current else { return }
                self.current = call
                self.onChange?(call)
            }
        }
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
        if let keeping, holders.contains(keeping.bundleID) { return keeping }
        for bundle in holders {
            if let app = apps.first(where: { bundle.hasPrefix($0.prefix) }) {
                return Call(app: app.name, bundleID: bundle)
            }
            if browsers.contains(where: { bundle.hasPrefix($0) }) {
                if let name = browserCall(for: bundle) { return Call(app: name, bundleID: bundle) }
            }
        }
        return nil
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
            let element = AXUIElementCreateApplication(app.processIdentifier)
            var windows: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, kAXWindowsAttribute as CFString, &windows) == .success,
                  let list = windows as? [AXUIElement] else { continue }
            for window in list {
                var title: CFTypeRef?
                AXUIElementCopyAttributeValue(window, kAXTitleAttribute as CFString, &title)
                let text = (title as? String ?? "").lowercased()
                if let call = webCalls.first(where: { text.contains($0.match) }) { return call.name }
            }
        }
        return nil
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
