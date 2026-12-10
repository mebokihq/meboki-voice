import AppKit

MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)  // menu-bar only, no Dock icon
    SingleInstance.takeOver()
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
