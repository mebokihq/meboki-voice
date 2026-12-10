import AppKit
import MebokiVoiceCore
import SwiftUI

/// Settings › History (design_code.md §5.2, canvas › Settings › History): Keep dictations, then the saved
/// dictations by day, each with play / pause, waveform, clock, text, "App · 14:08 · 17 words", Copy and delete.
/// The search field sits in the pane's title row (`HistorySearchField`, `SettingsModel.historyQuery`).
struct HistoryPane: View {
    @ObservedObject var model: SettingsModel
    @ObservedObject var history: HistoryStore
    @StateObject private var player = HistoryPlayer()
    @AppStorage(Prefs.Key.historyKeep) private var keepRaw = HistoryKeep.default.rawValue
    @AppStorage(Prefs.Key.keyMode) private var keyMode = KeyMode.hold.rawValue
    @State private var copiedID: UUID?

    private var keep: HistoryKeep { HistoryKeep(rawValue: keepRaw) ?? .default }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsGroup {
                SettingsRow("Keep dictations", subtitle: keepSubtitle) {
                    DSSegmented(selection: Binding(get: { keep }, set: { model.actions.setHistoryKeep($0) }),
                                options: HistoryKeep.allCases.map { ($0, $0.title) })
                        .environment(\.dsSegmentedCompact, true)
                }
            }

            let found = History.search(history.entries, model.historyQuery)
            if history.entries.isEmpty {
                if keep.saves {
                    emptyState("No dictations yet", "\(verb) \(Prefs.shortcut.display) in any app and talk. It shows up here.")
                } else {
                    emptyState("History is off", "Nothing is saved after the text goes in.")
                }
            } else if found.isEmpty {
                emptyState("Nothing matches “\(model.historyQuery.trimmingCharacters(in: .whitespaces))”", "Try another word.")
            } else {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(History.byDay(found), id: \.day) { day in
                        dayHeader(day)
                        SettingsGroup {
                            ForEach(Array(day.entries.enumerated()), id: \.element.id) { i, e in
                                if i > 0 { SettingsDivider() }
                                HistoryRow(entry: e, audio: history.audioURL(e), player: player,
                                           copied: copiedID == e.id,
                                           copy: { copy(e) },
                                           delete: {
                                               if player.currentID == e.id { player.stop() }
                                               model.actions.deleteEntry(e.id)
                                           })
                            }
                        }
                    }
                }
            }

            SettingsFootnote(symbol: "lock.fill", text: "Stays on this Mac. Copy puts the text on the clipboard.") {
                if !history.entries.isEmpty {
                    Button("Clear all…") {
                        player.stop()
                        model.actions.clearHistory()
                    }
                    .buttonStyle(.ds(.secondary, small: true))
                }
            }
        }
        .onDisappear { player.stop() }
    }

    private var verb: String { keyMode == KeyMode.toggle.rawValue ? "Press" : "Hold" }

    private var keepSubtitle: String {
        switch keep {
        case .off: return "Nothing is saved after the text goes in"
        case .forever: return "Audio and text, on this Mac only, until you delete them"
        default: return "Audio and text, on this Mac only. Older ones are deleted."
        }
    }

    private func dayHeader(_ day: History.Day) -> some View {
        HStack {
            Text(History.dayTitle(day.day)).font(.system(size: 12, weight: .semibold)).foregroundStyle(DS.textSecondary)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            Text(History.countTitle(day.entries.count)).font(DS.Font.caption).foregroundStyle(DS.textTertiary)
        }
        .padding(EdgeInsets(top: 18, leading: 12, bottom: 6, trailing: 12))
    }

    private func emptyState(_ title: String, _ line: String) -> some View {
        VStack(spacing: 4) {
            Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(DS.text)
            Text(line).font(.system(size: 12.5)).foregroundStyle(DS.textSecondary).multilineTextAlignment(.center)
        }
        .padding(.vertical, 40)
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity)
    }

    private func copy(_ e: HistoryEntry) {
        model.actions.copy(e.text)
        copiedID = e.id
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { if copiedID == e.id { copiedID = nil } }
    }
}

