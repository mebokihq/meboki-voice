import Foundation

/// A modifier key that can be the dictation key on its own (PLAN V3). Watched as flagsChanged events.
public enum ModifierKey: String, Codable, Sendable, CaseIterable {
    case fn, rightCommand, rightOption, rightControl

    /// `kVK_*` of the key's flagsChanged event.
    public var keyCode: UInt16 {
        switch self {
        case .fn: return 63
        case .rightCommand: return 54
        case .rightOption: return 61
        case .rightControl: return 62
        }
    }

    /// The keycap text: "fn", "Right ⌘".
    public var label: String {
        switch self {
        case .fn: return "fn"
        case .rightCommand: return "Right ⌘"
        case .rightOption: return "Right ⌥"
        case .rightControl: return "Right ⌃"
        }
    }

    /// For menus: "fn (Globe)", "Right ⌘".
    public var title: String { self == .fn ? "fn (Globe)" : label }

    public init?(keyCode: UInt16) {
        guard let k = Self.allCases.first(where: { $0.keyCode == keyCode }) else { return nil }
        self = k
    }
}

/// Modifier flags of a shortcut, independent of AppKit and CoreGraphics.
public struct ShortcutModifiers: OptionSet, Codable, Sendable, Hashable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let control = ShortcutModifiers(rawValue: 1 << 0)
    public static let option = ShortcutModifiers(rawValue: 1 << 1)
    public static let shift = ShortcutModifiers(rawValue: 1 << 2)
    public static let command = ShortcutModifiers(rawValue: 1 << 3)

    /// "⌃⌥⇧⌘" in the system order.
    public var glyphs: [String] {
        var g: [String] = []
        if contains(.control) { g.append("⌃") }
        if contains(.option) { g.append("⌥") }
        if contains(.shift) { g.append("⇧") }
        if contains(.command) { g.append("⌘") }
        return g
    }
}

/// The dictation shortcut: a modifier alone (fn by default), or a key with ⌃ ⌥ or ⌘, or a function key alone
/// (design_code.md §5.1). Stored as JSON in `dictationShortcut`.
public enum DictationShortcut: Codable, Sendable, Hashable {
    case modifier(ModifierKey)
    /// `keyCode` is a `kVK_*` code, `key` its label ("Space", "D", "F5").
    case combo(keyCode: UInt16, modifiers: ShortcutModifiers, key: String)

    public static let `default` = DictationShortcut.modifier(.fn)

    /// F1–F20 key codes: these may stand alone.
    public static let functionKeyCodes: Set<UInt16> = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111,
                                                       105, 107, 113, 106, 64, 79, 80, 90]

    /// Keycaps: ["fn"], ["⌃", "⌥", "Space"].
    public var glyphs: [String] {
        switch self {
        case .modifier(let m): return [m.label]
        case .combo(_, let mods, let key): return mods.glyphs + [key]
        }
    }

    /// "fn", "⌃⌥Space", "Right ⌘".
    public var display: String {
        switch self {
        case .modifier(let m): return m.label
        case .combo(_, let mods, let key): return mods.glyphs.joined() + key
        }
    }

    public var isFn: Bool { self == .modifier(.fn) }

    /// Why a key press can't be the shortcut.
    public enum RecordError: Error, Equatable {
        /// Needs ⌃, ⌥ or ⌘ (⇧ alone would take capitals from every app), or must be a function key.
        case needsModifier
    }

    /// The shortcut a recorded key-down makes: needs ⌃ ⌥ or ⌘, unless it is a function key.
    public static func record(keyCode: UInt16, modifiers: ShortcutModifiers, key: String) -> Result<DictationShortcut, RecordError> {
        if modifiers.intersection([.control, .option, .command]).isEmpty, !functionKeyCodes.contains(keyCode) {
            return .failure(.needsModifier)
        }
        return .success(.combo(keyCode: keyCode, modifiers: modifiers, key: key))
    }

    /// A key-down with these modifiers presses a combo shortcut. Caps Lock and fn are ignored; the four
    /// shortcut modifiers must match exactly.
    public func matchesKeyDown(keyCode: UInt16, modifiers: ShortcutModifiers) -> Bool {
        guard case .combo(let code, let mods, _) = self else { return false }
        return code == keyCode && mods == modifiers
    }

    // MARK: Storage

    public func encoded() -> Data? { try? JSONEncoder().encode(self) }

    public static func decode(_ data: Data?) -> DictationShortcut? {
        data.flatMap { try? JSONDecoder().decode(DictationShortcut.self, from: $0) }
    }
}
