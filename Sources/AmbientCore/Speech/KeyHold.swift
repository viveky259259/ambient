import Foundation

/// Tells a shortcut's first press from the repeats macOS sends while it stays down, and times the hold from the first.
/// Timed from a repeat, letting go after a long hold would look like a quick tap.
public struct KeyHold: Equatable {
    /// Longer than macOS waits before repeating a key, at its slowest setting. A press after a gap this long is a new
    /// one, in case the release before it never came.
    public static let repeatGap: TimeInterval = 2

    private var pressedAt: TimeInterval?
    private var lastPress: TimeInterval = 0

    public init() {}

    /// Whether a press at `time` (seconds) is a new one, not a repeat.
    public mutating func press(at time: TimeInterval) -> Bool {
        defer { lastPress = time }
        if pressedAt != nil, time - lastPress < Self.repeatGap { return false }
        pressedAt = time
        return true
    }

    /// How long the key was down, from its first press. Nil for a release without a press.
    public mutating func release(at time: TimeInterval) -> TimeInterval? {
        guard let start = pressedAt else { return nil }
        pressedAt = nil
        return max(0, time - start)
    }
}
