import AppKit
import MebokiVoiceCore
import SwiftUI

/// Settings › Microphone (design_code.md §5.4).
struct MicrophonePane: View {
    @ObservedObject var model: SettingsModel
    @AppStorage(Prefs.Key.inputDevice) private var deviceUID = ""
    @AppStorage(Prefs.Key.stopAfterSilence) private var silence = 0.0
    @AppStorage(Prefs.Key.maxSeconds) private var maxSeconds = 300.0
    @State private var devices = AudioDevices.inputs()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsGroupHeader("Input", first: true)
            SettingsGroup {
                SettingsRow("Microphone", subtitle: deviceSubtitle) {
                    SettingsPopUp(selection: $deviceUID, options: options, label: "Microphone")
                }
                SettingsDivider()
                SettingsRow("Input level", subtitle: "Press Test and say something") {
                    HStack(spacing: 10) {
                        LevelBars(level: model.micLevel, count: 24, width: 4, height: 14)
                        Button(model.micTesting ? "Stop" : "Test") { model.actions.micTest(!model.micTesting) }
                            .buttonStyle(.ds(.secondary, small: true))
                    }
                }
            }

            SettingsGroupHeader("While dictating")
            SettingsGroup {
                SettingsLaterRow(title: "Lower other audio", subtitle: "Music and videos get quieter while you talk")
                SettingsDivider()
                SettingsRow("Stop after silence", subtitle: "In Toggle mode, stops listening when you go quiet") {
                    DSSegmented(selection: $silence, options: [(0, "Off"), (2, "2 s"), (5, "5 s")])
                }
                SettingsDivider()
                SettingsRow("Longest dictation", subtitle: "Stops and inserts what it heard after this") {
                    DSSegmented(selection: $maxSeconds, options: [(120, "2 min"), (300, "5 min"), (900, "15 min")])
                }
            }
        }
        .onAppear { devices = AudioDevices.inputs() }
        .onDisappear { if model.micTesting { model.actions.micTest(false) } }
    }

    private var options: [(value: String, title: String)] {
        let def = AudioDevices.defaultInput.map { "System Default (\($0.name))" } ?? "System Default"
        return [("", def)] + devices.map { ($0.uid, $0.name) }
    }

    private var deviceSubtitle: String {
        if !deviceUID.isEmpty, !devices.contains(where: { $0.uid == deviceUID }) {
            return "The picked microphone isn't connected; using the default"
        }
        return "Follows the system setting unless you pick one"
    }
}

/// Level bars: `ok` up to the level, the top sixth `catPunctuation`, `control2` above it.
struct LevelBars: View {
    let level: Double
    let count: Int
    let width: CGFloat
    let height: CGFloat

    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<count, id: \.self) { i in
                let on = Double(i) / Double(count) < level
                RoundedRectangle(cornerRadius: 2)
                    .fill(on ? (i >= count - count / 6 ? DS.catPunctuation : DS.ok) : DS.control2)
                    .frame(width: width, height: height)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Input level")
        .accessibilityValue("\(Int(level * 100)) percent")
    }
}

/// Settings › Privacy (design_code.md §5.6).
struct PrivacyPane: View {
    @ObservedObject var model: SettingsModel
    @AppStorage(Prefs.Key.log) private var log = false
    @AppStorage(Prefs.Key.historyKeep) private var keepRaw = HistoryKeep.default.rawValue
    @ObservedObject private var updates = UpdateController.shared
    @AppStorage(Prefs.Key.timeSaved) private var savedRaw: Data?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                Circle()
                    .fill(LinearGradient(colors: [Color(nsColor: .hex(0x5EE08A)), Color(nsColor: .hex(0x22B14C))],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 52, height: 52)
                    .overlay(Image(systemName: "lock.fill").font(.system(size: 21, weight: .semibold)).foregroundStyle(.white))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Your voice never leaves this Mac").font(.system(size: 16, weight: .semibold)).foregroundStyle(DS.text)
                    Text("The speech model runs locally. No account, no analytics, no cloud.")
                        .font(.system(size: 12.5)).foregroundStyle(DS.textSecondary)
                }
                Spacer(minLength: 0)
            }
            .padding(18)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(
                LinearGradient(colors: [DS.ok.opacity(0.16), Color(nsColor: .hex(0x007AFF)).opacity(0.12)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)))
            .accessibilityElement(children: .combine)

            SettingsGroup {
                SettingsRow("Audio sent to the internet") { Pill("Never", kind: .success) }
                SettingsDivider()
                SettingsRow("Recordings and text", subtitle: recordingsSubtitle) {
                    HStack(spacing: 8) {
                        Pill(keep.privacyPill)
                        Button("History…") { model.pane = .history }.buttonStyle(.ds(.secondary, small: true))
                    }
                }
                SettingsDivider()
                SettingsRow("Model downloads", subtitle: "Pinned Hugging Face files, checked with SHA-256") {
                    Pill("huggingface.co")
                }
                // Official builds only: a build from source has no updater.
                if LicenceManager.shared.licence != nil {
                    SettingsDivider()
                    SettingsRow("Licence check", subtitle: "With a licence, Meboki Voice downloads the public list of refunded keys from meboki.com once a day. Nothing about you or your key is sent.") {
                        Pill("meboki.com")
                    }
                }
                if updates.isEnabled {
                    SettingsDivider()
                    SettingsRow("Updates", subtitle: UpdateText.privacyDetail(automaticChecks: updates.automaticChecks)) {
                        Pill("meboki.com")
                    }
                }
                SettingsDivider()
                SettingsRow("Time saved", subtitle: timeSavedSubtitle) {
                    Button("Reset") { Prefs.timeSaved = TimeSaved() }
                        .buttonStyle(.ds(.secondary, small: true))
                        .disabled(TimeSaved.decode(savedRaw).words == 0)
                }
                SettingsDivider()
                SettingsRow(leading: {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Logs").font(DS.Font.bodyMedium).foregroundStyle(DS.text)
                        Text("~/Library/Logs/Meboki Voice/").font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(DS.textSecondary)
                        Text(Self.isDebug ? "Always on in development builds" : "Timings and word counts, never what you said")
                            .font(DS.Font.caption).foregroundStyle(DS.textSecondary)
                    }
                }, control: {
                    HStack(spacing: 8) {
                        if Log.isOn { Button("Show Logs") { model.actions.showLogs() }.buttonStyle(.dsLink) }
                        SettingsSwitch(isOn: Self.isDebug ? .constant(true) : $log, label: "Logs")
                            .disabled(Self.isDebug)
                    }
                })
            }
        }
    }

    private var keep: HistoryKeep { HistoryKeep(rawValue: keepRaw) ?? .default }

    /// Settings › Privacy › Time saved: what is kept for the count, and the count itself.
    private var timeSavedSubtitle: String {
        let t = TimeSaved.decode(savedRaw)
        let what = String(localized: "Word count and speaking time only, on this Mac")
        return t.words == 0 ? what : "\(TimeSaved.format(seconds: t.savedSeconds)) · \(t.words.formatted()) words. \(what)"
    }

    private var recordingsSubtitle: String {
        switch keep {
        case .off: return "Held in memory while the model listens, then thrown away"
        case .forever: return "Saved on this Mac for History, until you delete them"
        default: return "Saved on this Mac for History, then deleted"
        }
    }

    static var isDebug: Bool {
        #if DEBUG
        true
        #else
        false
        #endif
    }
}

