#if DEBUG
import AppKit
import MebokiVoiceCore
import SwiftUI

/// `MebokiVoice --settings-demo <pane> [--dark]`, `--onboarding-demo <step> [--no-mic|--mic-off] [--untrusted] [--try]` and `--popover-demo [listening|writing|problem] [--dark]`: the
/// Settings window or the popover with made-up state, no microphone, model or key monitor. With
/// `MEBOKI_VOICE_SNAPSHOT=<file.png>` the view is drawn into that file and the app quits (design checks).
@MainActor
final class UIDemo {
    private let state = AppState()
    private let store = ModelStore()
    private var window: NSWindow?
    private var settings: SettingsWindowController?

    func run() {
        let args = CommandLine.arguments
        func arg(after flag: String) -> String? {
            args.firstIndex(of: flag).flatMap { args.indices.contains($0 + 1) && !args[$0 + 1].hasPrefix("--") ? args[$0 + 1] : nil }
        }
        if args.contains("--dark") { NSApp.appearance = NSAppearance(named: .darkAqua) }
        state.accessibilityGranted = true
        state.microphone = .authorized
        state.globeAction = 0
        state.loadState = .ready
        state.addRecent("The meeting moved to Thursday at ten, can you update the invite?")
        state.addRecent("Book the train for Friday morning.")

        if args.contains("--onboarding-demo") {
            let steps: [String: OnboardingStep] = ["welcome": .welcome, "model": .model, "microphone": .microphone,
                                                   "access": .access, "try": .tryIt, "done": .done]
            let model = OnboardingModel(pickedModelID: Prefs.model.id)
            model.step = arg(after: "--onboarding-demo").flatMap { steps[$0] } ?? .welcome
            if args.contains("--no-mic") { state.microphone = .notDetermined }
            if args.contains("--mic-off") { state.microphone = .denied }
            if args.contains("--untrusted") { state.accessibilityGranted = false; model.askedForAccess = true }
            model.micLevel = 0.62
            if args.contains("--try") {
                model.addTry("This is my first note with Meboki Voice, and it went straight into the box.", seconds: 0.4,
                             model: Prefs.model.shortName)
            }
            let view = OnboardingRootView(model: model, state: state, store: store)
            show(AnyView(view), size: OnboardingWindowController.size)
        } else if args.contains("--popover-demo") {
            switch arg(after: "--popover-demo") {
            case "listening": state.phase = .listening(since: Date().addingTimeInterval(-7)); state.level = 0.6
            case "writing": state.phase = .writing
            case "problem": state.accessibilityGranted = false
            default: break
            }
            let appear = PopoverAppear()
            appear.shown = true
            let view = PopoverView(state: state, store: store, appear: appear, actions: PopoverActions())
                .padding(40)
                .background(LinearGradient(colors: [Color(nsColor: .hex(0xF6D9E4)), Color(nsColor: .hex(0xD9E8F6))],
                                           startPoint: .topLeading, endPoint: .bottomTrailing))
            show(AnyView(view), size: nil)
        } else {
            let pane = arg(after: "--settings-demo").flatMap(SettingsPane.init) ?? .general
            let model = SettingsModel(pane: pane, inspectedModelID: arg(after: "--inspect") ?? Prefs.model.id)
            let view = SettingsRootView(model: model, state: state, store: store)
                .frame(width: SettingsWindowController.defaultSize.width, height: SettingsWindowController.defaultSize.height)
            show(AnyView(view), size: SettingsWindowController.defaultSize)
        }
    }

    private func show(_ view: AnyView, size: NSSize?) {
        let host = NSHostingView(rootView: view)
        let fit = size ?? host.fittingSize
        host.frame = NSRect(origin: .zero, size: fit)
        let w = NSWindow(contentRect: host.frame, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.contentView = host
        w.center()
        window = w
        if let out = ProcessInfo.processInfo.environment["MEBOKI_VOICE_SNAPSHOT"] {
            w.orderFront(nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                host.layoutSubtreeIfNeeded()
                if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                    host.cacheDisplay(in: host.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out))
                }
                NSApp.terminate(nil)
            }
        } else {
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)
            w.makeKeyAndOrderFront(nil)
        }
    }
}
#endif
