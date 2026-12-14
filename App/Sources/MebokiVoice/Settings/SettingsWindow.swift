// Adapted from mebokihq/meboki (App/Sources/Meboki/Settings/SettingsWindow.swift): window, floating glass
// sidebar with search, toast, main menu while key, shortcut recorder. Panes and actions are Meboki Voice's.
import AppKit
import Carbon
import Combine
import MebokiVoiceCore
import SwiftUI

/// Settings panes (design_code.md §5), in sidebar order.
enum SettingsPane: String, CaseIterable, Identifiable {
    case general, history, models, microphone, text, privacy, licence, about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: "General"
        case .history: "History"
        case .models: "Models"
        case .microphone: "Microphone"
        case .text: "Text"
        case .privacy: "Privacy"
        case .licence: "Licence"
        case .about: "About"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .history: "clock"
        case .models: "cpu"
        case .microphone: "mic"
        case .text: "textformat"
        case .privacy: "lock.shield"
        case .licence: "key.fill"
        case .about: "info.circle"
        }
    }

    var color: Color {
        let rgb: UInt32
        switch self {
        case .general: rgb = 0x8E8E93
        case .history: rgb = 0xFF9F0A
        case .models: rgb = 0xAF52DE
        case .microphone: rgb = 0xFF375F
        case .text: rgb = 0x0A84FF
        case .privacy: rgb = 0x30B850
        case .licence: rgb = 0x30B0C7
        case .about: rgb = 0x636366
        }
        return Color(nsColor: .hex(rgb))
    }

    /// Row labels on the pane, for the sidebar search.
    var searchTerms: [String] {
        switch self {
        case .general: ["Dictation shortcut", "Shortcut", "Key", "fn", "Globe", "Hold to talk", "Toggle",
                        "Spoken language", "Language", "Cancel", "Esc", "Insert by", "Paste", "Type",
                        "Restore clipboard", "Clipboard", "Add a space after", "Launch at login", "Show in menu bar",
                        "Sounds", "Island"]
        case .history: ["History", "Recordings", "Keep dictations", "Recent", "Clear all", "Paste last", "Play"]
        case .models: ["Model", "Parakeet", "Whisper", "Download", "Delete", "Unload when idle", "Memory",
                       "Hugging Face", "Models folder"]
        case .microphone: ["Microphone", "Input", "Device", "AirPods", "Input level", "Test", "Lower other audio",
                           "Stop after silence", "Silence", "Longest dictation"]
        case .text: ["Filler words", "Spoken punctuation", "Proofread", "Your words"]
        case .privacy: ["Privacy", "Internet", "Recordings and text", "Model downloads", "Logs"]
        case .licence: ["Licence", "License", "Licence key", "Buy", "Activate", "Trial", "Lost your key"]
        case .about: ["Version", "Source code", "Report an issue", "Acknowledgements"]
        }
    }

    func matches(_ query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return true }
        return ([title] + searchTerms).contains { $0.localizedCaseInsensitiveContains(q) }
    }
}

/// What the panes call back into (`AppDelegate`).
struct SettingsActions {
    var useModel: (SpeechModel) -> Void = { _ in }
    var download: (SpeechModel) -> Void = { _ in }
    var pause: (SpeechModel) -> Void = { _ in }
    /// Asks, then deletes a downloaded model, or discards a paused or failed download.
    var delete: (SpeechModel) -> Void = { _ in }
    var showModelsFolder: () -> Void = {}
    var showLogs: () -> Void = {}
    /// Returns an error message when the system refused.
    var setLaunchAtLogin: (Bool) -> String? = { _ in nil }
    /// Recording a shortcut started (true) or ended (false): the dictation key is off while recording.
    var recordingChanged: (Bool) -> Void = { _ in }
    /// The new shortcut was recorded and saved.
    var shortcutChanged: (DictationShortcut) -> Void = { _ in }
    /// Settings › Microphone › Test: start (true) or stop (false) the level test.
    var micTest: (Bool) -> Void = { _ in }
    /// Settings › About › Welcome Guide.
    var showWelcome: () -> Void = {}
    /// Settings › History › Keep dictations (asks first when saved dictations would be deleted).
    var setHistoryKeep: (HistoryKeep) -> Void = { _ in }
    var copy: (String) -> Void = { _ in }
    var deleteEntry: (UUID) -> Void = { _ in }
    /// Asks, then deletes every saved dictation.
    var clearHistory: () -> Void = {}
    /// Settings › General › Check Now / Install…: Sparkle's window.
    var showUpdate: () -> Void = {}
}

