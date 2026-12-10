import Foundation
import MebokiVoiceCore

/// The key used to dictate. Modifier-only keys are watched with an event tap (Keys/KeyMonitor.swift).
enum DictationKey: String, CaseIterable {
    case fn, rightCommand, rightOption, rightControl

    /// `kVK_*` of the key's flagsChanged event.
    var keyCode: Int64 {
        switch self {
        case .fn: return 63
        case .rightCommand: return 54
        case .rightOption: return 61
        case .rightControl: return 62
        }
    }

    var title: String {
        switch self {
        case .fn: return "fn (Globe)"
        case .rightCommand: return "Right ⌘"
        case .rightOption: return "Right ⌥"
        case .rightControl: return "Right ⌃"
        }
    }
}

enum InsertMode: String, CaseIterable {
    case paste, type
}

/// Settings stored in UserDefaults (the Settings window comes in stage 3).
enum Prefs {
    private static var d: UserDefaults { .standard }

    static var dictationKey: DictationKey {
        get { d.string(forKey: "dictationKey").flatMap(DictationKey.init) ?? .fn }
        set { d.set(newValue.rawValue, forKey: "dictationKey") }
    }
    static var keyMode: KeyMode {
        get { d.string(forKey: "keyMode").flatMap(KeyMode.init) ?? .hold }
        set { d.set(newValue.rawValue, forKey: "keyMode") }
    }
    static var insertMode: InsertMode {
        get { d.string(forKey: "insertMode").flatMap(InsertMode.init) ?? .paste }
        set { d.set(newValue.rawValue, forKey: "insertMode") }
    }
    static var addSpaceAfter: Bool {
        get { d.object(forKey: "addSpaceAfter") as? Bool ?? true }
        set { d.set(newValue, forKey: "addSpaceAfter") }
    }
    static var sounds: Bool {
        get { d.object(forKey: "sounds") as? Bool ?? true }
        set { d.set(newValue, forKey: "sounds") }
    }
    /// The island under the menu bar while dictating. Problems (no microphone, no model) show even when off.
    static var showIsland: Bool {
        get { d.object(forKey: "showIsland") as? Bool ?? true }
        set { d.set(newValue, forKey: "showIsland") }
    }
    static var model: SpeechModel {
        get { d.string(forKey: "modelID").flatMap(Catalog.model(id:)) ?? Catalog.recommended }
        set { d.set(newValue.id, forKey: "modelID") }
    }
    /// ISO 639-1 code, or nil for Auto.
    static var language: String? {
        get { d.string(forKey: "language") }
        set { d.set(newValue, forKey: "language") }
    }
    /// Longest dictation in seconds; recording stops by itself after it.
    static var maxSeconds: TimeInterval {
        get { d.object(forKey: "maxSeconds") as? Double ?? 300 }
        set { d.set(newValue, forKey: "maxSeconds") }
    }
}
