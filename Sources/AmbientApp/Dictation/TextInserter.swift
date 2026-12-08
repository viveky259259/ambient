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

    enum Route: String {
        case accessibility, paste
    }

    private static let log = Logger(subsystem: "com.viveky259259.Ambient", category: "dictation")

    static func target() -> Target {
        Target(element: focusedElement(), pid: NSWorkspace.shared.frontmostApplication?.processIdentifier)
    }

    /// A password field, where nothing should be dictated or left on the clipboard.
    static func isSecure(_ target: Target) -> Bool {
        if IsSecureEventInputEnabled() { return true }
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

    /// Types `transcript` at the cursor. Nil when there was nothing to type.
    @MainActor static func insert(_ transcript: String) async -> Route? {
        let element = focusedElement()
        guard let text = Dictation.insertion(transcript, before: element.flatMap(characterBeforeCursor)) else { return nil }
        let app = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "?"
        if let element, await insertThroughAccessibility(text, into: element) {
            log.notice("dictation: \(text.count) characters into \(app, privacy: .public) via Accessibility")
            return .accessibility
        }
        await paste(text)
        log.notice("dictation: \(text.count) characters into \(app, privacy: .public) via paste")
        return .paste
    }

    /// Puts `text` on the clipboard for the user to paste, when it can't be typed for them.
    static func copy(_ text: String) {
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

    /// Replaces the selection (or the empty one at the cursor) and waits to see the field change. Many fields say yes
    /// and do nothing, so only a change counts; without a way to see one, it isn't tried, since pasting after a silent
    /// success would type the words twice.
    @MainActor private static func insertThroughAccessibility(_ text: String, into element: AXUIElement) async -> Bool {
        var settable = DarwinBoolean(false)
        guard AXUIElementIsAttributeSettable(element, kAXSelectedTextAttribute as CFString, &settable) == .success,
              settable.boolValue, let before = fingerprint(element) else { return false }
        guard AXUIElementSetAttributeValue(element, kAXSelectedTextAttribute as CFString, text as CFString) == .success else {
            return false
        }
        for _ in 0..<8 {
            if let now = fingerprint(element), now != before { return true }
            try? await Task.sleep(nanoseconds: 25_000_000)
        }
        return false
    }

    private struct Fingerprint: Equatable {
        let characters: Int
        let location: Int
        let length: Int
    }

    private static func fingerprint(_ element: AXUIElement) -> Fingerprint? {
        var count: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXNumberOfCharactersAttribute as CFString, &count) == .success,
              let characters = count as? Int, let range = selectedRange(element) else { return nil }
        return Fingerprint(characters: characters, location: range.location, length: range.length)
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
        var one = CFRange(location: range.location - 1, length: 1)
        guard let parameter = AXValueCreate(.cfRange, &one) else { return nil }
        var value: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(element, kAXStringForRangeParameterizedAttribute as CFString,
                                                         parameter, &value) == .success else { return nil }
        return (value as? String)?.last
    }

    private static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value as? String
    }

    // MARK: - Paste

    /// Presses ⌘V with `text` on the clipboard, then puts the clipboard back as it was.
    @MainActor private static func paste(_ text: String) async {
        // The shortcut's own modifiers would turn ⌘V into ⌃⌥⌘V; wait for them to be released.
        for _ in 0..<40 where !NSEvent.modifierFlags.intersection([.control, .option, .command, .shift]).isEmpty {
            try? await Task.sleep(nanoseconds: 25_000_000)
        }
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

        let source = CGEventSource(stateID: .combinedSessionState)
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: down)
            event?.flags = .maskCommand
            event?.post(tap: .cghidEventTap)
        }
        // The app reads the clipboard when it gets round to the key, so it stays ours for a moment.
        try? await Task.sleep(nanoseconds: 400_000_000)
        // Something copied meanwhile is newer than what was saved, and stays.
        guard board.changeCount == ours else { return }
        board.clearContents()
        if !saved.isEmpty { board.writeObjects(saved) }
    }
}
