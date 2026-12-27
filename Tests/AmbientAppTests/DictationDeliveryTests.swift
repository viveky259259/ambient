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
                       pasted: @escaping () -> Void = {}, focused: Bool = true, keysHeld: Bool = false,
                       pastedToApp: (() -> Void)? = nil, before: Character? = "d",
                       typed: @escaping (String) -> Void = { _ in }) -> TextInserter.Hands {
        TextInserter.Hands(secure: { false }, stillFocused: { focused }, characterBeforeCursor: { before },
                           type: { text in
                               typed(text)
                               wait()
                               return type
                           },
                           waitForModifiers: { wait() }, modifiersDown: { keysHeld }, pressPaste: pasted,
                           pressPasteToApp: pastedToApp)
    }

    private let anywhere = TextInserter.Target(element: nil, pid: nil)

    // MARK: - Typed while listening

    @Test func wordsThatFollowAreJoinedWhateverTheFieldSays() async {
        var typed: [String] = []
        let first = await TextInserter.insert("please send", into: anywhere, live: true,
                                              hands: hands(type: .inserted, typed: { typed.append($0) }))
        // A field that can't say what's before the cursor: the space comes from following the first words.
        let next = await TextInserter.insert("the notes", into: anywhere, continuing: true, live: true,
                                             hands: hands(type: .inserted, before: nil, typed: { typed.append($0) }))
        #expect(first == .accessibility && next == .accessibility)
        // The first goes by the character before the cursor, the next by its place after the first.
        #expect(typed == [" please send", " the notes"])
    }

    /// The cursor left the field before the last words: they go on the clipboard with the space that joins them to
    /// the words already typed, so pasting them back there doesn't run them together.
    @Test func theLastWordsOnTheClipboardKeepTheirSpace() async {
        let saved = NSPasteboard.general.string(forType: .string)
        defer {
            NSPasteboard.general.clearContents()
            if let saved { NSPasteboard.general.setString(saved, forType: .string) }
        }
        let route = await TextInserter.insert("the notes", into: anywhere, continuing: true,
                                              hands: hands(type: .inserted, focused: false))
        #expect(route == .clipboard)
        #expect(NSPasteboard.general.string(forType: .string) == " the notes")
    }

    /// Holding the shortcut in an app that only takes pasting (Claude, browsers, terminals): ⌘V goes to that app
    /// by itself, with only ⌘ on it, so the held ⌃⌥ don't make it ⌃⌥⌘V, and the words don't wait for the keys.
    @Test func wordsThatNeedPastingArePastedStraightIntoTheAppWhileTheKeysAreHeld() async {
        var waited = false
        var pasted = false
        var pastedToApp = false
        var held = hands(type: .untouched, pasted: { pasted = true }, keysHeld: true,
                         pastedToApp: { pastedToApp = true })
        held.waitForModifiers = { waited = true }
        let route = await TextInserter.insert("please send", into: anywhere, live: true, hands: held)
        #expect(route == .paste)
        #expect(pastedToApp && !pasted)
        #expect(!waited)
    }

    /// Holding the shortcut, ⌘V would come out as ⌃⌥⌘V: with no app to send it to, the words wait for the keys.
    @Test func wordsThatNeedPastingWaitWhileTheKeysAreHeld() async {
        var pasted = false
        let clipboard = NSPasteboard.general.changeCount
        let route = await TextInserter.insert("please send", into: anywhere, live: true,
                                              hands: hands(type: .untouched, pasted: { pasted = true }, keysHeld: true))
        #expect(route == .deferred)
        #expect(!pasted)
        #expect(NSPasteboard.general.changeCount == clipboard)
    }

    /// More words are coming, so nothing is copied yet: the caller offers them all once listening stops.
    @Test func aMovedCursorWhileListeningCopiesNothingYet() async {
        var typed = false
        let clipboard = NSPasteboard.general.changeCount
        let route = await TextInserter.insert("please send", into: anywhere, live: true,
                                              hands: hands(type: .inserted, focused: false, typed: { _ in typed = true }))
        #expect(route == .clipboard)
        #expect(!typed)
        #expect(NSPasteboard.general.changeCount == clipboard)
    }

    /// A moment with the cursor elsewhere (a notification, another app taking it) pauses typing as the words come;
    /// it doesn't end it. What can't be undone or would double up does.
    @Test func aCursorAwayForAMomentPausesTypingAsTheWordsCome() {
        #expect(DictationController.liveStep(after: .clipboard) == .later)
        #expect(DictationController.liveStep(after: .accessibility) == .next)
        #expect(DictationController.liveStep(after: .paste) == .next)
        #expect(DictationController.liveStep(after: nil) == .next)
        #expect(DictationController.liveStep(after: .unverified) == .stop)
        #expect(DictationController.liveStep(after: .deferred) == .stop)
        #expect(DictationController.liveStep(after: .refused) == .stop)
    }

    @Test func aFieldThatCantBeTrustedWhileListeningCopiesNothingYet() async {
        let clipboard = NSPasteboard.general.changeCount
        let route = await TextInserter.insert("please send", into: anywhere, live: true, hands: hands(type: .unclear))
        #expect(route == .unverified)
        #expect(NSPasteboard.general.changeCount == clipboard)
    }

    // MARK: - Secure input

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
