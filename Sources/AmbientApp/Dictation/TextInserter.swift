import AmbientCore
import AppKit
import ApplicationServices
import Carbon
import os

/// Types text where the cursor is, in whichever app has it: through Accessibility when the field takes it, and by
/// pasting when it doesn't (browsers, Electron apps and terminals mostly don't).
enum TextInserter {
    /// Where the cursor was when dictation started, to check it's still there when the words are ready.
    struct Target {
        let element: AXUIElement?
        let pid: pid_t?
    }

    /// Where the words went.
    enum Route: String {
        case accessibility, paste
        /// The cursor had left the field they were for, so they're on the clipboard for the user to paste.
        case clipboard
        /// The field changed as they were typed, but not provably by them, so they're on the clipboard in case
        /// they're missing: pasting could have typed them twice.
        case unverified
        /// Typed live, they'd need pasting while the shortcut's keys are still held, with no app to send ⌘V to by
        /// itself: they wait until the keys are up. Nothing was typed or copied.
        case deferred
        /// The cursor is in a password field now: they went nowhere.
        case refused
    }

    /// Called after the clipboard is put back as it was, which looks like a new copy to anything watching it.
    static var onClipboardRestored: () -> Void = {}

    private static let log = Logger(subsystem: "com.viveky259259.Ambient", category: "dictation")

    static func target() -> Target {
        Target(element: focusedElement(), pid: NSWorkspace.shared.frontmostApplication?.processIdentifier)
    }

    /// macOS has secure input on, as it does while a password field has the cursor.
    static var isSecureInputOn: Bool { IsSecureEventInputEnabled() }

    /// A password field, where nothing should be dictated or left on the clipboard.
    static func isSecure(_ target: Target) -> Bool {
        if isSecureInputOn { return true }
        guard let element = target.element else { return false }
        return string(element, kAXSubroleAttribute) == (kAXSecureTextFieldSubrole as String)
    }

    static func stillFocused(_ target: Target) -> Bool {
        let now = Self.target()
        guard now.pid == target.pid else { return false }
        // An app without an accessibility tree: the same app in front is all there is to go by.
        guard let was = target.element, let current = now.element else { return true }
        return CFEqual(was, current)
    }

    /// What delivery reaches outside this process: the other app's field, the keyboard and what macOS says of secure
    /// input. Tests put their own in, so a test never types into whatever app is in front.
    struct Hands {
        /// The cursor is in a password field, or secure input is on.
        var secure: () -> Bool
        /// The cursor is still in the field the words were dictated for.
        var stillFocused: () -> Bool
        var characterBeforeCursor: () -> Character?
        /// Replaces the selection through Accessibility, and waits to see whether the field took the words.
        var type: @MainActor (String) async -> Dictation.Typed
        /// Waits for the shortcut's own keys to come up: they would turn ⌘V into ⌃⌥⌘V.
        var waitForModifiers: @MainActor () async -> Void
        /// Any of ⌃ ⌥ ⇧ ⌘ is held now.
        var modifiersDown: () -> Bool = { false }
        var pressPaste: () -> Void
        /// Presses ⌘V in the target app alone, with only ⌘ on the key, so keys held down meanwhile aren't added to it.
        /// Nil when there's no app to send it to.
        var pressPasteToApp: (() -> Void)? = nil

