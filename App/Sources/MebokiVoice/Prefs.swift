import Foundation
import MebokiVoiceCore

enum InsertMode: String, CaseIterable {
    case paste, type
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
        static let showIsland = "showIsland"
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
        /// The Welcome window was finished or closed by the user (design_code.md §7).
        static let onboardingDone = "onboardingDone"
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
            Key.showIsland: true,
            Key.model: Catalog.recommended.id,
            Key.idleUnloadMinutes: 15,
            Key.stopAfterSilence: 0.0,
            Key.maxSeconds: 300.0,
            Key.historyKeep: HistoryKeep.default.rawValue,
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
    static var onboardingDone: Bool {
        get { d.bool(forKey: Key.onboardingDone) }
        set { d.set(newValue, forKey: Key.onboardingDone) }
    }
    /// The island under the menu bar while dictating. Problems (no microphone, no model) show even when off.
    static var showIsland: Bool { d.bool(forKey: Key.showIsland) }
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
    /// Longest dictation in seconds; recording stops by itself after it.
    static var maxSeconds: TimeInterval { d.double(forKey: Key.maxSeconds) }
}
