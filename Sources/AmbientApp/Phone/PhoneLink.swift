import AmbientCore
import Combine
import Foundation
import os

/// Ambient's side of the phone link (phone/PROTOCOL.md): keeps one socket open to the relay, tells paired devices
/// what the agents are doing, and does what they ask: settle a permission prompt, drop a reviewed turn.
/// Everything that leaves this Mac is sealed for one device; the relay sees only who it's for.
final class PhoneLink: ObservableObject {
    enum Status: Equatable {
        case off, connecting, online
        case failed(String)
    }

    @Published private(set) var identity: PhoneIdentity
    @Published private(set) var offer: PairingOffer?
    @Published private(set) var status: Status = .off
    @Published private(set) var book = ReviewBook()
    /// The relay this Mac runs and publishes on its tailnet, when the connection is Tailscale.
    let relay = RelayHost()

    private let store: PhoneIdentityStore
    private let bookURL: URL
    private let model: AppModel
    private let permissions: PermissionDesk
    private let prefs: Preferences
    private let macName: String
    private let log = Logger(subsystem: "com.viveky259259.Ambient", category: "phone")
    private let work = DispatchQueue(label: "com.viveky259259.Ambient.phone", qos: .utility)
    private let delivery = ChatDelivery()
    /// The content of the last state sent to every device, to skip sending the same again.
    private var lastSent: Data?
    private var clock = PhoneSessionClock()
    private var socket: URLSessionWebSocketTask?
    private var backoff: TimeInterval = 1
    private var reconnect: DispatchWorkItem?
    private var cancellables: Set<AnyCancellable> = []
    private var heartbeat: Timer?

    init(paths: AmbientPaths, model: AppModel, permissions: PermissionDesk, prefs: Preferences) {
        store = PhoneIdentityStore(paths: paths)
        bookURL = paths.home.appendingPathComponent("phone/reviews.json")
        self.model = model
        self.permissions = permissions
        self.prefs = prefs
        macName = Host.current().localizedName ?? "Mac"
        identity = (try? store.load()) ?? PhoneIdentity.make()
        if let data = try? Data(contentsOf: bookURL), let saved = try? PhoneJSON.decoder.decode(ReviewBook.self, from: data) {
            book = saved
        }
    }

    /// Whether any device is paired: then prompts wait for the phone too, and finished turns become reviews.
    var isLinked: Bool { !identity.devices.isEmpty }

    /// Phones reach this Mac over the user's tailnet (the default), or through a relay at an address they choose.
    var usesTailscale: Bool { prefs.phoneConnection != "custom" }