/// Settings › About (design_code.md §5.7).
struct AboutPane: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        VStack(spacing: 0) {
            VoiceAppIcon(size: 90)
            Text("Meboki Voice").font(DS.Font.aboutTitle).foregroundStyle(DS.text).padding(.top, 14)
            Text("Talk, and your words appear. Nothing leaves your Mac.")
                .font(DS.Font.aboutTagline).foregroundStyle(DS.textSecondary).padding(.top, 4)
            HStack(spacing: 8) {
                chip(Self.versionText)
                chip("Open source · GPL-3.0")
            }
            .padding(.top, 14)
            Button(licenceLine) { model.pane = .licence }
                .buttonStyle(.dsLink)
                .padding(.top, 8)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                card("Source code", "Read it, build it, improve it") {
                    NSWorkspace.shared.open(URL(string: "https://github.com/mebokihq/meboki-voice")!)
                }
                card("Report an issue", "A person reads every email") {
                    NSWorkspace.shared.open(URL(string: "mailto:support@meboki.com?subject=Meboki%20Voice%20\(Self.version)")!)
                }
                card("Meboki", "Grammar checks, same privacy") {
                    NSWorkspace.shared.open(URL(string: "https://meboki.com")!)
                }
                card("Welcome Guide", "Take the short tour again") { model.actions.showWelcome() }
            }
            .frame(maxWidth: 448)
            .padding(.top, 20)
            Text("Acknowledgements").font(.system(size: 12, weight: .semibold)).foregroundStyle(DS.textSecondary)
                .padding(.top, 20)
            Text("Parakeet TDT 0.6B v3 by NVIDIA, CC-BY-4.0 · Parakeet Ultra by Moondream, CC-BY-4.0 · Whisper by OpenAI, MIT · FluidAudio by FluidInference, Apache-2.0 · WhisperKit by Argmax, MIT · Sparkle, MIT")
                .font(DS.Font.caption).foregroundStyle(DS.textSecondary).multilineTextAlignment(.center)
                .frame(maxWidth: 448).padding(.top, 4)
            Text("Open source · Local models · No account · No tracking")
                .font(.system(size: 12)).foregroundStyle(DS.textTertiary).padding(.top, 22)
        }
        .padding(.top, 46)
        .padding(.horizontal, 26)
        .padding(.bottom, 24)
        .frame(maxWidth: .infinity)
    }

    @ObservedObject private var licence = LicenceManager.shared

    /// "Licensed to …", "Trial · 4 days left", "Trial ended".
    private var licenceLine: String {
        switch licence.entitlement {
        case .licensed(let info): String(localized: "Licensed to \(info.email)")
        case .trial: licence.isLastTrialDay ? String(localized: "Trial · last day")
            : String(localized: "Trial · \(licence.trialDaysLeft) days left")
        case .locked(let r): r == .trialEnded ? String(localized: "Trial ended") : String(localized: "Licence no longer valid")
        }
    }

    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.0"
    }

    static var versionText: String {
        let commit = Bundle.main.object(forInfoDictionaryKey: "MebokiVoiceCommit") as? String
        return "Version \(version)" + (commit.map { " (\($0))" } ?? "")
    }

    private func chip(_ text: String) -> some View {
        Text(text).font(.system(size: 12)).foregroundStyle(DS.textSecondary)
            .padding(.vertical, 4).padding(.horizontal, 10)
            .background(Capsule().fill(DS.control))
    }

    private func card(_ title: String, _ line: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(DS.Font.bodySemibold).foregroundStyle(DS.text)
                Text(line).font(DS.Font.caption).foregroundStyle(DS.textSecondary)
            }
            .padding(.vertical, 10)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            .background {
                let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
                shape.fill(DS.field).overlay(shape.strokeBorder(DS.separator, lineWidth: 0.5))
            }
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}
