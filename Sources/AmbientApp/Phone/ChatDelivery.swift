import AmbientCore
import AppKit
import ApplicationServices
import Carbon.HIToolbox
import os

/// Puts a message from the phone into an agent's chat on this Mac, as if the user had typed it there: straight into
/// its tmux pane, or by bringing the chat to the front, pasting and pressing Return. It never types into a shell, never
/// into an app other than the chat's, and leaves the clipboard as it found it.
final class ChatDelivery {
    private let focuser = Focuser()
    private let work = DispatchQueue(label: "com.viveky259259.Ambient.delivery", qos: .userInitiated)
    private let log = Logger(subsystem: "com.viveky259259.Ambient", category: "phone")
    private var busy = false

    /// Whether the phone may offer to message this chat. Cheap: the state is sent often. `deliver` checks more closely.
    static func canMessage(_ session: Session) -> Bool {
        guard session.origin == nil, let host = session.host else { return false }
        if host.tmuxPane != nil, Tools.tmux != nil { return true }
        // Pasting presses keys, which needs Accessibility, and needs a way to the chat itself, not just its app.
        guard AXIsProcessTrusted() else { return false }
        return FocusPlanner.routes(for: session).contains { $0 != .activate }
    }

    /// Delivers `text` to `session`. `done`, on the main queue, gets nil, or why the message didn't go.
    func deliver(_ text: String, to session: Session, done: @escaping (String?) -> Void) {
        guard !busy else { return done("Another message is still on its way. Try again in a moment.") }
        guard Self.canMessage(session), let host = session.host else {
            return done("Ambient can't type into this chat. Open it on your Mac.")
        }
        guard Self.secondsSinceInput() >= Self.idleBeforePaste || host.tmuxPane != nil else {
            return done("Someone is using this Mac right now. Try again in a few seconds.")
        }
        busy = true
        let started = Date()
        log.notice("Delivering a message to \(session.id, privacy: .public)")
        let finish: (String?) -> Void = { [weak self] error in
            self?.busy = false
            let seconds = String(format: "%.1f", Date().timeIntervalSince(started))
            if let error {
                self?.log.notice("Message not delivered after \(seconds, privacy: .public) s: \(error, privacy: .public)")
            } else {
                self?.log.notice("Message delivered in \(seconds, privacy: .public) s")
            }
            done(error)
        }
        let text = Self.normalized(text)
        if let pane = host.tmuxPane {
            work.async {
                let error = Self.typeIntoTmux(text, pane: pane, socket: host.tmuxSocket, agentPid: host.agentPid)
                DispatchQueue.main.async { finish(error) }
            }
        } else {
            paste(text, into: session, host: host, finish: finish)
        }
    }

    // MARK: Screenshot

    /// What a chat looks like right now: its tmux pane's text, or a picture of its window, which means bringing the
    /// chat to the front for a moment and then giving the front back to whatever had it.
    enum Look {
        case image(Data)
        case text(String)
    }