    func start() {
        model.transitions
            .receive(on: DispatchQueue.main)
            .sink { [weak self] change in self?.track(change) }
            .store(in: &cancellables)
        // Any change to sessions or prompts, at most every 2 s.
        model.$sessions.map { _ in () }
            .merge(with: permissions.$entries.map { _ in () }, $book.map { _ in () })
            .throttle(for: .seconds(2), scheduler: DispatchQueue.main, latest: true)
            .sink { [weak self] in self?.sendState() }
            .store(in: &cancellables)
        // The heartbeat sends the state even when nothing changed: the phone counts the Mac offline after 90 s.
        let timer = Timer(timeInterval: 30, repeats: true) { [weak self] _ in self?.sendState(force: true) }
        RunLoop.main.add(timer, forMode: .common)
        heartbeat = timer
        // @Published tells subscribers before it stores the value: hop to the next main-loop turn, or relayChanged
        // reads the relay's old state (no port yet) and never connects.
        relay.$state
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] state in self?.relayChanged(state) }
            .store(in: &cancellables)
        connectIfNeeded()
    }

    func stop() {
        heartbeat?.invalidate()
        reconnect?.cancel()
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
        status = .off
        relay.stop()
    }

    // MARK: Settings

    /// A relay at an address the user runs (custom connection only).
    func setRelay(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        prefs.phoneCustomRelay = trimmed
        guard !usesTailscale else { return }
        let url = URL(string: trimmed).flatMap { ["ws", "wss"].contains($0.scheme ?? "") ? $0 : nil }
        guard url != identity.relay else { return }
        identity.relay = url
        save()
        reconnectNow()
    }

    /// Switches between Tailscale and a custom relay. Devices paired through the other one need pairing again.
    func setConnection(tailscale: Bool) {
        guard tailscale != usesTailscale else { return }
        prefs.phoneConnection = tailscale ? "tailscale" : "custom"
        if tailscale {
            identity.relay = relay.url
        } else {
            relay.stop(unpublish: true)
            identity.relay = URL(string: prefs.phoneCustomRelay).flatMap { ["ws", "wss"].contains($0.scheme ?? "") ? $0 : nil }
        }
        save()
        reconnectNow()
    }

    /// After the relay failed (Tailscale was off, say): start it again, if anything needs it.
    func retryRelay() {
        relay.stop()
        reconnectNow()
    }

    private func reconnectNow() {
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
        connectIfNeeded()
    }

    private func relayChanged(_ state: RelayHost.State) {
        guard usesTailscale else { return }
        switch state {
        case let .running(_, url):
            if identity.relay != url {
                identity.relay = url
                save()
            }
            reconnectNow()
        case let .failed(message):
            status = .failed(message)
        case .starting:
            status = .connecting
        case .off:
            break
        }
    }

    /// A new one-time code for the QR, valid for ten minutes.
    func startPairing() {
        offer = PairingOffer.make()
        connectIfNeeded()
    }

    func pairingText() -> String? {
        guard let offer, offer.expires > Date() else { return nil }
        guard let uri = try? offer.uri(identity: identity, macName: macName) else { return nil }
        return PairingOffer.link(uri: uri, webApp: webApp)
    }

    /// Where the pairing code's link opens: the user's own web app, or the one this Mac's relay serves.
    var webApp: URL? {
        let own = prefs.phoneWebApp.trimmingCharacters(in: .whitespaces)
        if !own.isEmpty { return URL(string: own) }
        return usesTailscale ? relay.webApp : nil
    }

    func cancelPairing() {
        offer = nil
    }

    func forget(_ device: PhoneIdentity.Device) {
        identity.devices.removeAll { $0.key == device.key }
        save()
        // The last device gone: close the socket and take the relay off the tailnet.
        if !isLinked, offer == nil {
            socket?.cancel(with: .goingAway, reason: nil)
            socket = nil
            status = .off
            relay.stop(unpublish: true)
        }
    }

    // MARK: Connection

    private func connectIfNeeded() {
        guard socket == nil, isLinked || offer != nil else { return }
        let target: URL?
        if usesTailscale {
            // The relay runs here: talk to it on loopback, and let phones use the tailnet address.
            guard let port = relay.localPort else {
                relay.start()
                return
            }
            target = PhoneIdentity.socketURL(relay: URL(string: "ws://127.0.0.1:\(port)")!, room: identity.room)
        } else {
            target = identity.socketURL
        }
        guard let url = target else {
            status = .failed("Add a relay address first.")
            return
        }
        status = .connecting
        let task = URLSession.shared.webSocketTask(with: url)
        socket = task
        task.resume()
        receive(on: task)
        sendState(force: true)
    }

    private func receive(on task: URLSessionWebSocketTask) {
        task.receive { [weak self] result in
            DispatchQueue.main.async {
                guard let self, self.socket === task else { return }
                switch result {
                case let .success(.string(text)):
                    if self.status != .online { self.status = .online; self.backoff = 1 }
                    self.handle(Data(text.utf8))
                    self.receive(on: task)
                case .success:
                    self.receive(on: task)
                case let .failure(error):
                    // The relay says why it closed: 4400 a bad envelope, 4413 a frame over 1 MiB, 4429 too many.
                    let code = task.closeCode.rawValue
                    self.log.notice("Relay socket closed (\(code)): \(error.localizedDescription, privacy: .public)")
                    self.dropSocket()
                }
            }
        }
    }

    private func dropSocket() {
        socket = nil
        status = .failed("Can't reach the relay. Trying again…")
        let delay = backoff
        backoff = min(backoff * 2, 30)
        reconnect?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.connectIfNeeded() }
        reconnect = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    private func send(_ envelope: PhoneEnvelope) {
        guard let socket, let data = try? PhoneJSON.encoder.encode(envelope) else { return }
        socket.send(.string(String(decoding: data, as: UTF8.self))) { [weak self] error in
            if let error { self?.log.notice("Send failed: \(error.localizedDescription, privacy: .public)") }
        }
    }

    private func seal<T: Encodable>(_ payload: T, to device: String, kind: String) -> PhoneEnvelope? {
        guard let key = try? identity.key(for: device), let plain = try? PhoneJSON.encoder.encode(payload),
              let sealed = try? PhoneCrypto.seal(plain, key: key, from: PhoneEnvelope.mac, to: device, kind: kind)
        else { return nil }
        return PhoneEnvelope(kind: kind, from: PhoneEnvelope.mac, to: device,
                             n: Base64URL.encode(sealed.nonce), c: Base64URL.encode(sealed.sealed))
    }

    // MARK: Incoming

    private func handle(_ data: Data) {
        guard let envelope = try? PhoneJSON.decoder.decode(PhoneEnvelope.self, from: data), envelope.to == PhoneEnvelope.mac
        else { return }
        if envelope.kind == "hello" {
            guard let offer, offer.accepts(envelope, identity: identity) else { return }
            self.offer = nil
            let name = String((envelope.name ?? "Phone").prefix(64))
            identity.devices.removeAll { $0.key == envelope.from }
            identity.devices.append(PhoneIdentity.Device(key: envelope.from, name: name, pairedAt: Date()))
            save()
            log.notice("Paired a device")
            sendState(to: envelope.from)
            return
        }
        guard envelope.kind == "msg", identity.devices.contains(where: { $0.key == envelope.from }),
              let key = try? identity.key(for: envelope.from), let nonce = envelope.n.flatMap(Base64URL.decode),
              let sealed = envelope.c.flatMap(Base64URL.decode),
              let plain = try? PhoneCrypto.open(sealed, nonce: nonce, key: key, from: envelope.from,
                                                to: PhoneEnvelope.mac, kind: "msg"),
              let request = PhoneRequest.decode(plain) else { return }
        let device = envelope.from
        log.notice("Request from a device: \(request.kind, privacy: .public)")
        let reply: (PhoneResult) -> Void = { [weak self] result in
            if !result.ok { self?.log.notice("Answered \(request.kind, privacy: .public): \(result.message ?? "", privacy: .public)") }
            guard let self, let sealed = self.seal(result, to: device, kind: "msg") else { return }
            self.send(sealed)
        }
        switch request {
        case let .message(id, sessionId, text):
            deliver(text, toSession: sessionId) { error in
                reply(PhoneResult(re: id, ok: error == nil, message: error))
            }
        case let .screenshot(id, sessionId):
            guard let session = model.sessions.first(where: { $0.id == sessionId && !$0.isRemote }) else {
                return reply(PhoneResult(re: id, ok: false, message: "That chat isn't open on your Mac anymore."))
            }
            delivery.look(at: session) { result in
                switch result {
                case let .success(.image(jpeg)):
                    reply(PhoneResult(re: id, ok: true, image: jpeg.base64EncodedString()))
                case let .success(.text(text)):
                    reply(PhoneResult(re: id, ok: true, text: text))
                case let .failure(error):
                    reply(PhoneResult(re: id, ok: false, message: error.message))
                }
            }
        case let .chat(id, sessionId):
            guard let session = model.sessions.first(where: { $0.id == sessionId && !$0.isRemote }) else {
                return reply(PhoneResult(re: id, ok: false, message: "That chat isn't open on your Mac anymore."))
            }
            // Transcripts are files, some of them large: read the end off the main thread.
            let transcript = ChatTranscript(userHome: FileManager.default.homeDirectoryForCurrentUser)
            DispatchQueue.global(qos: .userInitiated).async {
                let lines = transcript.lines(for: session)
                DispatchQueue.main.async {
                    if let lines {
                        reply(PhoneResult(re: id, ok: true, lines: lines))
                    } else {
                        reply(PhoneResult(re: id, ok: false,
                                          message: "Ambient can't read this chat's messages. Look at its window instead."))
                    }
                }
            }
        case let .sendBack(id, reviewId, text):
            guard let review = book.reviews.first(where: { $0.id == reviewId }) else {
                return reply(PhoneResult(re: id, ok: false, message: "This review is gone from your Mac."))
            }
            deliver(text, toSession: review.sessionId) { [weak self] error in
                if error == nil, let self {
                    self.book.remove(reviewId)
                    self.saveBook()
                }
                reply(PhoneResult(re: id, ok: error == nil, message: error))
            }
        default:
            reply(perform(request))
        }
    }

    /// Types `text` into the chat on this Mac; `done` gets nil, or why it didn't go. A chat whose session has ended is
    /// opened again in its app first, when a board task remembers where it was.
    private func deliver(_ text: String, toSession id: String, done: @escaping (String?) -> Void) {
        if let session = model.sessions.first(where: { $0.id == id && !$0.isRemote }) {
            return delivery.deliver(text, to: session, done: done)
        }
        guard let ended = reopenable(id) else {
            log.notice("No local chat \(id, privacy: .public) for a message")
            return done("That chat has ended, and Ambient can't open it again. Open it on your Mac.")
        }
        log.notice("Reopening the ended chat \(id, privacy: .public) for a message")
        delivery.deliver(text, to: ended, done: done)
    }

    /// The ended chat with this `agent:session` id, when the Mac can open it again and type into it: a Claude desktop
    /// chat or Codex thread, by its link. A terminal that has closed can't be.
    private func reopenable(_ id: String) -> Session? {
        guard !model.sessions.contains(where: { $0.id == id }),
              let ended = model.endedChat(sessionID: id), ChatDelivery.canMessage(ended) else { return nil }
        return ended
    }

    private func perform(_ request: PhoneRequest) -> PhoneResult {
        switch request {
        case let .answer(id, ask, allow):
            guard permissions.settle(ask, with: allow ? .allow : .deny) != nil else {
                return PhoneResult(re: id, ok: false, message: "This prompt already went back to the agent.")
            }
            return PhoneResult(re: id, ok: true)
        case let .reviewed(id, review):
            book.remove(review)
            saveBook()
            return PhoneResult(re: id, ok: true)
        case let .sendBack(id, _, _), let .message(id, _, _), let .screenshot(id, _), let .chat(id, _):
            // Handled in `handle`: delivery finishes later.
            return PhoneResult(re: id, ok: false, message: "Try again.")
        case let .refresh(id):
            sendState(force: true)
            return PhoneResult(re: id, ok: true)
        }
    }

    // MARK: Outgoing state

    /// Sends each device the state, when it differs from the last one sent (or `force`, or for one new device): a
    /// phone on a slow link can't take a fresh copy every time any session ticks.
    private func sendState(to only: String? = nil, force: Bool = false) {
        guard socket != nil else { return }
        let devices = only.map { [$0] } ?? identity.devices.map(\.key)
        guard !devices.isEmpty else { return }
        let local = model.sessions.filter { !$0.isRemote }
        let made = PhoneState.make(mac: macName, sessions: local,
                                   asks: permissions.entries.map { ($0.ask, $0.deadline) },
                                   reviews: book.reviews, now: Date(), canMessage: ChatDelivery.canMessage,
                                   canReopen: { [weak self] in self?.reopenable($0) != nil })
        var state = made
        // The phone sorts chats itself; a fixed order here keeps a reshuffle on the Mac from counting as a change.
        state.sessions = clock.pin(state.sessions.sorted { $0.id < $1.id })
        var content = state
        content.id = ""
        content.at = Date(timeIntervalSince1970: 0)
        let digest = try? PhoneJSON.encoder.encode(content)
        if only == nil {
            guard force || digest != lastSent else { return }
            lastSent = digest
        }
        log.notice("State to \(devices.count, privacy: .public) device(s): \(digest?.count ?? 0, privacy: .public) bytes")
        for device in devices {
            if let envelope = seal(state, to: device, kind: "state") { send(envelope) }
        }
    }

    // MARK: Reviews

    private func track(_ change: SessionChange) {
        guard isLinked, !change.session.isRemote, let cwd = change.session.cwd, let event = change.event else { return }
        let session = change.session
        let git = GitReader(folder: URL(fileURLWithPath: cwd))
        switch event {
        case .promptSubmitted:
            work.async { [weak self] in
                guard let head = git.head() else { return }
                DispatchQueue.main.async { self?.book.bases[session.id] = head }
            }
        case .turnCompleted:
            guard let base = book.bases[session.id] else { return }
            let summarize = prefs.phoneSummaries ? ReviewSummarizer.find() : nil
            let mac = macName
            work.async { [weak self] in
                guard var review = ReviewBook.review(of: session, base: base, git: git, machine: mac, now: Date()) else { return }
                DispatchQueue.main.async {
                    self?.book.add(review)
                    self?.saveBook()
                }
                guard let summarize, let summary = summarize.summarize(review) else { return }
                review.asked = summary.asked
                review.did = summary.did
                review.summarizer = ReviewSummarizer.label
                DispatchQueue.main.async {
                    guard let self, self.book.reviews.contains(where: { $0.id == review.id }) else { return }
                    self.book.add(review)
                    self.saveBook()
                }
            }
        case .sessionEnded:
            book.bases[session.id] = nil
        default:
            break
        }
    }

    private func save() {
        do { try store.save(identity) } catch { log.error("Couldn't save the phone identity: \(error.localizedDescription)") }
    }

    private func saveBook() {
        do {
            let data = try PhoneJSON.encoder.encode(book)
            try data.write(to: bookURL, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: bookURL.path)
        } catch {
            log.error("Couldn't save phone reviews: \(error.localizedDescription)")
        }
    }
}
