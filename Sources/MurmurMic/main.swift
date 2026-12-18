import AVFoundation
import Foundation

// Murmur's meeting microphone. Murmur starts this small helper while it records a call.
//
// Call apps (WhatsApp, FaceTime, Zoom...) open the microphone in Apple's voice-processing mode,
// and while they do, macOS can hand plain listeners nothing but silence. So this helper opens the
// mic in voice-processing mode too, which also removes the other person's voice coming out of the
// speakers. It runs as its own process because voice processing inside Murmur stops Murmur from
// recording the Mac's audio.
//
// Output: 16 kHz mono 32-bit float samples, little-endian, on stdout. "ready" or an error on stderr.
// It quits when Murmur closes its stdin (or Murmur dies).

let sampleRate: Double = 16000
setvbuf(stdout, nil, _IONBF, 0)
signal(SIGPIPE, SIG_IGN)

func fail(_ message: String, _ code: Int32) -> Never {
    FileHandle.standardError.write(Data("error: \(message)\n".utf8))
    exit(code)
}

let engine = AVAudioEngine()
let input = engine.inputNode
do { try input.setVoiceProcessingEnabled(true) } catch { fail("voice processing: \(error.localizedDescription)", 2) }
if #available(macOS 14.0, *) {
    // Keep the call (and everything else) at its normal volume.
    input.voiceProcessingOtherAudioDuckingConfiguration = .init(enableAdvancedDucking: false, duckingLevel: .min)
}
let format = input.outputFormat(forBus: 0)
guard format.sampleRate > 0, format.channelCount > 0 else { fail("no microphone found", 3) }

// Voice processing reports several channels; the first is the cleaned-up microphone.
let mono = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: format.sampleRate, channels: 1, interleaved: false)!
let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false)!
guard let converter = AVAudioConverter(from: mono, to: target) else { fail("can't convert \(format)", 4) }
let out = FileHandle.standardOutput

input.installTap(onBus: 0, bufferSize: 4096, format: format) { buffer, _ in
    guard let source = buffer.floatChannelData?[0], buffer.frameLength > 0,
          let first = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: buffer.frameLength) else { return }
    first.frameLength = buffer.frameLength
    first.floatChannelData![0].update(from: source, count: Int(buffer.frameLength))
    let capacity = AVAudioFrameCount(Double(buffer.frameLength) * sampleRate / format.sampleRate) + 32
    guard let converted = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return }
    var fed = false
    var error: NSError?
    converter.convert(to: converted, error: &error) { _, status in
        if fed { status.pointee = .noDataNow; return nil }
        fed = true; status.pointee = .haveData; return first
    }
    guard error == nil, let data = converted.floatChannelData?[0], converted.frameLength > 0 else { return }
    let bytes = Data(bytes: data, count: Int(converted.frameLength) * MemoryLayout<Float>.size)
    do { try out.write(contentsOf: bytes) } catch { exit(0) }   // Murmur stopped listening
}
// When the mic's settings change (another app, a headset plugged in...) macOS stops the engine.
// Quit, and Murmur starts a fresh helper on the new settings.
NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { _ in
    FileHandle.standardError.write(Data("microphone settings changed\n".utf8))
    exit(7)
}
_ = engine.outputNode   // voice processing needs the output side to exist
engine.prepare()
do { try engine.start() } catch { fail("start: \(error.localizedDescription)", 5) }
FileHandle.standardError.write(Data("ready \(Int(format.sampleRate)) Hz, \(format.channelCount) ch\n".utf8))

// Quit when Murmur closes our stdin or goes away.
DispatchQueue.global().async {
    while true {
        let data = FileHandle.standardInput.availableData
        if data.isEmpty { engine.stop(); exit(0) }
    }
}
signal(SIGTERM) { _ in _exit(0) }
dispatchMain()
