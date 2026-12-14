// The island's look follows mebokihq/meboki `App/Sources/Meboki/Flow/IslandView.swift` (capsule, main row,
// status circle, appear motion) with Meboki Voice's own states (the canvas's Island artboard).
import MebokiVoiceCore
import SwiftUI

/// What the island shows (PLAN §6.2; canvas › Island).
enum IslandContent: Equatable {
    /// The key is down but the microphone hasn't delivered samples yet (AirPods can take a second).
    case starting
    /// Recording: the live wave, the clock and the Esc hint.
    case listening
    /// Key-up while the model is still loading.
    case loading(model: String)
    /// Transcribing.
    case writing(model: String)
    /// Done: "Inserted N words · in 0.4 s", "⌘Z undoes".
    case inserted(words: Int, seconds: TimeInterval)
    /// Anything else: nothing heard, copied instead, password field, no microphone, errors.
    case message(IslandMessage)
}

struct IslandMessage: Equatable {
    enum Kind: Equatable { case info, success, warning }
    var kind: Kind
    /// SF Symbol for the circle; nil draws an "i".
    var symbol: String?
    var title: String
    var detail: String?
    /// The pill button's title; the panel runs its action.
    var actionTitle: String?
}

/// Values that change many times a second while listening, kept apart so only the wave and clock redraw.
@MainActor
final class IslandLive: ObservableObject {
    @Published var heights: [Double] = LevelMeter().heights()
    @Published var elapsed: TimeInterval = 0
    /// Live text under Listening (PLAN D7): nil when it's off, "" before the first words.
    @Published var text: String?
    /// Drives the appear animation.
    @Published var shown = false
}

struct IslandRoot: View {
    let content: IslandContent
    var action: () -> Void = {}
    @ObservedObject var live: IslandLive

    var body: some View {
        IslandView(content: content, live: live, action: action)
            .opacity(live.shown ? 1 : 0)
            .scaleEffect(x: live.shown || DS.Motion.reduceMotion ? 1 : 0.6,
                         y: live.shown || DS.Motion.reduceMotion ? 1 : 0.5, anchor: .top)
            .padding(DS.Island.inset)
    }
}

/// The island: an opaque dark capsule, radius 26, min height 48, width hugging its row between 380 and 580.
struct IslandView: View {
    let content: IslandContent
    @ObservedObject var live: IslandLive
    var action: () -> Void = {}

    var body: some View {
        row
            .font(.system(size: 15))
            .foregroundStyle(DS.hudText)
            .frame(minHeight: 48)
            .frame(minWidth: DS.Island.minWidth, maxWidth: DS.Island.maxWidth)
            .fixedSize()
            .background(IslandBackground())
            .clipShape(RoundedRectangle(cornerRadius: DS.Radius.island, style: .continuous))
            .environment(\.colorScheme, .dark)
    }

