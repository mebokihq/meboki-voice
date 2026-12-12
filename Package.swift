// swift-tools-version: 6.1
import PackageDescription

let package = Package(
    name: "MebokiVoice",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "MebokiVoice", targets: ["MebokiVoice"]),
        .library(name: "MebokiVoiceCore", targets: ["MebokiVoiceCore"]),
    ],
    dependencies: [
        // Parakeet on CoreML / the Neural Engine (Apache-2.0). ASR and VAD only: no TTS, diarization or the
        // NeMo text-normalization engine (traits are Swift 6.2+; older toolchains link everything).
        .package(url: "https://github.com/FluidInference/FluidAudio", exact: "0.18.6", traits: []),
        // Whisper on CoreML (MIT).
        .package(url: "https://github.com/argmaxinc/WhisperKit", exact: "1.1.1"),
        // Updates of official builds (MIT), as in Meboki.
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.10.1"),
    ],
    targets: [
        // Pure Swift: catalog, engine protocol, word error rate, text clean-up. No AppKit, unit-tested.
        .target(name: "MebokiVoiceCore", path: "Packages/Core/Sources/MebokiVoiceCore"),
        .testTarget(
            name: "MebokiVoiceCoreTests",
            dependencies: ["MebokiVoiceCore"],
            path: "Packages/Core/Tests/MebokiVoiceCoreTests"
        ),
        // Speech engines behind `SpeechEngine` (CoreML). Shared by the app and the benchmark runner.
        .target(
            name: "MebokiVoiceEngines",
            dependencies: [
                "MebokiVoiceCore",
                .product(name: "FluidAudio", package: "FluidAudio"),
                .product(name: "WhisperKit", package: "WhisperKit"),
            ],
            path: "Packages/Engines/Sources/MebokiVoiceEngines"
        ),
        // eval/: transcribes the test set with one engine and model and times it (`eval/README.md`).
        .executableTarget(
            name: "voice-bench",
            dependencies: ["MebokiVoiceCore", "MebokiVoiceEngines"],
            path: "eval/bench"
        ),
        // Menu-bar app.
        .executableTarget(
            name: "MebokiVoice",
            dependencies: ["MebokiVoiceCore", "MebokiVoiceEngines", .product(name: "Sparkle", package: "Sparkle")],
            path: "App/Sources/MebokiVoice"
        ),
    ],
    swiftLanguageModes: [.v5]
)
