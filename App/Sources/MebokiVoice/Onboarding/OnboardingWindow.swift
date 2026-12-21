// Adapted from mebokihq/meboki (App/Sources/Meboki/Onboarding/OnboardingWindow.swift): the window (680 × 600, full-size
// content, close button only), the step model and `AppMenus`. Meboki Voice's steps are its own (design_code.md §7).
import AppKit
import Combine
import MebokiVoiceCore
import SwiftUI

/// Onboarding pages (design_code.md §7), in order. The model comes first so its download runs while the
/// permissions are given.
enum OnboardingStep: Int, CaseIterable {
    case welcome, model, microphone, access, tryIt, done
}

/// What the onboarding pages call back into (`AppDelegate`).
struct OnboardingActions {
    /// Makes `m` the model dictation uses, downloading it first when it isn't on disk.
    var useModel: (SpeechModel) -> Void = { _ in }
    var pause: (SpeechModel) -> Void = { _ in }
    /// Asks for the microphone (the system alert), or opens System Settings when it was refused.
    var allowMicrophone: () -> Void = {}
    /// The microphone page's meter: on while the page shows.
    var micTest: (Bool) -> Void = { _ in }
    /// Adds Meboki Voice to System Settings › Privacy & Security › Accessibility (the system prompt) and opens it.
    var openAccessibility: () -> Void = {}
    /// Shows Meboki Voice.app in Finder, for the "+" button of the Accessibility list.
    var revealApp: () -> Void = {}
    /// The Try it button went down / up.
    var tryStart: () -> Void = {}
    var tryStop: () -> Void = {}
    var openKeyboardSettings: () -> Void = {}
    var openSettings: (SettingsPane) -> Void = { _ in }
    /// Returns an error message when the system refused.
    var setLaunchAtLogin: (Bool) -> String? = { _ in nil }
    /// The last page came up: a first run turns Launch at login on here, next to its switch.
    var doneShown: () -> Void = {}
    /// The last page's Finish.
    var finish: () -> Void = {}
}

/// Window state; settings live in `Prefs`, models in `ModelStore`, permissions and the engine in `AppState`.
@MainActor
final class OnboardingModel: ObservableObject {
    /// What the Try it page shows under its box.
    struct TryResult: Equatable {
        let words: Int
        let seconds: Double
        let model: String
    }

    @Published var step: OnboardingStep = .welcome
    /// The model the model page has picked (`Catalog` ID).
    @Published var pickedModelID: String
    /// The user pressed Open System Settings at least once (the page then says what to do there).
    @Published var askedForAccess = false
    @Published var micTesting = false
    @Published var micLevel: Double = 0
    /// The microphone test ran out (it stops after a while, so an open window doesn't hold the mic).
    @Published var micTestEnded = false
    /// What was dictated on the Try it page.
    @Published var tryText = ""
    @Published var tryResult: TryResult?
    @Published var launchAtLogin = false
    @Published var message: SettingsToast?
    var actions = OnboardingActions()

    private var messageHide: DispatchWorkItem?

    init(pickedModelID: String) {
        self.pickedModelID = pickedModelID
    }

    func go(_ step: OnboardingStep) {
        withAnimation(DS.Motion.reduceMotion ? nil : .snappy(duration: 0.28)) { self.step = step }
    }

    func next() {
        if let n = OnboardingStep(rawValue: step.rawValue + 1) { go(n) } else { actions.finish() }
    }

    func back() {
        if let p = OnboardingStep(rawValue: step.rawValue - 1) { go(p) }
    }

    /// A dictation made on the Try it page lands in its box, not in another app.
    func addTry(_ text: String, seconds: Double, model: String) {
        let t = text.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return }
        tryText = tryText.isEmpty ? t : tryText + " " + t
        tryResult = TryResult(words: InsertText.wordCount(t), seconds: seconds, model: model)
    }

    func showMessage(_ kind: MessageKind, _ title: String) {
        withAnimation(DS.Motion.popIn) { message = SettingsToast(kind: kind, title: title) }
        messageHide?.cancel()
        let work = DispatchWorkItem { [weak self] in
            withAnimation(DS.Motion.fade) { self?.message = nil }
        }
        messageHide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: work)
    }
}

