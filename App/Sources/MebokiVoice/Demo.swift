#if DEBUG
import AppKit
import MebokiVoiceCore
import SwiftUI

/// `MebokiVoice --settings-demo <pane> [--dark]`, `--whats-new-demo [--from <v>|--from-none]`, `--onboarding-demo <step> [--no-mic|--mic-off] [--untrusted] [--try] [--apple [--mac-language xx]]` and `--popover-demo [listening|writing|problem] [--dark]`: the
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
        Prefs.appearance.apply()  // `-appearance light|dark` on the command line forces one
        if args.contains("--dark") { NSApp.appearance = NSAppearance(named: .darkAqua) }
        state.accessibilityGranted = true
        state.microphone = .authorized
        state.globeAction = 0
        state.loadState = .ready
        state.addRecent("The meeting moved to Thursday at ten, can you update the invite?")
        state.addRecent("Book the train for Friday morning.")
        forceLicence(arg(after: "--licence-state") ?? "trial")
        if args.contains("--time-saved") { _ = demoTimeSaved(arg(after: "--time-saved")) }

        if args.contains("--trial-ended-demo") {
            let variant: LicenceNoticeVariant = args.contains("--revoked") ? .revoked : args.contains("--expired") ? .expired : .trialEnded
            let saved = demoTimeSaved(arg(after: "--time-saved"))
            let view = TrialEndedView(variant: variant, shortcut: "fn", saved: saved, actions: LicenceNoticeActions(notNow: { NSApp.terminate(nil) }))
            show(AnyView(view), size: NSSize(width: TrialEndedWindowController.width, height: TrialEndedView.height(variant, saved)))
            return
        }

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
            model.launchAtLogin = true
            if args.contains("--apple") {
                AppleSpeechLanguage.forceRow = true
                AppleSpeechLanguage.macOverride = arg(after: "--mac-language")
                model.pickedModelID = Catalog.appleSpeech.id
            }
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
            if let dir = arg(after: "--frames") { recordFrames(into: dir) }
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

    /// `--licence-state trialFresh|trial|twoDays|lastDay|locked|licensed|revoked` (default `trial`, 3 days used): the
    /// licence state the demo shows. Nothing is read from or written to the real trial or key.
    /// `--time-saved <minutes>` (default 72): a made-up time saved, put in the registration domain only (never
    /// written to the stored defaults), so the panes that read `Prefs.timeSaved` show it too.
    private func demoTimeSaved(_ minutes: String?) -> TimeSaved {
        let m = Double(minutes ?? "") ?? 72
        let words = Int(m * 60)  // ~60 words saved per minute at these speeds
        let t = TimeSaved(words: words, spokenSeconds: Double(words) / 150 * 60, savedSeconds: m * 60)
        if let data = t.encoded { UserDefaults.standard.register(defaults: [Prefs.Key.timeSaved: data]) }
        return t
    }

    private func forceLicence(_ name: String) {
        let cal = Calendar.licenceDays
        let now = Date()
        func clock(past: Int, today: Bool) -> TrialClock {
            var days = (0..<past).map { TrialClock.dayString(now.addingTimeInterval(-Double($0 + 1) * 86_400), calendar: cal) }
            if today { days.append(TrialClock.dayString(now, calendar: cal)) }
            return TrialClock(days: days, lastSeen: TrialClock.dayString(now, calendar: cal))
        }
        let info = LicenceInfo(kid: "DEMO", email: "sam@example.com", type: .personal, seats: 1,
                               issued: now.addingTimeInterval(-3 * 86_400), expires: nil, key: "MEBOKI-VOICE-eyJ2IjoxLCJwcm9kIjoidm9pY2UifQ.demo")
        let trial: TrialClock
        let entitlement: Entitlement
        switch name {
        case "trialFresh": trial = clock(past: 0, today: false)
        case "twoDays": trial = clock(past: 5, today: true)
        case "lastDay": trial = clock(past: 6, today: true)
        case "locked", "revoked": trial = clock(past: 7, today: false)
        default: trial = clock(past: 3, today: false)
        }
        switch name {
        case "licensed": entitlement = .licensed(info)
        case "locked": entitlement = .locked(.trialEnded)
        case "revoked": entitlement = .locked(.revoked)
        default: entitlement = .trial(daysLeft: trial.daysLeft(now: now, calendar: cal))
        }
        LicenceManager.shared.debugForce(entitlement, trial: trial)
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

    /// `--popover-demo --frames <dir> [--count n]`: the Ready popover for the README's GIF, everything still but the
    /// model row's meter. The meter has 10 bars, so only 11 pictures exist: `bars-00.png` … `bars-10.png`, plus
    /// `sequence.txt`, one bar count per 80 ms frame from a made-up speech level (`speechLevels`). Then quits.
    /// `Scripts/make-readme-gif.sh` puts them together.
    private func recordFrames(into dir: String) {
        let args = CommandLine.arguments
        let count = args.firstIndex(of: "--count").flatMap { args.indices.contains($0 + 1) ? Int(args[$0 + 1]) : nil } ?? 64
        state.demoMeter = true
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        // Bars lit at a level, as `LevelBars` decides (bar i is on while i / 10 < level).
        let bars = Self.speechLevels(count: count).map { l in (0..<10).filter { Double($0) / 10 < l }.count }
        try? bars.map(String.init).joined(separator: "\n").appending("\n")
            .write(toFile: dir + "/sequence.txt", atomically: true, encoding: .utf8)
        // Synchronous, no timers (a demo window in the background gets its timers slowed by App Nap).
        DispatchQueue.main.async {
            guard let host = self.window?.contentView else { return }
            for n in 0...10 {
                self.state.level = n == 0 ? 0 : (Double(n) - 0.5) / 10
                RunLoop.main.run(until: Date().addingTimeInterval(0.05))
                host.layoutSubtreeIfNeeded()
                let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
                host.cacheDisplay(in: host.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?
                    .write(to: URL(fileURLWithPath: dir).appendingPathComponent(String(format: "bars-%02d.png", n)))
            }
            NSApp.terminate(nil)
        }
    }

    /// A made-up microphone level, one value per 80 ms frame, that looks like someone talking: words of two to four
    /// syllables (a quick rise, a slower fall, each syllable louder or softer), short gaps between words, a breath
    /// pause, and a little room noise. Seeded, so the GIF is the same every run; starts and ends quiet so it loops.
    static func speechLevels(count: Int) -> [Double] {
        var seed: UInt64 = 0x5EED_2026
        func random() -> Double {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Double(seed >> 11) / Double(1 << 53)
        }
        var out: [Double] = [0.03, 0.05]
        while out.count < count - 4 {
            let syllables = 2 + Int(random() * 3)
            let wordLoudness = 0.55 + random() * 0.4
            for _ in 0..<syllables where out.count < count - 4 {
                let peak = min(1, wordLoudness * (0.7 + random() * 0.4))
                out.append(peak * 0.65)                       // rise
                out.append(peak)                              // vowel
                if random() < 0.6 { out.append(peak * (0.75 + random() * 0.2)) }
                out.append(peak * (0.3 + random() * 0.2))     // consonant dip
            }
            // A gap between words, now and then a breath.
            let gap = random() < 0.25 ? 3 + Int(random() * 2) : Int(random() * 2)
            for _ in 0..<gap { out.append(0.03 + random() * 0.05) }
        }
        while out.count < count { out.append(0.03 + random() * 0.04) }
        return Array(out.prefix(count))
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
