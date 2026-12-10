import Foundation

/// The sample rate every engine takes: 16 kHz mono Float32 in -1…1.
public let speechSampleRate: Double = 16_000

/// What an engine heard.
public struct Transcript: Codable, Sendable, Equatable {
    /// The text as the engine wrote it (before Meboki Voice's own clean-up).
    public var text: String
    /// The language the engine detected or was told, as an ISO 639-1 code, when it reports one.
    public var language: String?
    /// Seconds of audio transcribed.
    public var audioSeconds: Double
    /// Seconds the engine took, load excluded.
    public var processingSeconds: Double

    public init(text: String, language: String? = nil, audioSeconds: Double, processingSeconds: Double) {
        self.text = text
        self.language = language
        self.audioSeconds = audioSeconds
        self.processingSeconds = processingSeconds
    }
}

/// Download or load progress, 0…1, with a short phase name ("Downloading", "Compiling").
public typealias LoadProgress = @Sendable (_ fraction: Double, _ phase: String) -> Void

/// One speech-to-text engine with one model. Implementations live in `MebokiVoiceEngines` (they need CoreML).
///
/// `load` may download the model the first time; `transcribe` loads it first if needed. One transcription at
/// a time per engine.
public protocol SpeechEngine: AnyObject, Sendable {
    var model: SpeechModel { get }
    /// The model's files are downloaded (loading won't need the network).
    var isOnDisk: Bool { get }
    var isLoaded: Bool { get async }
    func load(progress: LoadProgress?) async throws
    /// - Parameters:
    ///   - samples: 16 kHz mono audio.
    ///   - language: an ISO 639-1 code, or nil for the engine's own detection.
    func transcribe(samples: [Float], language: String?) async throws -> Transcript
    func unload() async
}

public enum SpeechEngineError: Error, LocalizedError, Equatable {
    case tooShort
    case notLoaded
    case unsupportedLanguage(String)
    case loadFailed(String)

    public var errorDescription: String? {
        switch self {
        case .tooShort: return "The recording is too short."
        case .notLoaded: return "The speech model isn't loaded."
        case .unsupportedLanguage(let code): return "This model doesn't support the language “\(code)”."
        case .loadFailed(let reason): return "The speech model couldn't load: \(reason)"
        }
    }
}
