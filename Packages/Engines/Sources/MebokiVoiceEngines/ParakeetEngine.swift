import FluidAudio
import Foundation
import MebokiVoiceCore

/// Parakeet (v3 family) through FluidAudio, on CoreML with the encoder on the Neural Engine.
public actor ParakeetEngine: SpeechEngine {
    public nonisolated let model: SpeechModel
    private let modelsRoot: URL
    private var manager: AsrManager?

    /// - Parameter modelsRoot: the folder model files are downloaded into (one subfolder per repo).
    public init(model: SpeechModel, modelsRoot: URL) {
        precondition(model.engine == .parakeet)
        self.model = model
        self.modelsRoot = modelsRoot
    }

    public var isLoaded: Bool { manager != nil }

    nonisolated var version: AsrModelVersion {
        switch model.variant {
        case "v2": return .v2
        case "ultra": return .ultra
        case "redux": return .redux
        case "bark3": return .bark3
        case "bark3Clean": return .bark3Clean
        case "phonon25": return .phonon25
        default: return .v3
        }
    }

    /// The folder this model's files live in: `<modelsRoot>/parakeet/<FluidAudio's folder name>`. FluidAudio
    /// keeps each repo in a folder of its own name next to the one it's given, so use the same name.
    public nonisolated var directory: URL {
        modelsRoot.appendingPathComponent("parakeet", isDirectory: true)
            .appendingPathComponent(AsrModels.defaultCacheDirectory(for: version).lastPathComponent, isDirectory: true)
    }

    /// The pinned files are all here (downloaded by the app's ModelStore), or FluidAudio's own download is.
    public nonisolated var isOnDisk: Bool {
        model.isInstalled(in: modelsRoot) || AsrModels.modelsExist(at: directory, version: version)
    }

    public func load(progress: LoadProgress?) async throws {
        if manager != nil { return }
        let handler: ProgressHandler? = progress.map { report in
            { p in report(p.fractionCompleted, "\(p.phase)") }
        }
        do {
            // Pinned files on disk: load them as they are, with no network. Otherwise (voice-bench on a fresh
            // Mac) FluidAudio downloads the repo itself.
            let models = model.isInstalled(in: modelsRoot)
                ? try AsrModels.loadLocal(from: directory, version: version)
                : try await AsrModels.downloadAndLoad(to: directory, version: version, progressHandler: handler)
            let m = AsrManager(config: .default)
            try await m.loadModels(models)
            manager = m
        } catch {
            throw SpeechEngineError.loadFailed(error.localizedDescription)
        }
    }

    public func transcribe(samples: [Float], language: String?) async throws -> Transcript {
        if manager == nil { try await load(progress: nil) }
        guard let manager else { throw SpeechEngineError.notLoaded }
        // FluidAudio needs at least one second.
        guard samples.count >= Int(speechSampleRate) / 4 else { throw SpeechEngineError.tooShort }
        let padded = samples.count >= Int(speechSampleRate) ? samples
            : samples + [Float](repeating: 0, count: Int(speechSampleRate) - samples.count)
        if let language, !model.languages.supports(language) { throw SpeechEngineError.unsupportedLanguage(language) }
        let hint = language.flatMap { Language(rawValue: $0) }
        var state = TdtDecoderState.make(decoderLayers: await manager.decoderLayerCount)
        let start = Date()
        let result = try await manager.transcribe(padded, decoderState: &state, language: hint)
        return Transcript(text: result.text.trimmingCharacters(in: .whitespacesAndNewlines), language: language,
                          audioSeconds: Double(samples.count) / speechSampleRate,
                          processingSeconds: Date().timeIntervalSince(start))
    }

    public func unload() async {
        await manager?.cleanup()
        manager = nil
    }
}
