// Adapted from mebokihq/meboki (App/Sources/Meboki/Onboarding/OnboardingViews.swift): the root view with its footer,
// the page header, numbered steps, the box and status line, the Welcome page and the System Settings drawing.
// The pages are Meboki Voice's (design_code.md §7, canvas › Onboarding).
import AppKit
import MebokiVoiceCore
import MebokiVoiceEngines
import SwiftUI

/// Onboarding window content: one page per step, and a footer with the step dots, Back and the main button.
struct OnboardingRootView: View {
    @ObservedObject var model: OnboardingModel
    @ObservedObject var state: AppState
    @ObservedObject var store: ModelStore

    var body: some View {
        VStack(spacing: 0) {
            page
                .id(model.step)
                .transition(DS.Motion.reduceMotion ? .opacity : .asymmetric(
                    insertion: .opacity.combined(with: .offset(x: 24)), removal: .opacity))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            DSSeparator()
            footer
        }
        .frame(width: OnboardingWindowController.size.width, height: OnboardingWindowController.size.height)
        .background(DS.window)
        .overlay(alignment: .bottom) {
            if let t = model.message {
                ToastView(kind: t.kind, title: t.title)
                    .environment(\.dsGlassBlending, .withinWindow)
                    .padding(.bottom, 76)
                    .transition(.dsPopIn)
                    .id(t.id)
            }
        }
        .ignoresSafeArea()
    }

    @ViewBuilder private var page: some View {
        switch model.step {
        case .welcome: WelcomePage(state: state)
        case .model: ModelPage(model: model, state: state, store: store)
        case .microphone: MicrophonePage(model: model, state: state)
        case .access: AccessPage(model: model, state: state)
        case .tryIt: TryPage(model: model, state: state, store: store)
        case .done: DonePage(model: model, state: state, store: store)
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 8) {
            ProgressDots(dots: OnboardingStep.allCases.map { s in
                s == model.step ? .current : s.rawValue < model.step.rawValue ? .applied : .pending
            })
            .accessibilityElement()
            .accessibilityLabel("Step \(model.step.rawValue + 1) of \(OnboardingStep.allCases.count)")
            Spacer()
            if model.step != .welcome {
                Button("Back") { model.back() }.buttonStyle(.dsGhost)
            }
            mainButton
        }
        .padding(.leading, 24)
        .padding(.trailing, 20)
        .frame(height: 64)
    }

    @ViewBuilder private var mainButton: some View {
        switch model.step {
        case .welcome:
            primary("Get Started")
        case .model:
            if modelChosen { primary("Continue") } else { skip }
        case .microphone:
            switch state.microphone {
            case .authorized: primary("Continue")
            case .notDetermined: waiting("Waiting for microphone access…")
            default: skip
            }
        case .access:
            // No way forward without it: nothing can be inserted (as Meboki's Accessibility page).
            if state.accessibilityGranted { primary("Continue") } else { waiting("Waiting for Accessibility access…") }
        case .tryIt:
            primary("Continue")
        case .done:
            Button { model.actions.finish() } label: { DSLabel("Finish", kbd: "⏎") }
                .buttonStyle(.dsPrimary)
                .keyboardShortcut(.defaultAction)
        }
    }

    private func primary(_ title: String.LocalizationValue) -> some View {
        Button { model.next() } label: { DSLabel(title, kbd: "⏎") }
            .buttonStyle(.dsPrimary)
            .keyboardShortcut(.defaultAction)
    }

    private var skip: some View {
        Button("Skip for now") { model.next() }.buttonStyle(.dsSecondary)
    }

    private func waiting(_ text: String) -> some View {
        Text(text).font(.system(size: 12)).foregroundStyle(DS.textSecondary)
    }

    /// The model in use is on disk, or on its way.
    private var modelChosen: Bool {
        let m = state.model
        if store.isInstalled(m) { return true }
        switch store.state(m) {
        case .downloading?, .verifying?: return true
        default: return false
        }
    }
}

// MARK: - Shared pieces

/// Page title block: a 44 pt colored icon square, a 22 pt bold title and a secondary subtitle.
struct PageHeader: View {
    let symbol: String
    let color: UInt32
    let title: String
    let subtitle: String

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            ColorSquare(symbol: symbol, color: color, size: 44, radius: 11, symbolSize: 21)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(DS.text)
                    .accessibilityAddTraits(.isHeader)
                Text(subtitle)
                    .font(.system(size: 13.5))
                    .foregroundStyle(DS.textSecondary)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.bottom, 20)
    }
}

