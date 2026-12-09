import Foundation

/// Dictation's rules that don't need a microphone or another app: what the shortcut does on each press and release, and
/// how the words are shaped for the place they go.
public enum Dictation {
    /// Let go sooner than this after pressing and it was a tap: dictation keeps listening until the next press.
    public static let tapSeconds: TimeInterval = 0.35
    /// Where listening stops by itself.
    public static let maxSeconds: TimeInterval = 300

    public enum Key: Equatable, Sendable {
        case pressed
        case released
    }

    public enum Step: Equatable, Sendable {
        /// Start listening.
        case start
        /// Stop, and type what was said.
        case finish
        /// Keep listening: a tap latched it on.
        case latch
        case nothing
    }

    /// What the shortcut does. `held` is how long it has been down, for a release.
    public static func step(_ key: Key, listening: Bool, latched: Bool, held: TimeInterval) -> Step {
        switch key {
        case .pressed:
            if !listening { return .start }
            return latched ? .finish : .nothing
        case .released:
            guard listening, !latched else { return .nothing }
            return held < tapSeconds ? .latch : .finish
        }
    }

    /// The transcript as it's typed: trimmed, with a space in front when it would otherwise run into the word before
    /// the cursor. `before` is the character there, when it's known.
    public static func insertion(_ transcript: String, before: Character?) -> String? {
        let text = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        guard let before, !before.isWhitespace, !before.isNewline, !"([{\u{201C}\u{2018}\"'/".contains(before),
              let first = text.first, !".,;:!?)]}".contains(first) else { return text }
        return " " + text
    }

    /// Remembers that secure input came on at any point in a dictation, however briefly: macOS turns it on while a
    /// password field has the cursor, and what was said then mustn't be typed anywhere, or reach the clipboard, even
    /// once the cursor is back in an ordinary field.
    public struct SecureLatch: Equatable, Sendable {
        public private(set) var tripped = false

        public init() {}

        /// Takes one look at secure input, and says whether it has been on at this or any earlier look.
        @discardableResult public mutating func observe(_ on: Bool) -> Bool {
            if on { tripped = true }
            return tripped
        }
    }

    /// How often secure input is looked at while dictating. macOS doesn't say when it changes.
    public static let secureCheckSeconds: TimeInterval = 0.1

    /// Below this the microphone gave silence, not a quiet room: a real one always has some noise.
    public static let silentPeak: Float = 0.004

    /// What to say when no words came out: the microphone gave no sound at all, or it did and none of it was speech.
    public static func nothingHeard(peak: Float, input: String?) -> String {
        guard peak < silentPeak else { return "Didn't catch that" }
        return "No sound from \(input ?? "the microphone"). Check the input in System Settings › Sound."
    }

    /// The last of what's been said so far, for one line in the island.
    public static func tail(_ text: String, limit: Int = 60) -> String {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count > limit else { return text }
        let cut = text.suffix(limit)
        // Start at a word, when there's one to start at.
        if let space = cut.firstIndex(of: " "), cut.distance(from: space, to: cut.endIndex) > limit / 2 {
            return "…" + cut[cut.index(after: space)...]
        }
        return "…" + cut
    }
}
