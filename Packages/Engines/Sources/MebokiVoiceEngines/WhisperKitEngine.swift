import Foundation
import MebokiVoiceCore
import WhisperKit

/// Whisper through WhisperKit, on CoreML.
public actor WhisperKitEngine: SpeechEngine {
    public nonisolated let model: SpeechModel
    private let modelsRoot: URL
    private var pipe: WhisperKit?

    public init(model: SpeechModel, modelsRoot: URL) {
        precondition(model.engine == .whisperKit)
        self.model = model
        self.modelsRoot = modelsRoot
    }

    public var isLoaded: Bool { pipe != nil }

    /// WhisperKit keeps `models/<repo>/<variant>` under this folder.
    public nonisolated var downloadBase: URL {
        modelsRoot.appendingPathComponent("whisperkit", isDirectory: true)
    }

    /// Where WhisperKit puts this model's files.
    public nonisolated var folder: URL {
        downloadBase.appendingPathComponent("models", isDirectory: true)
            .appendingPathComponent(model.repo, isDirectory: true)
            .appendingPathComponent(model.variant, isDirectory: true)
    }

    public nonisolated var isOnDisk: Bool {
        if model.isInstalled(in: modelsRoot) { return true }
        let fm = FileManager.default
        return ["AudioEncoder.mlmodelc", "TextDecoder.mlmodelc", "MelSpectrogram.mlmodelc"].allSatisfy {
            fm.fileExists(atPath: folder.appendingPathComponent($0).path)
        }
    }

    public func load(progress: LoadProgress?) async throws {
        if pipe != nil { return }
        do {
            // Pinned files on disk (the app's ModelStore): no network. Otherwise WhisperKit downloads them.
            let folder = model.isInstalled(in: modelsRoot) ? self.folder
                : try await WhisperKit.download(
                    variant: model.variant, downloadBase: downloadBase, from: model.repo,
                    progressCallback: { p in progress?(p.fractionCompleted, "Downloading") })
            progress?(1, "Loading")
            let config = WhisperKitConfig(
                model: model.variant, downloadBase: downloadBase, modelRepo: model.repo,
                modelFolder: folder.path, tokenizerFolder: downloadBase, verbose: false, logLevel: .error, prewarm: true, load: true,
                download: false)
            pipe = try await WhisperKit(config)
        } catch {
            throw SpeechEngineError.loadFailed(error.localizedDescription)
        }
    }

    public func transcribe(samples: [Float], language: String?) async throws -> Transcript {
        if pipe == nil { try await load(progress: nil) }
        guard let pipe else { throw SpeechEngineError.notLoaded }
        guard samples.count >= Int(speechSampleRate) / 4 else { throw SpeechEngineError.tooShort }
        let options = DecodingOptions(
            task: .transcribe, language: language, temperature: 0, usePrefillPrompt: true,
            detectLanguage: language == nil, skipSpecialTokens: true, withoutTimestamps: true,
            chunkingStrategy: .vad)
        let start = Date()
        let results = try await pipe.transcribe(audioArray: samples, decodeOptions: options)
        let text = results.map(\.text).joined(separator: " ")
            .replacingOccurrences(of: "  ", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return Transcript(text: text, language: results.first?.language ?? language,
                          audioSeconds: Double(samples.count) / speechSampleRate,
                          processingSeconds: Date().timeIntervalSince(start))
    }

    public func unload() async {
        await pipe?.unloadModels()
        pipe = nil
    }
}
