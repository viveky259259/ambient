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

    /// What the shortcut does. `held` is how long it has been down, for a release. `starting` is for the moment between
    /// a press and listening beginning, while the microphone check answers.
    public static func step(_ key: Key, listening: Bool, latched: Bool, held: TimeInterval,
                            starting: Bool = false) -> Step {
        switch key {
        case .pressed:
            if starting { return .nothing }
            if !listening { return .start }
            return latched ? .finish : .nothing
        case .released:
            // Let go before it was listening: it hasn't heard anything to type yet, so it keeps on until the next press.
            if starting, !listening { return latched ? .nothing : .latch }
            guard listening, !latched else { return .nothing }
            return held < tapSeconds ? .latch : .finish
        }
    }

    /// The transcript as it's typed: trimmed, with a space in front when it would otherwise run into the word before
    /// the cursor. `before` is the character there, when it's known.
    /// `continuing` is for words that follow others typed in the same dictation: they're joined by a space whatever the
    /// field says, since many fields can't be read.
    public static func insertion(_ transcript: String, before: Character?, continuing: Bool = false) -> String? {
        let text = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if continuing {
            guard let first = text.first, !".,;:!?)]}".contains(first) else { return text }
            return " " + text
        }
        guard let before, !before.isWhitespace, !before.isNewline, !"([{\u{201C}\u{2018}\"'/".contains(before),
              let first = text.first, !".,;:!?)]}".contains(first) else { return text }
        return " " + text
    }

    /// Which words to type while still listening. The recognizer keeps changing its mind about the last few words it
    /// heard, and what's typed can't be taken back, so those are held until more follow, or until listening stops.
    public struct Stream: Equatable, Sendable {
        /// How many of the latest words wait.
        public static let heldBack = 2

        /// The transcript last looked at, its words as compared (lowercased, without punctuation), and where in it the
        /// words handed out end.
        private var last: [String] = []
        private var typedEnd = 0
        /// The most words the changed stretch between two transcripts is lined up over; past that, counting will do.
        private static let longestChange = 400

        public init() {}

        /// The words that have settled since last asked, given everything heard so far.
        public mutating func settled(in heard: String) -> String? {
            let words = Self.words(heard)
            return take(words, upTo: words.count - Self.heldBack)
        }

        /// What's left once listening has stopped and `final` is all there is.
        public mutating func rest(of final: String) -> String? {
            let words = Self.words(final)
            return take(words, upTo: words.count)
        }

        /// An earlier word the recognizer changed afterwards stays as it was typed, and the words after it still
        /// follow in order, once each: even when the change merged or split words ("21" for "twenty one"), since where
        /// the typed words end is followed from one transcript to the next.
        private mutating func take(_ words: [Substring], upTo end: Int) -> String? {
            let keys = words.map(Self.key)
            let start = Self.follow(typedEnd, from: last, to: keys)
            // A transcript that stops short of words already typed, as it can for a moment, is passed over: what follows
            // is lined up with the last one that had them, so they aren't typed again when they come back.
            if start >= keys.count, keys.count < last.count { return nil }
            last = keys
            guard end > start else {
                typedEnd = start
                return nil
            }
            typedEnd = end
            return words[start..<end].joined(separator: " ")
        }

        /// Where the place `boundary` in `old` is in `new`: lined up word by word, the fewest words added, dropped or
        /// changed between them. Words added right at that place count as after it, so they're typed.
        static func follow(_ boundary: Int, from old: [String], to new: [String]) -> Int {
            // Mostly the transcripts are the same but for a few words: only the stretch between is lined up.
            var same = 0
            while same < old.count, same < new.count, old[same] == new[same] { same += 1 }
            if boundary <= same { return boundary }
            var sameEnd = 0
            while sameEnd < old.count - same, sameEnd < new.count - same,
                  old[old.count - 1 - sameEnd] == new[new.count - 1 - sameEnd] { sameEnd += 1 }
            if boundary >= old.count - sameEnd { return new.count - (old.count - boundary) }
            let a = Array(old[same..<(old.count - sameEnd)]), b = Array(new[same..<(new.count - sameEnd)])
            guard a.count + b.count <= Self.longestChange else { return min(boundary, new.count) }
            // cost[i][j]: the fewest changes from a[..<i] to b[..<j].
            var cost = [[Int]](repeating: [Int](repeating: 0, count: b.count + 1), count: a.count + 1)
            for i in 0...a.count { cost[i][0] = i }
            for j in 0...b.count { cost[0][j] = j }
            for i in stride(from: 1, through: a.count, by: 1) {
                for j in stride(from: 1, through: b.count, by: 1) {
                    cost[i][j] = min(cost[i - 1][j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1),
                                     cost[i - 1][j] + 1, cost[i][j - 1] + 1)
                }
            }
            // Back from the end, the place is where the line-up crosses `target`, before any words added there.
            let target = boundary - same
            var (i, j) = (a.count, b.count)
            var place = j
            while i > 0 || j > 0 {
                if i == target { place = j }
                if i > 0, j > 0, cost[i][j] == cost[i - 1][j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1) {
                    (i, j) = (i - 1, j - 1)
                } else if i > 0, cost[i][j] == cost[i - 1][j] + 1 {
                    i -= 1
                } else {
                    j -= 1
                }
            }
            if i == target { place = j }
            return same + place
        }

        private static func key(_ word: Substring) -> String {
            let letters = word.lowercased().filter { $0.isLetter || $0.isNumber }
            return letters.isEmpty ? word.lowercased() : letters
        }

        private static func words(_ text: String) -> [Substring] {
            text.split(whereSeparator: { $0.isWhitespace || $0.isNewline })
        }
    }

    /// How long to wait for the recognizer's last words after listening stops.
    public static let lastWordsSeconds: TimeInterval = 1

    /// What Accessibility says of a text field: how long its text is, and where the selection is.
    public struct FieldState: Equatable, Sendable {
        public var characters: Int
        public var location: Int
        public var length: Int

        public init(characters: Int, location: Int, length: Int) {
            self.characters = characters
            self.location = location
            self.length = length
        }
    }

    public enum Typed: Equatable, Sendable {
        /// The words are in the field.
        case inserted
        /// The field is as it was: it took the request and did nothing, so pasting is safe.
        case untouched
        /// The field changed, but not provably by the words: the user may have typed or clicked meanwhile. Pasting
        /// could type them twice, so they're offered on the clipboard instead.
        case unclear
    }

    /// Whether `text`, which replaced the selection in `before`, is what changed the field to `now`. The field must
    /// have grown by exactly the words, with the cursor right after them, and the words must read back from where
    /// they were put. `readBack` is the field's text from the old selection's start for the words' length, or nil
    /// for a field that can't be read, which is never proof.
    public static func typed(_ text: String, before: FieldState, now: FieldState, readBack: String?) -> Typed {
        guard now != before else { return .untouched }
        let added = text.utf16.count
        let grew = now.characters == before.characters - before.length + added
            && now.location == before.location + added && now.length == 0
        guard grew else { return .unclear }
        // Size and cursor alone could be a key the user typed, so a field that can't be read back proves nothing.
        return readBack == text ? .inserted : .unclear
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
