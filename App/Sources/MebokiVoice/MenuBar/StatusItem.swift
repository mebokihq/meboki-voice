import AppKit

/// The menu-bar item: icon states and a plain menu (the popover comes in stage 3). While listening the mic is
/// filled and carries a coral dot (canvas › Island menu bar).
@MainActor
final class StatusItem {
    enum State: Equatable {
        case idle, loading, listening, writing, error
    }

    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let dot = NSView(frame: NSRect(x: 0, y: 0, width: 6, height: 6))

    var state: State = .idle { didSet { if state != oldValue { update() } } }

    init(menu: NSMenu) {
        item.menu = menu
        item.button?.setAccessibilityLabel("Meboki Voice")
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 3
        dot.layer?.backgroundColor = NSColor(srgbRed: 1, green: 0x3D / 255, blue: 0x6E / 255, alpha: 1).cgColor
        dot.isHidden = true
        if let button = item.button {
            button.addSubview(dot)
            dot.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                dot.widthAnchor.constraint(equalToConstant: 6), dot.heightAnchor.constraint(equalToConstant: 6),
                dot.centerXAnchor.constraint(equalTo: button.centerXAnchor, constant: 6),
                dot.topAnchor.constraint(equalTo: button.topAnchor, constant: 3),
            ])
        }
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
        item.button?.contentTintColor = nil
        dot.isHidden = state != .listening
        let label: String
        switch state {
        case .idle: label = "Meboki Voice"
        case .loading: label = "Meboki Voice, loading the model"
        case .listening: label = "Meboki Voice, listening"
        case .writing: label = "Meboki Voice, writing it down"
        case .error: label = "Meboki Voice, needs attention"
        }
        item.button?.setAccessibilityLabel(label)
    }
}
