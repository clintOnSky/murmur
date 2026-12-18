import AppKit

if CommandLine.arguments.count > 2, CommandLine.arguments[1] == "--selftest" {
    SelfTest.run(Array(CommandLine.arguments.dropFirst(2)))
    exit(0)
}

if CommandLine.arguments.count == 4, CommandLine.arguments[1] == "--meetingtest" {
    SelfTest.meeting(you: CommandLine.arguments[2], them: CommandLine.arguments[3])
    exit(0)
}

if CommandLine.arguments.count > 2, CommandLine.arguments[1] == "--livetest" {
    SelfTest.live(Array(CommandLine.arguments.dropFirst(2)))
    exit(0)
}

if CommandLine.arguments.count > 2, CommandLine.arguments[1] == "--overlaydemo" {
    NSApplication.shared.setActivationPolicy(.accessory)
    SelfTest.live(Array(CommandLine.arguments.dropFirst(2)), overlay: OverlayController())
    exit(0)
}

// Screenshots of every page of the window, light and dark, for design review.
if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--snapshots" {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    SelfTest.snapshots(to: CommandLine.arguments[2])
    exit(0)
}

// Checks that a meeting hears your microphone (and the Mac's audio) together.
if CommandLine.arguments.count == 2, CommandLine.arguments[1] == "--detectortest" {
    exit(SelfTest.detectorCheck() ? 0 : 1)
}
// Shows what call detection sees (apps using the mic, browser window titles).
if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--callcheck" {
    try? MeetingDetector.report().write(toFile: CommandLine.arguments[2], atomically: true, encoding: .utf8)
    exit(0)
}
if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--miccheck" {
    SelfTest.micCheck(to: CommandLine.arguments[2])
    exit(0)
}

// Downloads one known Whisper model into the models folder, as a fresh install would.
if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--download" {
    guard let model = WhisperModels.model(CommandLine.arguments[2]) else { print("unknown model"); exit(1) }
    var last = -1
    WhisperModels.download(model, progress: { f in
        let pct = Int(f * 100)
        if pct / 25 != last / 25 { print("  \(pct)%") }
        last = pct
    }, done: { error in
        print(error.map { "failed: \($0.localizedDescription)" } ?? "saved to \(Settings.modelsFolder.appendingPathComponent(model.file).path)")
        exit(error == nil ? 0 : 1)
    })
    RunLoop.main.run()
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory) // menu bar only, no Dock icon
app.run()
