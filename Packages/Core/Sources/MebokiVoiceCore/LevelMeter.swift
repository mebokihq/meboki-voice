import Foundation

/// The island's listening wave (PLAN §6.2 step 1): a rolling history of microphone levels, newest on the right,
/// each mapped from dBFS to 0…1 with a fast rise and a slower fall, so speech jumps up and pauses settle.
public struct LevelMeter: Sendable, Equatable {
    /// Bars in the wave (the canvas draws 18).
    public let count: Int
    /// Level at or below this is a flat bar.
    public var floorDB: Float
    /// Level at or above this is a full bar.
    public var ceilingDB: Float
    /// Share of the way down a falling level moves per block (rises are immediate).
    public var release: Float

    /// 0…1 per bar, oldest first.
    public private(set) var values: [Float]
    private var current: Float = 0

    public init(count: Int = 18, floorDB: Float = -55, ceilingDB: Float = -18, release: Float = 0.35) {
        self.count = max(1, count)
        self.floorDB = floorDB
        self.ceilingDB = ceilingDB
        self.release = release
        values = Array(repeating: 0, count: max(1, count))
    }

    /// 0…1 for an RMS value, on the meter's dB scale.
    public func normalized(_ rms: Float) -> Float {
        let db = AudioLevel.decibels(rms)
        guard ceilingDB > floorDB else { return 0 }
        return min(1, max(0, (db - floorDB) / (ceilingDB - floorDB)))
    }

    /// Adds one block's RMS level as the newest bar.
    public mutating func push(rms: Float) {
        let target = normalized(rms)
        current = target >= current ? target : current - (current - target) * release
        values.removeFirst()
        values.append(current)
    }

    public mutating func reset() {
        current = 0
        values = Array(repeating: 0, count: count)
    }

    /// Bar heights between `minHeight` and `maxHeight` (the canvas: 4…20 pt).
    public func heights(minHeight: Double = 4, maxHeight: Double = 20) -> [Double] {
        values.map { minHeight + Double($0) * (maxHeight - minHeight) }
    }
}

/// Words the island and the menu show about a dictation (pure, so they're tested).
public enum DictationWords {
    /// "0:07", "1:05", "12:00": the listening clock.
    public static func clock(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds.rounded(.down)))
        return "\(s / 60):" + String(format: "%02d", s % 60)
    }

    /// "Inserted 1 word", "Inserted 12 words".
    public static func inserted(_ words: Int) -> String {
        "Inserted \(words) word" + (words == 1 ? "" : "s")
    }

    /// "in 0.4 s", "in 1.2 s": key-up to inserted.
    public static func elapsed(_ seconds: TimeInterval) -> String {
        String(format: "in %.1f s", max(0, seconds))
    }
}
