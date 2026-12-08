import Foundation

/// The phone relay reached over the user's own tailnet: Ambient runs the relay on 127.0.0.1 and `tailscale serve`
/// publishes it at https://<this-mac>.<tailnet>.ts.net/ambient, reachable only by the user's own devices, with a real
/// certificate. There's no shared server to run, so nothing has to scale but each Mac.
public struct Tailscale: Sendable {
    public let cli: URL

    /// Where the relay is mounted on the Mac's tailnet name.
    public static let path = "/ambient"

    public init(cli: URL) {
        self.cli = cli
    }

    /// The CLI of the Mac app, or one from Homebrew; nil when Tailscale isn't installed.
    public static func find() -> Tailscale? {
        let candidates = ["/Applications/Tailscale.app/Contents/MacOS/Tailscale", "/opt/homebrew/bin/tailscale",
                          "/usr/local/bin/tailscale"]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
            .map { Tailscale(cli: URL(fileURLWithPath: $0)) }
    }

    /// What `tailscale status --json` says about this Mac.
    public struct Status: Equatable, Sendable {
        public enum State: Equatable, Sendable {
            /// Connected, with HTTPS certificates on: ready to serve.
            case ready(host: String)
            /// Connected, but the tailnet has HTTPS certificates turned off (admin console › DNS).
            case noHTTPS(host: String)
            /// Logged out, stopped, or still starting.
            case notRunning(String)
        }

        public let state: State

        /// The relay address phones pair with, when Tailscale can serve it.
        public var relayURL: URL? {
            guard case let .ready(host) = state else { return nil }
            return URL(string: "wss://\(host)\(Tailscale.path)")
        }

        public static func parse(_ data: Data) -> Status? {
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
            let backend = json["BackendState"] as? String ?? "Unknown"
            guard backend == "Running" else { return Status(state: .notRunning(backend)) }
            let me = json["Self"] as? [String: Any]
            var host = (me?["DNSName"] as? String ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "."))
            guard !host.isEmpty else { return Status(state: .notRunning("NoDNSName")) }
            host = host.lowercased()
            let certs = (json["CertDomains"] as? [String] ?? []).map { $0.lowercased() }
            return Status(state: certs.contains(host) ? .ready(host: host) : .noHTTPS(host: host))
        }
    }

    /// The web app the relay serves next to itself (https://<mac>.<tailnet>.ts.net/ambient/), for the relay at
    /// `relay` (wss://…/ambient); nil for any other kind of address.
    public static func webApp(relay: URL) -> URL? {
        guard relay.scheme == "wss", let host = relay.host, !host.isEmpty else { return nil }
        var path = relay.path
        if !path.hasSuffix("/") { path += "/" }
        return URL(string: "https://\(host)\(path)")
    }

    /// Mounts the relay on the tailnet's HTTPS port, next to whatever else the user serves there.
    public static func serveArguments(port: Int) -> [String] {
        ["serve", "--bg", "--https=443", "--set-path=\(path)", "http://127.0.0.1:\(port)"]
    }

    /// Removes only Ambient's mount.
    public static func unserveArguments() -> [String] {
        ["serve", "--https=443", "--set-path=\(path)", "off"]
    }

    @discardableResult
    func run(_ arguments: [String], timeout: TimeInterval = 15) -> (status: Int32, output: Data)? {
        let process = Process()
        process.executableURL = cli
        process.arguments = arguments
        let out = Pipe()
        process.standardOutput = out
        process.standardError = out
        do { try process.run() } catch { return nil }
        let reader = OutputReader(out.fileHandleForReading)
        guard reader.wait(seconds: timeout) else {
            process.terminate()
            return nil
        }
        process.waitUntilExit()
        return (process.terminationStatus, reader.data)
    }

    public func status() -> Status? {
        guard let result = run(["status", "--json"]), result.status == 0 else { return nil }
        return Status.parse(result.output)
    }

    /// Publishes the relay on 127.0.0.1:`port`. Returns tailscale's message when it fails.
    public func serve(port: Int) -> String? {
        guard let result = run(Self.serveArguments(port: port)) else { return "Tailscale didn't answer." }
        return result.status == 0 ? nil : Self.message(result.output)
    }

    public func unserve() {
        run(Self.unserveArguments())
    }

    static func message(_ output: Data) -> String {
        let text = String(decoding: output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? "tailscale serve failed." : String(text.split(separator: "\n").first ?? "")
    }
}

/// Reads the line the relay prints once it listens: `ambient_relay listening on 127.0.0.1:52344`.
public enum RelayOutput {
    public static func port(in line: String) -> Int? {
        guard line.contains("listening on"), let colon = line.lastIndex(of: ":") else { return nil }
        return Int(line[line.index(after: colon)...].trimmingCharacters(in: .whitespacesAndNewlines))
    }
}