/// A colored rounded square with a white SF Symbol (page headers, Welcome features). Colors from the canvas.
private struct ColorSquare: View {
    let symbol: String
    let color: UInt32
    let size: CGFloat
    let radius: CGFloat
    let symbolSize: CGFloat

    var body: some View {
        let square = RoundedRectangle(cornerRadius: radius, style: .continuous)
        square.fill(Color(nsColor: .hex(color)))
            .overlay(InnerTopHighlight(shape: square, color: .white.opacity(0.3)))
            .overlay(Image(systemName: symbol).font(.system(size: symbolSize, weight: .semibold)).foregroundStyle(DS.onAccent))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// A page's padding: below the title bar, 44 pt at the sides.
private struct PageBody<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .padding(EdgeInsets(top: 48, leading: 44, bottom: 16, trailing: 44))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// A numbered instruction: number circle (a check once done) and text.
private struct NumberedStep: View {
    let number: Int
    let text: String
    var done = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            ZStack {
                Circle().fill(done ? DS.ok : DS.control)
                if done {
                    Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(DS.onAccent)
                } else {
                    Text("\(number)").font(.system(size: 12, weight: .semibold)).foregroundStyle(DS.text)
                }
            }
            .frame(width: 22, height: 22)
            .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
            Text(text)
                .font(DS.Font.body)
                .foregroundStyle(DS.text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

/// A rounded box with the settings group look.
struct Box<Content: View>: View {
    var padding: CGFloat = 18
    @ViewBuilder var content: Content
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: DS.Radius.group, style: .continuous)
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(shape.fill(DS.group))
            .overlay(shape.strokeBorder(DS.separator, lineWidth: 0.5))
    }
}

private struct StatusLine: View {
    enum Kind { case ok, waiting, warning, plain }
    let kind: Kind
    let text: String

    var body: some View {
        HStack(spacing: 7) {
            switch kind {
            case .ok: Image(systemName: "checkmark.circle.fill").foregroundStyle(DS.ok)
            case .waiting: DSSpinner()
            case .warning: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(DS.catPunctuation)
            case .plain: EmptyView()
            }
            Text(text)
                .font(kind == .ok ? DS.Font.bodySemibold : DS.Font.body)
                .foregroundStyle(kind == .ok ? DS.text : DS.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: 14))
        .accessibilityElement(children: .combine)
    }
}

/// "Hold fn, speak, let go." in the current key mode.
@MainActor private func howToTalk(_ state: AppState) -> String {
    let key = state.shortcut.display
    return state.keyMode == .hold ? "Hold \(key), speak, let go." : "Press \(key), speak, press it again."
}

// MARK: - 1. Welcome

private struct WelcomePage: View {
    @ObservedObject var state: AppState

    var body: some View {
        VStack(spacing: 0) {
            VoiceAppIcon(size: 84)
                .padding(.top, 58)
            Text("Welcome to Meboki Voice")
                .font(.system(size: 26, weight: .bold))
                .foregroundStyle(DS.text)
                .padding(.top, 18)
                .accessibilityAddTraits(.isHeader)
            Text("Talk instead of typing, in any app. An open speech model writes down what you say, right on this Mac.")
                .font(.system(size: 14))
                .foregroundStyle(DS.textSecondary)
                .multilineTextAlignment(.center)
                .lineSpacing(3)
                .frame(maxWidth: 420)
                .padding(.top, 6)
            VStack(alignment: .leading, spacing: 14) {
                feature("mic.fill", 0xFF375F, "Hold one key and talk",
                        howToTalk(state) + " The text appears where you type.")
                feature("macwindow", 0x0A84FF, "Works in any app",
                        "Mail, Slack, Notes, the browser, your code editor")
                feature("lock.fill", 0x30B850, "Private by design",
                        "No account, no cloud. Your voice never leaves this Mac.")
            }
            .frame(width: 420, alignment: .leading)
            .padding(.top, 30)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 44)
    }

    private func feature(_ symbol: String, _ color: UInt32, _ title: String, _ text: String) -> some View {
        HStack(alignment: .center, spacing: 12) {
            ColorSquare(symbol: symbol, color: color, size: 32, radius: 8, symbolSize: 15)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(DS.Font.bodySemibold).foregroundStyle(DS.text)
                Text(text).font(.system(size: 12)).foregroundStyle(DS.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - 2. Model

/// Apple Speech on the model page: which language it will write (it can't detect one, and the Welcome window doesn't
/// ask), and whether Apple supports it.
enum AppleSpeechLanguage {
    #if DEBUG
    /// `--onboarding-demo model --apple [--mac-language xx]`: the row on macOS before 26, a made-up Mac language.
    static var forceRow = false
    static var macOverride: String?
    #endif

    static var macLanguage: String {
        #if DEBUG
        if let macOverride { return macOverride }
        #endif
        return AppleSpeech.languageCode(nil)
    }

    /// The Welcome window's list: `Catalog.available`, plus Apple Speech in the demo.
    static var onboardingModels: [SpeechModel] {
        #if DEBUG
        if forceRow { return Catalog.all }
        #endif
        return Catalog.available
    }

    /// The language Settings › General chose, when Apple Speech writes it; else nil (the Mac's language is used).
    static func chosen(_ setting: String?) -> String? {
        setting.flatMap { LanguageSupport.apple.supports($0) ? $0 : nil }
    }

    static func canWrite(_ setting: String?) -> Bool {
        chosen(setting) != nil || LanguageSupport.apple.supports(macLanguage)
    }

    /// "Ukrainian": English names, since the sentence around them is English.
    private static func english(_ code: String) -> String {
        Locale(identifier: "en").localizedString(forLanguageCode: code) ?? code
    }

    static func line(_ setting: String?) -> String {
        if let code = chosen(setting) {
            return "Writes in \(english(code)). Change it in Settings › General."
        }
        let mac = english(macLanguage)
        if LanguageSupport.apple.supports(macLanguage) {
            return "Writes in \(mac), your Mac's language. Change it in Settings › General."
        }
        return "Apple Speech doesn't write \(mac), your Mac's language. Pick another model, or set a language in Settings › General."
    }
}

private struct ModelPage: View {
    @ObservedObject var model: OnboardingModel
    @ObservedObject var state: AppState
    @ObservedObject var store: ModelStore

    private var picked: SpeechModel { Catalog.model(id: model.pickedModelID) ?? Catalog.recommended }

    var body: some View {
        PageBody {
            PageHeader(symbol: "cpu", color: 0xAF52DE, title: "Choose the speech model",
                       subtitle: picked.isBuiltIn ? "It's part of macOS and runs on this Mac. You can switch later in Settings."
                           : "It downloads once and runs on this Mac. You can switch later in Settings.")
            VStack(spacing: 8) {
                ForEach(AppleSpeechLanguage.onboardingModels, id: \.id) { m in
                    ModelCard(info: m, picked: m.id == model.pickedModelID,
                              inUse: m.id == state.model.id, installed: store.isInstalled(m)) {
                        model.pickedModelID = m.id
                    }
                }
            }
            actionRow.padding(.top, 16)
            if picked.isBuiltIn, AppleSpeechLanguage.canWrite(state.language) {
                StatusLine(kind: .plain, text: AppleSpeechLanguage.line(state.language)).padding(.top, 8)
            }
            Spacer(minLength: 0)
            SettingsFootnote(symbol: "checkmark.shield",
                             text: picked.isBuiltIn ? "Apple's model is part of macOS; audio stays on this Mac."
                                 : "Files come from pinned Hugging Face commits and are checked before use. Nothing else goes online.")
        }
    }

    @ViewBuilder private var actionRow: some View {
        let m = picked
        HStack(spacing: 12) {
            if m.isBuiltIn, !AppleSpeechLanguage.canWrite(state.language) {
                StatusLine(kind: .warning, text: AppleSpeechLanguage.line(state.language))
            } else {
            switch store.state(m) {
            case .downloading(let w, let t)?:
                progress(fraction: t > 0 ? Double(w) / Double(t) : 0, text: "\(store.state(m)?.percent ?? 0) % · keeps going while you continue")
                if !m.isBuiltIn { Button("Pause") { model.actions.pause(m) }.buttonStyle(.dsSecondary) }
            case .paused?:
                progress(fraction: store.state(m)?.fraction ?? 0, text: "Paused at \(store.state(m)?.percent ?? 0) %")
                Button("Resume") { model.actions.useModel(m) }.buttonStyle(.dsPrimary)
            case .verifying?:
                StatusLine(kind: .waiting, text: "Checking the files (SHA-256)…")
            case .failed(let why)?:
                StatusLine(kind: .warning, text: why)
                Spacer(minLength: 0)
                Button("Try Again") { model.actions.useModel(m) }.buttonStyle(.dsPrimary)
            case nil:
                if store.isInstalled(m) {
                    if m.id == state.model.id {
                        StatusLine(kind: readyKind, text: readyText(m))
                    } else {
                        Button("Use \(m.shortName)") { model.actions.useModel(m) }.buttonStyle(.dsPrimary)
                        Text("Downloaded").font(DS.Font.caption).foregroundStyle(DS.textSecondary)
                    }
                } else {
                    Button { model.actions.useModel(m) } label: {
                        DSLabel(m.isBuiltIn ? "Get Language Pack" : "Download \(m.downloadSize)", systemImage: "arrow.down.to.line")
                    }
                    .buttonStyle(.dsPrimary)
                    .disabled(!enoughSpace(m))
                    if m.isBuiltIn {
                        Text("macOS downloads it from Apple").font(.system(size: 12)).foregroundStyle(DS.textSecondary)
                    } else {
                        diskLine(m)
                    }
                }
            }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
    }

    private var readyKind: StatusLine.Kind {
        switch state.loadState {
        case .failed: .warning
        case .loading: .waiting
        default: state.preparing.contains(state.model.id) ? .waiting : .ok
        }
    }

    private func readyText(_ m: SpeechModel) -> String {
        if state.preparing.contains(m.id) {
            return m.isBuiltIn ? "Getting \(m.shortName) ready…" : "Preparing \(m.shortName) for this Mac… (once, about a minute)"
        }
        switch state.loadState {
        case .loading: return "Loading \(m.shortName)…"
        case .failed(let why): return "\(m.shortName) didn't start: \(why)"
        default: return "\(m.name) is ready"
        }
    }

    private func progress(fraction: Double, text: String) -> some View {
        HStack(spacing: 12) {
            DSMeter(value: fraction, height: 6).frame(width: 300)
            Text(text).font(.system(size: 12)).monospacedDigit().foregroundStyle(DS.textSecondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func enoughSpace(_ m: SpeechModel) -> Bool {
        guard let free = ModelStore.freeSpace else { return true }
        return free >= m.downloadBytes + ModelStore.spaceMargin
    }

    @ViewBuilder private func diskLine(_ m: SpeechModel) -> some View {
        let memory = "this Mac has \(ProcessInfo.processInfo.physicalMemory / 1_073_741_824) GB of memory"
        if let free = ModelStore.freeSpace {
            if free >= m.downloadBytes + ModelStore.spaceMargin {
                Text("\(ByteSize.short(free)) free · \(memory)").font(.system(size: 12)).foregroundStyle(DS.textSecondary)
            } else {
                Text("Not enough space: \(ByteSize.short(free)) free, needs \(ByteSize.short(m.downloadBytes + ModelStore.spaceMargin))")
                    .font(.system(size: 12)).foregroundStyle(DS.catSpelling)
            }
        }
    }
}

private struct ModelCard: View {
    let info: SpeechModel
    let picked: Bool
    let inUse: Bool
    let installed: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let look = ModelLook.of(info)
        Button(action: action) {
            HStack(spacing: 12) {
                RadioDot(isOn: picked)
                ModelGlyph(modelID: info.id, initial: look.initial, size: 32)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(info.name).font(DS.Font.bodySemibold).foregroundStyle(DS.text)
                        if info == Catalog.recommended { Pill("Recommended for this Mac", kind: .brand) }
                        if installed { Pill(inUse ? "In use" : "Downloaded", kind: inUse ? .success : .neutral) }
                    }
                    Text(Self.line(info))
                        .font(.system(size: 12))
                        .foregroundStyle(DS.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Text(ModelLook.size(info))
                    .font(.system(size: 12))
                    .monospacedDigit()
                    .foregroundStyle(DS.textSecondary)
            }
            .padding(.vertical, 11)
            .padding(.horizontal, 14)
            .background(shape.fill(hovering && !picked ? DS.hover : DS.group))
            .overlay(shape.strokeBorder(picked ? DS.brand : DS.separator, lineWidth: picked ? 2 : 0.5))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(info.name + (info == Catalog.recommended ? ", recommended" : ""))
        .accessibilityValue(Self.line(info) + ", " + ModelLook.size(info))
        .accessibilityAddTraits(picked ? [.isButton, .isSelected] : .isButton)
    }

    /// "Fastest · 25 European languages · NVIDIA, CC-BY-4.0" (canvas).
    static func line(_ m: SpeechModel) -> String {
        let look = ModelLook.of(m)
        let lead = switch m.id {
        case Catalog.parakeetUltra.id: "Most accurate"
        case Catalog.whisperTurbo.id: "For the rest"
        case Catalog.appleSpeech.id: "Built into macOS"
        default: "Fastest"
        }
        if m.isBuiltIn { return "\(lead) · \(ModelLook.languages(m)) · \(look.maker)" }
        return "\(lead) · \(ModelLook.languages(m)) · \(look.maker), \(m.licence)"
    }
}

// MARK: - 3. Microphone

private struct MicrophonePage: View {
    @ObservedObject var model: OnboardingModel
    @ObservedObject var state: AppState
    private static let bars = 32

    var body: some View {
        PageBody {
            PageHeader(symbol: "mic.fill", color: 0xFF375F, title: "Let Meboki Voice hear you",
                       subtitle: "macOS asks once. Audio stays in memory while the model listens and is thrown away right after.")
            switch state.microphone {
            case .authorized:
                Box {
                    VStack(alignment: .leading, spacing: 0) {
                        StatusLine(kind: .ok, text: "Microphone allowed")
                        Text(model.micTestEnded ? "The test stopped, so the microphone isn't held open." : "Say something: the bars should move.")
                            .font(DS.Font.body).foregroundStyle(DS.text)
                            .padding(.top, 14).padding(.bottom, 8)
                        HStack(spacing: 12) {
                            meter
                            if model.micTestEnded {
                                Button("Test Again") { model.actions.micTest(true) }.buttonStyle(.ds(.secondary, small: true))
                            }
                        }
                        Text("\(AudioDevices.current?.name ?? "System default") · change it in Settings › Microphone")
                            .font(.system(size: 12)).foregroundStyle(DS.textSecondary)
                            .padding(.top, 10)
                    }
                }
                .onAppear { model.actions.micTest(true) }
            case .notDetermined:
                Box {
                    HStack(spacing: 16) {
                        Text("Press the button, then choose **Allow** in the window macOS shows.")
                            .font(DS.Font.body).foregroundStyle(DS.text).lineSpacing(3)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Button("Allow Microphone") { model.actions.allowMicrophone() }.buttonStyle(.dsPrimary)
                    }
                }
            default:
                Box {
                    HStack(spacing: 16) {
                        Text("Microphone access is off. Turn on Meboki Voice in System Settings › Privacy & Security › Microphone, then come back.")
                            .font(DS.Font.body).foregroundStyle(DS.text).lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Button("Open System Settings") { model.actions.allowMicrophone() }.buttonStyle(.dsPrimary)
                    }
                }
            }
            Spacer(minLength: 0)
            SettingsFootnote(symbol: "mic.slash",
                             text: "Meboki Voice turns the microphone on only while you hold the key, never in the background.")
        }
        .onDisappear { model.actions.micTest(false) }
    }

    private var meter: some View {
        let lit = Int((model.micLevel * Double(Self.bars)).rounded())
        return HStack(spacing: 3) {
            ForEach(0..<Self.bars, id: \.self) { i in
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(i < lit ? (i > 26 ? DS.catPunctuation : DS.ok) : DS.control)
                    .frame(width: 8, height: 22)
            }
        }
        .animation(DS.Motion.reduceMotion ? nil : .linear(duration: 0.08), value: lit)
        .accessibilityElement()
        .accessibilityLabel("Input level")
        .accessibilityValue("\(Int((model.micLevel * 100).rounded())) percent")
    }
}

// MARK: - 4. Accessibility

private struct AccessPage: View {
    @ObservedObject var model: OnboardingModel
    @ObservedObject var state: AppState

    var body: some View {
        PageBody {
            PageHeader(symbol: "accessibility", color: 0x0A84FF, title: "Let the text go into other apps",
                       subtitle: "Accessibility access lets Meboki Voice paste what you said into the field you're typing in. It never reads password fields.")
            HStack(alignment: .top, spacing: 20) {
                VStack(alignment: .leading, spacing: 12) {
                    NumberedStep(number: 1, text: "Press Open System Settings.", done: model.askedForAccess || state.accessibilityGranted)
                    NumberedStep(number: 2, text: "Turn on Meboki Voice in the list. macOS may ask for your password.",
                                 done: state.accessibilityGranted)
                    NumberedStep(number: 3, text: "Come back here. This page moves on by itself.", done: state.accessibilityGranted)
                    Group {
                        if state.accessibilityGranted {
                            StatusLine(kind: .ok, text: "Access allowed")
                        } else {
                            VStack(alignment: .leading, spacing: 10) {
                                Button { model.actions.openAccessibility() } label: {
                                    DSLabel("Open System Settings", systemImage: "gearshape")
                                }
                                .buttonStyle(.dsPrimary)
                                .fixedSize()
                                if model.askedForAccess { StatusLine(kind: .waiting, text: "Waiting for access…") }
                            }
                        }
                    }
                    .padding(.top, 6)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                SettingsMock(trusted: state.accessibilityGranted)
                    .frame(width: 230)
            }
            Spacer(minLength: 12)
            if model.askedForAccess && !state.accessibilityGranted {
                Box(padding: 12) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Not working?").font(DS.Font.bodySemibold).foregroundStyle(DS.text)
                        Text("Meboki Voice isn't in the list: press +, then choose Meboki Voice. The switch is on but this page doesn't change: select Meboki Voice, remove it with −, and add it again.")
                            .font(DS.Font.caption)
                            .foregroundStyle(DS.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("Show Meboki Voice in Finder") { model.actions.revealApp() }
                            .buttonStyle(.dsLinkStrong)
                            .padding(.leading, -6)
                    }
                }
            }
        }
    }
}

/// A small drawing of System Settings › Privacy & Security › Accessibility with Meboki Voice's switch.
private struct SettingsMock: View {
    let trusted: Bool
    @State private var pulse = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            Text("Accessibility").font(.system(size: 12, weight: .semibold)).foregroundStyle(DS.text)
                .padding(.bottom, 8)
            row(icon: AnyView(otherIcon), name: "Other app", on: true, highlight: false)
            DSSeparator()
            row(icon: AnyView(VoiceAppIcon(size: 18)), name: "Meboki Voice", on: trusted, highlight: !trusted)
            DSSeparator()
            row(icon: AnyView(otherIcon), name: "Other app", on: false, highlight: false)
        }
        .padding(12)
        .background(shape.fill(DS.field))
        .overlay(shape.strokeBorder(DS.separator, lineWidth: 0.5))
        .shadow(color: .black.opacity(0.08), radius: 8, x: 0, y: 4)
        .accessibilityElement()
        .accessibilityLabel(trusted ? "Meboki Voice is turned on in the Accessibility list"
                            : "Turn on the switch next to Meboki Voice in the Accessibility list")
        .onAppear {
            guard !DS.Motion.reduceMotion else { return }
            withAnimation(DS.Motion.menuPulse.speed(0.5)) { pulse = true }
        }
    }

    private var otherIcon: some View {
        Image(systemName: "app.dashed").font(.system(size: 15)).foregroundStyle(DS.textTertiary)
    }

    private func row(icon: AnyView, name: String, on: Bool, highlight: Bool) -> some View {
        HStack(spacing: 8) {
            icon.frame(width: 18, height: 18)
            Text(name).font(.system(size: 12, weight: highlight || name == "Meboki Voice" ? .semibold : .regular))
                .foregroundStyle(DS.text)
            Spacer(minLength: 0)
            Toggle(isOn: .constant(on)) { EmptyView() }
                .toggleStyle(.dsSwitch)
                .scaleEffect(0.75)
                .frame(width: 30, height: 18)
                .allowsHitTesting(false)
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 6)
        .background {
            if highlight {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(DS.brand, lineWidth: 2)
                    .opacity(pulse ? 1 : 0.25)
            }
        }
    }
}

// MARK: - 5. Try it

private struct TryPage: View {
    @ObservedObject var model: OnboardingModel
    @ObservedObject var state: AppState
    @ObservedObject var store: ModelStore
    @State private var pressed = false

    var body: some View {
        PageBody {
            PageHeader(symbol: "waveform", color: 0xFF9F0A, title: "Try it",
                       subtitle: "Press and hold the button (or \(state.shortcut.display)), say a sentence, then let go.")
            VStack(spacing: 16) {
                holdButton
                if let why = blocked {
                    StatusLine(kind: .warning, text: why)
                }
                ScrollView {
                    Group {
                        if model.tryText.isEmpty {
                            Text("Your words appear here.").foregroundStyle(DS.textTertiary)
                        } else {
                            Text(model.tryText).foregroundStyle(DS.text).textSelection(.enabled)
                        }
                    }
                    .font(.system(size: 14.5))
                    .lineSpacing(4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(EdgeInsets(top: 14, leading: 16, bottom: 14, trailing: 16))
                }
                .frame(height: 130)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(DS.field))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(DS.separator, lineWidth: 0.5))
                if let r = model.tryResult {
                    Text("\(r.words) \(r.words == 1 ? "word" : "words") in \(String(format: "%.1f", r.seconds)) s · \(r.model) on this Mac")
                        .font(.system(size: 12)).foregroundStyle(DS.textSecondary)
                }
            }
            .frame(maxWidth: .infinity)
            Spacer(minLength: 0)
        }
    }

    /// Why the button can't record yet, if it can't.
    private var blocked: String? {
        if state.microphone != .authorized { return "Allow the microphone first (go back one or two steps)." }
        let m = state.model
        if !store.isInstalled(m) {
            if let d = store.state(m), case .downloading = d { return "\(m.shortName) is still downloading: \(d.percent) %." }
            return "No model yet: download one on the model page."
        }
        if state.preparing.contains(m.id) { return "Preparing \(m.shortName) for this Mac… one moment." }
        return nil
    }

    private var holdButton: some View {
        let listening = state.isRecording
        let writing = state.phase == .writing
        return HStack(spacing: 10) {
            if listening {
                LiveBars(level: state.level)
                Text("Listening… let go to insert")
            } else if writing {
                DSSpinner()
                Text("Writing it down…")
            } else {
                Image(systemName: "mic.fill").font(.system(size: 16, weight: .semibold))
                Text("Hold to talk")
            }
        }
        .font(.system(size: 15, weight: .semibold))
        .foregroundStyle(DS.onAccent)
        .frame(width: 280, height: 56)
        .background(Capsule().fill(listening ? AnyShapeStyle(DS.hud) : AnyShapeStyle(DS.brandGradient)))
        .shadow(color: DS.brand.opacity(0.5), radius: 10, x: 0, y: 8)
        .opacity(blocked == nil ? 1 : 0.45)
        .contentShape(Capsule())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { _ in
                guard !pressed, blocked == nil else { return }
                pressed = true
                model.actions.tryStart()
            }
            .onEnded { _ in
                guard pressed else { return }
                pressed = false
                model.actions.tryStop()
            })
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(listening ? "Listening, release to insert" : "Hold to talk")
        .accessibilityAddTraits(.isButton)
    }
}

/// 16 white bars that follow the microphone level (the Try it button while listening).
private struct LiveBars: View {
    let level: Double

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.09, paused: DS.Motion.reduceMotion)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            HStack(spacing: 2) {
                ForEach(0..<16, id: \.self) { i in
                    let wobble = (sin(t * 9 + Double(i) * 1.7) + 1) / 2
                    Capsule().fill(DS.onAccent)
                        .frame(width: 3, height: 4 + 16 * max(0.1, min(1, level)) * (0.4 + 0.6 * wobble))
                }
            }
            .frame(height: 22)
        }
        .accessibilityHidden(true)
    }
}

// MARK: - 6. Done

private struct DonePage: View {
    @ObservedObject var model: OnboardingModel
    @ObservedObject var state: AppState
    @ObservedObject var store: ModelStore
    @AppStorage(Prefs.Key.sounds) private var sounds = true

    var body: some View {
        PageBody {
            PageHeader(symbol: "checkmark", color: 0x30B850, title: "You're all set",
                       subtitle: "Meboki Voice lives in the menu bar. " + (state.keyMode == .hold
                           ? "Hold \(state.shortcut.display) in any app to talk."
                           : "Press \(state.shortcut.display) in any app to start talking, and again to stop."))
            if !missing.isEmpty {
                Box(padding: 0) {
                    VStack(spacing: 0) {
                        ForEach(missing.indices, id: \.self) { i in
                            if i > 0 { SettingsDivider() }
                            missing[i]
                        }
                    }
                }
                .padding(.bottom, 16)
            }
            Box(padding: 0) {
                VStack(spacing: 0) {
                    SettingsRow("Dictation shortcut", subtitle: state.keyMode == .hold ? "Hold to talk; change it in Settings" : "Press to start and stop; change it in Settings") {
                        HStack(spacing: 3) { ForEach(state.shortcut.glyphs, id: \.self) { Kbd($0) } }
                    }
                    SettingsDivider()
                    SettingsRow("Launch at login") {
                        SettingsSwitch(isOn: launchBinding, label: "Launch at login")
                    }
                    SettingsDivider()
                    SettingsRow("Sounds when listening starts and stops") {
                        SettingsSwitch(isOn: $sounds, label: "Sounds")
                    }
                }
            }
            licenceBox.padding(.top, 16)
            Spacer(minLength: 0)
            SettingsFootnote(symbol: "gearshape", text: "Everything else is in Settings: language, models, microphone.") {
                Button("Open Settings") { model.actions.openSettings(.general) }.buttonStyle(.dsLinkStrong)
            }
        }
        .onAppear { model.actions.doneShown() }
    }

    @ObservedObject private var licence = LicenceManager.shared

    /// The trial, the licence, or the end of the trial (a guide opened again later).
    private var licenceBox: some View {
        Box(padding: 0) {
            switch licence.entitlement {
            case .licensed(let info):
                SettingsRow(String(localized: "Licensed to \(info.email)"), subtitle: String(localized: "Thanks for supporting Meboki Voice.")) {
                    Image(systemName: "checkmark.seal.fill").font(.system(size: 17)).foregroundStyle(DS.ok)
                }
            case .trial:
                SettingsRow(String(localized: "Free for 7 days of dictation"),
                            subtitle: String(localized: "Only days you dictate count. After that, Meboki Voice needs a licence. No account, no card.")) {
                    Button("I Have a Key") { model.actions.openSettings(.licence) }.buttonStyle(.ds(.secondary, small: true))
                }
            case .locked:
                SettingsRow(String(localized: "Trial ended"), subtitle: String(localized: "Dictation needs a licence.")) {
                    Button("See Licence") { model.actions.openSettings(.licence) }.buttonStyle(.ds(.primary, small: true))
                }
            }
        }
    }

    /// Rows for what still keeps dictation from working.
    private var missing: [AnyView] {
        var rows: [AnyView] = []
        if !state.accessibilityGranted {
            rows.append(AnyView(SettingsRow("Accessibility access is off", subtitle: "Without it the text can't go into other apps") {
                Button("Allow…") { model.go(.access) }.buttonStyle(.ds(.primary, small: true))
            }))
        }
        if state.microphone != .authorized {
            rows.append(AnyView(SettingsRow("The microphone is off", subtitle: "Meboki Voice can't hear you without it") {
                Button("Allow…") { model.go(.microphone) }.buttonStyle(.ds(.primary, small: true))
            }))
        }
        let m = state.model
        if !store.isInstalled(m), store.state(m) == nil || { if case .failed = store.state(m)! { true } else { false } }() {
            rows.append(AnyView(SettingsRow("No model yet", subtitle: "Dictation needs a downloaded speech model") {
                Button("Choose…") { model.go(.model) }.buttonStyle(.ds(.primary, small: true))
            }))
        }
        if state.shortcut.isFn, state.globeAction != 0 {
            rows.append(AnyView(SettingsRow("macOS also uses the 🌐 key", subtitle: "Set “Press 🌐 key to” to Do Nothing in Keyboard settings") {
                Button("Keyboard Settings…") { model.actions.openKeyboardSettings() }.buttonStyle(.ds(.secondary, small: true))
            }))
        }
        return rows
    }

    private var launchBinding: Binding<Bool> {
        Binding(get: { model.launchAtLogin }, set: { on in
            if let error = model.actions.setLaunchAtLogin(on) { model.showMessage(.warning, error) } else { model.launchAtLogin = on }
        })
    }
}
