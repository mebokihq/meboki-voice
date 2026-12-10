import AppKit
import CoreGraphics
import MebokiVoiceCore

/// Watches the dictation key system-wide with a CGEventTap (PLAN §6.1): modifier-only keys such as fn arrive as
/// flagsChanged events, which Carbon hotkeys can't see. A combo shortcut (⌃⌥Space, F5) is matched on keyDown and
/// its keyDown, repeats and keyUp are swallowed, so the app being typed in never sees them. The tap also swallows
/// Esc while a dictation runs, so it cancels the dictation without reaching that app. Every other event passes
/// through untouched. ⌃⌥V (Paste last dictation, design_code.md §3) is matched the same way; it's swallowed only
/// when the app takes it (there is a last dictation), otherwise the app in front gets it.
///
/// Needs Accessibility (an active tap); `start()` returns false until it's granted.
final class KeyMonitor {
    enum Event { case keyDown, keyUp, otherKey, escape, pasteLast }

    /// Paste last dictation: ⌃⌥V.
    static let pasteLastShortcut = DictationShortcut.combo(keyCode: 9, modifiers: [.control, .option], key: "V")

    var shortcut: DictationShortcut { didSet { keyIsDown = false } }
    /// While true (Settings records a new shortcut) the dictation key does nothing.
    var isPaused = false { didSet { keyIsDown = false } }
    /// Called on the main thread. Return true from an `.escape` to swallow the key.
    var onEvent: ((Event) -> Bool)?

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var keyIsDown = false
    /// The key-up of a swallowed ⌃⌥V is swallowed too.
    private var swallowKeyUp: UInt16?

    init(shortcut: DictationShortcut) { self.shortcut = shortcut }

    var isRunning: Bool { tap.map { CGEvent.tapIsEnabled(tap: $0) } ?? false }

    @discardableResult
    func start() -> Bool {
        if tap != nil { return true }
        let mask = (1 << CGEventType.flagsChanged.rawValue) | (1 << CGEventType.keyDown.rawValue)
            | (1 << CGEventType.keyUp.rawValue)
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: CGEventMask(mask),
            callback: { _, type, event, refcon in
                guard let refcon else { return Unmanaged.passUnretained(event) }
                let me = Unmanaged<KeyMonitor>.fromOpaque(refcon).takeUnretainedValue()
                return me.handle(type: type, event: event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque())
        else { return false }
        self.tap = tap
        source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    func stop() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil
        source = nil
        keyIsDown = false
    }

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            // The system turns a slow tap off; turn it back on.
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        case .flagsChanged:
            let code = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
            if !isPaused, case .modifier(let m) = shortcut, code == m.keyCode {
                let down = isDown(m, event.flags)
                if down != keyIsDown {
                    keyIsDown = down
                    _ = onEvent?(down ? .keyDown : .keyUp)
                }
            } else if keyIsDown, case .modifier = shortcut {
                _ = onEvent?(.otherKey)
            }
        case .keyDown:
            let code = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
            let repeated = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
            if !isPaused, case .combo(let comboCode, _, _) = shortcut, code == comboCode {
                if keyIsDown { return nil }  // auto-repeat of the held combo
                if shortcut.matchesKeyDown(keyCode: code, modifiers: Self.modifiers(event.flags)) {
                    keyIsDown = true
                    _ = onEvent?(.keyDown)
                    return nil
                }
            }
            if repeated, swallowKeyUp == code { return nil }  // ⌃⌥V held down
            if !isPaused, !repeated, !keyIsDown,
               Self.pasteLastShortcut.matchesKeyDown(keyCode: code, modifiers: Self.modifiers(event.flags)),
               onEvent?(.pasteLast) == true {
                swallowKeyUp = code
                return nil
            }
            if code == 53 {  // Esc
                if onEvent?(.escape) == true { return nil }
            } else if keyIsDown, !repeated {
                _ = onEvent?(.otherKey)
            }
        case .keyUp:
            let code = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
            if swallowKeyUp == code {
                swallowKeyUp = nil
                return nil
            }
            if case .combo(let comboCode, _, _) = shortcut, code == comboCode, keyIsDown {
                keyIsDown = false
                _ = onEvent?(.keyUp)
                return nil
            }
        default:
            break
        }
        return Unmanaged.passUnretained(event)
    }

    private func isDown(_ key: ModifierKey, _ flags: CGEventFlags) -> Bool {
        switch key {
        case .fn: return flags.contains(.maskSecondaryFn)
        case .rightCommand: return flags.contains(.maskCommand)
        case .rightOption: return flags.contains(.maskAlternate)
        case .rightControl: return flags.contains(.maskControl)
        }
    }

    static func modifiers(_ flags: CGEventFlags) -> ShortcutModifiers {
        var m: ShortcutModifiers = []
        if flags.contains(.maskControl) { m.insert(.control) }
        if flags.contains(.maskAlternate) { m.insert(.option) }
        if flags.contains(.maskShift) { m.insert(.shift) }
        if flags.contains(.maskCommand) { m.insert(.command) }
        return m
    }

    /// What "Press 🌐 key to" is set to (System Settings › Keyboard): 0 Do Nothing, 1 Change Input Source,
    /// 2 Show Emoji & Symbols, 3 Start Dictation. Anything but 0 also fires when fn is used for dictating.
    static var globeKeyAction: Int {
        UserDefaults(suiteName: "com.apple.HIToolbox")?.object(forKey: "AppleFnUsageType") as? Int ?? 2
    }
}
