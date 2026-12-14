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
    #if DEBUG
    if CommandLine.arguments.contains("--settings-demo") || CommandLine.arguments.contains("--popover-demo")
        || CommandLine.arguments.contains("--onboarding-demo") || CommandLine.arguments.contains("--whats-new-demo")
        || CommandLine.arguments.contains("--trial-ended-demo") {
        Prefs.register()
        let demo = UIDemo()
        demo.run()
        app.run()
        return
    }
    #endif
    SingleInstance.takeOver()
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
