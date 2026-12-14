// Panel behaviour adapted from mebokihq/meboki (App/Sources/Meboki/MenuBar/PopoverView.swift, `PopoverPanel`, and
// Flow/Panels.swift, `HostedPanel`): a non-activating key panel under the status item, pop-in, Esc and clicks
// outside close it. The content is Meboki Voice's (design_code.md §3).
import AppKit
import MebokiVoiceCore
import SwiftUI

struct PopoverActions {
    var toggleDictation: () -> Void = {}
    var openSettings: (SettingsPane?) -> Void = { _ in }
    var fixProblem: (AppState.Problem) -> Void = { _ in }
    var copy: (String) -> Void = { _ in }
    var pasteLast: () -> Void = {}
    var setLanguage: (String?) -> Void = { _ in }
    /// The "Update available" row: Sparkle's window.
    var showUpdate: () -> Void = {}
    /// Trial ended: Buy a Licence (checkout in the browser) and Settings › Licence.
    var buy: () -> Void = {}
    var openLicence: () -> Void = {}
    var quit: () -> Void = {}
}

final class PopoverAppear: ObservableObject {
    @Published var shown = false
}

/// The menu-bar popover: width 320, padding 10, gap 8, glass, radius 20.
struct PopoverView: View {
    @ObservedObject var state: AppState
    @ObservedObject var store: ModelStore
    @ObservedObject var appear: PopoverAppear
    var actions: PopoverActions
    @State private var copiedID: UUID?
    @AppStorage(Prefs.Key.keyMode) private var keyMode = KeyMode.hold.rawValue
    @ObservedObject private var updates = UpdateController.shared
    @ObservedObject private var licence = LicenceManager.shared

