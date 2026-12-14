import Foundation
import MebokiVoiceCore

public enum Engines {
    /// `~/Library/Application Support/Meboki Voice/Models`: the app's own models, never shared with Meboki
    /// (PLAN D3).
    public static var defaultModelsRoot: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Meboki Voice", isDirectory: true)
            .appendingPathComponent("Models", isDirectory: true)
    }

    public static func make(_ model: SpeechModel, modelsRoot: URL = defaultModelsRoot) -> any SpeechEngine {
        switch model.engine {
        case .parakeet: return ParakeetEngine(model: model, modelsRoot: modelsRoot)
        case .whisperKit: return WhisperKitEngine(model: model, modelsRoot: modelsRoot)
        case .apple: return AppleSpeechEngine(model: model)
        }
    }
}
