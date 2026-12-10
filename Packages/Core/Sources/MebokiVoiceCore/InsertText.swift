import Foundation

/// The text that goes into the field, from the cleaned-up transcript.
public enum InsertText {
    /// Trims the transcript and adds one space after it when `addSpaceAfter` is on (Settings › General, on by
    /// default), so the next dictation or typed word doesn't run into it. Empty in, empty out.
    public static func prepare(_ transcript: String, addSpaceAfter: Bool) -> String {
        let t = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return "" }
        return addSpaceAfter ? t + " " : t
    }

    /// Words in the text, as the island counts them ("Inserted 12 words").
    public static func wordCount(_ text: String) -> Int {
        text.split(whereSeparator: { $0.isWhitespace }).count
    }
}
