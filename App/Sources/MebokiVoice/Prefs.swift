import AppKit
import MebokiVoiceCore

enum InsertMode: String, CaseIterable {
    case paste, type
}

/// Settings › General › Appearance: follow macOS, or always light or dark. The island is dark either way, and the
/// menu-bar icon follows the menu bar.
enum AppearanceMode: String, CaseIterable {
    case system, light, dark

    var title: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    /// Sets the whole app's appearance; nil hands it back to macOS, including Auto day and night.
    @MainActor func apply() {
        let name: NSAppearance.Name? = switch self {
        case .system: nil
        case .light: .aqua
        case .dark: .darkAqua
        }
        guard NSApp.appearance?.name != name else { return }
        NSApp.appearance = name.flatMap { NSAppearance(named: $0) }
    }
}

/// Settings stored in UserDefaults (design_code.md §8). Settings views bind to the same keys with `@AppStorage`
/// (`Prefs.Key`); the app reads them here when it needs them, and `AppDelegate` follows changes through
/// `UserDefaults.didChangeNotification`.
enum Prefs {
    enum Key {
        static let shortcut = "dictationShortcut"
        static let legacyKey = "dictationKey"
        static let keyMode = "keyMode"
        static let language = "language"
        static let insertMode = "insertMode"
        static let restoreClipboard = "restoreClipboard"
        static let addSpaceAfter = "addSpaceAfter"
        static let showInMenuBar = "showInMenuBar"
        static let sounds = "sounds"
        static let appearance = "appearance"
        static let showIsland = "showIsland"
        static let liveText = "liveText"
        static let model = "modelID"
        static let idleUnloadMinutes = "idleUnloadMinutes"
        static let inputDevice = "inputDeviceUID"
        static let stopAfterSilence = "stopAfterSilence"
        static let maxSeconds = "maxSeconds"
        static let log = "debugLog"
        static let settingsWindowSize = "settingsWindowSize"
        static let lastSettingsPane = "lastSettingsPane"
        /// Settings › History › Keep dictations (`HistoryKeep`, default forever: D2).
        static let historyKeep = "historyKeep"
        /// Settings › Text (design_code.md §5.5): clean-up switches and the user's words.
        static let removeFillers = "removeFillers"
        static let spokenPunctuation = "spokenPunctuation"
        static let yourWords = "yourWords"
        /// The Welcome window was finished or closed by the user (design_code.md §7).
        static let onboardingDone = "onboardingDone"
        /// Launch at login was turned on by default once (first run only), so a later "off" stays off.
        static let launchAtLoginDefaulted = "launchAtLoginDefaulted"
        /// Licence notices, each shown once (`LicenceNoticeFlags`).
        static let trialEndNoticeShown = "trialEndNoticeShown"
        static let lastDayNoticeShown = "lastDayNoticeShown"
        static let twoDaysNoticeShown = "twoDaysNoticeShown"
        static let revokedNoticeShownKid = "revokedNoticeShownKid"
        /// Time saved by dictating (`TimeSaved`, JSON): numbers only, never sent. Reset in Settings › Privacy.
        static let timeSaved = "timeSaved"
    }

    private static var d: UserDefaults { .standard }

    /// Defaults for every key, registered at launch so `@AppStorage` and these getters agree.
    static func register() {
        d.register(defaults: [
            Key.keyMode: KeyMode.hold.rawValue,
            Key.insertMode: InsertMode.paste.rawValue,
            Key.restoreClipboard: true,
            Key.addSpaceAfter: true,
            Key.showInMenuBar: true,
            Key.sounds: true,
            Key.appearance: AppearanceMode.system.rawValue,
            Key.showIsland: true,
            Key.liveText: false,
            Key.model: Catalog.recommended.id,
            Key.idleUnloadMinutes: 15,
            Key.stopAfterSilence: 0.0,
            Key.maxSeconds: 300.0,
            Key.historyKeep: HistoryKeep.default.rawValue,
            Key.removeFillers: true,
            Key.spokenPunctuation: true,
        ])
        // Stage 1 stored a modifier name under `dictationKey`.
        if d.data(forKey: Key.shortcut) == nil, let old = d.string(forKey: Key.legacyKey) {
            let map: [String: ModifierKey] = ["fn": .fn, "rightCommand": .rightCommand, "rightOption": .rightOption,
                                              "rightControl": .rightControl]
            if let m = map[old] { shortcut = .modifier(m) }
            d.removeObject(forKey: Key.legacyKey)
        }
    }

