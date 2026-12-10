import Foundation

/// How long History keeps dictations (Settings › History › Keep dictations, PLAN V6 and D2). Audio and text are
/// kept on this Mac only; the default keeps them until the user deletes them.
public enum HistoryKeep: String, Codable, Sendable, CaseIterable {
    case off, day, week, month, forever

    public static let `default` = HistoryKeep.forever

    /// Seconds an entry lives; nil = until deleted. `off` keeps nothing.
    public var lifetime: TimeInterval? {
        switch self {
        case .off: return 0
        case .day: return 86_400
        case .week: return 7 * 86_400
        case .month: return 30 * 86_400
        case .forever: return nil
        }
    }

    /// The segmented control: "Off", "1 day", "7 days", "30 days", "Forever".
    public var title: String {
        switch self {
        case .off: return "Off"
        case .day: return "1 day"
        case .week: return "7 days"
        case .month: return "30 days"
        case .forever: return "Forever"
        }
    }

    /// Settings › Privacy pill: "Not saved", "Kept 7 days", "Kept until deleted".
    public var privacyPill: String {
        switch self {
        case .off: return "Not saved"
        case .forever: return "Kept until deleted"
        default: return "Kept \(title)"
        }
    }

    public var saves: Bool { self != .off }
}

/// One saved dictation. The audio is a file next to the index (`audioFile`), the waveform is drawn from `bars`
/// without reading it.
public struct HistoryEntry: Codable, Sendable, Identifiable, Equatable {
    public var id: UUID
    public var date: Date
    public var text: String
    public var words: Int
    /// Length of the recording in seconds.
    public var seconds: Double
    /// The app the text went to (or was meant for).
    public var appName: String?
    public var appBundleID: String?
    public var modelID: String?
    /// File name of the recording in the History folder, nil when it wasn't saved.
    public var audioFile: String?
    /// 0…1 peaks for the waveform (`Waveform.bars`).
    public var bars: [Float]

    public init(id: UUID = UUID(), date: Date, text: String, words: Int, seconds: Double, appName: String? = nil,
                appBundleID: String? = nil, modelID: String? = nil, audioFile: String? = nil, bars: [Float] = []) {
        self.id = id
        self.date = date
        self.text = text
        self.words = words
        self.seconds = seconds
        self.appName = appName
        self.appBundleID = appBundleID
        self.modelID = modelID
        self.audioFile = audioFile
        self.bars = bars
    }
}

/// History's pure logic: retention, search, grouping by day (design_code.md §5.2).
public enum History {
    /// Splits entries into those `keep` lets live at `now` and those to delete (with their audio files).
    public static func prune(_ entries: [HistoryEntry], keep: HistoryKeep, now: Date = Date())
        -> (kept: [HistoryEntry], expired: [HistoryEntry]) {
        guard let lifetime = keep.lifetime else { return (entries, []) }
        var kept: [HistoryEntry] = []
        var expired: [HistoryEntry] = []
        for e in entries {
            if keep.saves, now.timeIntervalSince(e.date) < lifetime { kept.append(e) } else { expired.append(e) }
        }
        return (kept, expired)
    }

    /// Entries whose text or app name contains every word of `query` (case and accents ignored).
    public static func search(_ entries: [HistoryEntry], _ query: String) -> [HistoryEntry] {
        let terms = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !terms.isEmpty else { return entries }
        return entries.filter { e in
            let hay = e.text + " " + (e.appName ?? "")
            return terms.allSatisfy { hay.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        }
    }

    public struct Day: Equatable, Sendable {
        /// Start of the day.
        public var day: Date
        public var entries: [HistoryEntry]
    }

    /// Newest first, grouped by calendar day.
    public static func byDay(_ entries: [HistoryEntry], calendar: Calendar = .current) -> [Day] {
        var days: [Day] = []
        for e in entries.sorted(by: { $0.date > $1.date }) {
            let d = calendar.startOfDay(for: e.date)
            if days.last?.day == d { days[days.count - 1].entries.append(e) } else { days.append(Day(day: d, entries: [e])) }
        }
        return days
    }

    /// "Today", "Yesterday", or the date ("Monday, 7 December").
    public static func dayTitle(_ day: Date, now: Date = Date(), calendar: Calendar = .current,
                                locale: Locale = .current) -> String {
        if calendar.isDate(day, inSameDayAs: now) { return "Today" }
        if let y = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(day, inSameDayAs: y) {
            return "Yesterday"
        }
        let f = DateFormatter()
        f.locale = locale
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        let sameYear = calendar.component(.year, from: day) == calendar.component(.year, from: now)
        f.setLocalizedDateFormatFromTemplate(sameYear ? "EEEEdMMMM" : "EEEEdMMMMyyyy")
        return f.string(from: day)
    }

    /// "1 dictation", "3 dictations".
    public static func countTitle(_ n: Int) -> String { n == 1 ? "1 dictation" : "\(n) dictations" }

    /// "0:04", "1:02", for the player clock.
    public static func clock(_ seconds: Double) -> String {
        let s = max(0, Int(seconds.rounded(.down)))
        return "\(s / 60):" + String(format: "%02d", s % 60)
    }
}

/// The History waveform: the recording as `count` bars, each the peak level of its slice, scaled so the loudest
/// bar is 1 (quiet recordings still show a shape). Silence stays near 0.
public enum Waveform {
    public static func bars(_ samples: [Float], count: Int = 44) -> [Float] {
        guard count > 0 else { return [] }
        guard !samples.isEmpty else { return Array(repeating: 0, count: count) }
        var out = [Float](repeating: 0, count: count)
        let per = Double(samples.count) / Double(count)
        for i in 0..<count {
            let lo = Int(Double(i) * per)
            let hi = max(lo + 1, min(samples.count, Int(Double(i + 1) * per)))
            guard lo < samples.count else { break }
            var sum: Float = 0
            for j in lo..<hi { sum += samples[j] * samples[j] }
            out[i] = (sum / Float(hi - lo)).squareRoot()
        }
        let peak = out.max() ?? 0
        // Below about -60 dBFS everything is silence: no scaling noise up to full bars.
        guard peak > 0.001 else { return Array(repeating: 0, count: count) }
        return out.map { (($0 / peak) * 1000).rounded() / 1000 }
    }
}
