// swift-tools-version:5.9
import Foundation
import PackageDescription

// whisper.cpp is built from source into vendor/whisper by scripts/whisper.sh (build.sh runs it),
// as static libraries with the GPU code inside, so the app needs nothing installed.
let whisper = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("vendor/whisper").path

let package = Package(
    name: "Murmur",
    platforms: [.macOS(.v14)],
    targets: [
        .systemLibrary(name: "CWhisper", path: "Sources/CWhisper"),
        .executableTarget(
            name: "Murmur",
            dependencies: ["CWhisper"],
            path: "Sources/Murmur",
            swiftSettings: [.unsafeFlags(["-Xcc", "-I\(whisper)/include"])],
            linkerSettings: [
                .unsafeFlags(["-L\(whisper)/lib"]),
                .linkedLibrary("whisper"), .linkedLibrary("ggml"), .linkedLibrary("ggml-base"),
                .linkedLibrary("ggml-cpu"), .linkedLibrary("ggml-metal"), .linkedLibrary("ggml-blas"),
                .linkedLibrary("c++"),
                .linkedFramework("Accelerate"), .linkedFramework("Metal"), .linkedFramework("Foundation"),
            ]
        ),
        // The meeting microphone helper (see Sources/MurmurMic/main.swift), bundled next to Murmur.
        .executableTarget(name: "MurmurMic", path: "Sources/MurmurMic"),
    ]
)
