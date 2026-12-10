import AppKit

/// The menu-bar item (stage 1: icon states and a plain menu; the popover comes in stage 3).
@MainActor
final class StatusItem {
    enum State: Equatable {
        case idle, loading, listening, writing, error
    }

    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)

    var state: State = .idle { didSet { if state != oldValue { update() } } }

    init(menu: NSMenu) {
        item.menu = menu
        item.button?.setAccessibilityLabel("Meboki Voice")
        update()
    }

    private func update() {
        let symbol: String
        switch state {
        case .idle: symbol = "mic"
        case .loading: symbol = "arrow.down.circle"
        case .listening: symbol = "mic.fill"
        case .writing: symbol = "ellipsis.circle"
        case .error: symbol = "mic.slash"
        }
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Meboki Voice")
        image?.isTemplate = true
        item.button?.image = image
        item.button?.contentTintColor = state == .listening ? NSColor(srgbRed: 1, green: 0.353, blue: 0.373, alpha: 1) : nil
    }
}