struct SettingsToast: Equatable {
    var kind: MessageKind
    var title: String
    var id = UUID()
}

/// Window state shared by the panes; the settings themselves are UserDefaults (`Prefs`, `@AppStorage`).
@MainActor
final class SettingsModel: ObservableObject {
    @Published var pane: SettingsPane
    @Published var search = ""
    /// Settings › History's search field.
    @Published var historyQuery = ""
    @Published var recording = false
    @Published var toast: SettingsToast?
    /// The model whose details show (Settings › Models).
    @Published var inspectedModelID: String
    @Published var launchAtLogin = false
    /// The microphone test runs (Settings › Microphone).
    @Published var micTesting = false
    @Published var micLevel: Double = 0
    /// Settings › Licence: the key being typed or pasted, and the line under it.
    @Published var licenceKeyDraft = ""
    @Published var licenceError: String?
    @Published var licenceNote: String?
    /// Where the Licence pane was opened from (a trial message, the popover): its Buy button sends this.
    @Published var buySource: BuySource?
    var actions = SettingsActions()

    private var toastHide: DispatchWorkItem?

    init(pane: SettingsPane, inspectedModelID: String) {
        self.pane = pane
        self.inspectedModelID = inspectedModelID
    }

    func showToast(_ kind: MessageKind, _ title: String) {
        withAnimation(DS.Motion.popIn) { toast = SettingsToast(kind: kind, title: title) }
        toastHide?.cancel()
        let work = DispatchWorkItem { [weak self] in
            withAnimation(DS.Motion.fade) { self?.toast = nil }
        }
        toastHide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.4, execute: work)
    }
}

// MARK: - Views

struct SettingsRootView: View {
    @ObservedObject var model: SettingsModel
    @ObservedObject var state: AppState
    @ObservedObject var store: ModelStore
    @ObservedObject var history: HistoryStore

    static let maxPaneWidth: CGFloat = 708

    var body: some View {
        HStack(spacing: 0) {
            SettingsSidebar(model: model)
                .frame(width: 224)
            content
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
                .clipped()
        }
        .padding(8)
        .frame(minWidth: SettingsWindowController.minSize.width, maxWidth: .infinity,
               minHeight: SettingsWindowController.minSize.height, maxHeight: .infinity)
        .background(DS.window)
        .overlay(alignment: .bottom) {
            if let t = model.toast {
                ToastView(kind: t.kind, title: t.title)
                    .environment(\.dsGlassBlending, .withinWindow)
                    .padding(.bottom, 24)
                    .transition(.dsPopIn)
                    .id(t.id)
            }
        }
        .ignoresSafeArea()
        .onChange(of: model.pane) { _, p in
            UserDefaults.standard.set(p.rawValue, forKey: Prefs.Key.lastSettingsPane)
            model.recording = false
            if p != .microphone, model.micTesting { model.actions.micTest(false) }
        }
    }

