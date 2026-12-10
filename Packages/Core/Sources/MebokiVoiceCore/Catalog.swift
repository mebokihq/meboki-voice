import Foundation

/// Which engine runs a model.
public enum EngineKind: String, Codable, Sendable, CaseIterable {
    /// FluidAudio (Parakeet family on CoreML).
    case parakeet
    /// WhisperKit (Whisper on CoreML).
    case whisperKit
}

/// The languages a model can transcribe.
public enum LanguageSupport: Codable, Sendable, Hashable {
    case english
    /// Parakeet v3 family: 25 European languages.
    case european25
    /// Whisper: 99 languages.
    case whisper99

    public var count: Int {
        switch self {
        case .english: return 1
        case .european25: return 25
        case .whisper99: return 99
        }
    }

    /// Parakeet TDT v3's languages (ISO 639-1), from NVIDIA's model card.
    public static let european25Codes: Set<String> = [
        "bg", "hr", "cs", "da", "nl", "en", "et", "fi", "fr", "de", "el", "hu", "it",
        "lv", "lt", "mt", "pl", "pt", "ro", "sk", "sl", "es", "sv", "ru", "uk",
    ]

    public func supports(_ code: String) -> Bool {
        switch self {
        case .english: return code == "en"
        case .european25: return Self.european25Codes.contains(code)
        case .whisper99: return true
        }
    }
}

/// One downloadable speech model (PLAN §5.1).
public struct SpeechModel: Identifiable, Codable, Sendable, Hashable {
    /// Stable id, stored in settings and History. Never rename.
    public let id: String
    public let name: String
    /// Short name for tight places (the island): "Parakeet v3".
    public let shortName: String
    public let engine: EngineKind
    /// The engine's own name for the model: FluidAudio's `AsrModelVersion` case, or a WhisperKit folder in
    /// `argmaxinc/whisperkit-coreml`.
    public let variant: String
    public let languages: LanguageSupport
    public let licence: String
    /// Hugging Face repo the files come from.
    public let repo: String
    /// Download size in MB, measured in stage 0 (2026-12-09).
    public let downloadMB: Int
    public let tagline: String

    public init(id: String, name: String, shortName: String? = nil, engine: EngineKind, variant: String, languages: LanguageSupport,
                licence: String, repo: String, downloadMB: Int, tagline: String) {
        self.id = id
        self.name = name
        self.shortName = shortName ?? name
        self.engine = engine
        self.variant = variant
        self.languages = languages
        self.licence = licence
        self.repo = repo
        self.downloadMB = downloadMB
        self.tagline = tagline
    }
}

public enum Catalog {
    public static let parakeetV3 = SpeechModel(
        id: "parakeet-tdt-0.6b-v3", name: "Parakeet TDT 0.6B v3", shortName: "Parakeet v3", engine: .parakeet, variant: "v3",
        languages: .european25, licence: "CC-BY-4.0", repo: "FluidInference/parakeet-tdt-0.6b-v3-coreml",
        downloadMB: 461, tagline: "Fast, 25 European languages")
    public static let parakeetUltra = SpeechModel(
        id: "parakeet-ultra", name: "Parakeet Ultra", engine: .parakeet, variant: "ultra",
        languages: .european25, licence: "CC-BY-4.0", repo: "FluidInference/parakeet-ultra-coreml",
        downloadMB: 603, tagline: "Parakeet v3, retrained for accuracy")
    public static let whisperTurbo = SpeechModel(
        id: "whisper-large-v3-turbo", name: "Whisper Large v3 Turbo", shortName: "Whisper Turbo", engine: .whisperKit,
        variant: "openai_whisper-large-v3-v20240930_turbo_632MB", languages: .whisper99, licence: "MIT",
        repo: "argmaxinc/whisperkit-coreml", downloadMB: 616, tagline: "99 languages, accents and noise")
    /// Every model the app offers (PLAN D5, decided 2026-12-09 from the stage-0 benchmark): Parakeet v3 by default,
    /// Parakeet Ultra as the more accurate European row, Whisper Turbo for languages Parakeet doesn't cover.
    /// Whisper Small and Base were measured worse than Parakeet everywhere and no faster, so they aren't offered.
    public static let all: [SpeechModel] = [parakeetV3, parakeetUltra, whisperTurbo]

    public static let recommended = parakeetV3

    public static func model(id: String) -> SpeechModel? {
        all.first { $0.id == id }
    }
}
