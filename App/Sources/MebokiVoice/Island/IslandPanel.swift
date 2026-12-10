// Placement and show / hide follow mebokihq/meboki `App/Sources/Meboki/Flow/IslandView.swift` (`IslandPanel`)
// and `Flow/Panels.swift` (`HostedPanel`), trimmed: this island never takes the keyboard.
import AppKit
import ApplicationServices
import MebokiVoiceCore
import SwiftUI

/// The island window (PLAN §6.2): a borderless, non-activating panel at the status-bar level, centered under
/// the menu bar (or the notch) of the screen with the window being dictated into, its top 8 pt below the menu
/// bar. It never becomes key, so the app being typed in keeps focus; it takes clicks only when a message has a
/// button.
@MainActor
final class IslandPanel {
    private let panel: NSPanel
    private let host: FirstClickHostingView<IslandRoot>
    private let live = IslandLive()
    private var meter = LevelMeter()
    private(set) var content: IslandContent?
    private var action: (() -> Void)?
    private var screen: NSScreen?
    private var hideTimer: Timer?
    private var clockTimer: Timer?
    private var startedAt: Date?
    private var monitors: [Any] = []
    /// Bumped on every show and hide, so an older fade or timer doesn't hide a newer state.
    private var generation = 0

    init() {
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .statusBar
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.ignoresMouseEvents = true
        panel.setAccessibilityLabel("Meboki Voice")
        host = FirstClickHostingView(rootView: IslandRoot(content: .starting, live: live))
        host.sizingOptions = [.intrinsicContentSize]
        panel.contentView = host
    }

    var isVisible: Bool { panel.isVisible }

    // MARK: States

    /// Recording started for `target`: shows "Starting the microphone…", or Listening if the mic is already live.
    func showStarting(target: NSRunningApplication?) {
        screen = Self.screen(for: target)
        meter.reset()
        live.heights = meter.heights()
        live.elapsed = 0
        startedAt = nil
        present(.starting)
    }