    /// Dictation is locked (trial over, or the key was revoked) and nothing is running.
    private var locked: Bool { !licence.canDictate && state.phase == .idle }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            if !locked, let p = problem, p != .noModel || store.state(state.model) == nil { problemRow(p) }
            if locked { buyButton } else { dictationButton }
            Group {
                tiles
                modelRow
            }
            .opacity(locked ? 0.5 : 1)
            recent
            updateRow
            VStack(spacing: 0) {
                DSSeparator().padding(.bottom, 4)
                MenuRow(title: "Settings…", shortcut: "⌘,") { actions.openSettings(nil) }
                MenuRow(title: "Quit Meboki Voice", shortcut: "⌘Q") { actions.quit() }
            }
            if let line = trialLine {
                Button(action: actions.openLicence) {
                    Text(line).font(DS.Font.caption).foregroundStyle(DS.textSecondary).frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens Settings › Licence")
            }
            PrivacyLine(text: "Your voice stays on this Mac").frame(maxWidth: .infinity).padding(.bottom, 2)
        }
        .padding(10)
        .frame(width: 320)
        .background(GlassBackground(shape: RoundedRectangle(cornerRadius: 20, style: .continuous)))
        .dsShadow(DS.windowShadow)
        .modifier(PopInModifier(active: !appear.shown))
    }

    private var installed: Bool { store.isInstalled(state.model) }

    // MARK: Licence

    /// "Trial · 4 days left", "Trial · last day", "Trial · 7 days"; nil when licensed or locked.
    private var trialLine: String? {
        guard case .trial = licence.entitlement else { return nil }
        if licence.isLastTrialDay { return String(localized: "Trial · last day") }
        if licence.trialDaysUsed == 0 { return String(localized: "Trial · 7 days") }
        let n = licence.trialDaysLeft
        return n == 1 ? String(localized: "Trial · 1 day left") : String(localized: "Trial · \(n) days left")
    }

    /// In place of the dictation button while locked.
    private var buyButton: some View {
        VStack(spacing: 6) {
            Button(action: actions.buy) {
                HStack(spacing: 10) {
                    Image(systemName: "lock.open.fill").font(.system(size: 15, weight: .semibold))
                    Text("Buy a Licence").font(.system(size: 13.5, weight: .semibold)).frame(maxWidth: .infinity, alignment: .leading)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .frame(height: 44)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(DS.brandGradient).dsShadow(DS.primaryShadow))
                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens the purchase page in your browser")
            HStack(spacing: 4) {
                Text("Have a key?").foregroundStyle(DS.textSecondary)
                Button("Enter it in Settings", action: actions.openLicence).buttonStyle(.dsLink)
            }
            .font(DS.Font.caption)
        }
    }

    private var meterLevel: Double {
        #if DEBUG
        if state.demoMeter { return state.level }
        #endif
        return state.isRecording ? state.level : 0
    }

    // MARK: Update (from Meboki's popover)

    /// A new version is waiting: one quiet row that opens the update window.
    @ViewBuilder private var updateRow: some View {
        if let version = updates.available {
            Button(action: actions.showUpdate) {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.down.circle.fill").font(.system(size: 13)).foregroundStyle(DS.ok)
                    Text(UpdateText.available(version)).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(DS.text)
                    Spacer(minLength: 0)
                    Text("Install…").font(DS.Font.caption).foregroundStyle(DS.textSecondary)
                }
                .padding(EdgeInsets(top: 7, leading: 10, bottom: 7, trailing: 10))
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(DS.ok.opacity(0.14)))
                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(UpdateText.available(version))
            .accessibilityHint("Opens the update window")
        }
    }
    private var problem: AppState.Problem? { state.problem(installed: installed) }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 10) {
            VoiceAppIcon(size: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text("Meboki Voice").font(DS.Font.bodySemibold).foregroundStyle(DS.text)
                HStack(spacing: 6) {
                    statusMark
                    Text(statusText).lineLimit(1).truncationMode(.tail)
                }
                .font(.system(size: 11.5))
                .foregroundStyle(DS.textSecondary)
                .accessibilityElement(children: .combine)
            }
            Spacer(minLength: 0)
            Button { actions.openSettings(.general) } label: {
                Image(systemName: "gearshape").font(.system(size: 13, weight: .medium)).foregroundStyle(DS.text)
                    .frame(width: 26, height: 26).background(Circle().fill(DS.control))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Settings")
        }
        .padding(EdgeInsets(top: 2, leading: 2, bottom: 0, trailing: 2))
    }

    private enum Mark { case dot(Color), spinner }

    private var mark: Mark {
        switch state.phase {
        case .listening: return .dot(DS.brand)
        case .writing: return .dot(DS.catPunctuation)
        case .idle: break
        }
        if store.state(state.model) != nil, !installed {
            if case .failed = store.state(state.model) { return .dot(DS.catSpelling) }
            return .spinner
        }
        if locked { return .dot(DS.catSpelling) }
        if state.preparing.contains(state.model.id) || state.loadState == .loading { return .spinner }
        if let p = problem, p.blocks { return .dot(DS.catSpelling) }
        return .dot(DS.ok)
    }

    @ViewBuilder private var statusMark: some View {
        switch mark {
        case .dot(let c):
            Circle().fill(c).frame(width: 7, height: 7)
                .background(Circle().fill(c.opacity(0.22)).frame(width: 13, height: 13))
                .frame(width: 13, height: 13)
        case .spinner:
            DSSpinner().scaleEffect(0.8).frame(width: 13, height: 13)
        }
    }

    private var statusText: String {
        let name = state.model.shortName
        switch state.phase {
        case .listening: return "Listening · \(name)"
        case .writing: return "Writing it down…"
        case .idle: break
        }
        if locked {
            if case .locked(let r) = licence.entitlement, r != .trialEnded { return String(localized: "Licence no longer valid") }
            return String(localized: "Trial ended")
        }
        if !installed, let d = store.state(state.model) {
            switch d {
            case .downloading, .paused: return "Downloading \(name) · \(d.percent) %"
            case .verifying: return "Checking \(name)…"
            case .failed: return "\(name) didn't download"
            }
        }
        if state.preparing.contains(state.model.id) { return "Preparing \(name)…" }
        if state.loadState == .loading { return "Loading \(name)…" }
        if let p = problem, p.blocks { return p.status }
        return "Ready · \(name)"
    }

    private func problemRow(_ p: AppState.Problem) -> some View {
        let title: String
        switch p {
        case .accessibility: title = "Allow Accessibility…"
        case .microphone: title = "Allow the Microphone…"
        case .noModel: title = "Download \(state.model.shortName)"
        case .modelFailed: title = "Show Models…"
        case .globeKey: title = "Set 🌐 Key to Do Nothing…"
        }
        return Button(title) { actions.fixProblem(p) }
            .buttonStyle(.ds(.secondary, small: true))
            .frame(maxWidth: .infinity)
    }

    // MARK: Dictation button

    private var dictationButton: some View {
        Button { actions.toggleDictation() } label: {
            HStack(spacing: 10) {
                switch state.phase {
                case .idle:
                    Image(systemName: "mic.fill").font(.system(size: 15, weight: .semibold))
                    Text("Start dictation").font(.system(size: 13.5, weight: .semibold)).frame(maxWidth: .infinity, alignment: .leading)
                    Text(keyMode == KeyMode.toggle.rawValue ? "press" : "hold").font(.system(size: 11.5)).opacity(0.85)
                    Kbd(state.shortcut.display, font: .system(size: 11.5, weight: .medium))
                case .listening(let since):
                    Circle().fill(DS.Island.brand).frame(width: 9, height: 9).shadow(color: DS.Island.brand, radius: 5)
                    PopoverWave(level: state.level)
                    Text("Listening").font(.system(size: 13.5, weight: .semibold)).frame(maxWidth: .infinity, alignment: .leading)
                    TimelineView(.periodic(from: since, by: 0.5)) { ctx in
                        Text(DictationWords.clock(ctx.date.timeIntervalSince(since)))
                            .font(.system(size: 12).monospacedDigit()).foregroundStyle(DS.hudSecondary)
                    }
                    IslandKbd(label: "Stop")
                case .writing:
                    DSSpinner().colorMultiply(.white)
                    Text("Writing it down…").font(.system(size: 13.5, weight: .semibold)).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .foregroundStyle(.white)
            .environment(\.dsOnAccent, true)
            .padding(.horizontal, 12)
            .frame(height: 44)
            .background {
                let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
                if state.phase == .idle {
                    shape.fill(DS.brandGradient).dsShadow(DS.primaryShadow)
                } else {
                    shape.fill(DS.hud)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(state.phase == .writing || (problem?.blocks ?? false))
        .opacity(problem?.blocks ?? false ? 0.5 : 1)
        .accessibilityLabel(state.phase == .idle ? "Start dictation" : state.isRecording ? "Stop and insert" : "Writing it down")
    }

    // MARK: Tiles

    private var tiles: some View {
        HStack(spacing: 8) {
            Button {
                keyMode = keyMode == KeyMode.hold.rawValue ? KeyMode.toggle.rawValue : KeyMode.hold.rawValue
            } label: {
                Tile(symbol: "keyboard", title: keyMode == KeyMode.hold.rawValue ? "Hold to talk" : "Toggle", caption: "Key mode")
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Key mode, \(keyMode == KeyMode.hold.rawValue ? "Hold to talk" : "Toggle")")

            Menu {
                Button(SpokenLanguage.autoTitle(for: state.model)) { actions.setLanguage(nil) }
                Divider()
                ForEach(SpokenLanguage.codes(for: state.model), id: \.self) { code in
                    Button(SpokenLanguage.name(code)) { actions.setLanguage(code) }
                }
            } label: {
                Tile(symbol: "globe", title: state.language.map(SpokenLanguage.name) ?? SpokenLanguage.autoTitle(for: state.model),
                     caption: "Language")
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .accessibilityLabel("Language, \(state.language.map(SpokenLanguage.name) ?? SpokenLanguage.autoTitle(for: state.model))")
        }
    }

    // MARK: Model row

    private var modelRow: some View {
        Button { actions.openSettings(.models) } label: {
            HStack(spacing: 10) {
                ModelGlyph(modelID: state.model.id, initial: ModelLook.of(state.model).initial, size: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text(state.model.name).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(DS.text).lineLimit(1)
                    Text(AudioDevices.current?.name ?? "System default").font(.system(size: 11))
                        .foregroundStyle(DS.textSecondary).lineLimit(1)
                }
                Spacer(minLength: 4)
                LevelBars(level: meterLevel, count: 10, width: 3, height: 10)
            }
            .padding(.vertical, 7)
            .padding(.horizontal, 10)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(DS.control))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(state.model.name), \(AudioDevices.current?.name ?? "System default"). Opens Models")
    }

    // MARK: Recent

    @ViewBuilder private var recent: some View {
        if !state.recent.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("Recent").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(DS.textSecondary)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button { actions.pasteLast() } label: {
                        Text("Paste last ⌃⌥V").font(.system(size: 11.5))
                    }
                    .buttonStyle(.dsLink)
                    .disabled(state.isRecording || state.phase == .writing)
                    .accessibilityLabel("Paste the last dictation, Control Option V")
                }
                .padding(EdgeInsets(top: 2, leading: 8, bottom: 2, trailing: 8))
                ForEach(state.recent.prefix(3)) { r in
                    RecentRow(text: r.text, when: copiedID == r.id ? "Copied" : r.age(), copied: copiedID == r.id) {
                        actions.copy(r.text)
                        copiedID = r.id
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { if copiedID == r.id { copiedID = nil } }
                    }
                }
            }
        }
    }
}

private struct Tile: View {
    let symbol: String
    let title: String
    let caption: String

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(DS.brandGradient).frame(width: 24, height: 24)
                .overlay(Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white))
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(DS.text).lineLimit(1)
                Text(caption).font(.system(size: 11)).foregroundStyle(DS.textSecondary)
            }
            Spacer(minLength: 0)
        }
        .padding(8)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(DS.control))
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

