import AmbientCore
import AppKit
import AVFoundation
import Combine
import os

/// Dictation into whichever app has the cursor: hold the shortcut and talk, let go and the words are typed there. A
/// quick tap keeps it listening until the next press. The words are recognized on this Mac. Main thread only.
final class DictationController: ObservableObject {
    enum State: Equatable {
        case idle
        /// With what's been heard so far.
        case listening(String)
        /// Stopped, and waiting a moment for the last words.
        case finishing
        /// Why it didn't start, or where the words went instead.
        case notice(String)
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var level: Float = 0

    /// Something else has the microphone: a voice being recorded for another Mac.
    var isRecordingElsewhere: () -> Bool = { false }
    /// About to listen, so reading aloud should stop: it would be heard and typed.
    var onWillListen: () -> Void = {}
    /// The shortcut as it's shown, for the notice that says to try again.
    var shortcutName: () -> String = { Shortcut.controlOptionD.display }

    private let prefs: Preferences
    private let log = Logger(subsystem: "com.viveky259259.Ambient", category: "dictation")
    private var recorder: VoiceRecorder?
    private var target: TextInserter.Target?
    private var latched = false
    /// Pressed, and waiting for the microphone check before listening: a release now still counts.
    private var starting = false
    /// The loudest the microphone got while listening: nothing at all means it gave no sound, not that nobody spoke.
    private var peak: Float = 0
    private var limitTimer: Timer?
    private var secureTimer: Timer?
    private var secure = Dictation.SecureLatch()
    /// Whether macOS has secure input on. Replaced in tests.
    var secureInput: () -> Bool = { TextInserter.isSecureInputOn }
    private static let passwordNotice = "Dictation is off in password fields"
    private var noticeWork: DispatchWorkItem?

    // Typing while listening.
    private var stream = Dictation.Stream()
    /// Settled words waiting their turn to be typed.
    private var waiting: [String] = []
    /// Words that couldn't be typed as they came, kept for when listening stops.
    private var kept: [String] = []
    /// Why typing as they come stopped, once it has: the field couldn't be trusted, the words need pasting while the
    /// keys are held, or a password field. The cursor leaving the field only pauses it.
    private var liveStopped: TextInserter.Route?
    private var typing = false
    /// Counts dictations, and ✕: words being typed for one that's over are typed nowhere.
    private var session = 0
    private var typedAny = false
    private var afterTyping: (() -> Void)?

    init(prefs: Preferences) {
        self.prefs = prefs
    }

    var isListening: Bool {
        if case .listening = state { return true }
        return false
    }

    // MARK: - The shortcut

    func keyDown() {
        act(Dictation.step(.pressed, listening: isListening, latched: latched, held: 0, starting: starting))
    }

    /// `held` is how long the key was down.
    func keyUp(held: TimeInterval) {
        act(Dictation.step(.released, listening: isListening, latched: latched, held: held, starting: starting))
    }

    private func act(_ step: Dictation.Step) {
        switch step {
        case .start: begin()
        case .finish: finish()
        case .latch: latched = true
        case .nothing: break
        }
    }

    // MARK: - Listening

    private func begin() {
        guard !isBusy else { return }
        guard SelectionReader.isTrusted else { return explainAccessibility() }
        guard !isRecordingElsewhere() else { return show("Send or cancel the voice you're recording first") }
        let target = TextInserter.target()
        guard !TextInserter.isSecure(target) else {
            NSSound(named: "Tink")?.play()
            return show(Self.passwordNotice)
        }
        guard VoiceRecorder.recognizer() != nil else {
            return show("Dictation needs speech recognition on this Mac. Turn on Dictation in System Settings › Keyboard.")
        }
        // The system's prompts take the keyboard, so the first press only asks; the next one listens.
        latched = false
        starting = true
        let undecided = VoiceSyncController.microphoneAllowed == nil || VoiceSyncController.speechAllowed == nil
        VoiceSyncController.askForMicrophone { [weak self] microphone in
            guard let self else { return }
            guard microphone else { return self.show("Allow the microphone in System Settings › Privacy & Security") }
            VoiceSyncController.askForSpeech { [weak self] speech in
                guard let self else { return }
                guard speech else {
                    return self.show("Allow speech recognition in System Settings › Privacy & Security")
                }
                if undecided {
                    self.show("Ready. Hold \(self.shortcutName()) and talk.")
                } else {
                    self.listen(target)
                }
            }
        }
    }

