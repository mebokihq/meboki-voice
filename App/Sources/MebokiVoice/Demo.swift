#if DEBUG
import AppKit
import MebokiVoiceCore
import SwiftUI

/// `MebokiVoice --settings-demo <pane> [--dark]`, `--whats-new-demo [--from <v>|--from-none]`, `--onboarding-demo <step> [--no-mic|--mic-off] [--untrusted] [--try]` and `--popover-demo [listening|writing|problem] [--dark]`: the
/// Settings window or the popover with made-up state, no microphone, model or key monitor. With
/// `MEBOKI_VOICE_SNAPSHOT=<file.png>` the view is drawn into that file and the app quits (design checks).
@MainActor
final class UIDemo {
    private let state = AppState()
    private let store = ModelStore()
    private let history = HistoryStore(root: FileManager.default.temporaryDirectory.appendingPathComponent("voice-history-demo"))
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

        if args.contains("--whats-new-demo") {
            // `--whats-new-demo [--from <version>|--from-none]`: the window with the shipped App/WhatsNew content.
            let all = WhatsNewContent.load()
            let current = all.first?.version ?? "0.1.0"
            let from = args.contains("--from-none") ? nil : (arg(after: "--from") ?? (all.count > 1 ? all[1].version : nil))
            let releases = WhatsNew.releases(all, from: from, to: current)
            let measure = NSHostingView(rootView: WhatsNewView(from: from, releases: releases, folder: WhatsNewContent.folder) {})
            let height = min(WhatsNewWindowController.maxHeight, max(WhatsNewWindowController.minHeight, ceil(measure.fittingSize.height)))
            let view = WhatsNewView(from: from, releases: releases, folder: WhatsNewContent.folder, height: height) { NSApp.terminate(nil) }
            show(AnyView(view), size: NSSize(width: WhatsNewWindowController.width, height: height))
        } else if args.contains("--onboarding-demo") {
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
            if pane == .history, !args.contains("--empty") { seedHistory() }
            if let q = arg(after: "--query") { model.historyQuery = q }
            let view = SettingsRootView(model: model, state: state, store: store, history: history)
                .frame(width: SettingsWindowController.defaultSize.width, height: SettingsWindowController.defaultSize.height)
            show(AnyView(view), size: SettingsWindowController.defaultSize)
        }
    }

    /// Made-up dictations for `--settings-demo history` (no audio files: the play buttons show disabled).
    private func seedHistory() {
        let now = Date()
        func bars(_ seed: Int) -> [Float] {
            (0..<44).map { i in Float(abs(sin(Double(i * seed) / 5)) * (i < 3 || i > 40 ? 0.1 : 1)) }
        }
        history.seedForDemo([
            HistoryEntry(date: now.addingTimeInterval(-120), text: "The meeting moved to Thursday at ten, can you update the invite?",
                         words: 12, seconds: 4.6, appName: "Mail", audioFile: nil, bars: bars(3)),
            HistoryEntry(date: now.addingTimeInterval(-3_000), text: "Book the train for Friday morning.",
                         words: 6, seconds: 2.4, appName: "Notes", bars: bars(5)),
            HistoryEntry(date: now.addingTimeInterval(-90_000), text: "Remind me to send the draft to Anna before lunch, and attach last week's numbers.",
                         words: 15, seconds: 6.1, appName: "Slack", bars: bars(7)),
        ])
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
