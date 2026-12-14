import Foundation

/// Live text in the island while listening (PLAN D7), off by default (Settings › General). There is no streaming
/// engine path: while the key is down the app re-transcribes the newest few seconds of the recording with the
/// dictation's own engine, one preview at a time, and the island shows the last words. The text that goes in
/// is still the full transcription at key-up; previews are only shown, never inserted, kept or logged.
public enum LiveText {
    /// Seconds of the newest audio each preview transcribes: enough for the island's one line, and the cost
    /// stays flat on a long dictation.
    public static let window: Double = 10
    /// Shortest recording worth a preview.
    public static let minimumSeconds: Double = 0.8
    /// New audio needed since the last preview before the next one runs.
    public static let minimumNewSeconds: Double = 0.4
    /// Rest between the end of one preview and the start of the next.
    public static let pause: TimeInterval = 0.35
    /// Characters the island's line holds before its start is cut.
    public static let maxCharacters = 64

    /// Whether to run a preview now, given the recording's length and its length at the last preview.
    public static func shouldRun(recordedSeconds: Double, lastPreviewSeconds: Double?) -> Bool {
        guard recordedSeconds >= minimumSeconds else { return false }
        guard let last = lastPreviewSeconds else { return true }
        return recordedSeconds - last >= minimumNewSeconds
    }

    /// The words to show: the last whole words of `text` that fit in `maxCharacters`, with "…" in front when
    /// some were left out. `cutAtStart` (the preview's window started mid-recording) drops the first word,
    /// which the window may have cut in half.
    public static func line(_ text: String, cutAtStart: Bool, maxCharacters: Int = maxCharacters) -> String {
        var words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        var cut = false
        if cutAtStart, !words.isEmpty {
            words.removeFirst()
            cut = true
        }
        var kept: [String] = []
        var length = 0
        for word in words.reversed() {
            let add = word.count + (kept.isEmpty ? 0 : 1)
            if length + add > maxCharacters {
                cut = true
                break
            }
            kept.append(word)
            length += add
        }
        if kept.isEmpty, let last = words.last {
            // One word longer than the line: keep its end.
            return "…" + String(last.suffix(max(1, maxCharacters - 1)))
        }
        let shown = kept.reversed().joined(separator: " ")
        return cut && !shown.isEmpty ? "…" + shown : shown
    }
}
