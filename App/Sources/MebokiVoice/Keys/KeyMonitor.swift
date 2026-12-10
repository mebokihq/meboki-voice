import AppKit
import CoreGraphics

/// Watches the dictation key system-wide with a CGEventTap (PLAN §6.1): modifier-only keys such as fn arrive as
/// flagsChanged events, which Carbon hotkeys can't see. The tap also swallows Esc while a dictation runs, so it
/// cancels the dictation without reaching the app being typed in. Every other event passes through untouched.
///
/// Needs Accessibility (an active tap); `start()` returns false until it's granted.
final class KeyMonitor {
    enum Event { case keyDown, keyUp, otherKey, escape }

    var key: DictationKey
    /// Called on the main thread. Return true from an `.escape` to swallow the key.
    var onEvent: ((Event) -> Bool)?

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var keyIsDown = false

    init(key: DictationKey) { self.key = key }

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
            let code = event.getIntegerValueField(.keyboardEventKeycode)
            if code == key.keyCode {
                let down = isDown(event.flags)
                if down != keyIsDown {
                    keyIsDown = down
                    _ = onEvent?(down ? .keyDown : .keyUp)
                }
            } else if keyIsDown {
                _ = onEvent?(.otherKey)
            }
        case .keyDown:
            let code = event.getIntegerValueField(.keyboardEventKeycode)
            if code == 53 {  // Esc
                if onEvent?(.escape) == true { return nil }
            } else if keyIsDown, event.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
                _ = onEvent?(.otherKey)
            }
        default:
            break
        }
        return Unmanaged.passUnretained(event)
    }

    private func isDown(_ flags: CGEventFlags) -> Bool {
        switch key {
        case .fn: return flags.contains(.maskSecondaryFn)
        case .rightCommand: return flags.contains(.maskCommand)
        case .rightOption: return flags.contains(.maskAlternate)
        case .rightControl: return flags.contains(.maskControl)
        }
    }

    /// What "Press 🌐 key to" is set to (System Settings › Keyboard): 0 Do Nothing, 1 Change Input Source,
    /// 2 Show Emoji & Symbols, 3 Start Dictation. Anything but 0 also fires when fn is used for dictating.
    static var globeKeyAction: Int {
        UserDefaults(suiteName: "com.apple.HIToolbox")?.object(forKey: "AppleFnUsageType") as? Int ?? 2
    }
}