    private func listen(_ target: TextInserter.Target) {
        onWillListen()
        let recorder = VoiceRecorder()
        recorder.onText = { [weak self] text in
            guard let self, self.isListening else { return }
            self.state = .listening(text)
            if let words = self.stream.settled(in: text) { self.type(words) }
        }
        recorder.onLevel = { [weak self] level in
            self?.level = level
            if let self, level > self.peak { self.peak = level }
        }
        recorder.onInterrupted = { [weak self] in self?.finish() }
        do {
            try recorder.start(transcribe: true)
        } catch {
            return show((error as? VoiceRecorderError)?.message ?? error.localizedDescription)
        }
        noticeWork?.cancel()
        starting = false
        session += 1
        self.recorder = recorder
        self.target = target
        peak = 0
        stream = Dictation.Stream()
        waiting = []
        kept = []
        liveStopped = nil
        typedAny = false
        afterTyping = nil
        state = .listening("")
        limitTimer = Timer.scheduledTimer(withTimeInterval: Dictation.maxSeconds, repeats: false) { [weak self] _ in
            self?.finish()
        }
        // A tap leaves it listening while you click around. Into a password field, what's been said is thrown away
        // there and then: macOS turns secure input on for as long as one has the cursor. It's looked at until the
        // words are delivered, and once seen it's remembered, so a moment in a password field refuses them too.
        secure = Dictation.SecureLatch()
        secureTimer = Timer.scheduledTimer(withTimeInterval: Dictation.secureCheckSeconds, repeats: true) { [weak self] _ in
            guard let self, self.sawSecureInput(), self.isListening else { return }
            self.cancel()
            self.show(Self.passwordNotice)
        }
    }

    /// Looks at secure input now, and says whether it has been on at any point in this dictation.
    private func sawSecureInput() -> Bool {
        secure.observe(secureInput())
    }

    // MARK: - Typing as the words come

    /// What typing as the words come does after one try.
    enum LiveStep: Equatable {
        /// Typed, or nothing to type: on to the next words.
        case next
        /// The cursor is out of the field for now, as when a notification or another app takes it for a moment: these
        /// words wait, and are tried again with the next ones, or at the end.
        case later
        /// No more typing as they come: these and the rest are delivered when listening stops.
        case stop
    }

    static func liveStep(after route: TextInserter.Route?) -> LiveStep {
        switch route {
        case .accessibility, .paste, nil: .next
        case .clipboard: .later
        case .unverified, .deferred, .refused: .stop
        }
    }

    /// Types `words` where the cursor is, after any still waiting. Once typing as they come has stopped, they're kept
    /// for the end.
    private func type(_ words: String) {
        guard liveStopped == nil else { return kept.append(words) }
        waiting.append(words)
        guard !typing, let target else { return }
        typing = true
        let session = session
        Task { @MainActor [weak self] in
            tries: while let self, self.session == session, self.isBusy, self.liveStopped == nil, !self.waiting.isEmpty {
                let words = self.waiting.removeFirst()
                // Stopped with ✕ during a wait in the insert: what it hasn't done yet, it doesn't do.
                let route = await TextInserter.insert(words, into: target, refused: { [weak self] in
                    guard let self, self.session == session else { return true }
                    return self.sawSecureInput()
                }, continuing: self.typedAny, live: true)
                guard self.session == session else { break }
                if route == .accessibility || route == .paste { self.typedAny = true }
                switch Self.liveStep(after: route) {
                case .next:
                    break
                case .later:
                    // Nothing was typed or copied. If the cursor never comes back, the end puts these on the clipboard.
                    self.waiting.insert(words, at: 0)
                    self.log.notice("dictation: the cursor left the field; waiting for it to come back")
                    break tries
                case .stop:
                    // Nothing was copied: these and the words still to come are delivered when listening stops.
                    self.liveStopped = route
                    self.kept.append(words)
                    self.kept.append(contentsOf: self.waiting)
                    self.waiting = []
                }
            }
            guard let self, self.session == session else { return }
            self.typing = false
            let after = self.afterTyping
            self.afterTyping = nil
            after?()
        }
    }

    /// Stops listening and types what's left of what was said.
    func finish() {
        guard isListening, let recorder, let target else { return }
        state = .finishing
        stopTimer()
        level = 0
        recorder.finish(wait: Dictation.lastWordsSeconds) { [weak self] text, seconds in
            guard let self, self.state == .finishing else { return }
            self.recorder = nil
            let problem = recorder.recognitionError.map { String(describing: $0) } ?? "none"
            self.log.notice("dictation: \(seconds, format: .fixed(precision: 1)) s, peak level \(self.peak, format: .fixed(precision: 3)), \(text?.count ?? 0) characters, recognizer error: \(problem, privacy: .public)")
            // Words still being typed go first.
            let deliver = { [weak self] in
                guard let self, self.state == .finishing else { return }
                self.deliver(text, into: target)
            }
            if self.typing { self.afterTyping = deliver } else { deliver() }
        }
    }

