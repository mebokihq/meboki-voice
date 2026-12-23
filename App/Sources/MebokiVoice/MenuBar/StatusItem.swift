// Click handling adapted from mebokihq/meboki (App/Sources/Meboki/MenuBar/StatusItem.swift): the popover on left
// mouse-down, the menu on right mouse-up through the item's own menu path (no app activation).
import AppKit
import SwiftUI

/// The menu-bar item (design_code.md §2): icon states, left-click popover, right-click menu. While listening the
/// mic is filled and carries a coral dot (canvas › Island menu bar). An update waiting (and not listening): the
/// dot is `ok` green, as in Meboki.
@MainActor
final class StatusItem: NSObject {
    enum State: Equatable {
        case idle, loading, listening, writing, error, locked
    }

    var onLeftClick: (() -> Void)?
    /// Right before the right-click menu opens (rebuild it, close the popover).
    var onMenuWillOpen: (() -> Void)?
    let menu: NSMenu

    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let dot = DotView(frame: NSRect(x: 0, y: 0, width: 9, height: 9))

    var state: State = .idle { didSet { if state != oldValue { update() } } }
    var isOpen = false { didSet { if isOpen != oldValue { updateHighlight() } } }
    /// A version found by the daily update check waits (`UpdateController.needsAttention`).
    var hasUpdate = false { didSet { if hasUpdate != oldValue { update() } } }

    var isVisible: Bool {
        get { item.isVisible }
        set { item.isVisible = newValue }
    }

    init(menu: NSMenu) {
        self.menu = menu
        super.init()
        guard let button = item.button else { return }
        button.target = self
        button.action = #selector(clicked)
        button.sendAction(on: [.leftMouseDown, .rightMouseUp])
        button.setAccessibilityHelp("Click for dictation controls. Right-click for the menu.")
        dot.isHidden = true
        button.addSubview(dot)
        update()
    }

    var screenFrame: CGRect? {
        guard let button = item.button, let window = button.window else { return nil }
        return window.convertToScreen(button.convert(button.bounds, to: nil))
    }

    var screen: NSScreen? { item.button?.window?.screen }

    @objc private func clicked() {
        let event = NSApp.currentEvent
        let right = event?.type == .rightMouseUp
            || (event?.type == .leftMouseDown && event?.modifierFlags.contains(.control) == true)
        if right {
            showMenu()
        } else {
            onLeftClick?()
            updateHighlight()
        }
    }

    func showMenu() {
        guard let button = item.button else { return }
        onMenuWillOpen?()
        item.menu = menu
        button.performClick(nil)
        item.menu = nil
        updateHighlight()
    }

    private func updateHighlight() {
        item.button?.highlight(isOpen)
        RunLoop.main.perform(inModes: [.default]) { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.item.button?.highlight(self.isOpen)
            }
        }
    }

    private func update() {
        guard let button = item.button else { return }
        let symbol: String
        switch state {
        case .idle: symbol = "mic"
        case .loading: symbol = "arrow.down.circle"
        case .listening: symbol = "mic.fill"
        case .writing: symbol = "ellipsis.circle"
        case .error: symbol = "mic.slash"
        case .locked: symbol = "lock"
        }
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Meboki Voice")
        image?.isTemplate = true
        button.image = image
        let updateDot = hasUpdate && state != .listening
        dot.isHidden = state != .listening && !updateDot
        dot.fill = updateDot ? NSColor(DS.ok) : DotView.brand
        let b = button.bounds
        dot.frame = CGRect(x: b.midX + 6 - 4.5, y: button.isFlipped ? 1.5 : b.maxY - 1.5 - 9, width: 9, height: 9)
        let label: String
        switch state {
        case .idle: label = "Meboki Voice"
        case .loading: label = "Meboki Voice, loading the model"
        case .listening: label = "Meboki Voice, listening"
        case .writing: label = "Meboki Voice, writing it down"
        case .error: label = "Meboki Voice, needs attention"
        case .locked: label = "Meboki Voice, trial ended"
        }
        button.setAccessibilityLabel(hasUpdate ? label + ", update available" : label)
    }
}

/// A 6 pt dot with a 1.5 pt ring in the menu-bar text color. It draws itself, so the ring picks up whatever
/// appearance AppKit draws it in (each menu bar's copy of the item can differ). Watching `effectiveAppearance` and
/// recoloring instead fed a loop: the recolor made the status item redraw its copies, which changed the
/// appearance again, and the main thread (where the key tap runs) spun at full CPU and dropped keys.
private final class DotView: NSView {
    static let brand = NSColor(srgbRed: 1, green: 0x3D / 255, blue: 0x6E / 255, alpha: 1)

    var fill: NSColor = DotView.brand { didSet { if fill != oldValue { needsDisplay = true } } }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.labelColor.setFill()
        NSBezierPath(ovalIn: bounds).fill()
        fill.setFill()
        NSBezierPath(ovalIn: bounds.insetBy(dx: 1.5, dy: 1.5)).fill()
    }
}
