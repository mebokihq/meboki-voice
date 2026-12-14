import MebokiVoiceCore
import MebokiVoiceEngines
import SwiftUI

/// How a catalog model is shown (design_code.md §5.3): glyph, scales and the stage-0 lines.
struct ModelLook {
    let initial: String
    let tagline: String
    let accuracy: Int
    let speed: Int
    let accuracyLine: String
    let speedLine: String
    var note: String?
    let maker: String

    static func of(_ m: SpeechModel) -> ModelLook {
        switch m.id {
        case Catalog.parakeetUltra.id:
            return ModelLook(initial: "U", tagline: "European · most accurate", accuracy: 5, speed: 5,
                             accuracyLine: "Fewest errors in German, Spanish, French",
                             speedLine: "0.09 s for 10 s of speech", maker: "Moondream")
        case Catalog.appleSpeech.id:
            return ModelLook(initial: "A", tagline: "Built into macOS", accuracy: 0, speed: 0,
                             accuracyLine: "Not measured yet", speedLine: "Not measured yet",
                             note: "Apple's on-device model. macOS keeps a language pack per language; it doesn't detect the language, so set the one you speak.",
                             maker: "Apple")
        case Catalog.whisperTurbo.id:
            return ModelLook(initial: "W", tagline: "99 languages · for the rest", accuracy: 4, speed: 2,
                             accuracyLine: "Best outside Europe's languages", speedLine: "0.8 s for 10 s of speech",
                             note: "Slower than Parakeet; use it for languages Parakeet doesn't cover.", maker: "OpenAI")
        default:
            return ModelLook(initial: "P", tagline: "European · fastest", accuracy: 4, speed: 5,
                             accuracyLine: "1.7 % word errors on clear English",
                             speedLine: "0.08 s for 10 s of speech", maker: "NVIDIA")
        }
    }

    static func languages(_ m: SpeechModel) -> String {
        switch m.languages {
        case .whisper99: "99 languages"
        case .apple: "\(m.languages.count) languages"
        case .english: "English"
        case .european25: "25 European languages"
        }
    }

    /// "483 MB", or "Built in" for Apple Speech.
    static func size(_ m: SpeechModel) -> String { m.isBuiltIn ? "Built in" : m.downloadSize }
}

/// Settings › Models (design_code.md §5.3).
struct ModelsPane: View {
    @ObservedObject var model: SettingsModel
    @ObservedObject var state: AppState
    @ObservedObject var store: ModelStore
    @AppStorage(Prefs.Key.idleUnloadMinutes) private var idleMinutes = 15

    private var inspected: SpeechModel { Catalog.model(id: model.inspectedModelID) ?? Catalog.recommended }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsGroupHeader("Speech model", first: true)
            SettingsGroup {
                ForEach(Array(Catalog.all.enumerated()), id: \.element.id) { i, m in
                    if i > 0 { SettingsDivider() }
                    row(m)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: DS.Radius.group, style: .continuous))

            SettingsGroupHeader("Details")
            SettingsGroup { details(inspected).padding(14) }

            SettingsFootnote(symbol: "checkmark.shield", text: "Models run on this Mac. Files come from pinned Hugging Face commits.") {
                Button("Show Models Folder") { model.actions.showModelsFolder() }.buttonStyle(.dsLinkStrong)
            }