    static var shortcut: DictationShortcut {
        get { DictationShortcut.decode(d.data(forKey: Key.shortcut)) ?? .default }
        set { d.set(newValue.encoded(), forKey: Key.shortcut) }
    }
    static var keyMode: KeyMode {
        get { d.string(forKey: Key.keyMode).flatMap(KeyMode.init) ?? .hold }
        set { d.set(newValue.rawValue, forKey: Key.keyMode) }
    }
    static var insertMode: InsertMode {
        get { d.string(forKey: Key.insertMode).flatMap(InsertMode.init) ?? .paste }
        set { d.set(newValue.rawValue, forKey: Key.insertMode) }
    }
    static var restoreClipboard: Bool { d.bool(forKey: Key.restoreClipboard) }
    static var addSpaceAfter: Bool { d.bool(forKey: Key.addSpaceAfter) }
    static var showInMenuBar: Bool {
        get { d.bool(forKey: Key.showInMenuBar) }
        set { d.set(newValue, forKey: Key.showInMenuBar) }
    }
    static var sounds: Bool { d.bool(forKey: Key.sounds) }
    static var appearance: AppearanceMode { d.string(forKey: Key.appearance).flatMap(AppearanceMode.init) ?? .system }
    static var onboardingDone: Bool {
        get { d.bool(forKey: Key.onboardingDone) }
        set { d.set(newValue, forKey: Key.onboardingDone) }
    }
    static var launchAtLoginDefaulted: Bool {
        get { d.bool(forKey: Key.launchAtLoginDefaulted) }
        set { d.set(newValue, forKey: Key.launchAtLoginDefaulted) }
    }
    /// The island under the menu bar while dictating. Problems (no microphone, no model) show even when off.
    static var showIsland: Bool { d.bool(forKey: Key.showIsland) }
    /// Live text under Listening (PLAN D7); only with the island on.
    static var liveText: Bool { showIsland && d.bool(forKey: Key.liveText) }
    static var model: SpeechModel {
        get { d.string(forKey: Key.model).flatMap(Catalog.model(id:)) ?? Catalog.recommended }
        set { d.set(newValue.id, forKey: Key.model) }
    }
    /// ISO 639-1 code, or nil for Auto (stored as "" by the Settings picker).
    static var language: String? {
        get { d.string(forKey: Key.language).flatMap { $0.isEmpty ? nil : $0 } }
        set { d.set(newValue ?? "", forKey: Key.language) }
    }
    /// Minutes of no dictation before the model is unloaded; 0 = never.
    static var idleUnloadMinutes: Int { d.integer(forKey: Key.idleUnloadMinutes) }
    /// The input device's Core Audio UID, or nil for the system default.
    static var inputDeviceUID: String? {
        get { d.string(forKey: Key.inputDevice) }
        set { d.set(newValue, forKey: Key.inputDevice) }
    }
    /// Toggle mode: seconds of silence after speech that end a dictation; 0 = off.
    static var stopAfterSilence: TimeInterval { d.double(forKey: Key.stopAfterSilence) }
    /// How long History keeps dictations.
    static var historyKeep: HistoryKeep {
        get { d.string(forKey: Key.historyKeep).flatMap(HistoryKeep.init) ?? .default }
        set { d.set(newValue.rawValue, forKey: Key.historyKeep) }
    }
    /// Names and terms the clean-up writes the user's way, in the order added.
    static var yourWords: [String] {
        get { d.stringArray(forKey: Key.yourWords) ?? [] }
        set { d.set(newValue, forKey: Key.yourWords) }
    }
    /// The clean-up for one dictation in `language` (set in Settings or detected; nil when unknown).
    static func cleanup(language: String?) -> CleanupOptions {
        CleanupOptions(removeFillers: d.bool(forKey: Key.removeFillers),
                       spokenPunctuation: d.bool(forKey: Key.spokenPunctuation),
                       yourWords: yourWords, language: language)
    }
    /// The one-time licence notices already shown.
    static var licenceFlags: LicenceNoticeFlags {
        get {
            LicenceNoticeFlags(trialEndNoticeShown: d.bool(forKey: Key.trialEndNoticeShown),
                               lastDayNoticeShown: d.bool(forKey: Key.lastDayNoticeShown),
                               twoDaysNoticeShown: d.bool(forKey: Key.twoDaysNoticeShown),
                               revokedNoticeShownKid: d.string(forKey: Key.revokedNoticeShownKid))
        }
        set {
            d.set(newValue.trialEndNoticeShown, forKey: Key.trialEndNoticeShown)
            d.set(newValue.lastDayNoticeShown, forKey: Key.lastDayNoticeShown)
            d.set(newValue.twoDaysNoticeShown, forKey: Key.twoDaysNoticeShown)
            d.set(newValue.revokedNoticeShownKid, forKey: Key.revokedNoticeShownKid)
        }
    }
    static func resetLicenceNotices() { licenceFlags = LicenceNoticeFlags() }
    static var timeSaved: TimeSaved {
        get { TimeSaved.decode(d.data(forKey: Key.timeSaved)) }
        set { d.set(newValue.encoded, forKey: Key.timeSaved) }
    }
    /// Longest dictation in seconds; recording stops by itself after it.
    static var maxSeconds: TimeInterval { d.double(forKey: Key.maxSeconds) }
}
