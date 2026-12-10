import AppKit
import ApplicationServices
import MebokiVoiceCore
import MebokiVoiceEngines

/// The dictation loop (PLAN §6.2, §10). Hold the key → record → transcribe → insert into the app that was focused
/// when the key went down. Esc cancels. The island (stage 2) shows each step.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let menu = NSMenu()
    private var status: StatusItem!
    private let capture = AudioCapture()
    private let island = IslandPanel()
    /// Shows the island a moment after key-down in Hold mode, so a slip of the key doesn't flash it.
    private var islandTimer: Timer?
    private let keys = KeyMonitor(key: Prefs.dictationKey)
    private var gesture = KeyGesture(mode: Prefs.keyMode)
    private var engine: any SpeechEngine = Engines.make(Prefs.model)

    /// The app that had focus when recording started: the text goes there.
    private var target: NSRunningApplication?
    private var recordStart: Date?
    private var micLiveAfter: TimeInterval?
    private var maxTimer: Timer?
    private var accessTimer: Timer?
    private var isWriting = false
    private var loadState: LoadState = .idle

    private var lastText: String?
    /// One line about the last dictation or problem, shown at the top of the menu.
    private var message: String?

    private enum LoadState: Equatable {
        case idle, downloading(Double), loading, ready, failed(String)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        menu.delegate = self
        status = StatusItem(menu: menu)
        keys.onEvent = { [weak self] event in self?.handle(event) ?? false }
        startKeyMonitor()
        if AudioCapture.permission == .notDetermined {
            Task { _ = await AudioCapture.requestPermission() }
        }
        if engine.isOnDisk { loadModel() }
        Log.write("launch: model \(engine.model.id) on disk \(engine.isOnDisk), key \(Prefs.dictationKey.rawValue) \(Prefs.keyMode.rawValue), globe action \(KeyMonitor.globeKeyAction)")
    }

    // MARK: Permissions and key monitor

    private func startKeyMonitor() {
        if keys.start() { return }
        // No Accessibility yet: ask once, then retry until it's granted.
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        accessTimer?.invalidate()
        accessTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self, self.keys.start() else { return }
                timer.invalidate()
                Log.write("access: Accessibility granted, key monitor on")
            }
        }
    }

    // MARK: Model

    private func loadModel() {
        guard loadState != .loading else { return }
        let engine = self.engine
        let onDisk = engine.isOnDisk
        loadState = onDisk ? .loading : .downloading(0)
        updateStatus()
        let started = Date()
        Task { [weak self] in
            do {
                try await engine.load { fraction, phase in
                    Task { @MainActor in
                        guard let self, self.engine === engine else { return }
                        if !engine.isOnDisk || phase.lowercased().contains("download") {
                            self.loadState = .downloading(fraction)
                        } else {
                            self.loadState = .loading
                        }
                    }
                }
                guard let self, self.engine === engine else { return }
                self.loadState = .ready
                if self.isWriting, case .loading = self.island.content {
                    self.island.showWriting(model: engine.model.shortName)
                }
                Log.write(String(format: "model: %@ ready in %.2f s (%@)", engine.model.id,
                                 Date().timeIntervalSince(started), onDisk ? "from disk" : "downloaded"))
            } catch {
                guard let self, self.engine === engine else { return }
                self.loadState = .failed(error.localizedDescription)
                Log.write("model: load failed: \(error)")
            }
            self?.updateStatus()
        }
    }

    private func switchModel(to model: SpeechModel) {
        guard model != engine.model, !isWriting, !gesture.isRecording else { return }
        let old = engine
        Task { await old.unload() }
        Prefs.model = model
        engine = Engines.make(model)
        loadState = .idle
        loadModel()
    }

    // MARK: Dictation

    /// Key events from the tap, on the main thread. Returns true to swallow Esc.
    private func handle(_ event: KeyMonitor.Event) -> Bool {
        let action: KeyGesture.Action
        switch event {
        case .keyDown: action = gesture.keyDown()
        case .keyUp: action = gesture.keyUp()
        case .otherKey: action = gesture.otherKey()
        case .escape: action = gesture.escape()
        }
        switch action {
        case .none: return false
        case .start: start()
        case .stop: stop()
        case .cancel: cancel(reason: event == .escape ? "Esc" : event == .otherKey ? "shortcut" : "short press")
        }
        return event == .escape && action == .cancel
    }

    private func start() {
        guard !isWriting else { gesture.reset(); return }
        guard AudioCapture.permission == .authorized else {
            gesture.reset()
            message = "Meboki Voice can't use the microphone. Allow it in System Settings › Privacy & Security › Microphone."
            status.state = .error
            if AudioCapture.permission == .notDetermined {
                Task { _ = await AudioCapture.requestPermission() }
            } else {
                island.showMessage(IslandMessage(kind: .warning, symbol: "mic.fill", title: "Meboki Voice needs the microphone.",
                                                 actionTitle: "Open System Settings"),
                                   action: { Self.openSettings("com.apple.preference.security?Privacy_Microphone") },
                                   target: NSWorkspace.shared.frontmostApplication)
            }
            return
        }
        guard engine.isOnDisk else {
            gesture.reset()
            message = "Download a model first (menu › Download \(engine.model.name))."
            status.state = .error
            var busy = loadState == .loading
            if case .downloading = loadState { busy = true }
            island.showMessage(IslandMessage(kind: .info, title: busy ? "\(engine.model.name) is downloading" : "No model yet",
                                             detail: busy ? "try again in a moment" : nil,
                                             actionTitle: busy ? nil : "Download \(engine.model.shortName)"),
                               action: busy ? nil : { [weak self] in self?.loadModel() },
                               target: NSWorkspace.shared.frontmostApplication)
            return
        }
        target = NSWorkspace.shared.frontmostApplication
        let started = Date()
        recordStart = started
        micLiveAfter = nil
        capture.onFirstSamples = { [weak self] in
            guard let self, self.recordStart == started else { return }
            self.micLiveAfter = Date().timeIntervalSince(started)
            if Prefs.sounds { NSSound(named: "Tink")?.play() }
            // Listening shows only once the mic is live (PLAN §9: first words cut off).
            if self.island.isVisible, self.island.content == .starting { self.island.showListening() }
        }
        capture.onLevel = { [weak self] level in self?.island.level(level) }
        do {
            try capture.start()
        } catch {
            gesture.reset()
            message = error.localizedDescription
            status.state = .error
            island.showMessage(IslandMessage(kind: .warning, symbol: "mic.slash.fill", title: "The microphone didn't start",
                                             detail: error.localizedDescription), target: target)
            Log.write("record: start failed: \(error)")
            return
        }
        status.state = .listening
        scheduleIsland(started: started)
        maxTimer?.invalidate()
        maxTimer = Timer.scheduledTimer(withTimeInterval: Prefs.maxSeconds, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.gesture.isRecording else { return }
                self.gesture.reset()
                Log.write("record: longest dictation reached")
                self.stop()
            }
        }
        // Load now if the model was unloaded, so it's ready by key-up.
        if loadState != .ready && loadState != .loading { loadModel() }
    }

    /// Hold mode waits past the slip threshold before showing the island; Toggle shows it at once.
    private func scheduleIsland(started: Date) {
        islandTimer?.invalidate()
        guard Prefs.showIsland else { return }
        let target = self.target
        let show = { [weak self] in
            guard let self, self.recordStart == started else { return }
            self.island.showStarting(target: target)
            if self.micLiveAfter != nil { self.island.showListening() }
        }
        if Prefs.keyMode == .toggle {
            show()
        } else {
            islandTimer = Timer.scheduledTimer(withTimeInterval: gesture.minimumHold, repeats: false) { _ in
                MainActor.assumeIsolated { show() }
            }
        }
    }

    private func cancel(reason: String) {
        islandTimer?.invalidate()
        island.hide()
        maxTimer?.invalidate()
        _ = capture.stop()
        recordStart = nil
        status.state = .idle
        Log.write("record: cancelled (\(reason))")
    }

    private func stop() {
        islandTimer?.invalidate()
        maxTimer?.invalidate()
        let keyUp = Date()
        let samples = capture.stop()
        let seconds = Double(samples.count) / speechSampleRate
        let micDelay = micLiveAfter
        recordStart = nil
        guard seconds >= 0.3, !AudioLevel.isNearSilent(samples) else {
            finish(message: "Didn't hear anything.")
            showNothingHeard()
            Log.write(String(format: "record: %.2f s, nothing heard", seconds))
            return
        }
        isWriting = true
        status.state = .writing
        if Prefs.showIsland {
            if loadState == .ready {
                island.showWriting(model: engine.model.shortName)
            } else {
                island.showLoading(model: engine.model.shortName)
            }
        }
        let engine = self.engine
        let target = self.target
        Task { [weak self] in
            do {
                let t = try await engine.transcribe(samples: samples, language: Prefs.language)
                self?.deliver(t, target: target, keyUp: keyUp, micDelay: micDelay)
            } catch {
                self?.isWriting = false
                self?.finish(message: "Couldn't transcribe: \(error.localizedDescription)", error: true)
                self?.island.showMessage(IslandMessage(kind: .warning, symbol: "exclamationmark.triangle.fill",
                                                       title: "Couldn't write that down", detail: error.localizedDescription),
                                         duration: 6)
                Log.write("transcribe: failed: \(error)")
            }
        }
    }

    private func deliver(_ t: Transcript, target: NSRunningApplication?, keyUp: Date, micDelay: TimeInterval?) {
        isWriting = false
        let text = InsertText.prepare(t.text, addSpaceAfter: Prefs.addSpaceAfter)
        guard !text.isEmpty else {
            finish(message: "Didn't hear anything.")
            showNothingHeard()
            return
        }
        lastText = text
        let words = InsertText.wordCount(text)
        let front = NSWorkspace.shared.frontmostApplication
        var outcome: String
        if let target, front?.processIdentifier != target.processIdentifier {
            // Focus moved to another app while talking: don't type into the wrong place.
            Inserter.copy(text)
            outcome = "focus moved"
            finish(message: "You switched apps, so the text was copied instead. Paste it with ⌘V.")
            island.showMessage(IslandMessage(kind: .info, symbol: "doc.on.clipboard.fill", title: "Copied, not inserted",
                                             detail: "you switched apps. Paste it with ⌘V"), duration: 5)
        } else if Inserter.insert(text, mode: Prefs.insertMode) == .secureInput {
            outcome = "secure input"
            finish(message: "A password field is active, so nothing was inserted. Menu › Copy Last Dictation has it.")
            island.showMessage(IslandMessage(kind: .warning, symbol: "lock.fill", title: "A password field is active",
                                             detail: "nothing was inserted"), duration: 5)
        } else {
            outcome = "inserted (\(Prefs.insertMode.rawValue))"
            let took = Date().timeIntervalSince(keyUp)
            finish(message: String(format: "Inserted %d word%@ in %.2f s.", words, words == 1 ? "" : "s", took))
            if Prefs.showIsland { island.showInserted(words: words, seconds: took) } else { island.hide(animated: false) }
        }
        Log.write(String(format: "dictation: %.1f s audio, mic live after %@, transcribe %.3f s, key-up → %@ %.3f s, %d words, app %@",
                         t.audioSeconds, micDelay.map { String(format: "%.3f s", $0) } ?? "?",
                         t.processingSeconds, outcome, Date().timeIntervalSince(keyUp), words,
                         target?.bundleIdentifier ?? "?"))
    }

    private func showNothingHeard() {
        island.showMessage(IslandMessage(kind: .info, title: "Didn't hear anything", detail: "check the microphone"),
                           duration: 3)
    }

    static func openSettings(_ anchor: String) {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:" + anchor)!)
    }

    private func finish(message: String, error: Bool = false) {
        self.message = message
        status.state = error ? .error : .idle
    }

    private func updateStatus() {
        guard !gesture.isRecording, !isWriting else { return }
        switch loadState {
        case .downloading, .loading: status.state = .loading
        case .failed: status.state = .error
        default: status.state = .idle
        }
    }

    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func info(_ title: String) {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.isEnabled = false
            menu.addItem(item)
        }
        func action(_ title: String, _ handler: @escaping () -> Void, checked: Bool = false) -> NSMenuItem {
            let item = ClosureMenuItem(title: title, handler: handler)
            item.state = checked ? .on : .off
            return item
        }

        let keyName = Prefs.dictationKey.title
        switch loadState {
        case .downloading(let f): info("Downloading \(engine.model.name)… \(Int(f * 100))%")
        case .loading: info("Loading \(engine.model.name)…")
        case .failed(let reason): info("Model failed to load: \(reason)")
        default:
            if !engine.isOnDisk {
                info("\(engine.model.name) isn't downloaded")
            } else {
                info(Prefs.keyMode == .hold ? "Ready. Hold \(keyName) and talk." : "Ready. Press \(keyName) to start and stop.")
            }
        }
        if let message { info(message) }
        if !keys.isRunning {
            menu.addItem(action("Allow Accessibility…", {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
            }))
        }
        if AudioCapture.permission == .denied || AudioCapture.permission == .restricted {
            menu.addItem(action("Allow the Microphone…", {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!)
            }))
        }
        if Prefs.dictationKey == .fn, KeyMonitor.globeKeyAction != 0 {
            menu.addItem(action("Set “Press 🌐 key to” to Do Nothing…", {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension")!)
            }))
        }
        var busy = loadState == .loading
        if case .downloading = loadState { busy = true }
        if !engine.isOnDisk, !busy {
            menu.addItem(action("Download \(engine.model.name)", { [weak self] in self?.loadModel() }))
        }
        if let lastText {
            menu.addItem(action("Copy Last Dictation", { Inserter.copy(lastText) }))
        }
        menu.addItem(.separator())

        let models = NSMenuItem(title: "Model", action: nil, keyEquivalent: "")
        let modelMenu = NSMenu()
        for m in Catalog.all {
            let onDisk = Engines.make(m).isOnDisk
            modelMenu.addItem(action(m.name + (onDisk ? "" : " (download)"), { [weak self] in self?.switchModel(to: m) },
                                     checked: m == engine.model))
        }
        models.submenu = modelMenu
        menu.addItem(models)

        let keyItem = NSMenuItem(title: "Dictation Key", action: nil, keyEquivalent: "")
        let keyMenu = NSMenu()
        for k in DictationKey.allCases {
            keyMenu.addItem(action(k.title, { [weak self] in
                Prefs.dictationKey = k
                self?.keys.key = k
            }, checked: k == Prefs.dictationKey))
        }
        keyMenu.addItem(.separator())
        for (mode, title) in [(KeyMode.hold, "Hold to Talk"), (.toggle, "Toggle")] {
            keyMenu.addItem(action(title, { [weak self] in
                Prefs.keyMode = mode
                self?.gesture = KeyGesture(mode: mode)
            }, checked: mode == Prefs.keyMode))
        }
        keyItem.submenu = keyMenu
        menu.addItem(keyItem)

        let langItem = NSMenuItem(title: "Language", action: nil, keyEquivalent: "")
        let langMenu = NSMenu()
        let langs: [(String?, String)] = [(nil, "Auto"), ("en", "English"), ("de", "German"), ("es", "Spanish"),
                                          ("fr", "French"), ("it", "Italian"), ("nl", "Dutch")]
        for (code, title) in langs {
            langMenu.addItem(action(title, { Prefs.language = code }, checked: code == Prefs.language))
        }
        langItem.submenu = langMenu
        menu.addItem(langItem)

        let insertItem = NSMenuItem(title: "Insert By", action: nil, keyEquivalent: "")
        let insertMenu = NSMenu()
        insertMenu.addItem(action("Paste", { Prefs.insertMode = .paste }, checked: Prefs.insertMode == .paste))
        insertMenu.addItem(action("Typing", { Prefs.insertMode = .type }, checked: Prefs.insertMode == .type))
        insertMenu.addItem(.separator())
        insertMenu.addItem(action("Add a Space After", { Prefs.addSpaceAfter.toggle() }, checked: Prefs.addSpaceAfter))
        insertItem.submenu = insertMenu
        menu.addItem(insertItem)
        menu.addItem(action("Sounds", { Prefs.sounds.toggle() }, checked: Prefs.sounds))
        menu.addItem(action("Show the Island", { Prefs.showIsland.toggle() }, checked: Prefs.showIsland))

        menu.addItem(.separator())
        menu.addItem(action("Show Models Folder", {
            try? FileManager.default.createDirectory(at: Engines.defaultModelsRoot, withIntermediateDirectories: true)
            NSWorkspace.shared.open(Engines.defaultModelsRoot)
        }))
        if Log.isOn {
            menu.addItem(action("Show Log", { NSWorkspace.shared.activateFileViewerSelecting([Log.url]) }))
        }
        menu.addItem(NSMenuItem(title: "Quit Meboki Voice", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }
}

/// A menu item that runs a closure.
final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(title: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        target = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    @objc private func run() { handler() }
}
