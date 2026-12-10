// Adapted from mebokihq/meboki (App/Sources/Meboki/Accessibility.swift): the trust check, attribute reads, frames
// and the secure-field test. Meboki Voice never reads field text; it only needs the focused window (to place the
// island) and whether a password field has focus.
import AppKit
import ApplicationServices

enum AX {
    /// Accessibility is granted. With `prompt`, macOS shows its "allow" alert once.
    static func isTrusted(prompt: Bool = false) -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        return AXIsProcessTrustedWithOptions([key: prompt] as CFDictionary)
    }

    static func openAccessibilitySettings() {
        SystemSettings.open(.accessibility)
    }

    // MARK: Attributes

    static func copy(_ el: AXUIElement, _ attr: String) -> CFTypeRef? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, attr as CFString, &v) == .success else { return nil }
        return v
    }

    static func string(_ el: AXUIElement, _ attr: String) -> String? {
        copy(el, attr) as? String
    }

    static func element(_ el: AXUIElement, _ attr: String) -> AXUIElement? {
        guard let v = copy(el, attr), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return (v as! AXUIElement)
    }

    /// Element frame converted from AX (top-left origin of the primary screen) to Cocoa coordinates.
    static func frame(_ el: AXUIElement) -> CGRect? {
        guard let p = copy(el, kAXPositionAttribute), let s = copy(el, kAXSizeAttribute),
              CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(p as! AXValue, .cgPoint, &point), AXValueGetValue(s as! AXValue, .cgSize, &size) else { return nil }
        guard let primary = NSScreen.screens.first else { return nil }
        return CGRect(x: point.x, y: primary.frame.maxY - point.y - size.height, width: size.width, height: size.height)
    }

    // MARK: Focus

    /// The focused window of an app, in Cocoa coordinates. Short messaging timeout: a hung app must not stall the
    /// island.
    static func focusedWindowFrame(pid: pid_t) -> CGRect? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.1)
        guard let window = element(app, kAXFocusedWindowAttribute) else { return nil }
        return frame(window)
    }

    static func focusedElement(pid: pid_t) -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.1)
        return element(app, kAXFocusedUIElementAttribute)
    }

    static func isSecureField(_ el: AXUIElement) -> Bool {
        let role = string(el, kAXRoleAttribute) ?? ""
        let subrole = string(el, kAXSubroleAttribute) ?? ""
        return subrole == (kAXSecureTextFieldSubrole as String) || role == "AXSecureTextField"
    }
}

/// Pages of System Settings the app sends people to.
enum SystemSettings {
    enum Page: String {
        case accessibility = "com.apple.preference.security?Privacy_Accessibility"
        case microphone = "com.apple.preference.security?Privacy_Microphone"
        case keyboard = "com.apple.Keyboard-Settings.extension"
        case loginItems = "com.apple.LoginItems-Settings.extension"
    }

    static func open(_ page: Page) {
        if let url = URL(string: "x-apple.systempreferences:" + page.rawValue) { NSWorkspace.shared.open(url) }
    }
}
