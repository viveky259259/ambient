import AmbientCore
import Combine
import Foundation
import os

/// Runs the phone relay (phone/relay, a Dart helper in Contents/Helpers) on 127.0.0.1 and publishes it on the
/// user's tailnet with `tailscale serve`, so their phone reaches this Mac at https://<mac>.<tailnet>.ts.net/ambient
/// and nobody else can. It serves the Ambient Review web app at the same address, so a phone's camera opens the app
/// straight from the pairing code. It runs while a device is paired or a code is showing. The relay exits with Ambient: it stops when its standard input, held here, closes.
final class RelayHost: ObservableObject {
    enum State: Equatable {
        case off
        case starting
        /// Listening on 127.0.0.1:`port` and published at `url` (wss://…/ambient).
        case running(port: Int, url: URL)
        case failed(String)
    }

    @Published private(set) var state: State = .off

    private let log = Logger(subsystem: "com.viveky259259.Ambient", category: "relay")
    private let work = DispatchQueue(label: "com.viveky259259.Ambient.relay", qos: .utility)
    private let defaults = UserDefaults.standard
    private var process: Process?
    private var stdin: Pipe?
    private var wanted = false
    private var restarts = 0

    /// The port the relay asks for first, so `tailscale serve` keeps pointing at the same place across launches.
    static let preferredPort = 47878

    /// The bundled helper, or `AMBIENT_RELAY_BIN` for a development build without one.
    static var binary: URL? {
        if let path = ProcessInfo.processInfo.environment["AMBIENT_RELAY_BIN"], !path.isEmpty {
            return URL(fileURLWithPath: path)
        }
        let helper = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/ambient-relay")
        return FileManager.default.isExecutableFile(atPath: helper.path) ? helper : nil
    }

    /// The web app (a `flutter build web` of phone/app) bundled in Resources, or `AMBIENT_PHONE_WEB` for a
    /// development build without one.
    static var webRoot: URL? {
        let folder: URL
        if let path = ProcessInfo.processInfo.environment["AMBIENT_PHONE_WEB"], !path.isEmpty {
            folder = URL(fileURLWithPath: path, isDirectory: true)
        } else {
            folder = Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/phone-web", isDirectory: true)
        }
        return FileManager.default.fileExists(atPath: folder.appendingPathComponent("index.html").path) ? folder : nil
    }

    /// The web app's address, when the relay is running and serves it.
    var webApp: URL? {
        guard Self.webRoot != nil, let url else { return nil }
        return Tailscale.webApp(relay: url)
    }

    var url: URL? {
        if case let .running(_, url) = state { return url }
        return nil
    }

    var localPort: Int? {
        if case let .running(port, _) = state { return port }
        return nil
    }

    func start() {
        guard !wanted else { return }
        wanted = true
        restarts = 0
        launch()
    }

    /// Stops the relay. `unpublish` also removes Ambient's mount from `tailscale serve`, for when the user turns the
    /// phone off; quitting leaves it, so the next launch takes the same address.
    func stop(unpublish: Bool = false) {
        wanted = false
        let process = self.process
        self.process = nil
        try? stdin?.fileHandleForWriting.close()
        stdin = nil
        process?.terminate()
        state = .off
        if unpublish { work.async { Tailscale.find()?.unserve() } }
    }

    private func launch() {
        state = .starting
        work.async { [weak self] in
            guard let self else { return }
            let result = self.prepare()
            DispatchQueue.main.async {
                switch result {
                case let .failure(message):
                    self.state = .failed(message)
                case let .success(launched):
                    guard self.wanted else {
                        launched.process.terminate()
                        return
                    }
                    self.process = launched.process
                    self.stdin = launched.stdin
                    self.state = .running(port: launched.port, url: launched.url)
                    self.log.notice("Relay on 127.0.0.1:\(launched.port) at \(launched.url.absoluteString, privacy: .public)")
                }
            }
        }
    }

    private struct Launched {
        let process: Process
        let stdin: Pipe
        let port: Int
        let url: URL
    }

    private enum Outcome {
        case success(Launched)
        case failure(String)
    }

    /// Off the main thread: checks Tailscale, starts the helper, waits for its port, and publishes it.
    private func prepare() -> Outcome {
        guard let binary = Self.binary else {
            #if arch(x86_64)
            return .failure("The phone relay needs an Apple silicon Mac for now. Use a custom relay instead.")
            #else
            return .failure("This build of Ambient has no phone relay.")
            #endif
        }
        guard let tailscale = Tailscale.find() else {
            return .failure("Install Tailscale and sign in on this Mac and on your phone.")
        }
        guard let status = tailscale.status() else { return .failure("Tailscale didn't answer.") }
        let url: URL
        switch status.state {
        case let .notRunning(why):
            return .failure(why == "NeedsLogin" ? "Sign in to Tailscale on this Mac." : "Tailscale isn't connected on this Mac.")
        case .noHTTPS:
            return .failure("Turn on HTTPS certificates for your tailnet: Tailscale's admin console › DNS.")
        case .ready:
            guard let relayURL = status.relayURL else { return .failure("Tailscale gave no name for this Mac.") }
            url = relayURL
        }

        let saved = defaults.integer(forKey: "phoneRelayPort")
        var launched: (Process, Pipe, Int)?
        for port in [saved > 0 ? saved : Self.preferredPort, 0] {
            if let started = spawn(binary, port: port) {
                launched = started
                break
            }
        }
        guard let (process, stdin, port) = launched else { return .failure("The phone relay didn't start.") }
        defaults.set(port, forKey: "phoneRelayPort")

        if let error = tailscale.serve(port: port) {
            process.terminate()
            return .failure("tailscale serve: \(error)")
        }
        return .success(Launched(process: process, stdin: stdin, port: port, url: url))
    }

    /// Starts the helper on 127.0.0.1:`port` (0 for any) and waits up to 5 s for the port it reports.
    private func spawn(_ binary: URL, port: Int) -> (Process, Pipe, Int)? {
        let process = Process()
        process.executableURL = binary
        var environment = ProcessInfo.processInfo.environment
        environment["HOST"] = "127.0.0.1"
        environment["PORT"] = String(port)
        environment["RELAY_EXIT_ON_EOF"] = "1"
        environment["WEB_ROOT"] = Self.webRoot?.path ?? ""
        process.environment = environment
        let input = Pipe()
        let output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        let found = PortBox()
        let ready = DispatchSemaphore(value: 0)
        output.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            // After the port, the relay logs one line per connect; nothing else needs reading.
            for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
                if found.value == nil, let port = RelayOutput.port(in: String(line)) {
                    found.value = port
                    ready.signal()
                }
            }
        }
        process.terminationHandler = { [weak self] ended in
            ready.signal()
            DispatchQueue.main.async { self?.ended(ended) }
        }
        do { try process.run() } catch { return nil }
        _ = ready.wait(timeout: .now() + 5)
        guard process.isRunning, let port = found.value else {
            process.terminate()
            return nil
        }
        return (process, input, port)
    }

    /// The helper exited. Unless Ambient stopped it, start it again, a few times, a little later each time.
    private func ended(_ ended: Process) {
        guard ended === process, wanted else { return }
        process = nil
        stdin = nil
        restarts += 1
        log.error("The phone relay exited (status \(ended.terminationStatus)); restart \(self.restarts)")
        guard restarts <= 5 else {
            state = .failed("The phone relay keeps stopping.")
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + Double(restarts * 2)) { [weak self] in
            guard let self, self.wanted, self.process == nil else { return }
            self.launch()
        }
    }

    private final class PortBox: @unchecked Sendable {
        var value: Int?
    }
}
