import Foundation

/// Time saved by dictating instead of typing (the Voice counterpart of Meboki's fix count): shown back to the user
/// in the trial messages, the trial-ended window, Settings › Licence and Settings › Privacy. Numbers only, kept on
/// this Mac, never sent. A dictation saves the time typing its words would take at `typingWordsPerMinute`, minus
/// the time spent speaking, and never less than zero.
public struct TimeSaved: Codable, Equatable, Sendable {
    /// Words inserted or copied by dictation.
    public var words: Int
    /// Seconds of speech those words took.
    public var spokenSeconds: Double
    /// Seconds saved, summed per dictation.
    public var savedSeconds: Double

    /// A typical typing speed; the copy names it ("compared with typing at 40 words a minute").
    public static let typingWordsPerMinute = 40.0
    /// Below this the count isn't shown, so the copy never reads "1 min saved".
    public static let showFromSeconds = 5.0 * 60

    public init(words: Int = 0, spokenSeconds: Double = 0, savedSeconds: Double = 0) {
        self.words = words
        self.spokenSeconds = spokenSeconds
        self.savedSeconds = savedSeconds
    }

    /// The seconds one dictation saves.
    public static func saved(words: Int, spokenSeconds: Double) -> Double {
        guard words > 0 else { return 0 }
        let typing = Double(words) / typingWordsPerMinute * 60
        return max(0, typing - max(0, spokenSeconds))
    }

    /// The tally with one more dictation.
    public func adding(words: Int, spokenSeconds: Double) -> TimeSaved {
        guard words > 0 else { return self }
        let spoken = max(0, spokenSeconds.isFinite ? spokenSeconds : 0)
        return TimeSaved(words: self.words + words, spokenSeconds: self.spokenSeconds + spoken,
                         savedSeconds: savedSeconds + Self.saved(words: words, spokenSeconds: spoken))
    }

    /// Whether the count is big enough to show.
    public var shows: Bool { savedSeconds >= Self.showFromSeconds }

    /// "12 min", "1 h 5 min", "3 h", "14 h" (whole minutes, rounded down; from 10 hours, hours only).
    public var formatted: String { Self.format(seconds: savedSeconds) }

    public static func format(seconds: Double) -> String {
        let minutes = Int(max(0, seconds) / 60)
        let h = minutes / 60, m = minutes % 60
        if h == 0 { return String(localized: "\(m) min") }
        if m == 0 || h >= 10 { return String(localized: "\(h) h") }
        return String(localized: "\(h) h \(m) min")
    }

    // MARK: Storage (UserDefaults data)

    public var encoded: Data? { try? JSONEncoder().encode(self) }

    public static func decode(_ data: Data?) -> TimeSaved {
        guard let data, let t = try? JSONDecoder().decode(TimeSaved.self, from: data) else { return TimeSaved() }
        return t
    }
}
