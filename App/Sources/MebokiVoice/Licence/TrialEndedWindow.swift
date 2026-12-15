// Adapted from mebokihq/meboki (App/Sources/Meboki/Licence/TrialEndedWindow.swift): Meboki Voice has no free mode,
// so the window says dictation is paused and lists what still works; Not Now in place of Continue in Free Mode.
// The stat band shows time saved (TimeSaved) where Meboki shows its fix count.
import AppKit
import MebokiVoiceCore
import SwiftUI

/// The one-time licence window: "Your trial has ended", or, for a key that was refunded, cancelled or expired,
/// "This licence is no longer valid". Same window chrome as the Welcome window.
enum LicenceNoticeVariant: Equatable {
    case trialEnded
    case revoked
    case expired
}

struct LicenceNoticeActions {
    var buy: () -> Void = {}
    var enterKey: () -> Void = {}
    var notNow: () -> Void = {}
}

struct TrialEndedView: View {
    let variant: LicenceNoticeVariant
    let shortcut: String
    /// Time saved by dictating; the stat band shows from `TimeSaved.showFromSeconds`, trial-ended variant only.
    var saved = TimeSaved()
    let actions: LicenceNoticeActions

    private var isTrial: Bool { variant == .trialEnded }
    private var showsBand: Bool { Self.showsBand(variant, saved) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(symbol: isTrial ? "hourglass" : "exclamationmark.triangle.fill",
                       color: isTrial ? 0x8E8E93 : 0xFF5A5F,
                       title: isTrial ? String(localized: "Your trial has ended") : String(localized: "This licence is no longer valid"),
                       subtitle: subtitle)
            if showsBand { statBand.padding(.bottom, 12) }
            HStack(alignment: .top, spacing: 12) {
                column(String(localized: "Still works"), symbol: "checkmark", tint: DS.ok, items: [
                    String(localized: "History: play, copy, search"), String(localized: "Paste last dictation (⌃⌥V)"),
                    String(localized: "Settings and models")])
                column(String(localized: "Needs a licence"), symbol: "lock.fill", tint: DS.textSecondary, items: [
                    String(localized: "Dictation with \(shortcut)"), String(localized: "Start Dictation in the menu")])
            }
            .padding(.bottom, 14)
            HStack(spacing: 7) {
                Image(systemName: "lock").font(.system(size: 12))
                Text("Meboki Voice no longer opens the microphone until you add a licence.")
            }
            .font(.system(size: 12))
            .foregroundStyle(DS.textSecondary)
            .padding(.leading, 2)
            if !isTrial {
                HStack(spacing: 6) {
                    Text("Questions:")
                    Button(LicenceManager.supportEmail) { Self.openMail() }.buttonStyle(.dsLink).padding(.leading, -6)
                }
                .font(.system(size: 12.5))
                .foregroundStyle(DS.textSecondary)
                .padding(.top, 10)
                .padding(.leading, 2)
            }
            Spacer(minLength: 22)
            HStack(spacing: 10) {
                Button("Not Now") { actions.notNow() }.buttonStyle(.dsGhost)
                Spacer(minLength: 0)
                Button("Enter Licence Key") { actions.enterKey() }.buttonStyle(.dsSecondary)
                Button("Buy a Licence") { actions.buy() }
                    .buttonStyle(.dsPrimary)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(EdgeInsets(top: 48, leading: 36, bottom: 24, trailing: 36))
        .frame(width: TrialEndedWindowController.width, height: Self.height(variant, saved), alignment: .topLeading)
        .background(DS.window)
        .ignoresSafeArea()
    }

    static func height(_ variant: LicenceNoticeVariant, _ saved: TimeSaved = TimeSaved()) -> CGFloat {
        let base: CGFloat = variant == .trialEnded ? 356 : 390
        return showsBand(variant, saved) ? base + bandHeight + 12 : base
    }

    private static let bandHeight: CGFloat = 62

    private static func showsBand(_ variant: LicenceNoticeVariant, _ saved: TimeSaved) -> Bool {
        variant == .trialEnded && saved.shows
    }

    private var statBand: some View {
        HStack(spacing: 14) {
            Text(saved.formatted)
                .font(.system(size: 30, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(LinearGradient(colors: [DS.brand2, DS.brand], startPoint: .leading, endPoint: .trailing))
            VStack(alignment: .leading, spacing: 2) {
                Text("saved by speaking instead of typing").font(DS.Font.bodySemibold).foregroundStyle(DS.text)
                Text(TimeSavedText.detail(saved)).font(DS.Font.link).foregroundStyle(DS.textSecondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .frame(height: Self.bandHeight)
        .background(RoundedRectangle(cornerRadius: DS.Radius.group, style: .continuous)
            .fill(LinearGradient(colors: [DS.brand.opacity(0.12), DS.brand.opacity(0.05)],
                                 startPoint: .topLeading, endPoint: .bottomTrailing)))
        .accessibilityElement(children: .combine)
    }

    private var subtitle: String {
        switch variant {
        case .trialEnded: LicenceText.trialEnded
        case .revoked: String(localized: "It was refunded or cancelled, so dictation is paused.")
        case .expired: String(localized: "It has expired, so dictation is paused.")
        }
    }

    private func column(_ title: String, symbol: String, tint: Color, items: [String]) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title).font(DS.Font.bodySemibold).foregroundStyle(DS.text)
            ForEach(items, id: \.self) { item in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: symbol).font(.system(size: 9.5, weight: .bold)).foregroundStyle(tint)
                        .frame(width: 12)
                    Text(item).font(DS.Font.link).foregroundStyle(DS.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: DS.Radius.group, style: .continuous).fill(DS.group))
        .overlay(RoundedRectangle(cornerRadius: DS.Radius.group, style: .continuous).strokeBorder(DS.separator, lineWidth: 0.5))
        .accessibilityElement(children: .combine)
    }

    static func openMail() {
        if let url = URL(string: "mailto:\(LicenceManager.supportEmail)") { NSWorkspace.shared.open(url) }
    }
}

/// The notice window. It comes to the front without activating Meboki Voice, so the keyboard stays in the app the
/// user is typing in. The app becomes a regular app while it is open (Dock icon, like Settings), which doesn't
/// activate it either.
@MainActor
final class TrialEndedWindowController: NSObject, NSWindowDelegate {
    static let width: CGFloat = 540

    private var window: NSWindow?
    private var actions: LicenceNoticeActions
    private let variant: LicenceNoticeVariant
    private let shortcut: String
    /// The window closed, however it closed.
    var onClose: (() -> Void)?
    private lazy var mainMenu = AppMenus.windowMenu()

    init(variant: LicenceNoticeVariant, shortcut: String, actions: LicenceNoticeActions) {
        self.variant = variant
        self.shortcut = shortcut
        self.actions = actions
        super.init()
        self.actions = LicenceNoticeActions(
            buy: { [weak self] in actions.buy(); self?.close() },
            enterKey: { [weak self] in self?.close(); actions.enterKey() },
            notNow: { [weak self] in actions.notNow(); self?.close() })
    }

    var isVisible: Bool { window?.isVisible == true }
    #if DEBUG
    var debugWindow: NSWindow? { window }
    #endif

    func show() {
        let w = window ?? makeWindow()
        window = w
        if !w.isVisible { w.center() }
        // Reachable like Settings (Dock icon, ⌘-Tab) but never activated: no NSApp.activate, no makeKey.
        if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
        w.orderFrontRegardless()
    }

    func close() { window?.close() }

    private func makeWindow() -> NSWindow {
        let saved = Prefs.timeSaved
        let view = TrialEndedView(variant: variant, shortcut: shortcut, saved: saved, actions: actions)
        let host = FirstClickHostingView(rootView: view)
        host.sizingOptions = []
        let size = NSSize(width: Self.width, height: TrialEndedView.height(variant, saved))
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                         styleMask: [.titled, .closable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.title = variant == .trialEnded ? String(localized: "Your trial has ended") : String(localized: "Licence")
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        w.isReleasedWhenClosed = false
        w.isMovableByWindowBackground = true
        w.collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
        w.backgroundColor = NSColor(DS.window)
        w.standardWindowButton(.miniaturizeButton)?.isHidden = true
        w.standardWindowButton(.zoomButton)?.isHidden = true
        w.delegate = self
        w.contentView = host
        w.setContentSize(size)
        return w
    }

    func windowDidBecomeKey(_ notification: Notification) { NSApp.mainMenu = mainMenu }

    func windowDidResignKey(_ notification: Notification) {
        if NSApp.mainMenu === mainMenu { NSApp.mainMenu = nil }
    }

    func windowWillClose(_ notification: Notification) {
        if NSApp.mainMenu === mainMenu { NSApp.mainMenu = nil }
        AppMenus.windowClosed(window)
        onClose?()
    }
}

/// The small line under a time-saved figure: "4,320 words vs typing at 40 wpm".
enum TimeSavedText {
    static func detail(_ saved: TimeSaved) -> String {
        let wpm = Int(TimeSaved.typingWordsPerMinute)
        return String(localized: "\(saved.words.formatted()) words vs typing at \(wpm) wpm")
    }
}
