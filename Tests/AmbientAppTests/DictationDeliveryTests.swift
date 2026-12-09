@testable import AmbientApp
@testable import AmbientCore
import AppKit
import Testing

@MainActor @Suite struct DictationDeliveryTests {
    /// The delivery path itself: once secure input has been seen in a dictation, the words are typed nowhere and never
    /// reach the clipboard, wherever the cursor is by then.
    @Test func wordsSaidAroundAPasswordFieldReachNeitherAFieldNorTheClipboard() async {
        var latch = Dictation.SecureLatch()
        latch.observe(true)   // a look while the password field had the cursor
        latch.observe(false)  // back in an ordinary field when the words are ready
        let seen = latch.tripped
        let clipboard = NSPasteboard.general.changeCount

        let route = await TextInserter.insert("my secret words", into: TextInserter.target(), refused: { seen })

        #expect(route == .refused)
        #expect(NSPasteboard.general.changeCount == clipboard)
    }

    /// Secure input comes on during the wait to see whether the field took the words: it was off at the look before
    /// the wait, and on at the one before the copy.
    @Test func secureInputSeenDuringTheWaitKeepsTheWordsOffTheClipboard() {
        var looks = 0
        let refused = {
            looks += 1
            return looks > 1
        }
        let before = refused()
        let clipboard = NSPasteboard.general.changeCount

        let unverified = TextInserter.offer("my secret words", as: .unverified, refused: refused)
        let moved = TextInserter.offer("my secret words", as: .clipboard, refused: refused)

        #expect(!before)
        #expect(unverified == .refused)
        #expect(moved == .refused)
        #expect(NSPasteboard.general.changeCount == clipboard)
    }

    @Test func nothingSaidIsNothingToDeliver() async {
        let clipboard = NSPasteboard.general.changeCount
        let route = await TextInserter.insert("   ", into: TextInserter.target(), refused: { true })
        // Refusal comes first: it doesn't depend on what was said.
        #expect(route == .refused)
        #expect(NSPasteboard.general.changeCount == clipboard)
    }
}
