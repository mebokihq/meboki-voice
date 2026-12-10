import AppKit
import ApplicationServices
import Combine
import MebokiVoiceCore
import MebokiVoiceEngines
import ServiceManagement

/// The dictation loop (PLAN §6.2) and the app's surfaces: status item with popover and menu, island, Settings.
/// Hold the key → record → transcribe → insert into the app that was focused when the key went down. Esc cancels.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let state = AppState()
    let store = ModelStore()

    private let menu = NSMenu()
    private var status: StatusItem!
    private var popover: PopoverPanel!
    private var settings: SettingsWindowController?
    private lazy var settingsModel = SettingsModel(
        pane: UserDefaults.standard.string(forKey: Prefs.Key.lastSettingsPane).flatMap(SettingsPane.init) ?? .general,
        inspectedModelID: Prefs.model.id)

    private let capture = AudioCapture()
    /// Settings › Microphone › Test: its own capture, never the dictation's.
    private let testCapture = AudioCapture()
    private var testTimer: Timer?
    private var levelMeter = LevelMeter()
    private let island = IslandPanel()
    /// Shows the island a moment after key-down in Hold mode, so a slip of the key doesn't flash it.
    private var islandTimer: Timer?
    private let keys = KeyMonitor(shortcut: Prefs.shortcut)
    private var gesture = KeyGesture(mode: Prefs.keyMode)
    private var engine: any SpeechEngine = Engines.make(Prefs.model)

    /// The app that had focus when recording started: the text goes there.
    private var target: NSRunningApplication?
    private var recordStart: Date?
    private var micLiveAfter: TimeInterval?
    private var maxTimer: Timer?
    private var accessTimer: Timer?
    private var idleTimer: Timer?
    /// The setting the idle timer was scheduled with.
    private var idleMinutes = -1
    private var isWriting = false
    /// The dictation was started from the popover or the menu (Toggle-like: a click or the key stops it).
    private var startedByClick = false
    private var silence = SilenceStop(after: 0)
    private var defaultsObserver: Any?
    private var subs: Set<AnyCancellable> = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        Prefs.register()
        state.shortcut = Prefs.shortcut
        state.model = Prefs.model
        menu.delegate = self
        status = StatusItem(menu: menu)
        status.isVisible = Prefs.showInMenuBar
        popover = PopoverPanel(state: state, store: store, actions: popoverActions())
        popover.onHide = { [weak self] in self?.status.isOpen = false }
        status.onLeftClick = { [weak self] in self?.togglePopover() }
        status.onMenuWillOpen = { [weak self] in self?.popover.hide(animated: false) }
        store.onFinish = { [weak self] m, result in self?.downloadFinished(m, result) }
        // Status follows downloads and state.
        store.objectWillChange.merge(with: state.objectWillChange).receive(on: DispatchQueue.main)
            .sink { [weak self] in DispatchQueue.main.async { self?.updateStatus() } }
            .store(in: &subs)
        state.$recent.dropFirst().receive(on: DispatchQueue.main)
            .sink { [weak self] _ in DispatchQueue.main.async { self?.popover.refit() } }
            .store(in: &subs)
        keys.onEvent = { [weak self] event in self?.handle(event) ?? false }
        startKeyMonitor()
        if AudioCapture.permission == .notDetermined {
            Task {
                _ = await AudioCapture.requestPermission()
                self.state.microphone = AudioCapture.permission
            }
        }
        if engine.isOnDisk { loadModel() }
        defaultsObserver = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil,
                                                                  queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.prefsChanged() }
        }
        // Permissions and the Globe setting change in System Settings: look again when the user comes back.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification,
                                                          object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshSystemState() }
        }
        Log.write("launch: model \(engine.model.id) on disk \(engine.isOnDisk), key \(Prefs.shortcut.display) \(Prefs.keyMode.rawValue), globe action \(KeyMonitor.globeKeyAction)")
    }

    /// Opening the app again (Finder, Spotlight) shows Settings: the way back when the menu-bar item is hidden.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings(nil)
        return false
    }

    // MARK: Preferences

    private func prefsChanged() {
        let shortcut = Prefs.shortcut
        if shortcut != keys.shortcut { keys.shortcut = shortcut }
        if state.shortcut != shortcut { state.shortcut = shortcut }
        let mode = Prefs.keyMode
        if state.keyMode != mode { state.keyMode = mode }
        if gesture.mode != mode, !gesture.isRecording, !state.isRecording { gesture = KeyGesture(mode: mode) }
        if state.language != Prefs.language { state.language = Prefs.language }
        if status.isVisible != Prefs.showInMenuBar { status.isVisible = Prefs.showInMenuBar }
        if Prefs.idleUnloadMinutes != idleMinutes { scheduleIdleUnload() }
    }

    private func refreshSystemState() {
        state.accessibilityGranted = AX.isTrusted()
        state.microphone = AudioCapture.permission
        state.globeAction = KeyMonitor.globeKeyAction
        if settings?.isVisible == true { settingsModel.launchAtLogin = SMAppService.mainApp.status == .enabled }
    }

    // MARK: Permissions and key monitor

    private func startKeyMonitor() {
        if keys.start() { state.accessibilityGranted = true; return }
        _ = AX.isTrusted(prompt: true)
        accessTimer?.invalidate()
        accessTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self, self.keys.start() else { return }
                timer.invalidate()
                self.state.accessibilityGranted = true
                Log.write("access: Accessibility granted, key monitor on")
            }
        }
    }

    // MARK: Model

    /// Loads the selected model. The first load after a download compiles it for the Neural Engine: "Preparing…".
    private func loadModel() {
        guard state.loadState != .loading, engine.isOnDisk else { return }
        let engine = self.engine
        state.loadState = .loading
        updateStatus()
        let started = Date()
        Task { [weak self] in
            do {
                try await engine.load(progress: nil)
                guard let self, self.engine === engine else { return }
                self.state.loadState = .ready
                self.state.preparing.remove(engine.model.id)
                if self.isWriting, case .loading = self.island.content {
                    self.island.showWriting(model: engine.model.shortName)
                }
                self.scheduleIdleUnload()
                Log.write(String(format: "model: %@ ready in %.2f s", engine.model.id, Date().timeIntervalSince(started)))
            } catch {
                guard let self, self.engine === engine else { return }
                self.state.loadState = .failed(error.localizedDescription)
                self.state.preparing.remove(engine.model.id)
                Log.write("model: load failed: \(error)")
            }
            self?.updateStatus()
        }
    }

    private func switchModel(to model: SpeechModel) {
        guard model != engine.model, !isWriting, !state.isRecording else { return }
        let old = engine
        Task { await old.unload() }
        Prefs.model = model
        state.model = model
        if let lang = Prefs.language, !model.languages.supports(lang) { Prefs.language = nil }
        engine = Engines.make(model)
        state.loadState = .idle
        loadModel()
        Log.write("model: switched to \(model.id)")
    }

    private func downloadFinished(_ m: SpeechModel, _ result: Result<Void, Error>) {
        guard case .success = result else { return }
        state.preparing.insert(m.id)
        if m == engine.model {
            state.loadState = .idle
            loadModel()
        } else {
            // Compile it now, so using it later is quick; then let it go.
            let warm = Engines.make(m)
            Task { [weak self] in
                let started = Date()
                do { try await warm.load(progress: nil) } catch { Log.write("model: preparing \(m.id) failed: \(error)") }
                await warm.unload()
                self?.state.preparing.remove(m.id)
                Log.write(String(format: "model: %@ prepared in %.1f s", m.id, Date().timeIntervalSince(started)))
            }
        }
    }

    /// Settings › Models › Unload when idle: free the model's memory after a quiet spell.
    private func scheduleIdleUnload() {
        idleTimer?.invalidate()
        idleTimer = nil
        let minutes = Prefs.idleUnloadMinutes
        idleMinutes = minutes
        guard minutes > 0 else { return }
        idleTimer = Timer.scheduledTimer(withTimeInterval: TimeInterval(minutes * 60), repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.isWriting, !self.state.isRecording, self.state.loadState == .ready else { return }
                let engine = self.engine
                Task { await engine.unload() }
                self.state.loadState = .idle
                Log.write("model: unloaded after \(minutes) min idle")
            }
        }
    }

    // MARK: Dictation

    /// Key events from the tap, on the main thread. Returns true to swallow Esc.
    private func handle(_ event: KeyMonitor.Event) -> Bool {
        // A dictation started by a click: the key (or Esc) ends it.
        if startedByClick, state.isRecording {
            switch event {
            case .keyDown: stop(); return false
            case .escape: cancel(reason: "Esc"); return true
            default: return false
            }
        }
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

    /// Start dictation from the popover or the menu, for the app in front; again stops it.
    private func toggleByClick() {
        if state.isRecording {
            stop()
        } else if state.phase == .idle {
            startedByClick = true
            start()
        }
    }

    private func start() {
        guard !isWriting, !state.isRecording else { gesture.reset(); startedByClick = false; return }
        if settingsModel.micTesting { micTest(false) }
        guard AudioCapture.permission == .authorized else {
            gesture.reset()
            startedByClick = false
            if AudioCapture.permission == .notDetermined {
                Task {
                    _ = await AudioCapture.requestPermission()
                    self.state.microphone = AudioCapture.permission
                }
            } else {
                state.microphone = AudioCapture.permission
                island.showMessage(IslandMessage(kind: .warning, symbol: "mic.fill", title: "Meboki Voice needs the microphone.",
                                                 actionTitle: "Open System Settings"),
                                   action: { SystemSettings.open(.microphone) },
                                   target: NSWorkspace.shared.frontmostApplication)
            }
            return
        }
        guard engine.isOnDisk else {
            gesture.reset()
            startedByClick = false
            let m = engine.model
            let downloading: Bool
            switch store.state(m) {
            case .downloading?, .paused?, .verifying?: downloading = true
            default: downloading = false
            }
            island.showMessage(IslandMessage(kind: .info, title: downloading ? "\(m.name) is downloading" : "No model yet",
                                             detail: downloading ? "try again in a moment" : nil,
                                             actionTitle: downloading ? nil : "Download \(m.shortName)"),
                               action: downloading ? nil : { [weak self] in self?.store.download(m) },
                               target: NSWorkspace.shared.frontmostApplication)
            return
        }
        target = NSWorkspace.shared.frontmostApplication
        let started = Date()
        recordStart = started
        micLiveAfter = nil
        levelMeter.reset()
        silence = SilenceStop(after: Prefs.keyMode == .toggle || startedByClick ? Prefs.stopAfterSilence : 0)
        capture.onFirstSamples = { [weak self] in
            guard let self, self.recordStart == started else { return }
            self.micLiveAfter = Date().timeIntervalSince(started)
            if Prefs.sounds { NSSound(named: "Tink")?.play() }
            // Listening shows only once the mic is live (PLAN §9: first words cut off).
            if self.island.isVisible, self.island.content == .starting { self.island.showListening() }
        }
        capture.onLevel = { [weak self] level in
            guard let self, self.recordStart == started else { return }
            self.island.level(level)
            self.state.level = Double(self.levelMeter.normalized(level))
            if self.silence.push(rms: level, seconds: self.capture.blockSeconds) {
                Log.write("record: stopped after \(Int(Prefs.stopAfterSilence)) s of silence")
                self.gesture.reset()
                self.stop()
            }
        }
        do {
            try capture.start(device: AudioDevices.current.flatMap { Prefs.inputDeviceUID == nil ? nil : $0.id })
        } catch {
            gesture.reset()
            startedByClick = false
            island.showMessage(IslandMessage(kind: .warning, symbol: "mic.slash.fill", title: "The microphone didn't start",
                                             detail: error.localizedDescription), target: target)
            Log.write("record: start failed: \(error)")
            return
        }
        state.phase = .listening(since: started)
        idleTimer?.invalidate()
        scheduleIsland(started: started)
        maxTimer?.invalidate()
        maxTimer = Timer.scheduledTimer(withTimeInterval: Prefs.maxSeconds, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.state.isRecording else { return }
                self.gesture.reset()
                Log.write("record: longest dictation reached")
                self.stop()
            }
        }
        // Load now if the model was unloaded, so it's ready by key-up.
        if state.loadState != .ready && state.loadState != .loading { loadModel() }
    }

    /// Hold mode waits past the slip threshold before showing the island; Toggle and clicks show it at once.
    private func scheduleIsland(started: Date) {
        islandTimer?.invalidate()
        guard Prefs.showIsland else { return }
        let target = self.target
        let show = { [weak self] in
            guard let self, self.recordStart == started else { return }
            self.island.showStarting(target: target)
            if self.micLiveAfter != nil { self.island.showListening() }
        }
        if Prefs.keyMode == .toggle || startedByClick {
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
        startedByClick = false
        gesture.reset()
        state.phase = .idle
        state.level = 0
        scheduleIdleUnload()
        Log.write("record: cancelled (\(reason))")
    }

    private func stop() {
        guard state.isRecording else { return }
        islandTimer?.invalidate()
        maxTimer?.invalidate()
        let keyUp = Date()
        let samples = capture.stop()
        let seconds = Double(samples.count) / speechSampleRate
        let micDelay = micLiveAfter
        recordStart = nil
        startedByClick = false
        state.level = 0
        guard seconds >= 0.3, !AudioLevel.isNearSilent(samples) else {
            state.phase = .idle
            showNothingHeard()
            scheduleIdleUnload()
            Log.write(String(format: "record: %.2f s, nothing heard", seconds))
            return
        }
        isWriting = true
        state.phase = .writing
        if Prefs.showIsland {
            if state.loadState == .ready {
                island.showWriting(model: engine.model.shortName)
            } else {
                island.showLoading(model: engine.model.shortName)
            }
        }
        let engine = self.engine
        let target = self.target
        let language = Prefs.language.flatMap { engine.model.languages.supports($0) ? $0 : nil }
        Task { [weak self] in
            do {
                let t = try await engine.transcribe(samples: samples, language: language)
                self?.deliver(t, target: target, keyUp: keyUp, micDelay: micDelay)
            } catch {
                guard let self else { return }
                self.isWriting = false
                self.state.phase = .idle
                self.island.showMessage(IslandMessage(kind: .warning, symbol: "exclamationmark.triangle.fill",
                                                      title: "Couldn't write that down", detail: error.localizedDescription),
                                        duration: 6)
                Log.write("transcribe: failed: \(error)")
            }
        }
    }

    private func deliver(_ t: Transcript, target: NSRunningApplication?, keyUp: Date, micDelay: TimeInterval?) {
        isWriting = false
        state.phase = .idle
        scheduleIdleUnload()
        if state.loadState != .ready { state.loadState = .ready }
        let text = InsertText.prepare(t.text, addSpaceAfter: Prefs.addSpaceAfter)
        guard !text.isEmpty else {
            showNothingHeard()
            return
        }
        state.addRecent(text.trimmingCharacters(in: .whitespaces))
        let words = InsertText.wordCount(text)
        let front = NSWorkspace.shared.frontmostApplication
        var outcome: String
        if let target, front?.processIdentifier != target.processIdentifier {
            // Focus moved to another app while talking: don't type into the wrong place.
            Inserter.copy(text)
            outcome = "focus moved"
            island.showMessage(IslandMessage(kind: .info, symbol: "doc.on.clipboard.fill", title: "Copied, not inserted",
                                             detail: "you switched apps. Paste it with ⌘V"), duration: 5)
        } else if Inserter.insert(text, mode: Prefs.insertMode) == .secureInput {
            outcome = "secure input"
            island.showMessage(IslandMessage(kind: .warning, symbol: "lock.fill", title: "A password field is active",
                                             detail: "nothing was inserted"), duration: 5)
        } else {
            outcome = "inserted (\(Prefs.insertMode.rawValue))"
            let took = Date().timeIntervalSince(keyUp)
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

    /// Pastes the last dictation into the frontmost app (menu › Paste Last Dictation).
    private func pasteLast() {
        guard let text = state.lastText else { return }
        // The menu has closed; let the app in front take the keyboard back first.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            if Inserter.insert(text + (Prefs.addSpaceAfter ? " " : ""), mode: Prefs.insertMode) == .secureInput {
                self?.island.showMessage(IslandMessage(kind: .warning, symbol: "lock.fill", title: "A password field is active",
                                                       detail: "nothing was inserted"), duration: 4)
            }
        }
    }

    private func updateStatus() {
        guard let status else { return }
        switch state.phase {
        case .listening: status.state = .listening; return
        case .writing: status.state = .writing; return
        case .idle: break
        }
        let m = engine.model
        if let d = store.state(m), !store.isInstalled(m) {
            if case .failed = d { status.state = .error } else { status.state = .loading }
            return
        }
        if state.loadState == .loading || state.preparing.contains(m.id) { status.state = .loading; return }
        if let p = state.problem(installed: engine.isOnDisk), p.blocks { status.state = .error; return }
        status.state = .idle
    }

    // MARK: Popover

    private func togglePopover() {
        if popover.isVisible {
            popover.hide()
            return
        }
        refreshSystemState()
        guard let frame = status.screenFrame else { return }
        status.isOpen = true
        popover.show(under: frame, screen: status.screen)
    }

    private func popoverActions() -> PopoverActions {
        PopoverActions(
            toggleDictation: { [weak self] in self?.toggleByClick() },
            openSettings: { [weak self] pane in self?.showSettings(pane) },
            fixProblem: { [weak self] p in self?.fix(p) },
            copy: { text in Inserter.copy(text) },
            setLanguage: { code in Prefs.language = code },
            quit: { NSApp.terminate(nil) })
    }

    private func fix(_ p: AppState.Problem) {
        switch p {
        case .accessibility: AX.openAccessibilitySettings()
        case .microphone:
            if AudioCapture.permission == .notDetermined {
                Task { _ = await AudioCapture.requestPermission(); self.state.microphone = AudioCapture.permission }
            } else {
                SystemSettings.open(.microphone)
            }
        case .noModel: store.download(engine.model)
        case .modelFailed: showSettings(.models)
        case .globeKey: SystemSettings.open(.keyboard)
        }
    }

    // MARK: Settings

    private func showSettings(_ pane: SettingsPane?) {
        popover.hide(animated: false)
        let controller = settings ?? makeSettings()
        settings = controller
        settingsModel.launchAtLogin = SMAppService.mainApp.status == .enabled
        if pane == .models { settingsModel.inspectedModelID = engine.model.id }
        controller.show(pane: pane)
    }

    private func makeSettings() -> SettingsWindowController {
        settingsModel.actions = SettingsActions(
            useModel: { [weak self] m in self?.switchModel(to: m) },
            download: { [weak self] m in self?.store.download(m) },
            pause: { [weak self] m in self?.store.pause(m) },
            delete: { [weak self] m in self?.confirmDelete(m) },
            showModelsFolder: {
                try? FileManager.default.createDirectory(at: ModelStore.root, withIntermediateDirectories: true)
                NSWorkspace.shared.open(ModelStore.root)
            },
            showLogs: { NSWorkspace.shared.activateFileViewerSelecting([Log.url]) },
            setLaunchAtLogin: { on in
                do {
                    if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                    return nil
                } catch {
                    Log.write("settings: launch at login \(on) failed: \(error)")
                    return "Couldn't change Launch at login: \(error.localizedDescription)"
                }
            },
            recordingChanged: { [weak self] on in self?.keys.isPaused = on },
            shortcutChanged: { [weak self] s in
                self?.keys.shortcut = s
                self?.state.shortcut = s
            },
            micTest: { [weak self] on in self?.micTest(on) })
        return SettingsWindowController(model: settingsModel, state: state, store: store)
    }

    private func confirmDelete(_ m: SpeechModel) {
        let installed = store.isInstalled(m)
        if installed {
            guard m != engine.model else { return }
            let alert = NSAlert()
            alert.messageText = "Delete \(m.name)?"
            alert.informativeText = "You can download it again later."
            alert.addButton(withTitle: "Delete")
            alert.addButton(withTitle: "Cancel")
            alert.buttons.first?.hasDestructiveAction = true
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        do { try store.delete(m) } catch { settingsModel.showToast(.error, error.localizedDescription) }
    }

    /// Settings › Microphone › Test: the level for up to 10 s, from its own capture.
    private func micTest(_ on: Bool) {
        testTimer?.invalidate()
        _ = testCapture.stop()
        settingsModel.micLevel = 0
        settingsModel.micTesting = false
        guard on, !state.isRecording, !isWriting, AudioCapture.permission == .authorized else {
            if on, AudioCapture.permission != .authorized { settingsModel.showToast(.warning, "Allow the microphone first") }
            return
        }
        var meter = LevelMeter()
        testCapture.onLevel = { [weak self] rms in
            meter.push(rms: rms)
            self?.settingsModel.micLevel = Double(meter.normalized(rms))
        }
        do {
            try testCapture.start(device: Prefs.inputDeviceUID == nil ? nil : AudioDevices.current?.id)
            settingsModel.micTesting = true
            testTimer = Timer.scheduledTimer(withTimeInterval: 10, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.micTest(false) }
            }
        } catch {
            settingsModel.showToast(.error, "The microphone didn't start")
        }
    }

    // MARK: Right-click menu (design_code.md §4)

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func action(_ title: String, key: String = "", checked: Bool = false, enabled: Bool = true,
                    _ handler: @escaping () -> Void) -> NSMenuItem {
            let item = ClosureMenuItem(title: title, handler: handler)
            item.keyEquivalent = key
            item.state = checked ? .on : .off
            item.isEnabled = enabled
            return item
        }
        refreshSystemState()
        let m = engine.model
        var problems = false
        if !state.accessibilityGranted {
            menu.addItem(action("Allow Accessibility…") { AX.openAccessibilitySettings() }); problems = true
        }
        if state.microphone == .denied || state.microphone == .restricted {
            menu.addItem(action("Allow the Microphone…") { SystemSettings.open(.microphone) }); problems = true
        }
        if state.shortcut.isFn, state.globeAction != 0 {
            menu.addItem(action("Set “Press 🌐 key to” to Do Nothing…") { SystemSettings.open(.keyboard) }); problems = true
        }
        if !engine.isOnDisk, store.state(m) == nil {
            menu.addItem(action("Download \(m.name)") { [weak self] in self?.store.download(m) }); problems = true
        }
        if problems { menu.addItem(.separator()) }

        let verb = Prefs.keyMode == .hold ? "hold" : "press"
        let start = action(state.isRecording ? "Stop Dictation" : "Start Dictation",
                           enabled: state.phase != .writing) { [weak self] in self?.toggleByClick() }
        start.attributedTitle = Self.titleWithHint(state.isRecording ? "Stop Dictation" : "Start Dictation",
                                                   hint: "\(verb) \(state.shortcut.display)")
        menu.addItem(start)
        menu.addItem(action("Paste Last Dictation", enabled: state.lastText != nil) { [weak self] in self?.pasteLast() })

        let recentItem = NSMenuItem(title: "Recent Dictations", action: nil, keyEquivalent: "")
        let recentMenu = NSMenu()
        for r in state.recent {
            let title = r.text.count > 60 ? String(r.text.prefix(57)) + "…" : r.text
            recentMenu.addItem(action(title) { Inserter.copy(r.text) })
        }
        recentItem.submenu = recentMenu
        recentItem.isEnabled = !state.recent.isEmpty
        menu.addItem(recentItem)

        let micItem = NSMenuItem(title: "Microphone", action: nil, keyEquivalent: "")
        let micMenu = NSMenu()
        let picked = Prefs.inputDeviceUID
        let def = AudioDevices.defaultInput.map { "System Default (\($0.name))" } ?? "System Default"
        micMenu.addItem(action(def, checked: picked == nil || AudioDevices.device(uid: picked!) == nil) { Prefs.inputDeviceUID = nil })
        micMenu.addItem(.separator())
        for d in AudioDevices.inputs() {
            micMenu.addItem(action(d.name, checked: d.uid == picked) { Prefs.inputDeviceUID = d.uid })
        }
        micItem.submenu = micMenu
        menu.addItem(micItem)

        menu.addItem(.separator())
        menu.addItem(action("Settings…", key: ",") { [weak self] in self?.showSettings(nil) })
        menu.addItem(action("Show Models Folder") {
            try? FileManager.default.createDirectory(at: ModelStore.root, withIntermediateDirectories: true)
            NSWorkspace.shared.open(ModelStore.root)
        })
        if Log.isOn {
            menu.addItem(action("Show Log") { NSWorkspace.shared.activateFileViewerSelecting([Log.url]) })
        }
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Meboki Voice", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    /// "Start Dictation" with the shortcut as a dimmed hint after a tab.
    private static func titleWithHint(_ title: String, hint: String) -> NSAttributedString {
        let s = NSMutableAttributedString(string: title, attributes: [.font: NSFont.menuFont(ofSize: 0)])
        s.append(NSAttributedString(string: "   " + hint, attributes: [.font: NSFont.menuFont(ofSize: 0),
                                                                    .foregroundColor: NSColor.secondaryLabelColor]))
        return s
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
