@testable import AmbientCore
import Testing

@Suite struct DictationStepTests {
    @Test func aPressStartsListening() {
        #expect(Dictation.step(.pressed, listening: false, latched: false, held: 0) == .start)
    }

    @Test func lettingGoAfterHoldingTypesIt() {
        #expect(Dictation.step(.released, listening: true, latched: false, held: 1.2) == .finish)
    }

    @Test func aTapKeepsListeningUntilTheNextPress() {
        #expect(Dictation.step(.released, listening: true, latched: false, held: 0.1) == .latch)
        #expect(Dictation.step(.released, listening: true, latched: true, held: 3) == .nothing)
        #expect(Dictation.step(.pressed, listening: true, latched: true, held: 0) == .finish)
    }

    @Test func aReleaseWithNothingListeningDoesNothing() {
        // The press only asked for permission, or was refused.
        #expect(Dictation.step(.released, listening: false, latched: false, held: 2) == .nothing)
    }

    @Test func keyRepeatWhileHeldDoesNothing() {
        #expect(Dictation.step(.pressed, listening: true, latched: false, held: 0) == .nothing)
    }

    /// Listening begins a moment after the press, once the microphone check answers. A tap's release can come before
    /// that: it still latches, so the next press stops it rather than latching then.
    @Test func aTapLetGoBeforeListeningBeginsStillLatches() {
        #expect(Dictation.step(.released, listening: false, latched: false, held: 0.1, starting: true) == .latch)
        #expect(Dictation.step(.released, listening: false, latched: false, held: 2, starting: true) == .latch)
        #expect(Dictation.step(.pressed, listening: true, latched: true, held: 0) == .finish)
    }

    @Test func aPressWhileStartingDoesNothing() {
        // Key repeat, or a second press before listening has begun: one dictation starts, not two.
        #expect(Dictation.step(.pressed, listening: false, latched: false, held: 0, starting: true) == .nothing)
    }
}

@Suite struct DictationStreamTests {
    @Test func theLatestWordsWaitForMoreToFollow() {
        var stream = Dictation.Stream()
        #expect(stream.settled(in: "please") == nil)
        #expect(stream.settled(in: "please send") == nil)
        #expect(stream.settled(in: "please send the") == "please")
        #expect(stream.settled(in: "please send the notes to") == "send the")
        // Nothing new has settled.
        #expect(stream.settled(in: "please send the notes to") == nil)
    }

    @Test func theRestComesWhenListeningStops() {
        var stream = Dictation.Stream()
        _ = stream.settled(in: "please send the notes")
        #expect(stream.rest(of: "Please send the notes today.") == "the notes today.")
        #expect(stream.rest(of: "Please send the notes today.") == nil)
    }

    @Test func aShortDictationIsTypedWholeAtTheEnd() {
        var stream = Dictation.Stream()
        #expect(stream.settled(in: "thank you") == nil)
        #expect(stream.rest(of: "Thank you.") == "Thank you.")
    }

    @Test func aWordChangedAfterItWasTypedStaysAndTheOthersFollow() {
        var stream = Dictation.Stream()
        #expect(stream.settled(in: "their going to the") == "their going")
        // The recognizer now says "they're": what's typed stays, and nothing is typed twice.
        #expect(stream.settled(in: "they're going to the shop now") == "to the")
        #expect(stream.rest(of: "They're going to the shop now.") == "shop now.")
    }

    /// The recognizer merges two words already typed into one: the word after them is still typed, once.
    @Test func wordsMergedAfterTheyWereTypedSkipNothing() {
        var stream = Dictation.Stream()
        #expect(stream.settled(in: "I have twenty one dogs and cats") == "I have twenty one dogs")
        #expect(stream.settled(in: "I have 21 dogs and cats now please") == "and cats")
        #expect(stream.rest(of: "I have 21 dogs and cats now, please.") == "now, please.")
    }

