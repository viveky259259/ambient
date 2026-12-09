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

    /// Hands that touch nothing: no other app's field, no key presses.
    private func hands(type: Dictation.Typed, during wait: @escaping () -> Void = {},
                       pasted: @escaping () -> Void = {}) -> TextInserter.Hands {
        TextInserter.Hands(secure: { false }, stillFocused: { true }, characterBeforeCursor: { nil },
                           type: { _ in
                               wait()
                               return type
                           },
                           waitForModifiers: { wait() }, pressPaste: pasted)
    }

    /// The whole delivery, with secure input coming on while it waits to see whether the field took the words. The
    /// field changed without proving it, which is the path that would otherwise copy them.
    @Test func secureInputDuringTheAccessibilityWaitDeliversNothing() async {
        var seen = false
        var pasted = false
        let clipboard = NSPasteboard.general.changeCount

        let route = await TextInserter.insert("my secret words", into: TextInserter.Target(element: nil, pid: nil),
                                              refused: { seen },
                                              hands: hands(type: .unclear, during: { seen = true }, pasted: { pasted = true }))

        #expect(route == .refused)
        #expect(!pasted)
        #expect(NSPasteboard.general.changeCount == clipboard)
    }

    /// The same for the paste path: the field ignored the words, and secure input comes on while delivery waits for
    /// the shortcut's keys to come up.
    @Test func secureInputDuringThePasteWaitDeliversNothing() async {
        var waits = 0
        var seen = false
        var pasted = false
        let clipboard = NSPasteboard.general.changeCount

        let route = await TextInserter.insert("my secret words", into: TextInserter.Target(element: nil, pid: nil),
                                              refused: { seen },
                                              hands: hands(type: .untouched, during: {
                                                  waits += 1
                                                  // The first wait is for the field, the second for the keys.
                                                  if waits == 2 { seen = true }
                                              }, pasted: { pasted = true }))

        #expect(route == .refused)
        #expect(!pasted)
        #expect(NSPasteboard.general.changeCount == clipboard)
    }

    @Test func wordsTheFieldTookAreNotPastedToo() async {
        var pasted = false
        let clipboard = NSPasteboard.general.changeCount
        let route = await TextInserter.insert("hello", into: TextInserter.Target(element: nil, pid: nil),
                                              hands: hands(type: .inserted, pasted: { pasted = true }))
        #expect(route == .accessibility)
        #expect(!pasted)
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
