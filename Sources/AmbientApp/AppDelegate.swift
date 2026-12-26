import AmbientCore
import AppKit
import Combine
import SwiftUI
import os

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let log = Logger(subsystem: "com.viveky259259.Ambient", category: "app")
    private let paths = AmbientPaths.current()
    private let prefs = Preferences.shared
    private lazy var model = AppModel(prefs: prefs, stateURL: paths.stateFile, dayURL: paths.dayFile,
                                      tasksURL: paths.tasksFile, memoryURL: paths.memoryFile,
                                      memoryBlobs: MemoryBlobStore(root: paths.memoryBlobs),
                                      titles: SessionTitles(userHome: paths.userHome),
                                      history: HistoryLauncher(paths: paths))
    private var server: EventServer?
    private lazy var permissions = PermissionDesk(model: model, prefs: prefs)
    private lazy var hookDoctor = HookDoctor(paths: paths, model: model)
    private var remote: RemoteCoordinator?
    private var phone: PhoneLink?
    private var island: IslandController?
    private var pet: PetController?
    private var notifier: Notifier?
    private var menuBar: MenuBarController?
    private var dockGlow: DockGlow?
    private var wallpaper: LivingWallpaper?
    private lazy var speech = SpeechController(prefs: prefs)
    private lazy var voicePack = VoicePackInstaller(paths: paths)
    private lazy var caramel = CaramelInstaller(paths: paths)
    private lazy var voiceChooser = VoiceChooser(prefs: prefs, voicePack: voicePack, caramel: caramel, speech: speech)
    private var kokoro: HelperVoice?
    private var caramelVoice: HelperVoice?
    private var selectionService: SelectionService?
    private lazy var shortcuts = ShortcutCenter(prefs: prefs)
    private lazy var voiceSync = VoiceSyncController(paths: paths, prefs: prefs)
    private lazy var voiceShortcuts = ShortcutCenter(prefs: prefs, key: \.voiceSyncShortcut, fallback: { .controlOptionV })
    private lazy var dictation = DictationController(prefs: prefs)
    private lazy var dictationShortcuts = ShortcutCenter(prefs: prefs, key: \.dictationShortcut, fallback: { .controlOptionD })
    private lazy var nowPlaying = NowPlaying(speech: speech)
    private lazy var speaker = SpeakerController(prefs: prefs, paths: paths)
    private lazy var mic = MicController(prefs: prefs, paths: paths)
    private var hintCancellable: AnyCancellable?
    private var setupWindow: NSWindow?
    private var setupModel: SetupModel?
    private var setupClosing: NSObjectProtocol?
    private var boardWindow: NSWindow?
    private var boardClosing: NSObjectProtocol?
    private var demoTimers: [Timer] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        if UnixSocketServer.isListening(paths.socket.path) {
            log.notice("Another Ambient is already running; quitting.")
            NSApp.terminate(nil)
            return
        }

        do {
            try paths.ensureHome()
            linkCommandLineTool()
        } catch {
            log.error("Couldn't prepare \(self.paths.home.path): \(error.localizedDescription)")
        }
        // Repairs out-of-date hooks before the first events arrive, then keeps watching.
        hookDoctor.start()

        model.start()
        let server = EventServer(paths: paths, model: model, permissions: permissions)
        do { try server.start() } catch { log.error("Socket server failed: \(String(describing: error))") }
        self.server = server

        voiceSync.start()
        let remote = RemoteCoordinator(paths: paths, model: model, voice: voiceSync)
        remote.start()
        self.remote = remote
        let phone = PhoneLink(paths: paths, model: model, permissions: permissions, prefs: prefs)
        permissions.phoneLinked = { [weak phone] in phone?.isLinked ?? false }
        phone.start()
        self.phone = phone
        // Plays on the Mac it played on when Ambient quit.
        speaker.resume()
        // Lends this Mac's microphone, and uses another's, as it did when Ambient quit.
        mic.resume()

        let notifier = Notifier(model: model, prefs: prefs)
        notifier.start()
        self.notifier = notifier

        island = IslandController(model: model, prefs: prefs, speech: speech, permissions: permissions,
                                  voice: voiceSync, dictation: dictation) { [weak self] in self?.showSetup() }
        island?.start()

        pet = PetController(model: model, prefs: prefs, speech: speech) { [weak self] in self?.showSetup() }
        pet?.start()

        menuBar = MenuBarController(model: model, prefs: prefs, speech: speech, shortcuts: shortcuts, hookDoctor: hookDoctor,
                                    voice: voiceSync, voiceShortcuts: voiceShortcuts,
                                    onReadSelection: { [weak self] in self?.speakFrontmostSelection() },
                                    onSettings: { [weak self] in self?.showSetup() },
                                    onDemo: { [weak self] in self?.playDemo() },
                                    onOpenBoard: { [weak self] in self?.showBoard() })
        menuBar?.start()

        dockGlow = DockGlow(model: model, prefs: prefs)
        dockGlow?.start()
        PerfMonitor.shared.start()

        let wallpaper = LivingWallpaper(model: model, prefs: prefs, paths: paths)
        wallpaper.start()
        self.wallpaper = wallpaper
        island?.onMenuChange = { [weak wallpaper] open, menu, geometry in
            wallpaper?.islandChanged(open: open, menu: menu, island: geometry)
        }

        speech.makeEngine = { [weak self] kind in
            guard let self else { throw SpeechFailure(message: "Ambient is quitting.") }
            return try self.engine(for: kind)
        }
        speech.chooseEngine = { [weak self] done in self?.voiceChooser.show(completion: done) }
        let selectionService = SelectionService { [weak self] text in self?.speech.toggle(text) }
        selectionService.register()
        shortcuts.onPress = { [weak self] in
            self?.prefs.speechHintShown = true
            self?.speakFrontmostSelection()
        }
        shortcuts.start()
        voiceShortcuts.onPress = { [weak self] in self?.voiceSync.toggle() }
        voiceShortcuts.start()
        dictation.isRecordingElsewhere = { [weak self] in self?.voiceSync.outgoing != nil }
        dictation.onWillListen = { [weak self] in if self?.speech.isActive == true { self?.speech.stop() } }
        dictation.shortcutName = { [weak self] in self?.dictationShortcuts.shortcut.display ?? Shortcut.controlOptionD.display }
        TextInserter.onClipboardRestored = { [weak self] in self?.voiceSync.clipboardRestored() }
        dictationShortcuts.onPress = { [weak self] in self?.dictation.keyDown() }
        dictationShortcuts.onRelease = { [weak self] held in self?.dictation.keyUp(held: held) }
        dictationShortcuts.start()
        nowPlaying.start()
        showShortcutHintOnce()
        voicePack.onRemove = { [weak self] in
            self?.speech.stop()
            self?.kokoro?.shutDown()
            self?.kokoro = nil
        }
        caramel.onRemove = { [weak self] in
            self?.speech.stop()
            self?.caramelVoice?.shutDown()
            self?.caramelVoice = nil
        }
        self.selectionService = selectionService

        if !prefs.setupCompleted { showSetup() } else { askForNotificationsOnce() }
        #if DEBUG || AMBIENT_DEV
        openForMeasuring(ProcessInfo.processInfo.environment["AMBIENT_PERF_OPEN"])
        #endif
    }

    #if DEBUG || AMBIENT_DEV
    /// `scripts/measure-perf.sh --board` can't click, so it names the window to open: "settings", "board", or
    /// "settings-closed" (Settings, closed again a moment later). Developer builds only.
    private func openForMeasuring(_ window: String?) {
        switch window {
        case "settings": showSetup()
        case "board": showBoard()
        case "settings-closed":
            showSetup()
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.setupWindow?.close() }
        default: break
        }
    }
    #endif

    /// The system prompt appears only while permission is undecided.
    private func askForNotificationsOnce() {
        guard prefs.notificationsEnabled, let notifier else { return }
        notifier.authorizationStatus { status in
            if status == .notDetermined { notifier.requestAuthorization() }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.saveNow()
        dictation.cancel()
        voiceSync.quit()
        speaker.quit()
        mic.quit()
        remote?.stop()
        phone?.stop()
        server?.stop()
        kokoro?.shutDown()
        caramelVoice?.shutDown()
        // The board's model runs in a process of its own, which would otherwise keep loading or generating.
        LocalModelRunner.stopAll()
    }

    /// Opening the app again (Finder, Spotlight, `open -a Ambient`) shows the settings.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSetup()
        return false
    }

    // MARK: - Setup window

    func showSetup() {
        if setupWindow == nil, let notifier, let wallpaper, let remote, let phone {
            let setup = SetupModel(paths: paths, notifier: notifier)
            let view = SettingsView(setup: setup, prefs: prefs, model: model, remote: remote, phone: phone, wallpaper: wallpaper,
                                    speech: speech, voicePack: voicePack, caramel: caramel, shortcuts: shortcuts,
                                    voiceSync: voiceSync, voiceShortcuts: voiceShortcuts, speaker: speaker, mic: mic,
                                    dictationShortcuts: dictationShortcuts,
                                    onDemo: { [weak self] in self?.playDemo() },
                                    onPreviewSound: { [weak notifier] in notifier?.preview($0) },
                                    onDone: { [weak self] in
                                        self?.prefs.setupCompleted = true
                                        self?.setupWindow?.close()
                                        self?.askForNotificationsOnce()
                                    },
                                    onOpenBoard: { [weak self] in self?.showBoard() })
            let hosting = NSHostingController(rootView: view)
            hosting.sizingOptions = [.minSize, .maxSize]
            let window = NSWindow(contentViewController: hosting)
            window.title = "Ambient"
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            // An empty unified toolbar gives the title bar the height that seats the traffic lights
            // inside the floating sidebar.
            window.toolbar = NSToolbar(identifier: "settings")
            window.toolbarStyle = .unified
            window.isReleasedWhenClosed = false
            window.setContentSize(Theme.Layout.windowSize)
            window.center()
            setupModel = setup
            setupWindow = window
            setupClosing = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
                self?.prefs.setupCompleted = true
                // Let its views go, as the Task Board's do: kept, Settings › Board redraws on every agent event with
                // nobody looking.
                self?.setupWindow = nil
                self?.setupModel = nil
                if let closing = self?.setupClosing { NotificationCenter.default.removeObserver(closing) }
                self?.setupClosing = nil
                NSApp.setActivationPolicy(.accessory)
            }
        }
        // Show in the Dock and app switcher while the window is open, like a regular settings window.
        NSApp.setActivationPolicy(.regular)
        setupModel?.refresh()
        setupWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    // MARK: - Board window

    /// Wider dedicated Board — menu Task Board… and Settings › Board › Open Board.
    func showBoard() {
        if boardWindow == nil {
            let view = BoardWindowView(model: model, prefs: prefs)
            let hosting = NSHostingController(rootView: view)
            let window = NSWindow(contentViewController: hosting)
            window.title = "Task Board"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.isReleasedWhenClosed = false
            window.setContentSize(NSSize(width: 980, height: 620))
            window.center()
            boardWindow = window
            boardClosing = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
                // Let its views go: kept, they re-render every card on every agent event with nobody looking.
                self?.boardWindow = nil
                if let closing = self?.boardClosing { NotificationCenter.default.removeObserver(closing) }
                self?.boardClosing = nil
                if self?.setupWindow?.isVisible != true {
                    NSApp.setActivationPolicy(.accessory)
                }
            }
        }
        NSApp.setActivationPolicy(.regular)
        boardWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    // MARK: - Speech

    /// The first time an agent finishes, after its own bloom has had its moment, the island says how to hear the
    /// reply. Once shown (or once the shortcut has been used) it never comes back.
    private func showShortcutHintOnce() {
        guard !prefs.speechHintShown else { return }
        hintCancellable = model.transitions
            .filter { $0.session.mood == .done && $0.previousMood != .done && !$0.removed }
            .first()
            .delay(for: .seconds(8), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, !self.prefs.speechHintShown, !self.prefs.isQuiet else { return }
                self.prefs.speechHintShown = true
                self.speech.hint("Select part of the reply and press \(self.shortcuts.shortcut.display) to hear it")
            }
    }

    /// The read-aloud shortcut (⌥⎋ by default) and Read Selection Aloud in the menu bar: reads the frontmost app's
    /// selection through Accessibility. Same rules as Services › Speak with Ambient:
    /// the same text (or nothing) stops, new text replaces what's playing.
    private func speakFrontmostSelection() {
        guard SelectionReader.isTrusted else {
            if prefs.speechAccessExplained {
                speech.fail("This app needs Accessibility to read selections — Settings › Voice & Sound")
            } else {
                prefs.speechAccessExplained = true
                let alert = NSAlert()
                alert.messageText = "Let Ambient read your selection"
                alert.informativeText = "To read the text you select in Claude, Codex or a terminal, Ambient needs Accessibility access. It reads only the selection, and only when you press the shortcut."
                alert.addButton(withTitle: "Open Accessibility Settings")
                alert.addButton(withTitle: "Not Now")
                NSApp.activate()
                if alert.runModal() == .alertFirstButtonReturn { SelectionReader.askForAccess() }
            }
            return
        }
        Task { @MainActor [weak self] in
            let text = await SelectionReader.selectedText()
            self?.speech.toggle(text)
        }
    }

    private func engine(for kind: SpeechEngineKind) throws -> SpeechEngine {
        switch kind {
        case .mac:
            return MacVoice(voiceID: prefs.macVoice, rate: prefs.speechRate)
        case .online:
            return OnlineVoice.make(prefs: prefs)
        case .kokoro:
            voicePack.refresh()
            guard voicePack.status == .installed else {
                throw SpeechFailure(message: "The offline voice isn't installed. Download it in Settings › Voice & Sound.",
                                    offerMacVoice: true)
            }
            let launch = HelperVoice.Launch(
                executable: voicePack.helper, arguments: [voicePack.folder.path],
                log: paths.logs.appendingPathComponent("voice.log"),
                notInstalled: "The offline voice isn't installed. Download it in Settings › Voice & Sound.",
                name: "The offline voice")
            let engine = kokoro ?? HelperVoice(launch, label: "kokoro", voice: prefs.kokoroVoice, speed: prefs.speechRate)
            engine.configure(voice: prefs.kokoroVoice, speed: prefs.speechRate)
            kokoro = engine
            return engine
        case .caramel:
            caramel.refresh()
            guard caramel.status == .installed else {
                throw SpeechFailure(message: "Caramel-2 isn't set up. Set it up in Settings › Voice & Sound.",
                                    offerMacVoice: true)
            }
            let script = paths.voice.appendingPathComponent("caramel-ambient.py")
            let launch = HelperVoice.Launch(
                executable: caramel.python, arguments: ["-I", script.path, caramel.folder.path],
                log: paths.logs.appendingPathComponent("caramel.log"),
                notInstalled: "Caramel-2 isn't set up. Set it up in Settings › Voice & Sound.",
                name: "Caramel-2",
                // Loading the model takes a while the first time; four takes of a long sentence, longer still.
                requestTimeout: 120,
                prepare: {
                    try Data(Caramel.helperScript.utf8).write(to: script, options: .atomic)
                    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: script.path)
                })
            let engine = caramelVoice ?? HelperVoice(launch, label: "caramel", voice: prefs.caramelVoice,
                                                     speed: prefs.speechRate)
            engine.configure(voice: Caramel.voice(prefs.caramelVoice), speed: prefs.speechRate,
                             tone: Caramel.tone(prefs.caramelTone), bestOf: prefs.caramelCleanTakes ? 4 : 1)
            caramelVoice = engine
            return engine
        }
    }

    // MARK: - Demo

    func playDemo() {
        demoTimers.forEach { $0.invalidate() }
        demoTimers = []
        // Hosted by Ambient itself, so the demo never counts as "you're already looking".
        let host = HostInfo(bundleId: "com.viveky259259.Ambient.demo")
        for (i, step) in Demo.tour.enumerated() {
            let timer = Timer.scheduledTimer(withTimeInterval: Double(i) * 3 + 0.3, repeats: false) { [weak self] _ in
                for e in Demo.events(for: step.mood, agent: step.agent, project: step.project, message: step.message, host: host) {
                    self?.model.apply(e)
                }
            }
            demoTimers.append(timer)
        }
        let end = Double(Demo.tour.count) * 3 + 15
        demoTimers.append(Timer.scheduledTimer(withTimeInterval: end, repeats: false) { [weak self] _ in
            Demo.tourCleanup(host: host).forEach { self?.model.apply($0) }
        })
    }

    // MARK: - Hooks

    /// Keeps ~/.ambient/bin/ambient pointing at the CLI inside this bundle, wherever the app lives.
    private func linkCommandLineTool() {
        let cli = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/ambient")
        guard FileManager.default.isExecutableFile(atPath: cli.path) else { return }
        let link = paths.cliLink
        let fm = FileManager.default
        if (try? fm.destinationOfSymbolicLink(atPath: link.path)) == cli.path { return }
        try? fm.removeItem(at: link)
        do { try fm.createSymbolicLink(at: link, withDestinationURL: cli) } catch {
            log.error("Couldn't link the command-line tool: \(error.localizedDescription)")
        }
    }
}
