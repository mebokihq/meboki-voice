import MebokiVoiceCore
import SwiftUI

/// Settings › General (design_code.md §5.1).
struct GeneralPane: View {
    @ObservedObject var model: SettingsModel
    @ObservedObject var state: AppState
    @AppStorage(Prefs.Key.keyMode) private var keyMode = KeyMode.hold.rawValue
    @AppStorage(Prefs.Key.language) private var language = ""
    @AppStorage(Prefs.Key.insertMode) private var insertMode = InsertMode.paste.rawValue
    @AppStorage(Prefs.Key.restoreClipboard) private var restoreClipboard = true
    @AppStorage(Prefs.Key.addSpaceAfter) private var addSpaceAfter = true
    @AppStorage(Prefs.Key.showInMenuBar) private var showInMenuBar = true
    @AppStorage(Prefs.Key.sounds) private var sounds = true
    @AppStorage(Prefs.Key.appearance) private var appearance = AppearanceMode.system.rawValue
    @AppStorage(Prefs.Key.showIsland) private var showIsland = true
    @AppStorage(Prefs.Key.liveText) private var liveText = false
    @ObservedObject private var updates = UpdateController.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsGroupHeader("Dictation", first: true)
            SettingsGroup {
                shortcutRow
                SettingsDivider()
                SettingsRow("How the key works",
                            subtitle: keyMode == KeyMode.hold.rawValue ? "Talk while the key is down; let go to insert"
                                : "Press once to start, again to stop and insert") {
                    DSSegmented(selection: $keyMode, options: [(KeyMode.hold.rawValue, "Hold to talk"),
                                                               (KeyMode.toggle.rawValue, "Toggle")])
                }
                SettingsDivider()
                SettingsRow("Spoken language", subtitle: state.model.languages == .apple
                                ? "Apple Speech writes one language; set the one you speak"
                                : "Auto-detect picks it from your first words") {
                    SettingsPopUp(selection: $language,
                                  options: [("", SpokenLanguage.autoTitle(for: state.model))] + SpokenLanguage.codes(for: state.model).map { ($0, SpokenLanguage.name($0)) },
                                  label: "Spoken language")
                }
                SettingsDivider()
                SettingsRow("Cancel dictation", subtitle: "Stops listening and inserts nothing") {
                    Kbd("Esc", font: .system(size: 12, weight: .medium))
                }
            }

            SettingsGroupHeader("Inserting text")
            SettingsGroup {
                SettingsRow("Insert by", subtitle: "Paste is instant. Typing works in apps that block paste.") {
                    DSSegmented(selection: $insertMode, options: [(InsertMode.paste.rawValue, "Paste"),
                                                                  (InsertMode.type.rawValue, "Type")])
                }
                SettingsDivider()
                SettingsRow("Restore clipboard", subtitle: "Puts back what you had copied after pasting") {
                    SettingsSwitch(isOn: $restoreClipboard, label: "Restore clipboard")
                }
                .opacity(insertMode == InsertMode.paste.rawValue ? 1 : 0.45)
                .disabled(insertMode != InsertMode.paste.rawValue)
                SettingsDivider()
                SettingsRow("Add a space after", subtitle: "So the next sentence doesn't stick to the last one") {
                    SettingsSwitch(isOn: $addSpaceAfter, label: "Add a space after")
                }
            }

            SettingsGroupHeader("App")
            SettingsGroup {
                SettingsRow("Launch at login") {
                    SettingsSwitch(isOn: Binding(get: { model.launchAtLogin }, set: { on in
                        if let error = model.actions.setLaunchAtLogin(on) {
                            model.showToast(.error, error)
                        } else {
                            model.launchAtLogin = on
                        }
                    }), label: "Launch at login")
                }
                SettingsDivider()
                SettingsRow("Appearance", subtitle: "System follows the light or dark setting of your Mac") {
                    DSSegmented(selection: $appearance, options: AppearanceMode.allCases.map { ($0.rawValue, $0.title) })
                }
                SettingsDivider()
                SettingsRow("Show in menu bar", subtitle: "When off, open Meboki Voice again to see Settings") {
                    SettingsSwitch(isOn: $showInMenuBar, label: "Show in menu bar")
                }
                SettingsDivider()
                SettingsRow("Sounds", subtitle: "A soft click when listening starts and stops") {
                    SettingsSwitch(isOn: $sounds, label: "Sounds")
                }
                SettingsDivider()
                SettingsRow("Show the island", subtitle: "The dark capsule under the menu bar while you talk") {
                    SettingsSwitch(isOn: $showIsland, label: "Show the island")
                }
                SettingsDivider()
                SettingsRow("Show words as you talk",
                            subtitle: "Live text in the island, written again every moment on this Mac. Uses more power") {
                    SettingsSwitch(isOn: $liveText, label: "Show words as you talk")
                        .disabled(!showIsland)
                }
            }

            // Official builds only: a build from source has no updater (from Meboki's General pane).
            if updates.isEnabled {
                SettingsGroupHeader("Updates")
                SettingsGroup {
                    SettingsRow(UpdateText.automaticChecks, subtitle: UpdateText.automaticChecksDetail) {
                        SettingsSwitch(isOn: $updates.automaticChecks, label: UpdateText.automaticChecks)
                    }
                    SettingsDivider()
                    SettingsRow(UpdateText.automaticInstall, subtitle: UpdateText.automaticInstallDetail) {
                        SettingsSwitch(isOn: $updates.automaticInstall, label: UpdateText.automaticInstall)
                            .disabled(!updates.automaticChecks)
                            .opacity(updates.automaticChecks ? 1 : 0.5)
                    }
                    SettingsDivider()
                    SettingsRow(updates.available.map(UpdateText.available) ?? "Version \(UpdateController.currentVersion)",
                                subtitle: UpdateText.lastChecked(updates.lastCheck)) {
                        Button(updates.available == nil ? "Check Now" : "Install…") { model.actions.showUpdate() }
                            .buttonStyle(.ds(updates.available == nil ? .secondary : .primary, small: true))
                            .disabled(!updates.canCheck)
                    }
                }
            }
        }
        .onAppear {
            // A language the model doesn't cover falls back to Auto.
            if !language.isEmpty, !state.model.languages.supports(language) { language = "" }
        }
    }

    private var shortcutRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            SettingsRow("Dictation shortcut", subtitle: "Hold it and talk. Click the field to record a new one.") {
                Button { model.recording.toggle() } label: {
                    KeyField(glyphs: state.shortcut.glyphs, recording: model.recording)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dictation shortcut, \(state.shortcut.display)")
                .accessibilityHint("Click, then press the new key")
            }
            if state.shortcut.isFn, state.globeAction != 0 {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(DS.catPunctuation)
                    Text("macOS also uses 🌐 for \(Self.globeName(state.globeAction)). Set “Press 🌐 key to” to Do Nothing.")
                        .font(DS.Font.caption)
                        .foregroundStyle(DS.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button("Keyboard Settings…") { SystemSettings.open(.keyboard) }
                        .buttonStyle(.dsLink)
                }
                .padding(EdgeInsets(top: 0, leading: 14, bottom: 10, trailing: 10))
            }
        }
    }

    static func globeName(_ action: Int) -> String {
        switch action {
        case 1: "Change Input Source"
        case 3: "Start Dictation"
        default: "Emoji & Symbols"
        }
    }
}