    @ViewBuilder private var row: some View {
        switch content {
        case .starting, .listening:
            let on = content == .listening
            let liveText = on ? live.text : nil
            VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 12) {
                Circle()
                    .fill(on ? DS.Island.brand : DS.hudSecondary)
                    .frame(width: 9, height: 9)
                    .shadow(color: on ? DS.Island.brand : .clear, radius: 5)
                Wave(heights: on ? live.heights : LevelMeter().heights(), active: on)
                Text(on ? "Listening" : "Starting the microphone…").fontWeight(.semibold)
                Spacer(minLength: 10)
                if on {
                    Text(DictationWords.clock(live.elapsed))
                        .font(.system(size: 12))
                        .monospacedDigit()
                        .foregroundStyle(DS.hudSecondary)
                }
                IslandKbd(label: "Esc")
            }
            if let liveText {
                // One line, its start cut, so the capsule keeps its size while the words come in.
                Text(liveText.isEmpty ? "…" : liveText)
                    .font(.system(size: DS.Island.liveTextSize))
                    .foregroundStyle(liveText.isEmpty ? DS.hudSecondary : DS.hudText)
                    .lineLimit(1)
                    .truncationMode(.head)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 21)
            }
            }
            .padding(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 14))
            .frame(width: liveText == nil ? nil : DS.Island.liveTextWidth)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(on ? "Listening. Esc cancels." : "Starting the microphone")
        case .loading(let model):
            busyRow(title: "Loading \(model)…", detail: "on this Mac")
        case .writing(let model):
            busyRow(title: "Writing it down", detail: "\(model) · on this Mac")
        case .inserted(let words, let seconds):
            HStack(spacing: 12) {
                IslandStatusCircle(fill: DS.Island.ok, symbol: "checkmark")
                (Text(DictationWords.inserted(words)).fontWeight(.semibold)
                    + Text(" · " + DictationWords.elapsed(seconds)).foregroundColor(DS.hudSecondary))
                    .lineLimit(1)
                Spacer(minLength: 10)
                Text("⌘Z undoes").font(.system(size: 12.5)).foregroundStyle(DS.hudSecondary)
            }
            .padding(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))
            .accessibilityElement(children: .combine)
        case .message(let m):
            HStack(spacing: 12) {
                IslandStatusCircle(fill: m.kind == .success ? DS.Island.ok : m.kind == .warning ? DS.Island.warning : DS.Island.info,
                             symbol: m.symbol)
                messageText(m)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 440, alignment: .leading)
                Spacer(minLength: 0)
                if let title = m.actionTitle {
                    Button(action: action) {
                        Text(title)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .fixedSize()
                            .padding(.vertical, 5)
                            .padding(.horizontal, 11)
                            .background(Capsule().fill(DS.Island.pill))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: m.actionTitle == nil ? 16 : 12))
            .accessibilityElement(children: .combine)
        }
    }

    private func busyRow(title: String, detail: String) -> some View {
        HStack(spacing: 12) {
            Spinner()
            Text(title).fontWeight(.semibold)
            Spacer(minLength: 10)
            Text(detail).font(.system(size: 12.5)).foregroundStyle(DS.hudSecondary).lineLimit(1)
        }
        .padding(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))
        .accessibilityElement(children: .combine)
    }

    private func messageText(_ m: IslandMessage) -> Text {
        var t = Text(m.title).fontWeight(.semibold)
        if let detail = m.detail {
            t = t + Text(" · " + detail).foregroundColor(DS.hudSecondary)
        }
        return t
    }
}

/// The listening wave: 3 pt bars, 2 pt apart, in the brand gradient, 22 pt tall; gray and flat while starting.
private struct Wave: View {
    let heights: [Double]
    let active: Bool

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(heights.enumerated()), id: \.offset) { _, h in
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(active ? AnyShapeStyle(DS.Island.wave) : AnyShapeStyle(DS.hudSecondary.opacity(0.5)))
                    .frame(width: 3, height: h)
            }
        }
        .frame(height: 22)
        .animation(DS.Motion.reduceMotion ? nil : .linear(duration: 0.05), value: heights)
        .accessibilityHidden(true)
    }
}

/// 16 pt ring, coral quarter turning every 0.7 s (`spin`).
private struct Spinner: View {
    var body: some View {
        TimelineView(.animation) { ctx in
            let turn = ctx.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 0.7) / 0.7
            ZStack {
                Circle().stroke(DS.Island.brand.opacity(0.25), lineWidth: 2)
                Circle().trim(from: 0, to: 0.25)
                    .stroke(DS.Island.brand, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .rotationEffect(.degrees(turn * 360 - 90))
            }
            .frame(width: 14, height: 14)
            .padding(1)
        }
        .accessibilityHidden(true)
    }
}

/// 22 pt circle with a white glyph (an "i" when `symbol` is nil), as Meboki's `StatusCircle`.
private struct IslandStatusCircle: View {
    let fill: Color
    let symbol: String?

    var body: some View {
        Circle()
            .fill(fill)
            .frame(width: 22, height: 22)
            .overlay {
                if let symbol {
                    Image(systemName: symbol).font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                } else {
                    Text("i").font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
                }
            }
            .accessibilityHidden(true)
    }
}
