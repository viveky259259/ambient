import Foundation

/// How much of a file sent from this Mac has reached the other one, as that Mac says with `ambient-remote ack`: one
/// number in `voice-sync/acks/<voice>`. The sending side's half; `FileAcker` is the receiving side's.
public struct FileAcks: Sendable {
    public let dir: URL

    public init(outbox: URL) {
        dir = outbox.appendingPathComponent("acks", isDirectory: true)
    }

    /// The bytes the other Mac last said it has, if it said. It wrote this, so only a plain number counts.
    public func got(_ voice: String) -> Int64? {
        guard VoiceLine.isID(voice),
              let data = try? Data(contentsOf: dir.appendingPathComponent(voice)), data.count <= 32 else { return nil }
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 18, text.allSatisfy(\.isASCII), text.allSatisfy(\.isNumber) else { return nil }
        return Int64(text)
    }

    public func clear(_ voice: String) {
        guard VoiceLine.isID(voice) else { return }
        try? FileManager.default.removeItem(at: dir.appendingPathComponent(voice))
    }

    /// Every ack: what they were for isn't followed past a restart.
    public func clearAll() {
        try? FileManager.default.removeItem(at: dir)
    }
}

/// Tells the Mac a file comes from how much of it is here, so that Mac can show how far it got: `ambient-remote ack`
/// through the link's transport. One command at a time, only the newest number for each file, and no more often than
/// `interval`, so a fast file costs a few commands, not one per chunk. Only to a shim that says it takes them. A number
/// that doesn't go is dropped: the next one says more. Safe from any thread.
public final class FileAcker: @unchecked Sendable {
    public typealias Send = @Sendable (_ command: String) -> Bool

    private let lock = NSLock()
    private let queue = DispatchQueue(label: "com.viveky259259.Ambient.file-ack", qos: .utility)
    private let interval: TimeInterval
    private let send: Send
    private var waiting: [String: Int64] = [:]
    private var order: [String] = []
    private var busy = false
    private var lastSent = Date.distantPast
    private var enabled = false

    public init(interval: TimeInterval = 2, send: @escaping Send) {
        self.interval = interval
        self.send = send
    }

    public convenience init(transport: RemoteTransport) {
        self.init { command in transport.run(command, timeout: 20).ok }
    }

    /// Whether the machine's shim takes acks, from its hello. Off, nothing goes and nothing waits.
    public func setEnabled(_ on: Bool) {
        lock.lock(); defer { lock.unlock() }
        enabled = on
        if !on {
            waiting = [:]
            order = []
        }
    }

    public func tell(voice: String, got: Int64) {
        guard Self.command(voice: voice, got: got) != nil else { return }
        lock.lock()
        guard enabled else { return lock.unlock() }
        if waiting[voice] == nil { order.append(voice) }
        waiting[voice] = max(got, waiting[voice] ?? 0)
        let start = !busy
        busy = true
        let wait = max(0, interval - Date().timeIntervalSince(lastSent))
        lock.unlock()
        if start { queue.asyncAfter(deadline: .now() + wait) { [weak self] in self?.drain() } }
    }

    private func drain() {
        lock.lock()
        let batch = order.compactMap { voice in waiting[voice].map { (voice, $0) } }
        waiting = [:]
        order = []
        lock.unlock()
        for (voice, got) in batch {
            if let command = Self.command(voice: voice, got: got) { _ = send(command) }
        }
        lock.lock()
        lastSent = Date()
        let more = !order.isEmpty
        busy = more
        lock.unlock()
        if more { queue.asyncAfter(deadline: .now() + interval) { [weak self] in self?.drain() } }
    }

    /// The command for the machine's login shell. Nil unless the id is the outbox's own kind: 32 lowercase hex digits.
    public static func command(voice: String, got: Int64) -> String? {
        guard VoiceLine.isID(voice), got >= 0 else { return nil }
        return RemoteTransport.shim("ack --voice \(voice) --got \(got)")
    }
}