    /// The first samples arrived: the wave and the clock run from now.
    func showListening() {
        startedAt = Date()
        live.elapsed = 0
        present(.listening)
        clockTimer?.invalidate()
        clockTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let start = self.startedAt else { return }
                self.live.elapsed = Date().timeIntervalSince(start)
            }
        }
    }

    /// One block's level from the microphone (about 40 a second).
    func level(_ rms: Float) {
        guard content == .listening else { return }
        meter.push(rms: rms)
        live.heights = meter.heights()
    }

    func showLoading(model: String) { present(.loading(model: model)) }

    func showWriting(model: String) { present(.writing(model: model)) }

    func showInserted(words: Int, seconds: TimeInterval) {
        present(.inserted(words: words, seconds: seconds))
        autoHide(after: 2.8)
    }

    /// A message; `action` runs from the pill button (the island hides first).
    func showMessage(_ message: IslandMessage, action: (() -> Void)? = nil, duration: TimeInterval = 4,
                     target: NSRunningApplication? = nil) {
        if !panel.isVisible || target != nil { screen = Self.screen(for: target) }
        var m = message
        if action == nil { m.actionTitle = nil }
        self.action = action
        present(.message(m))
        autoHide(after: action == nil ? duration : max(duration, 6))
    }

    func hide(animated: Bool = true) {
        generation += 1
        let gen = generation
        stopTimers()
        removeMonitors()
        action = nil
        guard panel.isVisible else { content = nil; return }
        let finish = { [weak self] in
            guard let self, self.generation == gen else { return }
            self.panel.orderOut(nil)
            self.panel.alphaValue = 1
            self.live.shown = false
            self.content = nil
        }
        guard animated, !IslandStyle.reduceMotion else { finish(); return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.2
            panel.animator().alphaValue = 0
        }, completionHandler: { MainActor.assumeIsolated { finish() } })
    }

    // MARK: Private

    private func present(_ c: IslandContent) {
        generation += 1
        hideTimer?.invalidate()
        hideTimer = nil
        removeMonitors()
        if c != .listening { clockTimer?.invalidate(); clockTimer = nil }
        let wasVisible = panel.isVisible
        if !wasVisible { live.shown = false }
        content = c
        host.rootView = IslandRoot(content: c, action: { [weak self] in
            let run = self?.action
            self?.hide()
            run?()
        }, live: live)
        host.layoutSubtreeIfNeeded()
        let size = host.intrinsicContentSize
        if size.width > 0, size.height > 0 { panel.setContentSize(size) }
        place()
        panel.ignoresMouseEvents = !(c.hasAction)
        panel.alphaValue = 1
        if !wasVisible {
            if screen == nil { screen = Self.screen(for: nil) }
            place()
            panel.orderFrontRegardless()
            DispatchQueue.main.async { [weak self] in
                guard let self, self.panel.isVisible, !self.live.shown else { return }
                withAnimation(IslandStyle.appear) { self.live.shown = true }
            }
        }
        announce(c)
    }

    /// Centers the capsule (not the shadow room around it) under the menu bar or the notch.
    private func place() {
        let s = screen ?? NSScreen.main
        let f = panel.frame
        let i = IslandStyle.inset
        let top = s.map(Self.anchor(on:)) ?? CGPoint(x: 720, y: 860)
        var x = top.x - f.width / 2
        if let v = s?.visibleFrame { x = max(v.minX - i.leading + 12, min(x, v.maxX + i.trailing - 12 - f.width)) }
        panel.setFrameOrigin(CGPoint(x: x, y: top.y + i.top - f.height))
    }

    /// Top center of the island on `screen`: under the notch on a notched display, else the screen's center,
    /// 8 pt below the menu bar (copied from Meboki's `IslandPanel.anchor`).
    static func anchor(on screen: NSScreen) -> CGPoint {
        let f = screen.frame
        var menuBar = f.maxY - screen.visibleFrame.maxY
        if menuBar <= 0 { menuBar = NSStatusBar.system.thickness }
        menuBar = max(menuBar, screen.safeAreaInsets.top)
        var x = f.midX
        if let l = screen.auxiliaryTopLeftArea, let r = screen.auxiliaryTopRightArea {
            x = f.minX + (l.width + f.width - r.width) / 2
        }
        return CGPoint(x: x, y: f.maxY - menuBar - 8)
    }

    /// The screen holding the target app's focused window (Accessibility), else the one with the pointer.
    static func screen(for app: NSRunningApplication?) -> NSScreen? {
        if let app, let frame = focusedWindowFrame(pid: app.processIdentifier) {
            let mid = CGPoint(x: frame.midX, y: frame.midY)
            if let s = NSScreen.screens.first(where: { $0.frame.contains(mid) }) { return s }
        }
        let p = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(p) } ?? NSScreen.main
    }

    /// The focused window's frame in Cocoa coordinates (bottom-left origin).
    private static func focusedWindowFrame(pid: pid_t) -> CGRect? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.1)
        var window: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &window) == .success,
              let window, CFGetTypeID(window) == AXUIElementGetTypeID() else { return nil }
        let w = window as! AXUIElement
        var posRef: CFTypeRef?, sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(w, kAXPositionAttribute as CFString, &posRef) == .success,
              AXUIElementCopyAttributeValue(w, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let posRef, let sizeRef else { return nil }
        var pos = CGPoint.zero, size = CGSize.zero
        AXValueGetValue(posRef as! AXValue, .cgPoint, &pos)
        AXValueGetValue(sizeRef as! AXValue, .cgSize, &size)
        let primary = NSScreen.screens.first?.frame.height ?? 0
        return CGRect(x: pos.x, y: primary - pos.y - size.height, width: size.width, height: size.height)
    }

    private func autoHide(after duration: TimeInterval) {
        let gen = generation
        hideTimer = Timer.scheduledTimer(withTimeInterval: duration, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.generation == gen else { return }
                self.hide()
            }
        }
        // Observe only: Esc and clicks still reach the app under them.
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: { [weak self] e in
            guard e.keyCode == 53 else { return }
            MainActor.assumeIsolated { self?.hide() }
        }) { monitors.append(m) }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.hide() }
        }) { monitors.append(m) }
    }

    private func removeMonitors() {
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors = []
    }

    private func stopTimers() {
        hideTimer?.invalidate()
        hideTimer = nil
        clockTimer?.invalidate()
        clockTimer = nil
        startedAt = nil
    }

    /// VoiceOver: messages and the result. Listening says nothing (the start sound and the status item do).
    private func announce(_ c: IslandContent) {
        let text: String
        switch c {
        case .inserted(let words, _): text = DictationWords.inserted(words)
        case .message(let m): text = [m.title, m.detail].compactMap { $0 }.joined(separator: ". ")
        default: return
        }
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }
}

private extension IslandContent {
    var hasAction: Bool {
        if case .message(let m) = self { return m.actionTitle != nil }
        return false
    }
}

/// Takes the first click, so the message button works while another app is active.
final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