    /// Listening has stopped and `final` is everything that was heard: types the words that haven't been.
    private func deliver(_ final: String?, into target: TextInserter.Target) {
        self.target = nil
        kept.append(contentsOf: waiting)
        waiting = []
        if let rest = stream.rest(of: final ?? "") { kept.append(rest) }
        let words = kept.joined(separator: " ")
        kept = []
        let refused: () -> Bool = { [weak self] in self?.sawSecureInput() ?? true }
        guard liveStopped != .refused else {
            stopWatching()
            return show(Self.passwordNotice)
        }
        guard Dictation.insertion(words, before: nil) != nil else {
            stopWatching()
            // Everything was typed as it came, or there was nothing to type.
            return typedAny ? (state = .idle) : show(Dictation.nothingHeard(peak: peak, input: Self.inputName()))
        }
        // The field couldn't be trusted: the rest is offered, not typed where it might double up. (A cursor that left
        // the field is checked again by the insert below, which offers the words if it's still away.)
        if liveStopped == .unverified {
            // Pasted after the words already typed, they need the space between.
            let spaced = Dictation.insertion(words, before: nil, continuing: typedAny) ?? words
            let route = TextInserter.offer(spaced, as: .unverified, refused: refused)
            stopWatching()
            return settle(route)
        }
        Task { @MainActor [weak self] in
            let route = await TextInserter.insert(words, into: target, refused: refused, continuing: self?.typedAny ?? false)
            self?.stopWatching()
            guard let self, self.state == .finishing else { return }
            self.settle(route)
        }
    }

    /// Says where the last words went, when that wasn't the field.
    private func settle(_ route: TextInserter.Route?) {
        let what = typedAny ? "the rest is" : "it's"
        switch route {
        case .clipboard: show("The cursor moved, so \(what) on the clipboard. Press ⌘V to paste it.")
        case .unverified:
            show(typedAny ? "Couldn't tell if the rest was typed. It's on the clipboard: press ⌘V if it's missing."
                          : "Couldn't tell if that was typed. It's on the clipboard: press ⌘V if it's missing.")
        case .refused: show(Self.passwordNotice)
        default: state = .idle
        }
    }

    /// Stops listening and types nothing more. Words already typed stay.
    func cancel() {
        guard isListening, let recorder else { return }
        session += 1
        typing = false
        stopTimer()
        stopWatching()
        waiting = []
        kept = []
        afterTyping = nil
        level = 0
        self.recorder = nil
        target = nil
        state = .idle
        recorder.cancel {}
    }

    /// The microphone macOS records from, as Sound settings name it.
    private static func inputName() -> String? {
        AVCaptureDevice.default(for: .audio)?.localizedName
    }

    /// Listening or finishing: a press can't start another.
    private var isBusy: Bool { isListening || state == .finishing }

    private func stopTimer() {
        limitTimer?.invalidate()
        limitTimer = nil
    }

    /// Stops looking at secure input: the words are delivered, or thrown away.
    private func stopWatching() {
        secureTimer?.invalidate()
        secureTimer = nil
    }

    // MARK: - Notices

    /// Shows `message` in the island for a few seconds.
    func show(_ message: String) {
        log.notice("dictation: \(message, privacy: .public)")
        // It didn't start after all, or the first press only asked for permission.
        starting = false
        let shown = State.notice(message)
        state = shown
        noticeWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.state == shown else { return }
            self.state = .idle
        }
        noticeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: work)
    }

    private func explainAccessibility() {
        guard !prefs.dictationAccessExplained else {
            return show("Dictation needs Accessibility to type for you: Settings › Voice & Sound")
        }
        prefs.dictationAccessExplained = true
        let alert = NSAlert()
        alert.messageText = "Let Ambient type what you say"
        alert.informativeText = "To put your words where the cursor is, in any app, Ambient needs Accessibility access. It types only what you dictate, and only when you use the shortcut."
        alert.addButton(withTitle: "Open Accessibility Settings")
        alert.addButton(withTitle: "Not Now")
        NSApp.activate()
        if alert.runModal() == .alertFirstButtonReturn { SelectionReader.askForAccess() }
    }
}