    /// The other way round: one word typed is split into two, and nothing already typed comes again.
    @Test func aWordSplitAfterItWasTypedRepeatsNothing() {
        var stream = Dictation.Stream()
        #expect(stream.settled(in: "I have 21 dogs and cats") == "I have 21 dogs")
        #expect(stream.settled(in: "I have twenty one dogs and cats now please") == "and cats")
    }

    /// The last words typed are the ones merged: what follows them is still typed, once.
    @Test func theLastWordsTypedMergedSkipNothing() {
        var stream = Dictation.Stream()
        #expect(stream.settled(in: "I have twenty one and cats") == "I have twenty one")
        #expect(stream.settled(in: "I have 21 and cats now please") == "and cats")
    }

    /// A transcript that's shorter at the end, its last word typed one said earlier too: nothing typed comes again.
    @Test func aShorterTranscriptEndingOnARepeatedWordRepeatsNothing() {
        var stream = Dictation.Stream()
        #expect(stream.settled(in: "the cat and the dog ran") == "the cat and the")
        #expect(stream.rest(of: "the cat and") == nil)
    }

    /// The transcript falls short of the words typed for a moment, then has them again: none is typed twice.
    @Test func wordsTypedThatDropOutAndComeBackAreNotTypedAgain() {
        var stream = Dictation.Stream()
        #expect(stream.settled(in: "one two three four a b") == "one two three four")
        #expect(stream.settled(in: "one two three") == nil)
        #expect(stream.settled(in: "one two three four a b") == nil)
        #expect(stream.settled(in: "one two three four a b c") == "a")
    }

    /// A word said again, as "the" often is, isn't taken for the last one typed when it's further on.
    @Test func aRepeatedWordDoesNotSkipAhead() {
        var stream = Dictation.Stream()
        #expect(stream.settled(in: "send the notes to") == "send the")
        #expect(stream.settled(in: "send the notes to the team today") == "notes to the")
    }

    @Test func fewerWordsThanWereTypedAddsNothing() {
        var stream = Dictation.Stream()
        _ = stream.settled(in: "one two three four five")
        #expect(stream.settled(in: "one two") == nil)
        #expect(stream.rest(of: "one two") == nil)
    }

    @Test func wordsThatFollowAreJoinedByASpace() {
        #expect(Dictation.insertion("send the", before: nil, continuing: true) == " send the")
        #expect(Dictation.insertion(", and more", before: nil, continuing: true) == ", and more")
        #expect(Dictation.insertion("  ", before: nil, continuing: true) == nil)
    }
}

@Suite struct DictationTypedTests {
    private let before = Dictation.FieldState(characters: 10, location: 4, length: 0)

    @Test func theWordsAtTheCursorWithTheFieldThatMuchLonger() {
        let now = Dictation.FieldState(characters: 15, location: 9, length: 0)
        #expect(Dictation.typed("hello", before: before, now: now, readBack: "hello") == .inserted)
    }

    @Test func aFieldThatCantBeReadBackProvesNothing() {
        // The right size and cursor could be a key the user typed into a field that ignored the words.
        let now = Dictation.FieldState(characters: 15, location: 9, length: 0)
        #expect(Dictation.typed("hello", before: before, now: now, readBack: nil) == .unclear)
        let one = Dictation.FieldState(characters: 11, location: 5, length: 0)
        #expect(Dictation.typed("a", before: before, now: one, readBack: nil) == .unclear)
    }

    @Test func aSelectionIsReplaced() {
        let selected = Dictation.FieldState(characters: 10, location: 4, length: 3)
        let now = Dictation.FieldState(characters: 12, location: 9, length: 0)
        #expect(Dictation.typed("hello", before: selected, now: now, readBack: "hello") == .inserted)
    }

    @Test func aFieldThatDidNothingIsSafeToPasteInto() {
        #expect(Dictation.typed("hello", before: before, now: before, readBack: nil) == .untouched)
    }

    @Test func aKeyTypedMeanwhileIsNotTheWords() {
        // One character dictated, the field ignored it, and the user typed another: same size, same cursor.
        let now = Dictation.FieldState(characters: 11, location: 5, length: 0)
        #expect(Dictation.typed("a", before: before, now: now, readBack: "x") == .unclear)
    }