    func look(at session: Session, done: @escaping (Result<Look, WindowShot.ShotError>) -> Void) {
        let fail: (String) -> Void = { done(.failure(WindowShot.ShotError($0))) }
        guard session.origin == nil, let host = session.host else { return fail("This chat isn't on your Mac.") }
        if let pane = host.tmuxPane, Tools.tmux != nil {
            work.async {
                let text = Self.tmuxText(pane: pane, socket: host.tmuxSocket)
                DispatchQueue.main.async {
                    if let text { done(.success(.text(text))) } else { fail("The chat's tmux pane is gone.") }
                }
            }
            return
        }
        guard WindowShot.allowed else {
            return fail("Allow Screen Recording for Ambient: Settings › Agents › Phone on your Mac.")
        }
        guard !busy else { return fail("Ambient is busy with another chat. Try again in a moment.") }
        guard Self.secondsSinceInput() >= Self.idleBeforePaste else {
            return fail("Someone is using this Mac right now. Try again in a few seconds.")
        }
        busy = true
        let started = Date()
        let before = NSWorkspace.shared.frontmostApplication
        let finish: (Result<Look, WindowShot.ShotError>) -> Void = { [weak self] result in
            self?.busy = false
            let seconds = String(format: "%.1f", Date().timeIntervalSince(started))
            switch result {
            case .success: self?.log.notice("Screenshot taken in \(seconds, privacy: .public) s")
            case let .failure(error):
                self?.log.notice("No screenshot after \(seconds, privacy: .public) s: \(error.message, privacy: .public)")
            }
            done(result)
        }
        log.notice("Screenshot of \(session.id, privacy: .public)")
        focuser.focus(session) { [weak self] route in
            guard let self else { return }
            guard let route else { return finish(.failure(WindowShot.ShotError("Ambient couldn't bring the chat to the front."))) }
            let settle: TimeInterval = if case .openURL = route { 1.2 } else { 0.5 }
            self.whenFrontmost(host, within: 3) { inFront in
                guard inFront, let app = NSWorkspace.shared.frontmostApplication else {
                    return finish(.failure(WindowShot.ShotError("The chat's app didn't come to the front.")))
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + settle) {
                    guard let window = WindowShot.frontWindow(of: app.processIdentifier) else {
                        return finish(.failure(WindowShot.ShotError("Ambient couldn't find the chat's window.")))
                    }
                    Task {
                        let shot = await WindowShot.capture(window)
                        await MainActor.run {
                            // Give the front back, unless someone has started using the Mac meanwhile.
                            if let before, before.processIdentifier != app.processIdentifier,
                               HostActivator.isFrontmost(host), Self.secondsSinceInput() >= 1 {
                                before.activate()
                            }
                            finish(shot.map { .image($0) })
                        }
                    }
                }
            }
        }
    }

    /// The last screenful or so of a tmux pane, as plain text.
    private static func tmuxText(pane: String, socket: String?) -> String? {
        let base = socket.map { ["-S", $0] } ?? []
        guard let text = Tools.run(Tools.tmux, base + ["capture-pane", "-p", "-J", "-t", pane, "-S", "-80"]) else {
            return nil
        }
        var lines = text.components(separatedBy: "\n")
        while let last = lines.last, last.trimmingCharacters(in: .whitespaces).isEmpty { lines.removeLast() }
        return String(lines.joined(separator: "\n").suffix(20000))
    }

    // MARK: tmux

    private static func typeIntoTmux(_ text: String, pane: String, socket: String?, agentPid: Int32?) -> String? {
        let base = socket.map { ["-S", $0] } ?? []
        let tty = Tools.run(Tools.tmux, base + ["display-message", "-p", "-t", pane, "#{pane_tty}"])?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let tty, !tty.isEmpty else { return "The chat's tmux pane is gone." }
        if let error = agentInFront(tty: tty, agentPid: agentPid) { return error }
        let buffer = "ambient-phone"
        guard Self.run(Tools.tmux, base + ["load-buffer", "-b", buffer, "-"], input: Data(text.utf8)),
              Tools.run(Tools.tmux, base + ["paste-buffer", "-p", "-d", "-b", buffer, "-t", pane]) != nil
        else { return "tmux didn't take the message." }
        Thread.sleep(forTimeInterval: 0.15)
        return Tools.run(Tools.tmux, base + ["send-keys", "-t", pane, "Enter"]) != nil ? nil : "tmux didn't take the message."
    }

    // MARK: Paste

