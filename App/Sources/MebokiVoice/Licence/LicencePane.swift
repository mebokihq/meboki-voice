// Adapted from mebokihq/meboki (App/Sources/Meboki/Settings/Panes/LicencePane.swift): no free mode, so no
// "What a licence adds" or reminders; a locked card in place of the free-mode one.
import AppKit
import MebokiVoiceCore
import SwiftUI

/// Settings › Licence: the status card (trial meter, trial ended, licensed), then by state: buy and the key
/// field, or the key and Remove Licence…
/// Everything is checked on this Mac; "Buy a Licence" only opens the browser.
struct LicencePane: View {
    @ObservedObject var model: SettingsModel
    @ObservedObject var licence: LicenceManager
    @State private var confirmRemove = false
    @AppStorage(Prefs.Key.timeSaved) private var savedRaw: Data?

    /// Time saved by dictating, when it is big enough to show (TimeSaved.showFromSeconds).
    private var saved: TimeSaved? {
        let t = TimeSaved.decode(savedRaw)
        return t.shows ? t : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            statusCard.padding(.bottom, 6)
            if let info = licence.licence {
                licensedGroups(info)
                if !model.licenceKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    replaceGroup
                }
            } else {
                getGroups
            }
            SettingsFootnote(symbol: "lock", text: "The key is checked on this Mac. No account, nothing is sent.")
            HStack(spacing: 6) {
                Image(systemName: "arrow.uturn.backward").font(.system(size: 13))
                Text("Refunds within 14 days:")
                Button(LicenceManager.supportEmail) { Self.openMail() }.buttonStyle(.dsLink).padding(.leading, -6)
                Spacer(minLength: 0)
            }
            .font(.system(size: 12))
            .foregroundStyle(DS.textSecondary)
            .padding(EdgeInsets(top: 8, leading: 4, bottom: 0, trailing: 0))
        }
        .alert("Remove the licence from this Mac?", isPresented: $confirmRemove) {
            Button("Remove", role: .destructive) {
                licence.removeLicence()
                model.showToast(.info, String(localized: "Licence removed from this Mac"))
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Dictation stops on this Mac until you add a key again. Keep your key to use it again.")
        }
    }

    // MARK: Status card

    @ViewBuilder private var statusCard: some View {
        switch licence.entitlement {
        case .licensed(let info): licensedCard(info)
        case .trial: trialCard
        case .locked(let reason): lockedCard(reason)
        }
    }

    /// Padding 18, radius 16, a tinted gradient and a 52 pt badge (like the Privacy hero).
    private func card<Extra: View>(symbol: String, badge: [Color], tint: Color, title: String, line: String,
                                   note: String? = nil, @ViewBuilder extra: () -> Extra) -> some View {
        HStack(spacing: 16) {
            Circle()
                .fill(LinearGradient(colors: badge, startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(Image(systemName: symbol).font(.system(size: 22, weight: .semibold)).foregroundStyle(DS.onAccent))
                .frame(width: 52, height: 52)
                .shadow(color: tint.opacity(0.5), radius: 8, x: 0, y: 8)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 16, weight: .semibold)).foregroundStyle(DS.text)
                extra()
                Text(line)
                    .font(DS.Font.link)
                    .foregroundStyle(DS.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let note {
                    HStack(spacing: 6) {
                        Image(systemName: "clock.arrow.circlepath").font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(LinearGradient(colors: [DS.brand2, DS.brand], startPoint: .leading, endPoint: .trailing))
                        Text(note).font(DS.Font.bodySemibold).foregroundStyle(DS.text)
                    }
                    .padding(.top, 2)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(18)
        .background(RoundedRectangle(cornerRadius: DS.Radius.tile, style: .continuous)
            .fill(LinearGradient(colors: [tint.opacity(0.16), tint.opacity(0.07)],
                                 startPoint: .topLeading, endPoint: .bottomTrailing)))
        .accessibilityElement(children: .combine)
    }

    private var trialCard: some View {
        let used = licence.trialDaysUsed
        let line: String
        if licence.isLastTrialDay {
            line = String(localized: "Last day · dictation stays on until midnight")
        } else if used == 0 {
            line = String(localized: "\(licence.trialDaysLeft) days left · starts with your first dictation")
        } else {
            let n = licence.trialDaysLeft
            line = n == 1 ? String(localized: "\(n) day left · only days you dictate count")
                : String(localized: "\(n) days left · only days you dictate count")
        }
        return card(symbol: "sparkles", badge: [DS.brand2, DS.brand], tint: DS.brand, title: String(localized: "Full trial"), line: line,
                    note: saved.map { String(localized: "\($0.formatted) saved so far") }) {
            TrialMeter(used: used)
        }
    }

    private func lockedCard(_ reason: LockReason) -> some View {
        let bad = reason != .trialEnded
        let line = bad ? String(localized: "\(reason.message)\nDictation is paused. History, Paste last and Settings still work.")
            : String(localized: "Dictation is paused. History, Paste last and Settings still work.")
        return card(symbol: bad ? "exclamationmark.triangle.fill" : "lock.fill",
                    badge: bad ? [Color(nsColor: .hex(0xFF8A80)), DS.catSpelling]
                               : [Color(nsColor: .hex(0xA3A3AB)), Color(nsColor: .hex(0x636366))],
                    tint: bad ? DS.catSpelling : DS.textSecondary,
                    title: bad ? String(localized: "Licence no longer valid") : String(localized: "Trial ended"), line: line,
                    note: bad ? nil : saved.map { String(localized: "You saved \($0.formatted) with Meboki Voice") }) {
            EmptyView()
        }
    }

    private func licensedCard(_ info: LicenceInfo) -> some View {
        let date = Self.format(info.issued)
        var line = info.seats == 1 ? String(localized: "\(info.seats) Mac · since \(date)")
            : String(localized: "\(info.seats) Macs · since \(date)")
        if let exp = info.expires { line += String(localized: " · valid until \(Self.format(exp))") }
        if info.sandbox { line += String(localized: " · test purchase, works only in development builds") }
        return card(symbol: "checkmark.seal.fill", badge: [Color(nsColor: .hex(0x5EE08A)), DS.ok], tint: DS.ok,
                    title: String(localized: "Licensed to \(info.email)"), line: line,
                    note: saved.map { String(localized: "Meboki Voice has saved you \($0.formatted) on this Mac") }) { EmptyView() }
    }

    private static func format(_ date: Date) -> String {
        date.formatted(.dateTime.month(.abbreviated).day().year())
    }

    // MARK: Not licensed

    @ViewBuilder private var getGroups: some View {
        SettingsGroupHeader("Get a licence")
        SettingsGroup {
            SettingsRow("Keep dictating", subtitle: "One payment. No subscription. Stays with you forever. The key arrives by email.") {
                Button("Buy a Licence") { NSWorkspace.shared.open(LicenceManager.buyURL(source: model.buySource ?? .settings)) }
                    .buttonStyle(.dsPrimary)
            }
        }
        SettingsGroupHeader("Have a key?")
        SettingsGroup { keyEntry }
        HStack {
            Spacer(minLength: 0)
            Button("Lost your key?") { NSWorkspace.shared.open(LicenceManager.lostKeyURL) }.buttonStyle(.dsLink)
        }
        .padding(.top, 4)
    }

    /// Key field, result line, Paste and Activate.
    private var keyEntry: some View {
        VStack(alignment: .leading, spacing: 10) {
            keyField
            HStack(spacing: 8) {
                resultLine
                Spacer(minLength: 0)
                Button("Paste") { paste() }.buttonStyle(.ds(.secondary, small: true))
                Button("Activate") { activate() }
                    .buttonStyle(.ds(.primary, small: true))
                    .disabled(model.licenceKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(14)
    }

    /// Shown while licensed only when a key waits in the field (a `meboki-voice://` link brought another one, or a
    /// failed replacement): Activate replaces the licence, Clear drops the draft.
    @ViewBuilder private var replaceGroup: some View {
        SettingsGroupHeader("Replace the licence")
        SettingsGroup { keyEntry }
        HStack {
            Spacer(minLength: 0)
            Button("Cancel") { model.licenceKeyDraft = ""; model.licenceError = nil; model.licenceNote = nil }
                .buttonStyle(.dsLink)
        }
        .padding(.top, 4)
    }

    /// Several lines are fine: mail clients wrap the key (the pasted text is cleaned before it is checked).
    private var keyField: some View {
        TextField("MEBOKI-VOICE-…", text: $model.licenceKeyDraft, axis: .vertical)
            .textFieldStyle(.plain)
            .font(.system(size: 12, design: .monospaced))
            .foregroundStyle(DS.text)
            .lineLimit(3...3)
            .autocorrectionDisabled()
            .onSubmit { activate() }
            .padding(.vertical, 8)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(KeyFieldBackground(recording: false))
            .onChange(of: model.licenceKeyDraft) { _, _ in model.licenceError = nil }
            .accessibilityLabel("Licence key")
    }

    @ViewBuilder private var resultLine: some View {
        if let error = model.licenceError {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Image(systemName: "exclamationmark.circle.fill").font(.system(size: 11))
                Text(error).fixedSize(horizontal: false, vertical: true)
            }
            .font(DS.Font.caption)
            .foregroundStyle(DS.catSpelling)
            .accessibilityElement(children: .combine)
        } else if let note = model.licenceNote {
            Text(note)
                .font(DS.Font.caption)
                .foregroundStyle(DS.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func paste() {
        guard let text = NSPasteboard.general.string(forType: .string), !text.isEmpty else {
            NSSound.beep()
            return
        }
        model.licenceKeyDraft = text
    }

    private func activate() {
        let text = model.licenceKeyDraft
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        switch licence.activate(text) {
        case .success(let info):
            model.licenceKeyDraft = ""
            model.licenceError = nil
            model.licenceNote = nil
            model.showToast(.success, String(localized: "Licensed to \(info.email)"))
        case .failure(let error):
            model.licenceNote = nil
            model.licenceError = error.message
        }
    }

    // MARK: Licensed

    @ViewBuilder private func licensedGroups(_ info: LicenceInfo) -> some View {
        SettingsGroupHeader("Your licence")
        SettingsGroup {
            SettingsRow(leading: {
                SettingsLabel(title: String(localized: "Licence key"), subtitle: Self.truncated(info.key), monospacedSubtitle: true)
            }, control: {
                Button("Copy Key") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(info.key, forType: .string)
                    model.showToast(.success, String(localized: "Key copied"))
                }
                .buttonStyle(.ds(.secondary, small: true))
            })
            SettingsDivider()
            SettingsRow("Move to another Mac", subtitle: "Remove the licence from this Mac, then use the key there.") {
                Button("Remove Licence…") { confirmRemove = true }.buttonStyle(.ds(.secondary, small: true))
            }
        }
    }

    /// First and last characters of the key, joined by an ellipsis.
    private static func truncated(_ key: String) -> String {
        key.count > 28 ? "\(key.prefix(16))…\(key.suffix(8))" : key
    }

    private static func openMail() {
        if let url = URL(string: "mailto:\(LicenceManager.supportEmail)") { NSWorkspace.shared.open(url) }
    }
}

/// Seven segments, one per trial day; the days used are filled with the brand gradient.
private struct TrialMeter: View {
    let used: Int

    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<TrialClock.length, id: \.self) { i in
                Capsule()
                    .fill(i < used ? AnyShapeStyle(DS.brandGradientHorizontal) : AnyShapeStyle(DS.control2))
                    .frame(height: 8)
            }
        }
        .frame(maxWidth: 260)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(used) of \(TrialClock.length) trial days used")
    }
}
