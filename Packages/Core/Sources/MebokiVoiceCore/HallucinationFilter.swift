import Foundation

/// Drops text the engine made up (PLAN §9): Whisper writes "you", "Thank you." or "[BLANK_AUDIO]" on silence
/// and noise (stage 0: 4 of 4 silence clips). Runs on every transcript before `TextCleanup`, whatever the
/// Settings.
public enum HallucinationFilter {
    /// The transcript to keep: sound tags removed ("[BLANK_AUDIO]", "(wind blowing)", "*music*"), and nothing
    /// when what is left has no letters, or is a phrase Whisper makes up while the audio holds almost no speech.
    public static func filter(_ text: String, samples: [Float]) -> String {
        filter(text, speechSeconds: speechSeconds(samples))
    }

    public static func filter(_ text: String, speechSeconds: Double) -> String {
        var t = removeTags(text)
        t = t.replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.contains(where: \.isLetter) else { return "" }
        if speechSeconds < quietSpeechSeconds, madeUpPhrases.contains(normalized(t)) { return "" }
        // Almost no speech at all: a short transcript is noise read as words ("so", "වැහ").
        if speechSeconds < noSpeechSeconds, t.split(separator: " ").count <= 3 { return "" }
        return t
    }

    /// Under this much speech, a stock phrase is made up.
    static let quietSpeechSeconds = 0.4
    /// Under this much speech, any short transcript is made up.
    static let noSpeechSeconds = 0.1

    /// Phrases Whisper writes on silence and noise (its subtitle training data).
    static let madeUpPhrases: Set<String> = [
        "you", "so", "bye", "thank you", "thanks", "thank you very much", "thanks for watching",
        "thank you for watching", "thank you so much for watching", "please subscribe", "subscribe",
        "subtitles by the amara org community", "the end", "hmm", "um", "uh", "i", "a",
        "untertitel im auftrag des zdf für funk 2017", "untertitel der amara org community", "vielen dank",
        "sous titrage st 501", "merci", "sottotitoli creati dalla comunità amara org", "gracias", "bedankt",
    ]

    /// Lowercased, letters and digits only, single spaces.
    static func normalized(_ s: String) -> String {
        String(s.lowercased().map { $0.isLetter || $0.isNumber ? $0 : " " })
            .split(separator: " ").joined(separator: " ")
    }

    /// Words in sound tags that mark them as not speech.
    static let soundWords = #"music|applause|laugh\w*|silence|wind|noise|inaudible|cough\w*|sigh\w*|blank|static|breath\w*|beep\w*|upbeat|dramatic|clap\w*|footsteps|click\w*|typing|bell\w*|buzz\w*|whoosh|ringing|humming|rain|thunder|birds?|engine|crowd|cheer\w*|sniff\w*|gasp\w*|groan\w*|mumbl\w*|indistinct|unintelligible|speaking|foreign language|no audio|soft|gentle|sound"#

    static func removeTags(_ text: String) -> String {
        var t = text.replacingOccurrences(of: #"\[[^\]]*\]"#, with: " ", options: .regularExpression)
        for (open, close) in [(#"\("#, #"\)"#), (#"\*"#, #"\*"#), ("♪", "♪")] {
            t = t.replacingOccurrences(of: "\(open)[^()*♪]*\\b(?:\(soundWords))\\b[^()*♪]*\(close)", with: " ",
                                       options: [.regularExpression, .caseInsensitive])
        }
        return t.replacingOccurrences(of: "♪", with: " ")
    }

    // MARK: Speech in the audio

    /// Seconds of 20 ms frames clearly above the recording's own noise floor (its 10th-percentile frame) and
    /// above -50 dBFS. Steady noise (hum, fan, pink noise) and silence give about 0; any speech counts, however
    /// quiet the microphone, as long as the recording has a pause in it (the key goes down before the first word).
    public static func speechSeconds(_ samples: [Float]) -> Double {
        let levels = AudioLevel.frameLevels(samples).map(AudioLevel.decibels)
        guard levels.count >= 5 else { return 0 }
        let floor = levels.sorted()[levels.count / 10]
        let threshold = max(floor + 12, -50)
        return Double(levels.filter { $0 > threshold }.count) * 0.02
    }
}
