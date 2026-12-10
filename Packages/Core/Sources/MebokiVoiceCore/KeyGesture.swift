import Foundation

/// How the dictation key works (PLAN V3).
public enum KeyMode: String, Codable, Sendable, CaseIterable {
    /// Record while the key is held.
    case hold
    /// One press starts, the next press stops.
    case toggle
}

/// Turns the dictation key's presses into start / stop / cancel, for both key modes. Pure: the key monitor feeds
/// it events with their times and does what it returns.
///
/// - A press shorter than `minimumHold` in Hold mode is a slip, not a dictation: it cancels.
/// - Another key pressed while the dictation key is down (fn + arrow, fn + F5) means the key was part of a
///   shortcut: that cancels too, in both modes.
/// - Esc cancels while recording.
public struct KeyGesture: Sendable {
    public enum Action: Equatable, Sendable { case none, start, stop, cancel }

    public var mode: KeyMode
    public var minimumHold: TimeInterval

    /// True from `start` until `stop` or `cancel`.
    public private(set) var isRecording = false
    /// When the dictation key went down, while it is down.
    private var pressedAt: Date?
    /// Toggle mode: the press that started recording (its release does nothing).
    private var startedByThisPress = false

    public init(mode: KeyMode = .hold, minimumHold: TimeInterval = 0.25) {
        self.mode = mode
        self.minimumHold = minimumHold
    }

    public mutating func keyDown(at time: Date = Date()) -> Action {
        guard pressedAt == nil else { return .none }  // auto-repeat
        pressedAt = time
        switch mode {
        case .hold:
            guard !isRecording else { return .none }
            isRecording = true
            return .start
        case .toggle:
            if isRecording {
                startedByThisPress = false
                isRecording = false
                return .stop
            }
            isRecording = true
            startedByThisPress = true
            return .start
        }
    }

    public mutating func keyUp(at time: Date = Date()) -> Action {
        guard let pressed = pressedAt else { return .none }
        pressedAt = nil
        switch mode {
        case .hold:
            guard isRecording else { return .none }
            isRecording = false
            return time.timeIntervalSince(pressed) < minimumHold ? .cancel : .stop
        case .toggle:
            startedByThisPress = false
            return .none
        }
    }

    /// Any other key (or modifier) went down.
    public mutating func otherKey() -> Action {
        guard pressedAt != nil else { return .none }
        // The dictation key is part of a shortcut. In Toggle mode only the press that started recording counts.
        guard isRecording, mode == .hold || startedByThisPress else { return .none }
        isRecording = false
        startedByThisPress = false
        return .cancel
    }

    public mutating func escape() -> Action {
        guard isRecording else { return .none }
        isRecording = false
        startedByThisPress = false
        return .cancel
    }

    /// Recording ended on its own (longest dictation reached, an error).
    public mutating func reset() {
        isRecording = false
        startedByThisPress = false
    }
}
