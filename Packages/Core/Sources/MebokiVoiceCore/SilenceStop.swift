import Foundation

/// Settings › Microphone › Stop after silence (Toggle mode): says when a dictation has been quiet long enough to
/// stop by itself. Counts only after the first speech, so a slow start never ends a dictation; a block is speech
/// when its level is over `thresholdDB` (the same −45 dBFS as "didn't hear anything").
public struct SilenceStop: Sendable {
    public let after: TimeInterval
    public let thresholdDB: Float
    private var heardSpeech = false
    private var quiet: TimeInterval = 0

    public init(after: TimeInterval, thresholdDB: Float = -45) {
        self.after = after
        self.thresholdDB = thresholdDB
    }

    /// Feeds one block of `seconds` at level `rms`. Returns true once the silence after speech reaches `after`.
    public mutating func push(rms: Float, seconds: TimeInterval) -> Bool {
        guard after > 0 else { return false }
        if AudioLevel.decibels(rms) > thresholdDB {
            heardSpeech = true
            quiet = 0
            return false
        }
        guard heardSpeech else { return false }
        quiet += seconds
        return quiet >= after
    }
}