/// One saved dictation.
private struct HistoryRow: View {
    let entry: HistoryEntry
    let audio: URL?
    @ObservedObject var player: HistoryPlayer
    let copied: Bool
    let copy: () -> Void
    let delete: () -> Void

    private var isCurrent: Bool { player.currentID == entry.id }
    private var playing: Bool { isCurrent && player.isPlaying }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            playButton
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    HistoryWaveform(bars: entry.bars,
                                    progress: isCurrent && entry.seconds > 0 ? player.position / entry.seconds : 0)
                    Text("\(History.clock(isCurrent ? player.position : 0)) / \(History.clock(entry.seconds))")
                        .font(DS.Font.caption.monospacedDigit()).foregroundStyle(DS.textSecondary)
                }
                .frame(height: 30)
                Text(entry.text)
                    .font(DS.Font.body).foregroundStyle(DS.text)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Text(meta).font(DS.Font.caption).foregroundStyle(DS.textSecondary)
                    Spacer(minLength: 0)
                    Button { copy() } label: {
                        Text(copied ? "Copied" : "Copy").foregroundStyle(copied ? DS.ok : DS.text)
                    }
                    .buttonStyle(.ds(.secondary, small: true))
                    .accessibilityLabel(copied ? "Copied" : "Copy the text")
                    Button(action: delete) {
                        Image(systemName: "trash").font(.system(size: 12, weight: .medium))
                    }
                    .buttonStyle(.ds(.ghost, small: true))
                    .help("Delete this dictation and its recording")
                    .accessibilityLabel("Delete this dictation")
                }
            }
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 14)
        .accessibilityElement(children: .contain)
    }

    private var playButton: some View {
        Button {
            if let audio { player.toggle(entry.id, url: audio) }
        } label: {
            Circle()
                .fill(playing ? AnyShapeStyle(DS.brandGradient) : AnyShapeStyle(DS.control))
                .frame(width: 30, height: 30)
                .overlay(Image(systemName: playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(playing ? DS.onAccent : DS.text)
                    .offset(x: playing ? 0 : 1))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(audio == nil)
        .opacity(audio == nil ? 0.4 : 1)
        .help(audio == nil ? "The recording isn't on this Mac" : playing ? "Pause" : "Play the recording")
        .accessibilityLabel(playing ? "Pause" : "Play the recording")
    }

    /// "Mail · 14:08 · 17 words".
    private var meta: String {
        let time = entry.date.formatted(date: .omitted, time: .shortened)
        let words = entry.words == 1 ? "1 word" : "\(entry.words) words"
        return [entry.appName, time, words].compactMap { $0 }.joined(separator: " · ")
    }
}

/// 44 bars 2.5 pt wide; the played part in brand.
struct HistoryWaveform: View {
    let bars: [Float]
    let progress: Double

    var body: some View {
        let list = bars.isEmpty ? Array(repeating: Float(0), count: 44) : bars
        HStack(alignment: .center, spacing: 1.5) {
            ForEach(list.indices, id: \.self) { i in
                let played = Double(i) / Double(list.count) < progress
                Capsule()
                    .fill(played ? DS.brand : DS.textTertiary)
                    .frame(width: 2.5, height: 3 + CGFloat(list[i]) * 19)
            }
        }
        .frame(height: 22)
        .accessibilityHidden(true)
    }
}

/// Search field in the History title row: 190 × 28.
struct HistorySearchField: View {
    @Binding var text: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(DS.textSecondary)
            TextField("Search dictations", text: $text)
                .textFieldStyle(.plain)
                .font(DS.Font.body)
                .foregroundStyle(DS.text)
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(DS.textTertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 9)
        .frame(width: 190, height: 28)
        .background {
            let shape = RoundedRectangle(cornerRadius: DS.Radius.field, style: .continuous)
            shape.fill(DS.field).overlay(shape.strokeBorder(DS.separator, lineWidth: 0.5))
        }
    }
}