    @Test func aMovedCursorOverTheSameWordsIsNotTheWords() {
        // The words were already in the field, and the cursor only moved: nothing grew.
        let now = Dictation.FieldState(characters: 10, location: 9, length: 0)
        #expect(Dictation.typed("hello", before: before, now: now, readBack: "hello") == .unclear)
    }
}

@Suite struct DictationSecureLatchTests {
    @Test func aBriefSecureIntervalIsRemembered() {
        var latch = Dictation.SecureLatch()
        let before = latch.observe(false)
        let during = latch.observe(true)
        // Back in an ordinary field by the time the words are ready: still refused.
        let after = latch.observe(false)
        #expect(!before)
        #expect(during)
        #expect(after)
        #expect(latch.tripped)
    }

    @Test func aNewDictationStartsClean() {
        var latch = Dictation.SecureLatch()
        latch.observe(true)
        latch = Dictation.SecureLatch()
        let seen = latch.observe(false)
        #expect(!seen)
    }
}

@Suite struct DictationTextTests {
    @Test func nothingSaidTypesNothing() {
        #expect(Dictation.insertion("  \n", before: "a") == nil)
    }

    @Test func aSpaceGoesBetweenItAndTheWordBefore() {
        #expect(Dictation.insertion(" hello there ", before: "d") == " hello there")
        #expect(Dictation.insertion("Next sentence.", before: ".") == " Next sentence.")
    }

    @Test func noSpaceAtTheStartOrAfterOne() {
        #expect(Dictation.insertion("hello", before: nil) == "hello")
        #expect(Dictation.insertion("hello", before: " ") == "hello")
        #expect(Dictation.insertion("hello", before: "\n") == "hello")
        #expect(Dictation.insertion("hello", before: "(") == "hello")
    }

    @Test func punctuationJoinsTheWordBefore() {
        #expect(Dictation.insertion(", and more", before: "d") == ", and more")
    }

    @Test func aSilentMicrophoneIsNamed() {
        #expect(Dictation.nothingHeard(peak: 0, input: "Ambient Microphone")
            == "No sound from Ambient Microphone. Check the input in System Settings › Sound.")
        #expect(Dictation.nothingHeard(peak: 0, input: nil).hasPrefix("No sound from the microphone."))
        #expect(Dictation.nothingHeard(peak: 0.3, input: "Ambient Microphone") == "Didn't catch that")
    }

    @Test func theTailStartsAtAWord() {
        let text = "one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen"
        let tail = Dictation.tail(text, limit: 30)
        #expect(tail.hasPrefix("…"))
        #expect(tail.hasSuffix("fifteen"))
        #expect(tail.count <= 31)
        #expect(!tail.dropFirst().hasPrefix(" "))
        #expect(Dictation.tail("short") == "short")
    }
}

@Suite struct KeyHoldTests {
    @Test func aHoldIsTimedFromTheFirstPressNotTheRepeats() {
        var hold = KeyHold()
        let first = hold.press(at: 10)
        // macOS repeats the press while the key stays down.
        let repeats = [10.5, 10.55, 12.4].map { hold.press(at: $0) }
        let held = hold.release(at: 13)
        #expect(first)
        #expect(repeats == [false, false, false])
        #expect(held == 3)
    }

    @Test func aPressAfterLettingGoIsNew() {
        var hold = KeyHold()
        _ = hold.press(at: 1)
        let tap = hold.release(at: 1.1)
        let next = hold.press(at: 1.3)
        #expect(tap != nil && tap! < Dictation.tapSeconds)
        #expect(next)
    }

    @Test func aReleaseWithoutAPressIsIgnored() {
        var hold = KeyHold()
        let held = hold.release(at: 5)
        #expect(held == nil)
    }

    @Test func aPressLongAfterTheLastCountsEvenIfTheReleaseWasMissed() {
        var hold = KeyHold()
        _ = hold.press(at: 1)
        let later = hold.press(at: 1 + KeyHold.repeatGap + 1)
        #expect(later)
    }
}
