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