        static func real(for target: Target) -> Hands {
            Hands(secure: { isSecure(TextInserter.target()) },
                  stillFocused: { TextInserter.stillFocused(target) },
                  characterBeforeCursor: { focusedElement().flatMap(TextInserter.characterBeforeCursor) },
                  type: { text in
                      guard let element = focusedElement() else { return .untouched }
                      return await insertThroughAccessibility(text, into: element)
                  },
                  waitForModifiers: {
                      for _ in 0..<40 where !NSEvent.modifierFlags.intersection([.control, .option, .command, .shift]).isEmpty {
                          try? await Task.sleep(nanoseconds: 25_000_000)
                      }
                  },
                  modifiersDown: { !NSEvent.modifierFlags.intersection([.control, .option, .command, .shift]).isEmpty },
                  pressPaste: {
                      let source = CGEventSource(stateID: .combinedSessionState)
                      for down in [true, false] {
                          let event = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: down)
                          event?.flags = .maskCommand
                          event?.post(tap: .cghidEventTap)
                      }
                  },
                  pressPasteToApp: target.pid.map { pid in {
                      // Sent to the app itself rather than through the keyboard, the event keeps the flags it's given:
                      // the ⌃⌥ of a held shortcut aren't merged into it.
                      for down in [true, false] {
                          let event = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: down)
                          event?.flags = .maskCommand
                          event?.postToPid(pid)
                      }
                  } })
        }
    }

    /// Types `transcript` at the cursor, as long as it's still in `target`, the field it was dictated for. Nil when
    /// there was nothing to type.
    /// `refused` says whether secure input has been on at any point since dictation started. `continuing` is for
    /// words that follow others typed in this dictation. `live` is for words typed while still listening: then
    /// nothing is copied when they can't be typed, since more are coming and the caller keeps them for the end, and
    /// they're never pasted while the shortcut's keys are held.
    @MainActor static func insert(_ transcript: String, into target: Target,
                                  refused: @escaping () -> Bool = { false }, continuing: Bool = false,
                                  live: Bool = false, hands: Hands? = nil) async -> Route? {
        let hands = hands ?? .real(for: target)
        if let route = check(transcript, refused, hands, offering: !live, continuing: continuing) { return route }
        let before = continuing ? nil : hands.characterBeforeCursor()
        guard let text = Dictation.insertion(transcript, before: before, continuing: continuing) else { return nil }
        let app = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "?"
        switch await hands.type(text) {
        case .inserted:
            log.notice("dictation: \(text.count) characters into \(app, privacy: .public) via Accessibility")
            return .accessibility
        case .unclear:
            // The wait for the field was long enough for the cursor to reach a password field.
            let route: Route = live ? (refused() || hands.secure() ? .refused : .unverified)
                                    : offer(text, as: .unverified, refused: refused, hands: hands)
            log.notice("dictation: \(text.count) characters for \(app, privacy: .public): \(route.rawValue, privacy: .public)")
            return route
        case .untouched:
            break
        }
        // Holding the shortcut, ⌘V through the keyboard would come out as ⌃⌥⌘V: it goes to the app by itself instead.
        let held = live && hands.modifiersDown()
        if held, hands.pressPasteToApp == nil { return .deferred }
        let route = await paste(text, transcript: transcript, refused: refused, offering: !live, held: held,
                                continuing: continuing, hands: hands)
        log.notice("dictation: \(text.count) characters into \(app, privacy: .public) via \(route.rawValue, privacy: .public)")
        return route
    }

    /// Why the words can't be typed right now, if they can't: the cursor is in a password field, where they go
    /// nowhere, or it left the field they were for, and they go on the clipboard. Asked again after every wait, since
    /// the user can click elsewhere during one.
    /// Words `continuing` others go on the clipboard with the space that joins them, to be pasted after those.
    private static func check(_ transcript: String, _ refused: () -> Bool, _ hands: Hands, offering: Bool = true,
                              continuing: Bool = false) -> Route? {
        if refused() || hands.secure() { return .refused }
        guard hands.stillFocused() else {
            guard offering else { return .clipboard }
            let text = continuing ? Dictation.insertion(transcript, before: nil, continuing: true) : nil
            return offer(text ?? transcript.trimmingCharacters(in: .whitespacesAndNewlines), as: .clipboard,
                         refused: refused, hands: hands)
        }
        return nil
    }

    /// Leaves `text` on the clipboard for the user to paste, as `route`, unless secure input is on or was seen: then
    /// it goes nowhere. Every copy of dictated words goes through here, so none skips that look.
    static func offer(_ text: String, as route: Route, refused: () -> Bool, hands: Hands? = nil) -> Route {
        if refused() || (hands?.secure() ?? isSecure(Self.target())) { return .refused }
        copy(text)
        return route
    }

    private static func copy(_ text: String) {
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(text, forType: .string)
    }

    // MARK: - Accessibility

    /// Electron apps (Claude, Codex) build their accessibility tree only when asked, through AXManualAccessibility.
    private static func focusedElement() -> AXUIElement? {
        if let app = NSWorkspace.shared.frontmostApplication {
            AXUIElementSetAttributeValue(AXUIElementCreateApplication(app.processIdentifier),
                                         "AXManualAccessibility" as CFString, kCFBooleanTrue)
        }
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(AXUIElementCreateSystemWide(), kAXFocusedUIElementAttribute as CFString,
                                            &focused) == .success, let focused,
              CFGetTypeID(focused) == AXUIElementGetTypeID() else { return nil }
        // The type check above makes this cast safe.
        return (focused as! AXUIElement)
    }

    /// Replaces the selection (or the empty one at the cursor) and waits to see the words in the field. Many fields say
    /// yes and do nothing, so only that counts: the field grew by them with the cursor right after, and they read back
    /// from where they were put (`Dictation.typed`). The cursor moving or a key typed meanwhile isn't that. A field that
    /// changed without proving it gets the words on the clipboard, since pasting then could type them twice.
    @MainActor private static func insertThroughAccessibility(_ text: String,
                                                              into element: AXUIElement) async -> Dictation.Typed {
        var settable = DarwinBoolean(false)
        guard AXUIElementIsAttributeSettable(element, kAXSelectedTextAttribute as CFString, &settable) == .success,
              settable.boolValue, let before = fingerprint(element) else { return .untouched }
        guard AXUIElementSetAttributeValue(element, kAXSelectedTextAttribute as CFString, text as CFString) == .success else {
            return .untouched
        }
        var outcome = Dictation.Typed.untouched
        for _ in 0..<8 {
            if let now = fingerprint(element) {
                let readBack = string(element, from: before.location, length: text.utf16.count)
                outcome = Dictation.typed(text, before: before, now: now, readBack: readBack)
                if outcome == .inserted { return .inserted }
            }
            try? await Task.sleep(nanoseconds: 25_000_000)
        }
        return outcome
    }

    private static func string(_ element: AXUIElement, from location: Int, length: Int) -> String? {
        var range = CFRange(location: location, length: length)
        guard let parameter = AXValueCreate(.cfRange, &range) else { return nil }
        var value: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(element, kAXStringForRangeParameterizedAttribute as CFString,
                                                         parameter, &value) == .success else { return nil }
        return value as? String
    }

    private static func fingerprint(_ element: AXUIElement) -> Dictation.FieldState? {
        var count: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXNumberOfCharactersAttribute as CFString, &count) == .success,
              let characters = count as? Int, let range = selectedRange(element) else { return nil }
        return Dictation.FieldState(characters: characters, location: range.location, length: range.length)
    }

    private static func selectedRange(_ element: AXUIElement) -> CFRange? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var range = CFRange()
        // The type check above makes this cast safe.
        guard AXValueGetValue(value as! AXValue, .cfRange, &range) else { return nil }
        return range
    }

    /// The character just before the cursor, asked for by itself: a long document's whole text is never read.
    private static func characterBeforeCursor(_ element: AXUIElement) -> Character? {
        guard let range = selectedRange(element), range.location > 0 else { return nil }
        return string(element, from: range.location - 1, length: 1)?.last
    }

    private static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value as? String
    }

    // MARK: - Paste

    /// Presses ⌘V with `text` on the clipboard, then puts the clipboard back as it was.
    @MainActor private static func paste(_ text: String, transcript: String, refused: () -> Bool, offering: Bool,
                                         held: Bool = false, continuing: Bool = false, hands: Hands) async -> Route {
        if !held { await hands.waitForModifiers() }
        // That wait, and the one for Accessibility before it, is long enough to click into another field.
        if let route = check(transcript, refused, hands, offering: offering, continuing: continuing) { return route }
        let board = NSPasteboard.general
        let saved: [NSPasteboardItem] = (board.pasteboardItems ?? []).map { item in
            let copy = NSPasteboardItem()
            for type in item.types {
                if let data = item.data(forType: type) { copy.setData(data, forType: type) }
            }
            return copy
        }
        board.clearContents()
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        // Clipboard managers leave out what's marked as passing through (nspasteboard.org).
        item.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
        board.writeObjects([item])
        let ours = board.changeCount

        if held, let pressPasteToApp = hands.pressPasteToApp { pressPasteToApp() } else { hands.pressPaste() }
        // The app reads the clipboard when it gets round to the key, so it stays ours for a moment.
        try? await Task.sleep(nanoseconds: 400_000_000)
        // Something copied meanwhile is newer than what was saved, and stays.
        guard board.changeCount == ours else { return .paste }
        board.clearContents()
        if !saved.isEmpty { board.writeObjects(saved) }
        onClipboardRestored()
        return .paste
    }
}
