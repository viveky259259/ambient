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
    /// The loudest the microphone got while listening: nothing at all means it gave no sound, not that nobody spoke.
    private var peak: Float = 0
    private var limitTimer: Timer?
    private var secureTimer: Timer?
    private var secure = Dictation.SecureLatch()
    /// Whether macOS has secure input on. Replaced in tests.
    var secureInput: () -> Bool = { TextInserter.isSecureInputOn }
    private static let passwordNotice = "Dictation is off in password fields"
    private var noticeWork: DispatchWorkItem?

    init(prefs: Preferences) {
        self.prefs = prefs
    }

    var isListening: Bool {
        if case .listening = state { return true }
        return false
    }

    // MARK: - The shortcut

    func keyDown() {
        act(Dictation.step(.pressed, listening: isListening, latched: latched, held: 0))
    }

    /// `held` is how long the key was down.
    func keyUp(held: TimeInterval) {
        act(Dictation.step(.released, listening: isListening, latched: latched, held: held))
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
        self.recorder = recorder
        self.target = target
        latched = false
        peak = 0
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

    /// Stops listening and types what was said.
    func finish() {
        guard isListening, let recorder, let target else { return }
        state = .finishing
        stopTimer()
        level = 0
        recorder.finish { [weak self] text, seconds in
            guard let self, self.state == .finishing else { return }
            self.recorder = nil
            self.target = nil
            let problem = recorder.recognitionError.map { String(describing: $0) } ?? "none"
            self.log.notice("dictation: \(seconds, format: .fixed(precision: 1)) s, peak level \(self.peak, format: .fixed(precision: 3)), \(text?.count ?? 0) characters, recognizer error: \(problem, privacy: .public)")
            guard let text, Dictation.insertion(text, before: nil) != nil else {
                self.stopWatching()
                return self.show(Dictation.nothingHeard(peak: self.peak, input: Self.inputName()))
            }
            Task { @MainActor [weak self] in
                let route = await TextInserter.insert(text, into: target, refused: { [weak self] in
                    self?.sawSecureInput() ?? true
                })
                self?.stopWatching()
                guard let self, self.state == .finishing else { return }
                switch route {
                case .clipboard: self.show("The cursor moved, so it's on the clipboard. Press ⌘V to paste it.")
                case .unverified: self.show("Couldn't tell if that was typed. It's on the clipboard: press ⌘V if it's missing.")
                case .refused: self.show(Self.passwordNotice)
                default: self.state = .idle
                }
            }
        }
    }

    /// Stops listening and types nothing.
    func cancel() {
        guard isListening, let recorder else { return }
        stopTimer()
        stopWatching()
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
