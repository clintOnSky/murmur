import CryptoKit
import Foundation

/// Fetches Whisper models Murmur knows about from whisper.cpp's Hugging Face page, the first time
/// they're needed, and checks each against its published SHA-256 before using it.
enum WhisperModels {
    struct Model {
        let file: String
        let megabytes: Int
        let sha256: String
        var url: URL { URL(string: "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/\(file)")! }
    }

    static let known: [Model] = [
        Model(file: "ggml-large-v3-turbo-q5_0.bin", megabytes: 574,
              sha256: "394221709cd5ad1f40c46e6031ca61bce88931e6e088c188294c6d5a55ffa7e2"),
        Model(file: "ggml-small.en-q5_1.bin", megabytes: 190,
              sha256: "bfdff4894dcb76bbf647d56263ea2a96645423f1669176f4844a1bf8e478ad30"),
        Model(file: "ggml-base.en-q5_1.bin", megabytes: 60,
              sha256: "4baf70dd0d7c4247ba2b81fafd9c01005ac77c2f9ef064e00dcf195d0e2fdd2f"),
    ]

    static func model(_ file: String) -> Model? { known.first { $0.file == file } }

    /// Models on disk plus the known ones that can be downloaded, for the Settings picker.
    static var choices: [String] {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: Settings.modelsFolder.path)) ?? []
        return Array(Set(files.filter { $0.hasSuffix(".bin") } + known.map(\.file))).sorted()
    }

    static func isDownloaded(_ file: String) -> Bool {
        FileManager.default.fileExists(atPath: Settings.modelsFolder.appendingPathComponent(file).path)
    }

    private static var running: ModelDownload?

    /// Downloads `model` into the models folder. `progress` and `done` run on the main thread.
    /// A second call while one is running just replaces the callbacks.
    static func download(_ model: Model, progress: @escaping (Double) -> Void, done: @escaping (Error?) -> Void) {
        if let running, running.model.file == model.file {
            running.progress = progress
            running.done = done
            return
        }
        running?.cancel()
        let job = ModelDownload(model: model, progress: progress) { error in
            running = nil
            done(error)
        }
        running = job
        job.start()
    }
}

private final class ModelDownload: NSObject, URLSessionDownloadDelegate {
    let model: WhisperModels.Model
    var progress: (Double) -> Void
    var done: (Error?) -> Void
    private var session: URLSession?

    init(model: WhisperModels.Model, progress: @escaping (Double) -> Void, done: @escaping (Error?) -> Void) {
        self.model = model
        self.progress = progress
        self.done = done
    }

    func start() {
        let session = URLSession(configuration: .default, delegate: self, delegateQueue: nil)
        self.session = session
        session.downloadTask(with: model.url).resume()
    }

    func cancel() { session?.invalidateAndCancel() }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData _: Int64,
                    totalBytesWritten written: Int64, totalBytesExpectedToWrite expected: Int64) {
        let total = expected > 0 ? Double(expected) : Double(model.megabytes) * 1_000_000
        let fraction = min(1, Double(written) / total)
        DispatchQueue.main.async { self.progress(fraction) }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        // The temporary file is deleted when this returns, so check and move it now.
        var failure: Error?
        if let status = (downloadTask.response as? HTTPURLResponse)?.statusCode, status != 200 {
            failure = Self.error("The download server answered \(status).")
        } else if Self.sha256(of: location) != model.sha256 {
            failure = Self.error("The downloaded model didn't match its checksum.")
        } else {
            let folder = Settings.modelsFolder
            let target = folder.appendingPathComponent(model.file)
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                if FileManager.default.fileExists(atPath: target.path) { try FileManager.default.removeItem(at: target) }
                try FileManager.default.moveItem(at: location, to: target)
            } catch { failure = error }
        }
        finish(failure)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error { finish(error) }
    }

    private var finished = false
    private func finish(_ error: Error?) {
        DispatchQueue.main.async {
            guard !self.finished else { return }
            self.finished = true
            self.session?.finishTasksAndInvalidate()
            self.done(error)
        }
    }

    private static func sha256(of url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hash = SHA256()
        while let chunk = try? handle.read(upToCount: 8 << 20), !chunk.isEmpty { hash.update(data: chunk) }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private static func error(_ message: String) -> NSError {
        NSError(domain: "Murmur", code: 4, userInfo: [NSLocalizedDescriptionKey: message])
    }
}