/// The onboarding window: 680 × 600, full-size content, transparent title bar, close button only. Like Settings,
/// the app is a regular app (Dock icon, can take focus) while it's open.
@MainActor
final class OnboardingWindowController: NSObject, NSWindowDelegate {
    static let size = NSSize(width: 680, height: 600)

    let model: OnboardingModel
    /// The window closed. True when the user closed it (Finish, the close button, ⌘W); false when the app quit
    /// with it open, which must not count as onboarding done.
    var onClose: ((_ byUser: Bool) -> Void)?
    private var closingByUser = false

    private let state: AppState
    private let store: ModelStore
    private var window: NSWindow?
    private lazy var mainMenu = AppMenus.windowMenu()

    init(model: OnboardingModel, state: AppState, store: ModelStore) {
        self.model = model
        self.state = state
        self.store = store
        super.init()
    }

    var isVisible: Bool { window?.isVisible == true }
    var isKey: Bool { window?.isKeyWindow == true }
    #if DEBUG
    var debugWindow: NSWindow? { window }
    #endif

    func show(activate: Bool = true) {
        let w = window ?? makeWindow()
        window = w
        if !w.isVisible { w.center() }
        if activate {
            if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
            NSApp.activate(ignoringOtherApps: true)
            w.makeKeyAndOrderFront(nil)
        } else {
            w.orderFrontRegardless()
        }
    }

    /// A permission was just given while the user is in System Settings: bring the window back, so the next step is
    /// right there. macOS may refuse to activate a background app; the window still comes to the front.
    func bringForward() {
        guard let w = window, w.isVisible else { return }
        NSApp.activate(ignoringOtherApps: true)
        w.orderFrontRegardless()
        w.makeKey()
    }

    func close() { window?.performClose(nil) }

    private func makeWindow() -> NSWindow {
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: Self.size),
                         styleMask: [.titled, .closable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.title = "Welcome to Meboki Voice"
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        w.isReleasedWhenClosed = false
        w.isMovableByWindowBackground = true
        w.collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
        w.backgroundColor = NSColor(DS.window)
        w.standardWindowButton(.miniaturizeButton)?.isHidden = true
        w.standardWindowButton(.zoomButton)?.isHidden = true
        w.delegate = self
        let host = NSHostingView(rootView: OnboardingRootView(model: model, state: state, store: store))
        host.sizingOptions = []
        w.contentView = host
        w.setFrame(NSRect(origin: w.frame.origin, size: Self.size), display: false)
        return w
    }

    func windowDidBecomeKey(_ notification: Notification) { NSApp.mainMenu = mainMenu }

    func windowDidResignKey(_ notification: Notification) {
        if NSApp.mainMenu === mainMenu { NSApp.mainMenu = nil }
    }

    /// Asked for the close button, ⌘W and `performClose` (Finish), not when the app quits.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        closingByUser = true
        return true
    }

    func windowWillClose(_ notification: Notification) {
        if NSApp.mainMenu === mainMenu { NSApp.mainMenu = nil }
        AppMenus.windowClosed(window)
        let byUser = closingByUser
        closingByUser = false
        onClose?(byUser)
    }
}

/// Shared bits of the app's own windows (Settings, onboarding).
@MainActor
enum AppMenus {
    /// A small main menu for a window of this accessory app: Quit, the Edit keys and ⌘W.
    static func windowMenu() -> NSMenu {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let app = NSMenu(title: "Meboki Voice")
        app.addItem(NSMenuItem(title: "Quit Meboki Voice", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        appItem.submenu = app
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        edit.addItem(NSMenuItem(title: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        editItem.submenu = edit
        main.addItem(editItem)

        let windowItem = NSMenuItem()
        let window = NSMenu(title: "Window")
        window.addItem(NSMenuItem(title: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))
        windowItem.submenu = window
        main.addItem(windowItem)
        return main
    }

    /// One of the app's titled windows is closing: the app goes back to a menu-bar-only accessory app (no Dock
    /// icon) unless another of its titled windows is still open.
    static func windowClosed(_ closing: NSWindow?) {
        let others = NSApp.windows.contains { w in
            w !== closing && w.isVisible && !(w is NSPanel) && w.styleMask.contains(.titled)
        }
        if !others, NSApp.activationPolicy() != .accessory { NSApp.setActivationPolicy(.accessory) }
    }
}
