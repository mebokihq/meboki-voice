import MebokiVoiceCore
import SwiftUI

/// Settings › Text (design_code.md §5.5): the clean-up switches and Your words.
struct TextPane: View {
    @AppStorage(Prefs.Key.removeFillers) private var removeFillers = true
    @AppStorage(Prefs.Key.spokenPunctuation) private var spokenPunctuation = true
    @State private var words = Prefs.yourWords
    @State private var newWord = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsGroupHeader("Clean-up", first: true)
            SettingsGroup {
                SettingsRow("Remove filler words", subtitle: "Drops “um”, “uh” and words said twice") {
                    SettingsSwitch(isOn: $removeFillers, label: "Remove filler words")
                }
                SettingsDivider()
                SettingsRow("Spoken punctuation", subtitle: "Say “comma”, “period” or “new line” (English)") {
                    SettingsSwitch(isOn: $spokenPunctuation, label: "Spoken punctuation")
                }
                SettingsDivider()
                SettingsLaterRow(title: "Proofread with Meboki", subtitle: "Coming later: grammar check before the text goes in")
            }
            Text("Text made up on silence and stray repeats like “f f f f” are always left out.")
                .font(DS.Font.caption)
                .foregroundStyle(DS.textSecondary)
                .padding(.horizontal, 14)
                .padding(.top, 7)

            SettingsGroupHeader("Your words")
            SettingsGroup {
                VStack(alignment: .leading, spacing: 10) {
                    SettingsLabel(title: "Names and terms",
                                  subtitle: "Written your way when the model spells them differently")
                    if !words.isEmpty {
                        WordFlow(spacing: 6) {
                            ForEach(words, id: \.self) { word in
                                WordChip(word: word) { remove(word) }
                            }
                        }
                    }
                    HStack(spacing: 8) {
                        WordField(text: $newWord, onSubmit: add)
                        Button("Add", action: add)
                            .buttonStyle(DSButtonStyle(kind: .secondary, small: true))
                            .disabled(trimmed.isEmpty || contains(trimmed))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 12)
                .padding(.horizontal, 14)
            }
        }
    }

    private var trimmed: String { newWord.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func contains(_ word: String) -> Bool {
        words.contains { $0.caseInsensitiveCompare(word) == .orderedSame }
    }

    private func add() {
        let word = trimmed
        guard !word.isEmpty else { return }
        // The same word in another spelling replaces the old one ("chatgpt" → "ChatGPT").
        words.removeAll { $0.caseInsensitiveCompare(word) == .orderedSame }
        words.append(word)
        Prefs.yourWords = words
        newWord = ""
    }

    private func remove(_ word: String) {
        words.removeAll { $0 == word }
        Prefs.yourWords = words
    }
}

/// A word chip: capsule, `control`, 12 pt, with a remove button.
private struct WordChip: View {
    let word: String
    let onRemove: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 4) {
            Text(word).font(DS.Font.small).foregroundStyle(DS.text).lineLimit(1)
            Button(action: onRemove) {
                Image(systemName: "xmark").font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(hovering ? DS.text : DS.textSecondary)
                    .frame(width: 14, height: 14)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .accessibilityLabel("Remove \(word)")
        }
        .padding(.leading, 10)
        .padding(.trailing, 5)
        .frame(height: 24)
        .background(Capsule().fill(DS.control))
    }
}

/// The text field for a new word (`field` fill, radius 9, 0.5 pt `separator` ring), like History's search.
private struct WordField: View {
    @Binding var text: String
    let onSubmit: () -> Void

    var body: some View {
        TextField("Add a name or term", text: $text)
            .textFieldStyle(.plain)
            .font(DS.Font.body)
            .foregroundStyle(DS.text)
            .onSubmit(onSubmit)
            .padding(.horizontal, 9)
            .frame(width: 220, height: 26)
            .background {
                let shape = RoundedRectangle(cornerRadius: DS.Radius.field, style: .continuous)
                shape.fill(DS.field).overlay(shape.strokeBorder(DS.separator, lineWidth: 0.5))
            }
    }
}

/// Lays chips out in rows, wrapping at the available width.
private struct WordFlow: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        return CGSize(width: rows.map(\.width).max() ?? 0,
                      height: rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for i in row.items {
                let size = subviews[i].sizeThatFits(.unspecified)
                subviews[i].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row { var items: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = [Row()]
        for (i, view) in subviews.enumerated() {
            let size = view.sizeThatFits(.unspecified)
            let extra = rows[rows.count - 1].items.isEmpty ? size.width : size.width + spacing
            if rows[rows.count - 1].width + extra > width, !rows[rows.count - 1].items.isEmpty {
                rows.append(Row())
            }
            let gap = rows[rows.count - 1].items.isEmpty ? 0 : spacing
            rows[rows.count - 1].items.append(i)
            rows[rows.count - 1].width += size.width + gap
            rows[rows.count - 1].height = max(rows[rows.count - 1].height, size.height)
        }
        return rows
    }
}