    @ViewBuilder private var content: some View {
        if model.pane == .about {
            ScrollView { AboutPane(model: model) }
        } else {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .center) {
                    Text(model.pane.title)
                        .font(DS.Font.paneTitle)
                        .foregroundStyle(DS.text)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 12)
                    if model.pane == .history, !history.entries.isEmpty {
                        HistorySearchField(text: $model.historyQuery)
                    }
                }
                .frame(maxWidth: Self.maxPaneWidth, alignment: .leading)
                .frame(minHeight: 28)
                .padding(EdgeInsets(top: 20, leading: 26, bottom: 16, trailing: 26))
                ScrollView {
                    pane
                        .frame(maxWidth: Self.maxPaneWidth, alignment: .leading)
                        .padding(EdgeInsets(top: 0, leading: 26, bottom: 24, trailing: 26))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    @ViewBuilder private var pane: some View {
        switch model.pane {
        case .general: GeneralPane(model: model, state: state)
        case .history: HistoryPane(model: model, history: history)
        case .models: ModelsPane(model: model, state: state, store: store)
        case .microphone: MicrophonePane(model: model)
        case .text: TextPane()
        case .privacy: PrivacyPane(model: model)
        case .licence: LicencePane(model: model, licence: LicenceManager.shared)
        case .about: AboutPane(model: model)
        }
    }
}

private struct SettingsSidebar: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            // The window's traffic lights sit here (moved by `SettingsWindowController`).
            Color.clear.frame(height: 12).padding(EdgeInsets(top: 4, leading: 6, bottom: 14, trailing: 6))
            searchField.padding(.bottom, 8)
            ForEach(SettingsPane.allCases.filter { $0.matches(model.search) }) { p in
                SidebarItem(pane: p, selected: p == model.pane) { model.pane = p }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 10)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(GlassBackground(shape: RoundedRectangle(cornerRadius: DS.Radius.group, style: .continuous),
                                    tint: DS.sidebar))
        .onChange(of: model.search) { _, q in
            if !model.pane.matches(q), let first = SettingsPane.allCases.first(where: { $0.matches(q) }) {
                model.pane = first
            }
        }
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 13)).foregroundStyle(DS.textSecondary)
            TextField("Search", text: $model.search)
                .textFieldStyle(.plain)
                .font(DS.Font.body)
                .foregroundStyle(DS.text)
            if !model.search.isEmpty {
                Button { model.search = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(DS.textTertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
        .background(RoundedRectangle(cornerRadius: DS.Radius.field, style: .continuous).fill(DS.control))
    }
}

private struct SidebarItem: View {
    let pane: SettingsPane
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                let square = RoundedRectangle(cornerRadius: DS.Radius.iconSquare, style: .continuous)
                square.fill(pane.color)
                    .overlay(InnerTopHighlight(shape: square, color: .white.opacity(0.3)))
                    .overlay(Image(systemName: pane.symbol)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(DS.onAccent))
                    .frame(width: 22, height: 22)
                Text(pane.title)
                    .font(selected ? DS.Font.bodySemibold : DS.Font.body)
                    .foregroundStyle(DS.text)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 5)
            .padding(.horizontal, 8)
            .background(RoundedRectangle(cornerRadius: DS.Radius.row, style: .continuous)
                .fill(selected ? DS.brandSoft : hovering ? DS.hover : Color.clear))
            .contentShape(RoundedRectangle(cornerRadius: DS.Radius.row, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(pane.title)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

// MARK: - Window

/// The Settings window (design_code.md §5): 800 × 580 by default, min 800 × 500, size remembered, opens centered;
/// full-size content, transparent title bar, traffic lights inside the sidebar. Opening makes the app regular and
/// active; closing makes it an accessory again. A small main menu (⌘, ⌘W ⌘Q, Edit) is there only while it's key.
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    let model: SettingsModel
    var onClose: (() -> Void)?

    private let state: AppState
    private let store: ModelStore
    private let history: HistoryStore
    private var window: NSWindow?
    private var keyMonitor: Any?
    /// A modifier pressed alone while recording; it becomes the shortcut when released with nothing else.
    private var pendingModifier: ModifierKey?
    private var observers: Set<AnyCancellable> = []
    private lazy var mainMenu = Self.makeMainMenu(target: self)

    init(model: SettingsModel, state: AppState, store: ModelStore, history: HistoryStore) {
        self.model = model
        self.state = state
        self.store = store
        self.history = history
        super.init()
        model.$recording.dropFirst().removeDuplicates().receive(on: DispatchQueue.main)
            .sink { [weak self] on in self?.recordingChanged(on) }
            .store(in: &observers)
    }

    var isVisible: Bool { window?.isVisible == true }

    func show(pane: SettingsPane? = nil) {
        if let pane { model.pane = pane }
        let w = window ?? makeWindow()
        window = w
        if !w.isVisible { w.center() }
        if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
        layoutTrafficLights()
    }

    func close() { window?.performClose(nil) }

    static let defaultSize = NSSize(width: 800, height: 580)
    static let minSize = NSSize(width: 800, height: 500)

    private func openingSize(on screen: NSScreen?) -> NSSize {
        var s = UserDefaults.standard.string(forKey: Prefs.Key.settingsWindowSize).map(NSSizeFromString) ?? Self.defaultSize
        s.width = max(s.width, Self.minSize.width)
        s.height = max(s.height, Self.minSize.height)
        if let visible = (screen ?? NSScreen.main)?.visibleFrame.size {
            s.width = min(s.width, max(visible.width, Self.minSize.width))
            s.height = min(s.height, max(visible.height, Self.minSize.height))
        }
        return s
    }

    private func saveSize() {
        guard let w = window else { return }
        UserDefaults.standard.set(NSStringFromSize(w.frame.size), forKey: Prefs.Key.settingsWindowSize)
    }

    private func makeWindow() -> NSWindow {
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: Self.defaultSize),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.title = "Meboki Voice Settings"
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        w.isReleasedWhenClosed = false
        w.collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
        w.backgroundColor = NSColor(DS.window)
        w.delegate = self
        let host = NSHostingView(rootView: SettingsRootView(model: model, state: state, store: store, history: history))
        host.sizingOptions = []
        w.contentView = host
        w.contentMinSize = Self.minSize
        w.minSize = Self.minSize
        w.setFrame(NSRect(origin: w.frame.origin, size: openingSize(on: w.screen)), display: false)
        return w
    }

    /// Puts the traffic lights inside the sidebar: centers at (30, 30) from the top-left, 20 pt apart.
    private func layoutTrafficLights() {
        guard let w = window, let close = w.standardWindowButton(.closeButton),
              let container = close.superview?.superview else { return }
        let height: CGFloat = 60
        var f = container.frame
        f.size.height = height
        f.origin.y = w.frame.height - height
        container.frame = f
        for (i, type) in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].enumerated() {
            guard let b = w.standardWindowButton(type) else { continue }
            var r = b.frame
            r.origin.x = 30 - r.width / 2 + CGFloat(i) * 20
            r.origin.y = (height - r.height) / 2
            b.setFrameOrigin(r.origin)
        }
    }

    // MARK: NSWindowDelegate

    func windowDidBecomeKey(_ notification: Notification) {
        layoutTrafficLights()
        NSApp.mainMenu = mainMenu
    }

    func windowDidResignKey(_ notification: Notification) {
        layoutTrafficLights()
        model.recording = false
        if NSApp.mainMenu === mainMenu { NSApp.mainMenu = nil }
    }

    func windowDidResize(_ notification: Notification) { layoutTrafficLights() }

    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        NSSize(width: max(frameSize.width, Self.minSize.width), height: max(frameSize.height, Self.minSize.height))
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        layoutTrafficLights()
        saveSize()
    }

    func windowDidChangeScreen(_ notification: Notification) { layoutTrafficLights() }

    func windowWillClose(_ notification: Notification) {
        saveSize()
        model.recording = false
        model.search = ""
        if model.micTesting { model.actions.micTest(false) }
        if NSApp.mainMenu === mainMenu { NSApp.mainMenu = nil }
        AppMenus.windowClosed(window)
        onClose?()
    }

    // MARK: Shortcut recording (design_code.md §5.1)

    private func recordingChanged(_ on: Bool) {
        model.actions.recordingChanged(on)
        if let m = keyMonitor { NSEvent.removeMonitor(m) }
        keyMonitor = nil
        pendingModifier = nil
        guard on else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
            let handled = MainActor.assumeIsolated { () -> Bool in
                guard let self, self.model.recording else { return false }
                if event.type == .flagsChanged {
                    self.recordModifier(event)
                } else {
                    self.recordKey(event)
                }
                return true
            }
            return handled ? nil : event
        }
    }

    /// A modifier alone: fn or a right-hand ⌘ ⌥ ⌃, pressed and released with nothing else.
    private func recordModifier(_ event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if let m = ModifierKey(keyCode: event.keyCode) {
            let down: Bool
            switch m {
            case .fn: down = flags.contains(.function)
            case .rightCommand: down = flags.contains(.command)
            case .rightOption: down = flags.contains(.option)
            case .rightControl: down = flags.contains(.control)
            }
            if down {
                // Another modifier already down: a combo is coming, not a modifier alone.
                let others = flags.intersection([.command, .option, .control, .shift]).subtracting(Self.flag(m))
                pendingModifier = others.isEmpty ? m : nil
            } else if pendingModifier == m {
                pendingModifier = nil
                finish(.modifier(m))
            }
        } else if !flags.intersection([.command, .option, .control, .shift]).isEmpty {
            pendingModifier = nil
        }
    }

    private static func flag(_ m: ModifierKey) -> NSEvent.ModifierFlags {
        switch m {
        case .fn: []
        case .rightCommand: .command
        case .rightOption: .option
        case .rightControl: .control
        }
    }

    private func recordKey(_ event: NSEvent) {
        pendingModifier = nil
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if event.keyCode == UInt16(kVK_Escape), flags.intersection([.command, .option, .control, .shift]).isEmpty {
            model.recording = false
            return
        }
        guard let key = Self.label(for: event) else { NSSound.beep(); return }
        var mods: ShortcutModifiers = []
        if flags.contains(.control) { mods.insert(.control) }
        if flags.contains(.option) { mods.insert(.option) }
        if flags.contains(.shift) { mods.insert(.shift) }
        if flags.contains(.command) { mods.insert(.command) }
        switch DictationShortcut.record(keyCode: event.keyCode, modifiers: mods, key: key) {
        case .failure:
            model.showToast(.info, "Use fn, a right-hand ⌘ ⌥ ⌃, a key with ⌃ ⌥ ⌘, or a function key")
        case .success(let s):
            if Self.isSystemShortcut(keyCode: event.keyCode, modifiers: mods) {
                model.recording = false
                model.showToast(.error, "\(s.display) is a macOS shortcut. Choose another one.")
                return
            }
            finish(s)
        }
    }

    private func finish(_ s: DictationShortcut) {
        model.recording = false
        Prefs.shortcut = s
        model.actions.shortcutChanged(s)
        model.showToast(.success, "Dictation key set to \(s.display)")
        Log.write("settings: dictation key \(s.display)")
    }

    /// The key's label: a name for special keys, else the character it types with no modifiers.
    private static func label(for event: NSEvent) -> String? {
        let named: [Int: String] = [
            kVK_Return: "⏎", kVK_Tab: "⇥", kVK_Space: "Space", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦",
            kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓", kVK_Home: "↖",
            kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟", kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4",
            kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11",
            kVK_F12: "F12", kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17",
            kVK_F18: "F18", kVK_F19: "F19", kVK_F20: "F20",
        ]
        if let n = named[Int(event.keyCode)] { return n }
        guard let chars = event.characters(byApplyingModifiers: []), let c = chars.unicodeScalars.first,
              !CharacterSet.controlCharacters.contains(c), c.value < 0xF700 else { return nil }
        return chars.uppercased()
    }

    /// An enabled macOS shortcut (System Settings › Keyboard › Keyboard Shortcuts) uses this key and modifiers.
    /// From mebokihq/meboki `Settings/Shortcut.swift`.
    private static func isSystemShortcut(keyCode: UInt16, modifiers: ShortcutModifiers) -> Bool {
        var carbon = 0
        if modifiers.contains(.control) { carbon |= controlKey }
        if modifiers.contains(.option) { carbon |= optionKey }
        if modifiers.contains(.shift) { carbon |= shiftKey }
        if modifiers.contains(.command) { carbon |= cmdKey }
        var unmanaged: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&unmanaged) == noErr, let list = unmanaged?.takeRetainedValue() as? [[String: Any]]
        else { return false }
        let relevant = UInt32(controlKey | optionKey | shiftKey | cmdKey)
        return list.contains { entry in
            guard (entry[kHISymbolicHotKeyEnabled as String] as? Bool) == true,
                  let code = (entry[kHISymbolicHotKeyCode as String] as? NSNumber)?.uint32Value,
                  let mods = (entry[kHISymbolicHotKeyModifiers as String] as? NSNumber)?.uint32Value
            else { return false }
            return code == UInt32(keyCode) && mods & relevant == UInt32(carbon) & relevant
        }
    }

    // MARK: Main menu (only while Settings is key)

    private static func makeMainMenu(target: SettingsWindowController) -> NSMenu {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let app = NSMenu(title: "Meboki Voice")
        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(showSettingsAction), keyEquivalent: ",")
        settingsItem.target = target
        app.addItem(settingsItem)
        app.addItem(.separator())
        app.addItem(NSMenuItem(title: "Quit Meboki Voice", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        appItem.submenu = app
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(NSMenuItem(title: "Undo", action: Selector(("undo:")), keyEquivalent: "z"))
        let redo = NSMenuItem(title: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(redo)
        edit.addItem(.separator())
        edit.addItem(NSMenuItem(title: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        edit.addItem(NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        edit.addItem(NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        edit.addItem(NSMenuItem(title: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        editItem.submenu = edit
        main.addItem(editItem)

        let windowItem = NSMenuItem()
        let window = NSMenu(title: "Window")
        window.addItem(NSMenuItem(title: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))
        window.addItem(NSMenuItem(title: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m"))
        windowItem.submenu = window
        main.addItem(windowItem)
        return main
    }

    @objc private func showSettingsAction() { show() }
}
