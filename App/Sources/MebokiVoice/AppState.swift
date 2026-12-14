import AppKit
import Combine
import MebokiVoiceCore

/// What the popover, the menu and Settings show; `AppDelegate` keeps it current (design_code.md §3–5).
@MainActor
final class AppState: ObservableObject {
    enum Phase: Equatable {
        case idle
        case listening(since: Date)
        case writing
    }

    /// The selected model's engine.
    enum LoadState: Equatable {
        case idle, loading, ready, failed(String)
    }

    /// A recent dictation for the popover and the menu: History's newest entries, or this session's when History
    /// is off (memory only).
    struct Recent: Identifiable, Equatable {
        var id = UUID()
        let text: String
        let date: Date
    }

    @Published var phase: Phase = .idle
    @Published var loadState: LoadState = .idle
    /// Models loading for the first time after a download (the Neural Engine compile, design_code.md §5.3).
    @Published var preparing: Set<String> = []
    @Published var model: SpeechModel = Prefs.model
    @Published private(set) var recent: [Recent] = []
    /// Microphone level 0…1 while listening (the popover's model-row meter).
    @Published var level: Double = 0
    #if DEBUG
    /// Demo frames (`--popover-demo --frames`): the model row's meter shows `level` while idle.
    var demoMeter = false
    #endif
    @Published var accessibilityGranted = AX.isTrusted()
    @Published var microphone = AudioCapture.permission
    /// "Press 🌐 key to": 0 Do Nothing (`KeyMonitor.globeKeyAction`).
    @Published var globeAction = KeyMonitor.globeKeyAction
    @Published var shortcut = Prefs.shortcut
    @Published var keyMode = Prefs.keyMode
    @Published var language = Prefs.language

    func addRecent(_ text: String) {
        recent.insert(Recent(text: text, date: Date()), at: 0)
        if recent.count > 5 { recent.removeLast(recent.count - 5) }
    }

    func setRecent(_ list: [Recent]) {
        let five = Array(list.prefix(5))
        if five != recent { recent = five }
    }

    var lastText: String? { recent.first?.text }

    var isRecording: Bool { if case .listening = phase { return true } else { return false } }

    /// The first thing that stops dictation from working, if any.
    enum Problem: Equatable {
        case accessibility, microphone, noModel, modelFailed(String), globeKey
    }

    func problem(installed: Bool) -> Problem? {
        if !accessibilityGranted { return .accessibility }
        if microphone == .denied || microphone == .restricted { return .microphone }
        if !installed { return .noModel }
        if case .failed(let why) = loadState { return .modelFailed(why) }
        if shortcut.isFn, globeAction != 0 { return .globeKey }
        return nil
    }
}

extension AppState.Problem {
    /// The popover's status line.
    var status: String {
        switch self {
        case .accessibility: "Allow Accessibility to insert text"
        case .microphone: "Allow the microphone"
        case .noModel: "No model yet"
        case .modelFailed: "The model couldn't load"
        case .globeKey: "macOS also uses the 🌐 key"
        }
    }

    /// True when dictation can't run at all (the Globe setting only gets in the way).
    var blocks: Bool { self != .globeKey }
}

extension AppState.Recent {
    /// "now", "2 min", "1 h", "3 d".
    func age(now: Date = Date()) -> String {
        let s = now.timeIntervalSince(date)
        if s < 60 { return "now" }
        if s < 3600 { return "\(Int(s / 60)) min" }
        if s < 86_400 { return "\(Int(s / 3600)) h" }
        return "\(Int(s / 86_400)) d"
    }
}

/// Languages by their own names, for the language pickers (design_code.md §5.1).
enum SpokenLanguage {
    /// Whisper's extra languages offered besides Parakeet's 25 (Whisper knows 99; these are the common ones).
    static let whisperExtra = ["ar", "zh", "hi", "ja", "ko", "tr", "he", "id", "th", "vi", "fa", "ms", "ca", "no"]

    static func codes(for model: SpeechModel) -> [String] {
        var codes = Array(model.languages == .apple ? LanguageSupport.appleCodes : LanguageSupport.european25Codes)
        if model.languages == .whisper99 { codes += whisperExtra }
        return codes.sorted { name($0).localizedCaseInsensitiveCompare(name($1)) == .orderedAscending }
    }

    /// "Deutsch", "English", "Español".
    static func name(_ code: String) -> String {
        let n = Locale(identifier: code).localizedString(forLanguageCode: code) ?? code
        return n.prefix(1).uppercased() + n.dropFirst()
    }

    static func title(_ code: String?) -> String { code.map(name) ?? "Auto-detect" }

    /// The "no language chosen" choice: Apple Speech can't detect, it uses the Mac's language.
    static func autoTitle(for model: SpeechModel) -> String {
        model.languages == .apple ? "Mac's language" : "Auto-detect"
    }
}