    private func paste(_ text: String, into session: Session, host: HostInfo, finish: @escaping (String?) -> Void) {
        focuser.focus(session) { [weak self] route in
            guard let self else { return }
            self.log.notice("Chat focus: \(route.map { String(describing: $0) } ?? "no route", privacy: .public)")
            guard let route, route != .activate else { return finish("Ambient couldn't bring the chat to the front.") }
            // A deep link opens the chat in its app, which takes a moment to show its message box.
            let settle: TimeInterval = if case .openURL = route { 1.2 } else { 0.4 }
            self.whenFrontmost(host, within: 3) { inFront in
                self.log.notice("Chat's app in front: \(inFront, privacy: .public)")
                guard inFront else { return finish("The chat's app didn't come to the front.") }
                DispatchQueue.main.asyncAfter(deadline: .now() + settle) {
                    self.work.async {
                        // Typed into a terminal, the message must reach the agent, never a shell prompt.
                        let error = host.tty.flatMap { Self.agentInFront(tty: $0, agentPid: host.agentPid) }
                        DispatchQueue.main.async {
                            if let error { return finish(error) }
                            guard HostActivator.isFrontmost(host) else {
                                return finish("Something else came to the front. Nothing was typed.")
                            }
                            Self.pasteAndSend(text) { finish(nil) }
                        }
                    }
                }
            }
        }
    }

    private func whenFrontmost(_ host: HostInfo, within seconds: TimeInterval, _ then: @escaping (Bool) -> Void) {
        let deadline = Date().addingTimeInterval(seconds)
        func check() {
            if HostActivator.isFrontmost(host) { return then(true) }
            guard Date() < deadline else { return then(false) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: check)
        }
        check()
    }

    /// Pastes `text` with ⌘V and presses Return, then puts back what the clipboard held.
    private static func pasteAndSend(_ text: String, then: @escaping () -> Void) {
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
        // Clipboard managers skip items marked transient (nspasteboard.org).
        item.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
        board.writeObjects([item])
        let ours = board.changeCount
        press(kVK_ANSI_V, flags: .maskCommand)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            press(kVK_Return)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                // Only if nothing else wrote to the clipboard meanwhile.
                if board.changeCount == ours {
                    board.clearContents()
                    if !saved.isEmpty { board.writeObjects(saved) }
                }
                then()
            }
        }
    }

    private static func press(_ key: Int, flags: CGEventFlags = []) {
        let source = CGEventSource(stateID: .combinedSessionState)
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(key), keyDown: down)
            event?.flags = flags
            event?.post(tap: .cghidEventTap)
        }
    }

    // MARK: Checks

    /// Pasting takes over the screen and keyboard: not while someone is typing or moving the mouse.
    static let idleBeforePaste: TimeInterval = 3

    private static func secondsSinceInput() -> TimeInterval {
        guard let any = CGEventType(rawValue: ~0) else { return .infinity }
        return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: any)
    }

    /// nil when the agent's process is in the foreground of `tty`, so keys reach it and not a shell.
    static func agentInFront(tty: String, agentPid: Int32?) -> String? {
        guard let agentPid else { return "Ambient can't tell whether the agent is still running in its terminal." }
        let name = tty.hasPrefix("/dev/") ? String(tty.dropFirst(5)) : tty
        guard let listing = Tools.run("/bin/ps", ["-o", "pid=,stat=", "-t", name]) else {
            return "The chat's terminal is gone."
        }
        return ProcessListing.foreground(listing).contains(agentPid)
            ? nil : "The agent isn't in front in its terminal, so nothing was typed."
    }

    /// Line endings as a paste carries them.
    static func normalized(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Runs a tool with `input` on its standard input; true on exit status 0.
    private static func run(_ path: String?, _ args: [String], input: Data) -> Bool {
        guard let path else { return false }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = args
        let stdin = Pipe()
        process.standardInput = stdin
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return false }
        stdin.fileHandleForWriting.write(input)
        try? stdin.fileHandleForWriting.close()
        let finished = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            process.waitUntilExit()
            finished.signal()
        }
        guard finished.wait(timeout: .now() + 3) == .success else {
            process.terminate()
            return false
        }
        return process.terminationStatus == 0
    }
}
