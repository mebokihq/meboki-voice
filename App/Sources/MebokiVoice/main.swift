import AppKit

MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)  // menu-bar only, no Dock icon
    if CommandLine.arguments.contains("--island-demo") {
        // Plays every island state in turn, without the microphone or a model (for design checks).
        let demo = IslandDemo()
        demo.run()
        app.run()
        return
    }
    SingleInstance.takeOver()
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