            SettingsGroupHeader("Memory")
            SettingsGroup {
                SettingsRow("Unload when idle", subtitle: "Frees its memory; the next dictation loads it again") {
                    DSSegmented(selection: $idleMinutes, options: [(5, "5 min"), (15, "15 min"), (60, "1 hour"), (0, "Never")])
                }
            }
        }
    }

    // MARK: Status

    private enum Status: Equatable {
        case inUse, downloading(Int), paused(Int), checking, preparing, failed(String), downloaded, notDownloaded
        /// Apple Speech before macOS 26.
        case needsNewerMacOS

        var isFailed: Bool { if case .failed = self { true } else { false } }
    }

    private func status(_ m: SpeechModel) -> Status {
        if m.isBuiltIn, !AppleSpeech.canRun { return .needsNewerMacOS }
        switch store.state(m) {
        case .downloading(let w, let t)?: return .downloading(t > 0 ? Int(Double(w) / Double(t) * 100) : 0)
        case .paused?: return .paused(store.state(m)?.percent ?? 0)
        case .verifying?: return .checking
        case .failed(let why)?: return .failed(why)
        case nil: break
        }
        guard store.isInstalled(m) else { return .notDownloaded }
        if state.preparing.contains(m.id) { return .preparing }
        if m.id == state.model.id { return .inUse }
        return .downloaded
    }

    private func statusText(_ m: SpeechModel) -> (String, Color) {
        switch status(m) {
        case .inUse: return ("In use", DS.ok)
        case .downloading(let p): return ("Downloading \(p) %", DS.textSecondary)
        case .paused(let p): return ("Paused at \(p) %", DS.textSecondary)
        case .checking: return ("Checking…", DS.textSecondary)
        case .preparing: return ("Preparing…", DS.textSecondary)
        case .failed: return ("Failed", DS.catSpelling)
        case .downloaded: return ("Downloaded", DS.textSecondary)
        case .notDownloaded: return (m.isBuiltIn ? "Language pack not installed" : "\(m.downloadSize) download", DS.textSecondary)
        case .needsNewerMacOS: return (Catalog.appleSpeechOSReady ? "Not available on this Mac" : "Needs macOS 26", DS.textSecondary)
        }
    }

    // MARK: Rows

    private func row(_ m: SpeechModel) -> some View {
        let look = ModelLook.of(m)
        let selected = m.id == inspected.id
        let installed = store.isInstalled(m)
        let (text, color) = statusText(m)
        return Button { model.inspectedModelID = m.id } label: {
            HStack(spacing: 12) {
                RadioDot(isOn: m.id == state.model.id && installed).opacity(installed ? 1 : 0.35)
                ModelGlyph(modelID: m.id, initial: look.initial, size: 28)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(m.name).font(DS.Font.bodyMedium).foregroundStyle(DS.text).lineLimit(1).fixedSize()
                        if m == Catalog.recommended {
                            Text("Recommended").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(DS.brand)
                                .lineLimit(1).fixedSize()
                                .padding(.vertical, 1).padding(.horizontal, 7).background(Capsule().fill(DS.brandSoft))
                        }
                    }
                    (Text(look.tagline + " · ").foregroundColor(DS.textSecondary) + Text(text).foregroundColor(color))
                        .font(DS.Font.caption)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                HStack(spacing: 8) {
                    scale("ACC", look.accuracy, square: false)
                    scale("SPEED", look.speed, square: false)
                    scale("SIZE", ByteSize.sizeDots(m.downloadBytes), square: true)
                }
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold))
                    .foregroundStyle(selected ? DS.brand : DS.textTertiary)
            }
            .padding(.vertical, 9)
            .padding(.horizontal, 14)
            .frame(minHeight: 50)
            .background(selected ? DS.control : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(m.name), \(text). Accuracy \(look.accuracy) of 5, speed \(look.speed) of 5")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    private func scale(_ label: String, _ n: Int, square: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.system(size: 9, weight: .semibold)).foregroundStyle(DS.textSecondary)
            HStack(spacing: 2) {
                ForEach(1...5, id: \.self) { i in
                    if square {
                        RoundedRectangle(cornerRadius: 1).fill(i <= n ? DS.catPunctuation : DS.control2).frame(width: 6, height: 5)
                    } else {
                        Circle().fill(i <= n ? DS.text : DS.control2).frame(width: 5, height: 5)
                    }
                }
            }
        }
        .frame(width: 38, alignment: .leading)
    }

    // MARK: Details

    @ViewBuilder private func details(_ m: SpeechModel) -> some View {
        let look = ModelLook.of(m)
        let st = status(m)
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                ModelGlyph(modelID: m.id, initial: look.initial, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(m.name).font(.system(size: 15, weight: .semibold)).foregroundStyle(DS.text)
                        if m == Catalog.recommended { Pill("Recommended for your Mac", kind: .brand) }
                        if st == .inUse { Pill("In use", kind: .success) }
                        if st == .downloaded { Pill(m.isBuiltIn ? "Installed" : "Downloaded") }
                        if st == .needsNewerMacOS { Pill(statusText(m).0) }
                    }
                    (Text("\(ModelLook.languages(m)) · ").foregroundColor(DS.textSecondary)
                        + Text("\(look.maker) · \(m.licence)").foregroundColor(DS.brand))
                        .font(.system(size: 12))
                }
            }
            HStack(alignment: .top, spacing: 8) {
                tile("Accuracy", n: look.accuracy, line: look.accuracyLine, square: false)
                tile("Speed", n: look.speed, line: look.speedLine, square: false)
                tile("Download", n: ByteSize.sizeDots(m.downloadBytes),
                     line: m.isBuiltIn ? "Language pack from Apple" : "\(m.downloadSize) on disk", square: true)
            }
            .fixedSize(horizontal: false, vertical: true)
            if let note = look.note {
                Text(note).font(DS.Font.caption).foregroundStyle(DS.textSecondary)
            }
            progress(m, st)
            HStack(spacing: 8) {
                buttons(m, st)
                Spacer(minLength: 0)
                if !m.isBuiltIn, let free = ModelStore.freeSpace {
                    Text("\(ByteSize.short(free)) free").font(DS.Font.caption).foregroundStyle(DS.textSecondary)
                }
            }
        }
    }

    private func tile(_ title: String, n: Int, line: String, square: Bool) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(DS.textSecondary)
            HStack(spacing: 3) {
                ForEach(1...5, id: \.self) { i in
                    if square {
                        RoundedRectangle(cornerRadius: 2).fill(i <= n ? DS.catPunctuation : DS.control2).frame(width: 9, height: 7)
                    } else {
                        Circle().fill(i <= n ? DS.text : DS.control2).frame(width: 7, height: 7)
                    }
                }
            }
            Text(line).font(.system(size: 11)).foregroundStyle(DS.text).lineLimit(2).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(DS.control))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title) \(n) of 5. \(line)")
    }

    @ViewBuilder private func progress(_ m: SpeechModel, _ st: Status) -> some View {
        switch st {
        case .downloading(let p), .paused(let p):
            HStack(spacing: 10) {
                DSMeter(value: Double(p) / 100, height: 6).frame(maxWidth: 300)
                Text(m.isBuiltIn ? "\(p) % · macOS is downloading the language pack" : "\(p) % · checked with SHA-256 when done").font(DS.Font.caption).foregroundStyle(DS.textSecondary)
            }
        case .checking:
            Text("Checking the files…").font(DS.Font.caption).foregroundStyle(DS.textSecondary)
        case .preparing:
            HStack(spacing: 8) {
                DSSpinner()
                Text(m.isBuiltIn ? "Getting Apple Speech ready…" : "Preparing for the Neural Engine. The first time takes a minute or two.")
                    .font(DS.Font.caption).foregroundStyle(DS.textSecondary)
            }
        case .failed(let why):
            Text(why).font(DS.Font.caption).foregroundStyle(DS.catSpelling).fixedSize(horizontal: false, vertical: true)
        default:
            EmptyView()
        }
    }

    @ViewBuilder private func buttons(_ m: SpeechModel, _ st: Status) -> some View {
        switch st {
        case .notDownloaded:
            Button { model.actions.download(m) } label: {
                DSLabel(m.isBuiltIn ? "Get Language Pack" : "Download \(m.downloadSize)", systemImage: "arrow.down")
            }
            .buttonStyle(.ds(.primary, small: true))
        case .downloading:
            if !m.isBuiltIn { Button("Pause") { model.actions.pause(m) }.buttonStyle(.ds(.secondary, small: true)) }
        case .paused, .failed:
            Button(st.isFailed ? "Try Again" : "Resume") {
                model.actions.download(m)
            }
            .buttonStyle(.ds(.primary, small: true))
            Button("Cancel") { model.actions.delete(m) }.buttonStyle(.ds(.secondary, small: true))
        case .downloaded:
            Button("Use \(m.shortName)") { model.actions.useModel(m) }.buttonStyle(.ds(.primary, small: true))
            if !m.isBuiltIn { Button("Delete…") { model.actions.delete(m) }.buttonStyle(.ds(.secondary, small: true)) }
        case .preparing:
            Button("Use \(m.shortName)") { model.actions.useModel(m) }.buttonStyle(.ds(.primary, small: true))
                .disabled(m.id == state.model.id)
        case .inUse, .checking, .needsNewerMacOS:
            EmptyView()
        }
    }
}
