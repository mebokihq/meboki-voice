import AppKit
import MebokiVoiceCore

/// `MebokiVoice --island-demo [state]`: shows the island's states one after another with a made-up wave, or one
/// state held (starting, listening, live, loading, writing, inserted, nothing, copied, password, mic, model). Quits after
/// the last state.
@MainActor
final class IslandDemo {
    private let island = IslandPanel()
    private var levelTimer: Timer?
    private var wordTimer: Timer?
    private var t = 0.0

    func run() {
        let args = CommandLine.arguments
        let only = args.firstIndex(of: "--island-demo").flatMap { args.indices.contains($0 + 1) ? args[$0 + 1] : nil }
        let steps: [(String, TimeInterval, () -> Void)] = [
            ("starting", 0.8, { self.island.showStarting(target: nil) }),
            ("listening", 4, { self.island.showListening(); self.startLevels() }),
            ("live", 5, { self.island.showListening(liveText: true); self.startLevels(); self.startWords() }),
            ("loading", 1.2, { self.stopLevels(); self.stopWords(); self.island.showLoading(model: "Parakeet v3") }),
            ("writing", 1.2, { self.island.showWriting(model: "Parakeet v3") }),
            ("inserted", 3, { self.island.showInserted(words: 17, seconds: 0.36) }),
            ("nothing", 3, { self.island.showMessage(IslandMessage(kind: .info, title: "Didn't hear anything",
                                                                   detail: "check the microphone"), duration: 3) }),
            ("copied", 3, { self.island.showMessage(IslandMessage(kind: .info, symbol: "doc.on.clipboard.fill",
                                                                  title: "Copied, not inserted",
                                                                  detail: "you switched apps. Paste it with ⌘V")) }),
            ("password", 3, { self.island.showMessage(IslandMessage(kind: .warning, symbol: "lock.fill",
                                                                    title: "A password field is active",
                                                                    detail: "nothing was inserted")) }),
            ("mic", 4, { self.island.showMessage(IslandMessage(kind: .warning, symbol: "mic.fill",
                                                               title: "Meboki Voice needs the microphone.",
                                                               actionTitle: "Open System Settings"), action: {}) }),
            ("model", 4, { self.island.showMessage(IslandMessage(kind: .info, title: "No model yet",
                                                                 actionTitle: "Download Parakeet v3"), action: {}) }),
            ("licence-2days", 4, { self.island.showMessage(IslandMessage(kind: .info, symbol: "clock", title: "2 days of the trial left",
                                                                         detail: "Only days you dictate count. After that, dictation needs a licence.",
                                                                         actionTitle: "Details"), action: {}) }),
            ("licence-lastday", 4, { self.island.showMessage(IslandMessage(kind: .info, symbol: "clock", title: "Last day of the trial",
                                                                           detail: "From tomorrow, dictation needs a licence.",
                                                                           actionTitle: "Details"), action: {}) }),
            ("licence-locked", 4, { self.island.showMessage(IslandMessage(kind: .warning, symbol: "lock.fill", title: "Trial ended",
                                                                          detail: "Dictation needs a licence. History and Paste last still work.",
                                                                          actionTitle: "Unlock"), action: {}) }),
            ("licence-done", 3, { self.island.showMessage(IslandMessage(kind: .success, symbol: "checkmark.seal.fill",
                                                                        title: "Meboki Voice is licensed",
                                                                        detail: "Thanks! Dictation is back on.")) }),
        ]
        if let only, let step = steps.first(where: { $0.0 == only }) {
            if only != "starting" { island.showStarting(target: nil) }
            step.2()
            return
        }
        var delay = 0.3
        for step in steps {
            Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { _ in MainActor.assumeIsolated { step.2() } }
            delay += step.1
        }
        Timer.scheduledTimer(withTimeInterval: delay + 0.5, repeats: false) { _ in
            MainActor.assumeIsolated { NSApp.terminate(nil) }
        }
    }

    /// Speech-like levels: syllables at ~4 Hz under a slower phrase envelope, about 43 blocks a second.
    private func startLevels() {
        levelTimer = Timer.scheduledTimer(withTimeInterval: 0.023, repeats: true) { _ in
            MainActor.assumeIsolated {
                self.t += 0.023
                let phrase = max(0, sin(self.t * 1.3))
                let syllable = 0.5 + 0.5 * sin(self.t * 25)
                let db = -58 + 42 * phrase * syllable + Double.random(in: -3...3)
                self.island.level(Float(pow(10, db / 20)))
            }
        }
    }

    /// Words arriving as they would from the previews, about three a second.
    private func startWords() {
        let words = "Hi Maya, thanks for the notes. I moved our call to Thursday at ten so we have time to read the draft first."
            .split(separator: " ")
        var n = 0
        wordTimer = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: true) { _ in
            MainActor.assumeIsolated {
                n = min(n + 1, words.count)
                self.island.liveText(LiveText.line(words.prefix(n).joined(separator: " "), cutAtStart: false))
            }
        }
    }

    private func stopWords() {
        wordTimer?.invalidate()
        wordTimer = nil
    }

    private func stopLevels() {
        levelTimer?.invalidate()
        levelTimer = nil
    }
}
