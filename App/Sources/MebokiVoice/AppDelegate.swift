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
    let history = HistoryStore()
    /// This session's dictations while History is off (memory only).
    private var sessionRecent: [AppState.Recent] = []
    private var pruneTimer: Timer?
    private var historyKeep = Prefs.historyKeep

    private let menu = NSMenu()
    private var status: StatusItem!
    private var popover: PopoverPanel!
    private var settings: SettingsWindowController?
    private var onboarding: OnboardingWindowController?
    /// Updates (official builds only; `isEnabled` is false in a build from source).
    private let updates = UpdateController.shared
    /// The What's new window (after an update, or right-click menu › What's New…).
    private var whatsNewWindow: WhatsNewWindowController?
    private lazy var onboardingModel = OnboardingModel(pickedModelID: Prefs.model.id)
    /// This dictation started on the Welcome window's Try it page: its text goes into the page's box.
    private var toOnboarding = false
    private lazy var settingsModel = SettingsModel(
        pane: UserDefaults.standard.string(forKey: Prefs.Key.lastSettingsPane).flatMap(SettingsPane.init) ?? .general,
        inspectedModelID: Prefs.model.id)

    private let capture = AudioCapture()
    /// Settings › Microphone › Test: its own capture, never the dictation's.
    private let testCapture = AudioCapture()
    private var testTimer: Timer?
    /// Who runs the microphone test: Settings › Microphone or the Welcome window's microphone page.
    private enum MicTestOwner { case settings, onboarding }
    private var micTestOwner: MicTestOwner?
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
    /// Live-text previews while listening (PLAN D7); the final transcription waits for the one in flight.
    private var liveTask: Task<Void, Never>?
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
    /// The trial and the licence key: dictation stops when the trial is over, the rest keeps working.
    private let licence = LicenceManager.shared
    /// "Your trial has ended" / "This licence is no longer valid", shown once.
    private var licenceWindow: TrialEndedWindowController?
    /// The last "Trial ended" island message from a key press: at most one every few seconds.
    private var lockedMessageAt: Date?
    /// False until launch is through; a `meboki-voice://` URL that opens the app waits for it.
    private var launchFinished = false
    private var pendingURLs: [URL] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        Prefs.register()
        Prefs.appearance.apply()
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
        history.load()
        history.$entries.receive(on: DispatchQueue.main)
            .sink { [weak self] _ in DispatchQueue.main.async { self?.refreshRecent() } }
            .store(in: &subs)
        // Retention runs at launch, when Keep changes, and every hour.
        pruneTimer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.history.prune() }
        }
        state.$recent.dropFirst().receive(on: DispatchQueue.main)
            .sink { [weak self] _ in DispatchQueue.main.async { self?.popover.refit() } }
            .store(in: &subs)
        keys.onEvent = { [weak self] event in self?.handle(event) ?? false }
        // First launch: the Welcome window asks for each permission on its own page, so nothing prompts here.
        let welcome = !Prefs.onboardingDone
        startKeyMonitor(prompt: !welcome)
        state.$accessibilityGranted.removeDuplicates().dropFirst().receive(on: DispatchQueue.main)
            .sink { [weak self] granted in if granted { self?.accessibilityGranted() } }
            .store(in: &subs)
        if welcome {
            showOnboarding()
        } else if AudioCapture.permission == .notDetermined {
            Task {
                _ = await AudioCapture.requestPermission()
                self.state.microphone = AudioCapture.permission
            }
        }
        if engine.isOnDisk { loadModel() }
        // Apple Speech's language packs are known only after asking macOS (async): load once they show up.
        store.$installedVersion.dropFirst().receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                DispatchQueue.main.async {
                    guard let self, self.engine.model.isBuiltIn, self.engine.isOnDisk, self.state.loadState == .idle else { return }
                    self.loadModel()
                }
            }
            .store(in: &subs)
        defaultsObserver = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil,
                                                                  queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.prefsChanged() }
        }
        // Permissions and the Globe setting change in System Settings: look again when the user comes back.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification,
                                                          object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshSystemState() }
        }
        startLicence()
        startUpdates()
        // After an update (or at any launch) What's new comes up once per version, without taking the keyboard.
        if UpdateController.consumeRelaunch() { Log.write("launch: reopened by the updater") }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.showWhatsNewIfDue() }
        launchFinished = true
        let urls = pendingURLs
        pendingURLs = []
        for url in urls { handleActivationURL(url) }
        Log.write("launch: model \(engine.model.id) on disk \(engine.isOnDisk), key \(Prefs.shortcut.display) \(Prefs.keyMode.rawValue), globe action \(KeyMonitor.globeKeyAction)")
    }

    /// Opening the app again (Finder, Spotlight) shows Settings: the way back when the menu-bar item is hidden.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings(nil)
        return false
    }

    // MARK: Preferences

    private func prefsChanged() {
        Prefs.appearance.apply()
        let shortcut = Prefs.shortcut
        if shortcut != keys.shortcut { keys.shortcut = shortcut }
        if state.shortcut != shortcut { state.shortcut = shortcut }
        let mode = Prefs.keyMode
        if state.keyMode != mode { state.keyMode = mode }
        if gesture.mode != mode, !gesture.isRecording, !state.isRecording { gesture = KeyGesture(mode: mode) }
        if state.language != Prefs.language { state.language = Prefs.language }
        if status.isVisible != Prefs.showInMenuBar { status.isVisible = Prefs.showInMenuBar }
        if Prefs.idleUnloadMinutes != idleMinutes { scheduleIdleUnload() }
        if Prefs.historyKeep != historyKeep {
            historyKeep = Prefs.historyKeep
            history.prune()
            if !historyKeep.saves { sessionRecent = [] }
            refreshRecent()
        }
    }

    // MARK: History (design_code.md §5.2)

    /// The popover's and the menu's Recent: History's newest entries, or this session's when History is off.
    private func refreshRecent() {
        if Prefs.historyKeep.saves {
            state.setRecent(history.entries.prefix(5).map { AppState.Recent(id: $0.id, text: $0.text, date: $0.date) })
        } else {
            state.setRecent(sessionRecent)
        }
    }

    /// Settings › History › Keep dictations: a change that deletes saved dictations asks first.
    private func setHistoryKeep(_ keep: HistoryKeep) {
        let n = history.wouldExpire(under: keep)
        if n > 0 {
            let alert = NSAlert()
            if keep.saves {
                alert.messageText = "Keep dictations for \(keep.title)?"
                alert.informativeText = n == 1 ? "1 older dictation and its recording will be deleted now."
                    : "\(n) older dictations and their recordings will be deleted now."
                alert.addButton(withTitle: "Delete \(n == 1 ? "1 Dictation" : "\(n) Dictations")")
            } else {
                alert.messageText = "Turn off History?"
                alert.informativeText = n == 1 ? "The saved dictation and its recording will be deleted."
                    : "All \(n) saved dictations and their recordings will be deleted."
                alert.addButton(withTitle: "Turn Off and Delete")
            }
            alert.addButton(withTitle: "Cancel")
            alert.buttons.first?.hasDestructiveAction = true
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        Prefs.historyKeep = keep
    }

    private func confirmClearHistory() {
        let n = history.entries.count
        guard n > 0 else { return }
        let alert = NSAlert()
        alert.messageText = "Delete all dictations?"
        alert.informativeText = n == 1 ? "The saved dictation and its recording will be deleted. This can't be undone."
            : "All \(n) saved dictations and their recordings will be deleted. This can't be undone."
        alert.addButton(withTitle: "Delete All")
        alert.addButton(withTitle: "Cancel")
        alert.buttons.first?.hasDestructiveAction = true
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        history.clearAll()
        sessionRecent = []
        refreshRecent()
    }

    private func refreshSystemState() {
        state.accessibilityGranted = AX.isTrusted()
        state.microphone = AudioCapture.permission
        state.globeAction = KeyMonitor.globeKeyAction
        Task { await store.refreshBuiltIn() }
        if settings?.isVisible == true { settingsModel.launchAtLogin = SMAppService.mainApp.status == .enabled }
    }

    // MARK: Permissions and key monitor

    /// Starts the key tap, or (without Accessibility) asks once when `prompt` and looks again every 1.5 s.
    private func startKeyMonitor(prompt: Bool = true) {
        if keys.start() { state.accessibilityGranted = true; return }
        if prompt { _ = AX.isTrusted(prompt: true) }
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
        case .pasteLast:
            guard state.phase == .idle, state.lastText != nil else { return false }
            pasteLast(byKey: true)
            return true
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
        guard licence.canDictate else {
            gesture.reset()
            startedByClick = false
            dictationLocked()
            return
        }
        if let owner = micTestOwner {
            micTest(false, for: owner)
            if owner == .onboarding { onboardingModel.micTestEnded = true }
        }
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
        toOnboarding = onboarding?.isVisible == true && onboardingModel.step == .tryIt
            && target?.processIdentifier == ProcessInfo.processInfo.processIdentifier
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
            if self.island.isVisible, self.island.content == .starting { self.island.showListening(liveText: Prefs.liveText) }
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
        if Prefs.liveText && !toOnboarding { startLiveText(started: started) }
    }

    /// Live text (PLAN D7, `LiveText`): while this recording runs, transcribe its newest seconds with the
    /// dictation's engine, one preview at a time, and show the last words in the island. Only shown: never
    /// inserted, kept or logged. Skipped while the model is still loading, so a preview never starts a load.
    private func startLiveText(started: Date) {
        liveTask?.cancel()
        let engine = self.engine
        let language = Prefs.language.flatMap { engine.model.languages.supports($0) ? $0 : nil }
        let options = Prefs.cleanup(language: Prefs.language)
        liveTask = Task { [weak self] in
            var last: Double?
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(LiveText.pause))
                guard !Task.isCancelled, let self, self.recordStart == started else { return }
                guard self.state.loadState == .ready, self.island.content == .listening else { continue }
                let (samples, recorded) = self.capture.tail(seconds: LiveText.window)
                guard LiveText.shouldRun(recordedSeconds: recorded, lastPreviewSeconds: last) else { continue }
                last = recorded
                guard let t = try? await engine.transcribe(samples: samples, language: language),
                      !Task.isCancelled, self.recordStart == started else { continue }
                let cleaned = TextCleanup.process(t.text, samples: samples, options: options)
                self.island.liveText(LiveText.line(cleaned, cutAtStart: recorded > LiveText.window))
            }
        }
    }

    /// Hold mode waits past the slip threshold before showing the island; Toggle and clicks show it at once.
    private func scheduleIsland(started: Date) {
        islandTimer?.invalidate()
        guard Prefs.showIsland else { return }
        let target = self.target
        let show = { [weak self] in
            guard let self, self.recordStart == started else { return }
            self.island.showStarting(target: target)
            if self.micLiveAfter != nil { self.island.showListening(liveText: Prefs.liveText) }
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
        liveTask?.cancel()
        liveTask = nil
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
        let preview = liveTask
        preview?.cancel()
        liveTask = nil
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
                // One transcription at a time per engine: let a live-text preview in flight finish first.
                await preview?.value
                let t = try await engine.transcribe(samples: samples, language: language)
                self?.deliver(t, samples: samples, target: target, keyUp: keyUp, micDelay: micDelay)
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

    private func deliver(_ t: Transcript, samples: [Float], target: NSRunningApplication?, keyUp: Date,
                         micDelay: TimeInterval?) {
        isWriting = false
        state.phase = .idle
        scheduleIdleUnload()
        if state.loadState != .ready { state.loadState = .ready }
        // Clean-up (PLAN §6.2 step 5): made-up text on noise, repeat glitches, Settings › Text.
        let cleaned = TextCleanup.process(t.text, samples: samples,
                                          options: Prefs.cleanup(language: t.language ?? Prefs.language))
        let text = InsertText.prepare(cleaned, addSpaceAfter: Prefs.addSpaceAfter)
        guard !text.isEmpty else {
            showNothingHeard()
            return
        }
        let words = InsertText.wordCount(text)
        if toOnboarding {
            toOnboarding = false
            let took = Date().timeIntervalSince(keyUp)
            onboardingModel.addTry(text, seconds: took, model: engine.model.shortName)
            island.hide()
            Log.write(String(format: "dictation: Try it page, %.1f s audio, transcribe %.3f s, %d words",
                             t.audioSeconds, t.processingSeconds, words))
            return
        }
        let front = NSWorkspace.shared.frontmostApplication
        var outcome: String
        var secure = false
        if let target, front?.processIdentifier != target.processIdentifier {
            // Focus moved to another app while talking: don't type into the wrong place.
            Inserter.copy(text)
            outcome = "focus moved"
            island.showMessage(IslandMessage(kind: .info, symbol: "doc.on.clipboard.fill", title: "Copied, not inserted",
                                             detail: "you switched apps. Paste it with ⌘V"), duration: 5)
        } else if Inserter.insert(text, mode: Prefs.insertMode) == .secureInput {
            outcome = "secure input"
            secure = true
            island.showMessage(IslandMessage(kind: .warning, symbol: "lock.fill", title: "A password field is active",
                                             detail: "nothing was inserted"), duration: 5)
        } else {
            outcome = "inserted (\(Prefs.insertMode.rawValue))"
            let took = Date().timeIntervalSince(keyUp)
            if Prefs.showIsland { island.showInserted(words: words, seconds: took) } else { island.hide(animated: false) }
        }
        // A password field was active: what was said may be a secret, so it isn't kept (PLAN §6.2 step 6).
        if !secure {
            remember(text.trimmingCharacters(in: .whitespaces), samples: samples, app: target)
            licence.recordDictation()
            // Time saved (TimeSaved): counted for every inserted or copied dictation, trial or licensed.
            Prefs.timeSaved = Prefs.timeSaved.adding(words: words, spokenSeconds: t.audioSeconds)
            showTrialMessageIfDue()
        }
        Log.write(String(format: "dictation: %.1f s audio, mic live after %@, transcribe %.3f s, key-up → %@ %.3f s, %d words, app %@",
                         t.audioSeconds, micDelay.map { String(format: "%.3f s", $0) } ?? "?",
                         t.processingSeconds, outcome, Date().timeIntervalSince(keyUp), words,
                         target?.bundleIdentifier ?? "?"))
    }

    /// Saves the dictation to History (Keep ≠ Off), or to this session's Recent list.
    private func remember(_ text: String, samples: [Float], app: NSRunningApplication?) {
        if Prefs.historyKeep.saves {
            history.add(text: text, samples: samples, app: app, modelID: engine.model.id)
        } else {
            sessionRecent.insert(AppState.Recent(text: text, date: Date()), at: 0)
            if sessionRecent.count > 5 { sessionRecent.removeLast(sessionRecent.count - 5) }
            refreshRecent()
        }
    }

    private func showNothingHeard() {
        island.showMessage(IslandMessage(kind: .info, title: "Didn't hear anything", detail: "check the microphone"),
                           duration: 3)
    }

    /// Pastes the last dictation into the frontmost app (⌃⌥V, menu › Paste Last Dictation, the popover's
    /// "Paste last"). From the key it waits for ⌃ and ⌥ to come up, so the paste isn't read as ⌃⌥⌘V.
    private func pasteLast(byKey: Bool = false) {
        guard let text = state.lastText else { return }
        let insert = { [weak self] in
            if Inserter.insert(text + (Prefs.addSpaceAfter ? " " : ""), mode: Prefs.insertMode) == .secureInput {
                self?.island.showMessage(IslandMessage(kind: .warning, symbol: "lock.fill", title: "A password field is active",
                                                       detail: "nothing was inserted"), duration: 4)
            }
            Log.write("paste last: \(InsertText.wordCount(text)) words")
        }
        guard byKey else {
            // The menu or popover has closed; let the app in front take the keyboard back first.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: insert)
            return
        }
        let started = Date()
        Timer.scheduledTimer(withTimeInterval: 0.03, repeats: true) { timer in
            let flags = CGEventSource.flagsState(.combinedSessionState)
            let held = flags.contains(.maskControl) || flags.contains(.maskAlternate)
            guard !held || Date().timeIntervalSince(started) > 1.5 else { return }
            timer.invalidate()
            MainActor.assumeIsolated { insert() }
        }
    }

    private func updateStatus() {
        guard let status else { return }
        switch state.phase {
        case .listening: status.state = .listening; return
        case .writing: status.state = .writing; return
        case .idle: break
        }
        if !licence.canDictate { status.state = .locked; return }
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
            pasteLast: { [weak self] in
                self?.popover.hide(animated: false)
                self?.pasteLast()
            },
            setLanguage: { code in Prefs.language = code },
            showUpdate: { [weak self] in self?.showUpdate() },
            buy: { [weak self] in
                self?.popover.hide(animated: false)
                NSWorkspace.shared.open(LicenceManager.buyURL(source: .popover))
            },
            openLicence: { [weak self] in self?.showLicence(source: .popover) },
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
            micTest: { [weak self] on in self?.micTest(on, for: .settings) },
            showWelcome: { [weak self] in self?.showOnboarding() },
            setHistoryKeep: { [weak self] keep in self?.setHistoryKeep(keep) },
            copy: { text in Inserter.copy(text) },
            deleteEntry: { [weak self] id in self?.history.delete(id) },
            clearHistory: { [weak self] in self?.confirmClearHistory() },
            showUpdate: { [weak self] in self?.showUpdate() })
        return SettingsWindowController(model: settingsModel, state: state, store: store, history: history)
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

    /// The microphone test, from its own capture (never the dictation's): Settings › Microphone › Test for up to
    /// 10 s, the Welcome window's microphone page for up to 30 s. Turning it off from one place leaves the other's.
    private func micTest(_ on: Bool, for owner: MicTestOwner) {
        if !on, micTestOwner != nil, micTestOwner != owner { return }
        testTimer?.invalidate()
        _ = testCapture.stop()
        micTestOwner = nil
        settingsModel.micLevel = 0
        settingsModel.micTesting = false
        onboardingModel.micLevel = 0
        onboardingModel.micTesting = false
        guard on, !state.isRecording, !isWriting, AudioCapture.permission == .authorized else {
            if on, owner == .settings, AudioCapture.permission != .authorized { settingsModel.showToast(.warning, "Allow the microphone first") }
            return
        }
        var meter = LevelMeter()
        testCapture.onLevel = { [weak self] rms in
            guard let self else { return }
            meter.push(rms: rms)
            let level = Double(meter.normalized(rms))
            switch owner {
            case .settings: self.settingsModel.micLevel = level
            case .onboarding: self.onboardingModel.micLevel = level
            }
        }
        do {
            try testCapture.start(device: Prefs.inputDeviceUID == nil ? nil : AudioDevices.current?.id)
            micTestOwner = owner
            switch owner {
            case .settings: settingsModel.micTesting = true
            case .onboarding: onboardingModel.micTesting = true; onboardingModel.micTestEnded = false
            }
            testTimer = Timer.scheduledTimer(withTimeInterval: owner == .settings ? 10 : 30, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.micTest(false, for: owner)
                    if owner == .onboarding { self?.onboardingModel.micTestEnded = true }
                }
            }
        } catch {
            switch owner {
            case .settings: settingsModel.showToast(.error, "The microphone didn't start")
            case .onboarding: onboardingModel.showMessage(.error, "The microphone didn't start")
            }
        }
    }

    // MARK: Welcome window (design_code.md §7)

    /// Opens the Welcome window: at first launch, from the right-click menu and from Settings › About.
    private func showOnboarding() {
        popover.hide(animated: false)
        let controller = onboarding ?? makeOnboarding()
        onboarding = controller
        if !controller.isVisible {
            onboardingModel.step = .welcome
            onboardingModel.pickedModelID = engine.model.id
            onboardingModel.tryText = ""
            onboardingModel.tryResult = nil
        }
        onboardingModel.launchAtLogin = SMAppService.mainApp.status == .enabled
        refreshSystemState()
        controller.show()
    }

    private func makeOnboarding() -> OnboardingWindowController {
        onboardingModel.actions = OnboardingActions(
            useModel: { [weak self] m in
                guard let self else { return }
                if m != self.engine.model { self.switchModel(to: m) }
                if !self.store.isInstalled(m) { self.store.download(m) }
            },
            pause: { [weak self] m in self?.store.pause(m) },
            allowMicrophone: { [weak self] in
                if AudioCapture.permission == .notDetermined {
                    Task {
                        _ = await AudioCapture.requestPermission()
                        self?.state.microphone = AudioCapture.permission
                        self?.onboarding?.bringForward()
                    }
                } else {
                    SystemSettings.open(.microphone)
                }
            },
            micTest: { [weak self] on in self?.micTest(on, for: .onboarding) },
            openAccessibility: { [weak self] in
                _ = AX.isTrusted(prompt: true)
                AX.openAccessibilitySettings()
                self?.onboardingModel.askedForAccess = true
            },
            revealApp: { NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL]) },
            tryStart: { [weak self] in
                guard let self, self.state.phase == .idle else { return }
                self.startedByClick = true
                self.start()
            },
            tryStop: { [weak self] in
                guard let self, self.state.isRecording else { return }
                self.gesture.reset()
                self.stop()
            },
            openKeyboardSettings: { SystemSettings.open(.keyboard) },
            openSettings: { [weak self] pane in self?.showSettings(pane) },
            setLaunchAtLogin: { on in
                do {
                    if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                    return nil
                } catch {
                    Log.write("onboarding: launch at login \(on) failed: \(error)")
                    return "Couldn't change Launch at login: \(error.localizedDescription)"
                }
            },
            doneShown: { [weak self] in self?.applyLaunchAtLoginDefault() },
            finish: { [weak self] in self?.onboarding?.close() })
        let controller = OnboardingWindowController(model: onboardingModel, state: state, store: store)
        controller.onClose = { [weak self] byUser in
            guard let self else { return }
            self.micTest(false, for: .onboarding)
            if self.toOnboarding, self.state.isRecording { self.cancel(reason: "Welcome window closed") }
            guard byUser, !Prefs.onboardingDone else { return }
            self.applyLaunchAtLoginDefault()  // closed before the last page
            Prefs.onboardingDone = true
            // Closed before the microphone page: ask now, as a launch without the Welcome window would.
            if AudioCapture.permission == .notDetermined {
                Task { _ = await AudioCapture.requestPermission(); self.state.microphone = AudioCapture.permission }
            }
            Log.write("onboarding: done at step \(self.onboardingModel.step)")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.showLicenceWindowIfDue() }
        }
        return controller
    }

    /// Launch at login is on by default: turned on once, during the first run. People who already finished the
    /// Welcome window keep what they have, and so does anyone who turned it off here or in System Settings.
    private func applyLaunchAtLoginDefault() {
        guard !Prefs.onboardingDone, !Prefs.launchAtLoginDefaulted else { return }
        Prefs.launchAtLoginDefaulted = true
        let service = SMAppService.mainApp
        if service.status != .enabled, service.status != .requiresApproval {
            do { try service.register() } catch { Log.write("onboarding: launch at login by default failed: \(error)") }
        }
        onboardingModel.launchAtLogin = service.status == .enabled
    }

    /// Accessibility was just given: the Welcome window's page moves on by itself (canvas › Onboarding).
    private func accessibilityGranted() {
        guard let onboarding, onboarding.isVisible, onboardingModel.step == .access else { return }
        onboarding.bringForward()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            guard let self, self.onboardingModel.step == .access else { return }
            self.onboardingModel.next()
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

        if !licence.canDictate {
            menu.addItem(action("Buy a Licence…") { NSWorkspace.shared.open(LicenceManager.buyURL(source: .menu)) })
            menu.addItem(action("Enter Licence Key…") { [weak self] in self?.showLicence(source: .menu) })
            menu.addItem(.separator())
        }
        let verb = Prefs.keyMode == .hold ? "hold" : "press"
        let start = action(state.isRecording ? "Stop Dictation" : "Start Dictation",
                           enabled: state.phase != .writing && (licence.canDictate || state.isRecording)) { [weak self] in self?.toggleByClick() }
        start.attributedTitle = Self.titleWithHint(state.isRecording ? "Stop Dictation" : "Start Dictation",
                                                   hint: "\(verb) \(state.shortcut.display)")
        menu.addItem(start)
        let paste = action("Paste Last Dictation", key: "v", enabled: state.lastText != nil) { [weak self] in self?.pasteLast() }
        paste.keyEquivalentModifierMask = [.control, .option]
        menu.addItem(paste)

        let recentItem = NSMenuItem(title: "Recent Dictations", action: nil, keyEquivalent: "")
        let recentMenu = NSMenu()
        for r in state.recent {
            let title = r.text.count > 60 ? String(r.text.prefix(57)) + "…" : r.text
            recentMenu.addItem(action(title) { Inserter.copy(r.text) })
        }
        if Prefs.historyKeep.saves {
            if !state.recent.isEmpty { recentMenu.addItem(.separator()) }
            recentMenu.addItem(action("Show History…") { [weak self] in self?.showSettings(.history) })
        }
        recentItem.submenu = recentMenu
        recentItem.isEnabled = recentMenu.numberOfItems > 0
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
        menu.addItem(action("Welcome Guide…") { [weak self] in self?.showOnboarding() })
        menu.addItem(action("What's New…") { [weak self] in self?.showWhatsNewFromMenu() })
        if updates.isEnabled {
            menu.addItem(action(updates.available.map(UpdateText.available) ?? UpdateText.checkNow) { [weak self] in self?.showUpdate() })
        }
        menu.addItem(action("Show Models Folder") {
            try? FileManager.default.createDirectory(at: ModelStore.root, withIntermediateDirectories: true)
            NSWorkspace.shared.open(ModelStore.root)
        })
        if Log.isOn {
            menu.addItem(action("Show Log") { NSWorkspace.shared.activateFileViewerSelecting([Log.url]) })
        }
        #if DEBUG
        menu.addItem(licenceDebugMenu(action))
        #endif
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Meboki Voice", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    // MARK: Licence

    private func startLicence() {
        licence.transitions.receive(on: DispatchQueue.main)
            .sink { [weak self] t in
                guard let self else { return }
                self.updateStatus()
                // Activated while locked: say so where the user is.
                if !t.from.canDictate, t.to.canDictate {
                    self.licenceWindow?.close()
                    if case .licensed = t.to {
                        self.island.showMessage(IslandMessage(kind: .success, symbol: "checkmark.seal.fill",
                                                              title: String(localized: "Meboki Voice is licensed"),
                                                              detail: String(localized: "Thanks! Dictation is back on.")),
                                                duration: 4, target: NSWorkspace.shared.frontmostApplication)
                    }
                }
                if !t.to.canDictate { DispatchQueue.main.async { self.showLicenceWindowIfDue() } }
            }
            .store(in: &subs)
        licence.objectWillChange.receive(on: DispatchQueue.main)
            .sink { [weak self] in DispatchQueue.main.async { self?.updateStatus() } }
            .store(in: &subs)
        licence.start()
        // After What's new had its moment at launch.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in self?.showLicenceWindowIfDue() }
    }

    /// The key went down while dictation is locked: the window once, then a short island message.
    private func dictationLocked() {
        if showLicenceWindowIfDue() { return }
        if let at = lockedMessageAt, Date().timeIntervalSince(at) < 3 { return }
        lockedMessageAt = Date()
        let revoked: Bool
        if case .locked(let r) = licence.entitlement { revoked = r != .trialEnded } else { revoked = false }
        let message = revoked
            ? IslandMessage(kind: .warning, symbol: "exclamationmark.triangle.fill",
                            title: String(localized: "Licence no longer valid"),
                            detail: String(localized: "Dictation is paused. Questions: \(LicenceManager.supportEmail)"),
                            actionTitle: String(localized: "Licence"))
            : IslandMessage(kind: .warning, symbol: "lock.fill", title: String(localized: "Trial ended"),
                            detail: String(localized: "Dictation needs a licence. History and Paste last still work."),
                            actionTitle: String(localized: "Unlock"))
        island.showMessage(message, action: { [weak self] in self?.showLicence(source: .lockedKey) },
                           duration: 5, target: NSWorkspace.shared.frontmostApplication)
        Log.write("licence: dictation refused (\(LicenceManager.describe(licence.entitlement)))")
    }

    /// Shows the one-time window when it is due (trial over, or the key revoked or expired). Returns true when shown.
    @discardableResult
    private func showLicenceWindowIfDue() -> Bool {
        guard launchFinished, licenceWindow?.isVisible != true else { return licenceWindow?.isVisible == true }
        let busy = !Prefs.onboardingDone || onboarding?.isVisible == true
        guard let notice = LicenceNotices.windowNotice(entitlement: licence.entitlement, kid: licence.storedKid,
                                                       flags: Prefs.licenceFlags, onboardingBusy: busy) else { return false }
        Prefs.licenceFlags = Prefs.licenceFlags.marking(notice)
        let variant: LicenceNoticeVariant
        switch notice {
        case .trialEnded: variant = .trialEnded
        case .revoked: variant = .revoked
        case .expired: variant = .expired
        }
        let w = TrialEndedWindowController(variant: variant, shortcut: Prefs.shortcut.display, actions: LicenceNoticeActions(
            buy: { NSWorkspace.shared.open(LicenceManager.buyURL(source: .trialEnded)) },
            enterKey: { [weak self] in self?.showLicence(source: .trialEnded) },
            notNow: {}))
        w.onClose = { [weak self] in DispatchQueue.main.async { self?.licenceWindow = nil } }
        licenceWindow = w
        island.hide(animated: false)
        w.show()
        Log.write("licence: \(variant) window shown")
        return true
    }

    /// The 2-days-left or last-day message, once each, after the "Inserted" state has faded.
    private func showTrialMessageIfDue() {
        let busy = !Prefs.onboardingDone || onboarding?.isVisible == true
        guard let message = LicenceNotices.trialMessageDue(entitlement: licence.entitlement, daysLeft: licence.trialDaysLeft,
                                                           todayCounted: licence.trialTodayCounted,
                                                           flags: Prefs.licenceFlags, onboardingBusy: busy) else { return }
        Prefs.licenceFlags = Prefs.licenceFlags.marking(message)
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.2) { [weak self] in
            guard let self, self.state.phase == .idle else { return }
            let m: IslandMessage
            // From 5 minutes saved, the title is the time saved and the trial news moves to the detail (as Meboki's fix count).
            let saved = Prefs.timeSaved
            switch message {
            case .twoDaysLeft where saved.shows:
                m = IslandMessage(kind: .info, symbol: "clock", title: String(localized: "\(saved.formatted) saved so far"),
                                  detail: String(localized: "2 days of the trial left. Only days you dictate count."),
                                  actionTitle: String(localized: "Details"))
            case .twoDaysLeft:
                m = IslandMessage(kind: .info, symbol: "clock", title: String(localized: "2 days of the trial left"),
                                  detail: String(localized: "Only days you dictate count. After that, dictation needs a licence."),
                                  actionTitle: String(localized: "Details"))
            case .lastDay where saved.shows:
                m = IslandMessage(kind: .info, symbol: "clock", title: String(localized: "\(saved.formatted) saved so far"),
                                  detail: String(localized: "Last day of the trial. From tomorrow, dictation needs a licence."),
                                  actionTitle: String(localized: "Details"))
            case .lastDay:
                m = IslandMessage(kind: .info, symbol: "clock", title: String(localized: "Last day of the trial"),
                                  detail: String(localized: "From tomorrow, dictation needs a licence."),
                                  actionTitle: String(localized: "Details"))
            }
            self.island.showMessage(m, action: { [weak self] in self?.showLicence(source: message.buySource) }, duration: 8)
            Log.write("licence: \(message) message shown")
        }
    }

    /// Opens Settings on the Licence pane; `source` goes on its Buy link until it is opened another way.
    private func showLicence(source: BuySource? = nil) {
        settingsModel.buySource = source
        showSettings(.licence)
    }

    private static let maxActivationKeyLength = 2_000

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where url.scheme?.lowercased() == "meboki-voice" {
            if launchFinished { handleActivationURL(url) } else { pendingURLs.append(url) }
        }
    }

    /// `meboki-voice://activate?key=…`, from the purchase page. The URL is untrusted input: only the `activate`
    /// host with one `key` parameter of a sane length is read. The result shows in Settings › Licence. A different
    /// working licence is never replaced by a link: the key goes into the field and the user presses Activate.
    private func handleActivationURL(_ url: URL) {
        guard url.host?.lowercased() == "activate",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              let key = items.first(where: { $0.name == "key" })?.value, !key.isEmpty,
              key.count <= Self.maxActivationKeyLength else {
            Log.write("licence: ignored a meboki-voice:// URL that isn't a valid activation link")
            return
        }
        let model = settingsModel
        if let current = licence.licence, case .success(let new) = LicenceKey.verify(key), new.kid != current.kid,
           !new.isExpired(now: Date()) {
            Log.write("licence: activation link for another key; asked first")
            model.licenceKeyDraft = key
            model.licenceError = nil
            model.licenceNote = LicenceText.replaceNote
            showLicence()
            return
        }
        let quiet = !Prefs.onboardingDone || onboarding?.isVisible == true
        model.licenceNote = nil
        switch licence.activate(key) {
        case .success(let info):
            model.licenceKeyDraft = ""
            model.licenceError = nil
            if quiet { Log.write("licence: activated by link during onboarding"); return }
            showLicence()
            model.showToast(.success, String(localized: "Licensed to \(info.email)"))
        case .failure(let error):
            Log.write("licence: activation by URL failed (\(error))")
            model.licenceKeyDraft = key
            model.licenceError = error.message
            if !quiet { showLicence() }
        }
    }

    #if DEBUG
    /// Right-click › Licence (debug): move the trial without waiting days.
    private func licenceDebugMenu(_ action: (String, String, Bool, Bool, @escaping () -> Void) -> NSMenuItem) -> NSMenuItem {
        let item = NSMenuItem(title: "Licence (debug)", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        sub.addItem(action("Trial +1 Day (\(licence.trialDaysUsed)/7 used)", "", false, true) { [weak self] in self?.licence.debugAddTrialDay() })
        sub.addItem(action("Trial at 2 Days Left (today counted)", "", false, true) { [weak self] in
            self?.licence.debugSetTrial(pastDays: 5, today: true)
        })
        sub.addItem(action("Trial on Last Day (today counted)", "", false, true) { [weak self] in
            self?.licence.debugSetTrial(pastDays: 6, today: true)
        })
        sub.addItem(action("End Trial", "", false, true) { [weak self] in self?.licence.debugEndTrial() })
        sub.addItem(action("Reset Trial and Notice Flags", "", false, true) { [weak self] in self?.licence.debugResetTrial() })
        sub.addItem(action("Reset Notice Flags", "", false, true) { [weak self] in self?.licence.debugResetNotices() })
        item.submenu = sub
        return item
    }
    #endif

    // MARK: Updates (from Meboki's AppDelegate)

    /// Starts the updater of an official build. A version found by the daily check shows as a dot on the
    /// menu-bar icon and a row in the popover; nothing opens by itself while another app is in use.
    private func startUpdates() {
        guard updates.isEnabled else { return }
        updates.isBusy = { [weak self] in self?.inUse ?? true }
        updates.$needsAttention.receive(on: DispatchQueue.main)
            .sink { [weak self] on in self?.status.hasUpdate = on }
            .store(in: &subs)
        updates.$available.dropFirst().receive(on: DispatchQueue.main)
            .sink { [weak self] _ in DispatchQueue.main.async { self?.popover.refit() } }
            .store(in: &subs)
        updates.start()
    }

    /// Something of the app's is in use: no automatic install (it quits and reopens the app).
    private var inUse: Bool {
        state.phase != .idle || isWriting || popover.isVisible || island.isVisible
            || settings?.isVisible == true || onboarding?.isVisible == true || whatsNewWindow?.isVisible == true
            || !Prefs.onboardingDone
            || store.downloads.values.contains { d in
                switch d {
                case .downloading, .verifying: true
                case .paused, .failed: false
                }
            }
    }

    /// Sparkle's update window, in front.
    private func showUpdate() {
        popover.hide(animated: false)
        updates.showUpdate()
    }

    // MARK: What's new (voice design_code.md §10)

    private static let whatsNewSeenKey = "whatsNewLastVersion"

    /// Once per version, at launch: the window with what changed since the version this Mac ran before. A fresh
    /// install only records the version (the Welcome window explains the app). Decided by `WhatsNew.decide` (Core).
    private func showWhatsNewIfDue() {
        let current = WhatsNewContent.currentVersion
        let defaults = UserDefaults.standard
        let lastSeen = defaults.string(forKey: Self.whatsNewSeenKey)
        switch WhatsNew.decide(current: current, lastSeen: lastSeen, onboardingDone: Prefs.onboardingDone,
                               all: WhatsNewContent.load()) {
        case .none:
            return
        case .record:
            defaults.set(current, forKey: Self.whatsNewSeenKey)
        case .show(let from, let releases):
            defaults.set(current, forKey: Self.whatsNewSeenKey)
            Log.write("whats-new: shown for \(current) (from \(from ?? "an older build"), \(releases.count) entries)")
            showWhatsNew(from: from, releases: releases, activate: false)
        }
    }

    /// Right-click menu › What's New…: this version's entry, or the newest one with text.
    private func showWhatsNewFromMenu() {
        let all = WhatsNewContent.load()
        let releases = WhatsNew.releases(all, from: nil, to: WhatsNewContent.currentVersion)
        guard let shown = releases.isEmpty ? all.first(where: { !$0.isEmpty }).map({ [$0] }) : releases else { return }
        showWhatsNew(from: nil, releases: shown, activate: true)
    }

    private func showWhatsNew(from: String?, releases: [WhatsNewRelease], activate: Bool) {
        popover.hide(animated: false)
        if let w = whatsNewWindow, w.isVisible {
            if w.matches(releases: releases, changelog: false) { w.show(activate: activate); return }
            w.onClose = nil
            w.close()
        }
        let w = WhatsNewWindowController(from: from, releases: releases, folder: WhatsNewContent.folder)
        // Not inside `windowWillClose`: that would drop the last reference to the window while it closes.
        w.onClose = { [weak self] in DispatchQueue.main.async { self?.whatsNewWindow = nil } }
        whatsNewWindow = w
        w.show(activate: activate)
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