private struct RecentRow: View {
    let text: String
    let when: String
    let copied: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Text(text).font(.system(size: 12.5)).foregroundStyle(DS.text).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 0)
                Text(when).font(.system(size: 11)).foregroundStyle(copied ? DS.ok : DS.textSecondary)
            }
            .padding(.vertical, 6)
            .padding(.horizontal, 8)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(hovering ? DS.hover : .clear))
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel("\(text), \(when). Copies it")
    }
}

/// Meboki §7 menu rows: padding 4 8, radius 6, 13 pt, brand fill and white text on hover.
private struct MenuRow: View {
    let title: String
    let shortcut: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack {
                Text(title).font(DS.Font.body)
                Spacer()
                Text(shortcut).font(.system(size: 12.5)).opacity(hovering ? 1 : 0.55)
            }
            .foregroundStyle(hovering ? .white : DS.text)
            .padding(.vertical, 4)
            .padding(.horizontal, 8)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(hovering ? DS.brand : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// 14 white bars following the microphone level (the popover's Listening button).
private struct PopoverWave: View {
    let level: Double
    @State private var heights: [CGFloat] = Array(repeating: 4, count: 14)

    var body: some View {
        HStack(spacing: 2) {
            ForEach(heights.indices, id: \.self) { i in
                Capsule().fill(.white).frame(width: 3, height: heights[i])
            }
        }
        .frame(height: 20)
        .onChange(of: level) { _, l in
            heights.removeFirst()
            heights.append(4 + CGFloat(min(1, l)) * 15)
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Panel

private final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// The popover's window: under the status item, `popIn`, never activates the app (so "Start dictation" goes to the
/// app that was in front). Esc, a click outside, or any action closes it.
@MainActor
final class PopoverPanel {
    var onHide: (() -> Void)?

    private let panel: KeyPanel
    private let host: NSHostingView<AnyView>
    private let appear = PopoverAppear()
    private var keyMonitor: Any?
    private var mouseMonitor: Any?
    private var generation = 0
    private var openSettings: () -> Void = {}
    /// Room around the glass for its shadow.
    private let inset = EdgeInsets(top: 40, leading: 64, bottom: 104, trailing: 64)

    init(state: AppState, store: ModelStore, actions: PopoverActions) {
        panel = KeyPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .statusBar
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.becomesKeyOnlyIfNeeded = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.setAccessibilityLabel("Meboki Voice")
        host = NSHostingView(rootView: AnyView(EmptyView()))
        host.sizingOptions = [.intrinsicContentSize]
        panel.contentView = host
        var wrapped = actions
        let close = { [weak self] in self?.hide(animated: false) }
        wrapped.toggleDictation = { close(); actions.toggleDictation() }
        wrapped.openSettings = { p in close(); actions.openSettings(p) }
        wrapped.fixProblem = { p in close(); actions.fixProblem(p) }
        openSettings = { wrapped.openSettings(nil) }
        let i = inset
        host.rootView = AnyView(PopoverView(state: state, store: store, appear: appear, actions: wrapped).padding(i))
    }

    var isVisible: Bool { panel.isVisible }

    func show(under item: CGRect, screen: NSScreen?) {
        generation += 1
        let gen = generation
        appear.shown = false
        host.layoutSubtreeIfNeeded()
        let fit = host.fittingSize
        panel.setContentSize(fit)
        let size = CGSize(width: fit.width - inset.leading - inset.trailing, height: fit.height - inset.top - inset.bottom)
        let frame = screen?.frame ?? NSScreen.main?.frame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        var x = item.midX - size.width / 2
        x = max(frame.minX + 8, min(x, frame.maxX - 8 - size.width))
        let top = item.minY - 6
        panel.setFrameOrigin(CGPoint(x: x - inset.leading, y: top - size.height - inset.bottom))
        panel.alphaValue = 1
        panel.orderFrontRegardless()
        panel.makeKey()
        installMonitors()
        DispatchQueue.main.async { [weak self] in
            guard let self, self.generation == gen, self.panel.isVisible else { return }
            withAnimation(DS.Motion.popIn) { self.appear.shown = true }
        }
    }

    func hide(animated: Bool = true) {
        generation += 1
        let gen = generation
        removeMonitors()
        guard panel.isVisible else { return }
        onHide?()
        if !animated || DS.Motion.reduceMotion {
            panel.orderOut(nil)
            appear.shown = false
            return
        }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.15
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.generation == gen else { return }
                self.panel.orderOut(nil)
                self.panel.alphaValue = 1
                self.appear.shown = false
            }
        })
    }

    /// Resizes to the content when it changes height (a Recent row appears) while open.
    func refit() {
        guard panel.isVisible else { return }
        let top = panel.frame.maxY
        let fit = host.fittingSize
        panel.setFrame(CGRect(x: panel.frame.minX, y: top - fit.height, width: fit.width, height: fit.height), display: true)
    }

    private func installMonitors() {
        removeMonitors()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let handled = MainActor.assumeIsolated { () -> Bool in
                guard let self, event.windowNumber == self.panel.windowNumber else { return false }
                if event.keyCode == 53 { self.hide(); return true }
                let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                if flags == .command, event.charactersIgnoringModifiers == "q" { NSApp.terminate(nil); return true }
                if flags == .command, event.charactersIgnoringModifiers == "," { self.openSettings(); return true }
                return false
            }
            return handled ? nil : event
        }
        mouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.hide() }
        }
    }

    private func removeMonitors() {
        if let m = keyMonitor { NSEvent.removeMonitor(m) }
        if let m = mouseMonitor { NSEvent.removeMonitor(m) }
        keyMonitor = nil
        mouseMonitor = nil
    }
}
