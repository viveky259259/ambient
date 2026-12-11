import Foundation
import AmbientContracts

/// A finished voice or a note from another Mac, ready for the library.
public struct VoiceArrival: Equatable, Sendable {
    public let id: String
    public let machine: MachineRef
    public let recordedAt: Date
    public let seconds: Double
    public let text: String?
    /// ADTS frames, end to end: a playable `.aac` file. Empty for a note.
    public let audio: Data
    public var isNote = false

    public var record: VoiceRecord {
        VoiceRecord(id: id, direction: .received, peer: machine, recordedAt: recordedAt, seconds: seconds, text: text,
                    note: isNote)
    }
}

/// A file another Mac shared with this one, whole, on disk: the receiver moves it where it belongs, or deletes it.
public struct FileArrival: Equatable, Sendable {
    public let id: String
    public let machine: MachineRef
    /// When it was sent, by the sender's clock, but never later than when it arrived.
    public let sentAt: Date
    /// As `VoiceLine.fileName` leaves it: one path component that isn't hidden.
    public let name: String
    /// Where its bytes are: a file of the inbox's own, which is the receiver's from now on.
    public let url: URL

    public init(id: String, machine: MachineRef, sentAt: Date, name: String, url: URL) {
        self.id = id
        self.machine = machine
        self.sentAt = sentAt
        self.name = name
        self.url = url
    }
}

/// How far a machine's voices have been received: up to `vseq` of the outbox named by `epoch`. The epoch is nil until
/// a shim reports one; a shim from before 1.0.6 never does.
public struct VoiceCursor: Equatable, Sendable {
    public var vseq: Int64
    public var epoch: String?

    public init(vseq: Int64 = 0, epoch: String? = nil) {
        self.vseq = vseq
        self.epoch = epoch
    }
}

/// What the receiving Mac shows as voices come in.
public enum VoiceInboxEvent: Equatable, Sendable {
    /// Someone started recording for this Mac. `since` is this Mac's clock.
    case incoming(id: String, since: Date)
    case progress(id: String, seconds: Double, text: String?)
    case arrived(VoiceArrival)
    /// Cancelled, refused, or cut off by the link. Stop showing it.
    case ended(id: String)
    /// Text copied on the other Mac, at `at` by its clock. Whether it goes on this Mac's clipboard is `ClipboardShare`'s
    /// call.
    case clipboard(id: String, text: String, at: Date)
    /// A file, whole.
    case file(FileArrival)
    /// How much of a file coming in is here: once when it starts, then at each whole percent. Its end is `file` or
    /// `ended`.
    case fileProgress(id: String, name: String, bytes: Int64, written: Int64)
}

/// Puts one machine's voices together from their lines, as `RemoteIngest` does for events: no I/O beyond the audit log
/// and the files it writes to `spool` as they come in.
/// It decides what's a duplicate, what's too much and how far the stream can safely resume from. Not thread-safe: the
/// link owns it.
public final class VoiceInbox {
    public struct Limits: Sendable {
        /// Ten minutes, which is where the sender stops, and a little room.
        public var maxSeconds: Double = 610
        public var maxBytes = 4 << 20
        /// Voices and files a machine may have going at once.
        public var maxInFlight = 2
        /// Bytes a file may have. Any, by default: it goes to disk as it comes, not into memory.
        public var maxFileBytes = Int64.max
        /// A voice that hears nothing for this long on a live link has lost its sender.
        public var silence: TimeInterval = 120

        public init() {}
    }

    private struct Pending {
        let start: Int64
        let recordedAt: Date
        var nextChunk = 0
        var audio = Data()
        var frames = 0
        var rate: Int?
        var text: String?
        var heardAt: Date

        var seconds: Double { rate.map { Double(frames * 1024) / Double($0) } ?? 0 }
    }

    private struct PendingFile {
        let start: Int64
        let sentAt: Date
        let name: String
        let bytes: Int64
        /// Where it's written as it comes, and how much is there.
        let url: URL
        let handle: FileHandle
        var written: Int64 = 0
        var nextChunk = 0
        var heardAt: Date

        /// Whole percent here, which is when progress is told.
        var percent: Int64 { bytes > 0 ? written * 100 / bytes : 100 }
    }

    public let machine: MachineRef
    public let hub: String
    public let limits: Limits
    /// Where a reconnect resumes: never past the start of a voice still coming in, so a cut-off voice is replayed whole.
    public private(set) var cursor: Int64
    /// The outbox `cursor` counts in.
    public private(set) var epoch: String?
    private var seen: Int64
    private var pending: [String: Pending] = [:]
    private var files: [String: PendingFile] = [:]
    /// Finished, cancelled or refused: never assembled again.
    private var done: Set<String>
    private var throttle: RemoteAuditThrottle
    /// Where files are written as they come in: this inbox's own folder, emptied when it's made, since anything left
    /// there was cut off and comes again whole.
    public let spool: URL

    public init(machine: MachineRef, hub: String, cursor: VoiceCursor, known: Set<String> = [], limits: Limits = Limits(),
                audit: RemoteAudit? = nil, spool: URL? = nil) {
        self.spool = spool ?? FileManager.default.temporaryDirectory
            .appendingPathComponent("AmbientFiles", isDirectory: true)
            .appendingPathComponent(Self.folderName(machine: machine.id, hub: hub), isDirectory: true)
        try? FileManager.default.removeItem(at: self.spool)
        self.machine = machine
        self.hub = hub
        self.limits = limits
        self.cursor = max(0, cursor.vseq)
        epoch = cursor.epoch
        seen = self.cursor
        done = known
        throttle = RemoteAuditThrottle(audit: audit)
    }

    /// A new connection replays from `cursor`.
    public func beginConnection() {
        seen = cursor
        pending = [:]
        dropFiles()
    }

    /// The connection is gone: what was coming in is cut off, and comes back whole with the replay.
    public func connectionEnded(now: Date) -> [VoiceInboxEvent] {
        throttle.flush(now: now)
        let cut = (pending.keys.sorted() + files.keys.sorted()).map { VoiceInboxEvent.ended(id: $0) }
        pending = [:]
        dropFiles()
        seen = cursor
        return cut
    }

    /// What to save to resume from.
    public var saved: VoiceCursor { VoiceCursor(vseq: cursor, epoch: epoch) }

    /// The machine said hello: `head` is the newest line in its outbox, and `epoch` names the outbox when its shim says.
    /// Returns true when the cursor was for another outbox, and so starts over: the outbox is behind the cursor, or it
    /// has an epoch that isn't the cursor's. A cursor with no epoch takes the first one it's given.
    public func linked(head: Int64, epoch: String?) -> Bool {
        let replaced = cursor > head || (epoch != nil && self.epoch != nil && epoch != self.epoch)
        if replaced {
            cursor = 0
            seen = 0
            pending = [:]
            dropFiles()
            self.epoch = epoch
        } else if let epoch {
            self.epoch = epoch
        }
        return replaced
    }

    public func receive(_ line: VoiceLine, now: Date) -> [VoiceInboxEvent] {
        guard line.to == hub else {
            throttle.record(.rejected, machine: machine.id, detail: "voiceAddress", now: now)
            return []
        }
        guard line.vseq > seen else { return [] }
        seen = line.vseq
        defer { advance() }
        guard !done.contains(line.voice) else { return [] }
        let id = line.voice

        if case let .file(at, name, bytes) = line.part {
            guard pending[id] == nil, files[id] == nil else { return refuse(id, "fileRestart", now: now) }
            guard pending.count + files.count < limits.maxInFlight else { return refuse(id, "fileBusy", now: now) }
            guard Int64(bytes) <= limits.maxFileBytes else { return refuse(id, "fileSize", now: now) }
            let url = spool.appendingPathComponent(id)
            guard (try? FileManager.default.createDirectory(at: spool, withIntermediateDirectories: true,
                                                            attributes: [.posixPermissions: 0o700])) != nil,
                  FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600]),
                  let handle = try? FileHandle(forWritingTo: url) else { return refuse(id, "fileWrite", now: now) }
            files[id] = PendingFile(start: line.vseq, sentAt: min(at, now), name: name, bytes: Int64(bytes), url: url,
                                    handle: handle, heardAt: now)
            return [.fileProgress(id: id, name: name, bytes: Int64(bytes), written: 0)]
        }
        if files[id] != nil { return receiveFile(line, now: now) }
        if case let .note(at, text) = line.part {
            guard pending[id] == nil else { return refuse(id, "voiceRestart", now: now) }
            done.insert(id)
            return [.arrived(VoiceArrival(id: id, machine: machine, recordedAt: min(at, now), seconds: 0, text: text,
                                          audio: Data(), isNote: true))]
        }
        if case let .clip(at, text) = line.part {
            done.insert(id)
            return [.clipboard(id: id, text: text, at: at)]
        }
        if case let .start(at) = line.part {
            guard pending[id] == nil else { return refuse(id, "voiceRestart", now: now) }
            guard pending.count + files.count < limits.maxInFlight else { return refuse(id, "voiceBusy", now: now) }
            pending[id] = Pending(start: line.vseq, recordedAt: min(at, now), heardAt: now)
            return [.incoming(id: id, since: now)]
        }
        // A voice that started before the cursor: it was saved, or cut off and will replay from its start.
        guard var voice = pending[id] else { return [] }
        voice.heardAt = now
        switch line.part {
        case .start, .note, .clip, .file:
            return []
        case .chunk:
            return refuse(id, "voiceOrder", now: now)
        case let .audio(n, data):
            guard n == voice.nextChunk else { return refuse(id, "voiceOrder", now: now) }
            guard let frames = ADTS.frames(in: data) else { return refuse(id, "voiceAudio", now: now) }
            guard voice.rate == nil || voice.rate == frames.sampleRate else { return refuse(id, "voiceRate", now: now) }
            voice.nextChunk += 1
            voice.rate = frames.sampleRate
            voice.frames += frames.count
            voice.audio.append(data)
            guard voice.audio.count <= limits.maxBytes else { return refuse(id, "voiceSize", now: now) }
            guard voice.seconds <= limits.maxSeconds else { return refuse(id, "voiceLength", now: now) }
            pending[id] = voice
            return [.progress(id: id, seconds: voice.seconds, text: voice.text)]
        case let .text(text):
            voice.text = text
            pending[id] = voice
            return [.progress(id: id, seconds: voice.seconds, text: text)]
        case let .end(text):
            pending[id] = nil
            done.insert(id)
            guard !voice.audio.isEmpty else { return [.ended(id: id)] }
            // An end whose words were all stripped falls back to the transcript so far, as one without words does.
            let final = (text.flatMap { $0.isEmpty ? nil : $0 } ?? voice.text).flatMap { $0.isEmpty ? nil : $0 }
            return [.arrived(VoiceArrival(id: id, machine: machine, recordedAt: voice.recordedAt, seconds: voice.seconds,
                                          text: final, audio: voice.audio))]
        case .cancel:
            pending[id] = nil
            done.insert(id)
            return [.ended(id: id)]
        }
    }

    /// A line for a file that's coming in: its chunks in order, up to the size it said, then its end.
    private func receiveFile(_ line: VoiceLine, now: Date) -> [VoiceInboxEvent] {
        let id = line.voice
        guard var file = files[id] else { return [] }
        file.heardAt = now
        switch line.part {
        case let .chunk(n, data):
            guard n == file.nextChunk else { return refuse(id, "fileOrder", now: now) }
            guard file.written + Int64(data.count) <= file.bytes else { return refuse(id, "fileSize", now: now) }
            // A disk that's full refuses the file, as a bad line does; the next launch can take it again.
            guard (try? file.handle.write(contentsOf: data)) != nil else { return refuse(id, "fileWrite", now: now) }
            let before = file.percent
            file.nextChunk += 1
            file.written += Int64(data.count)
            files[id] = file
            guard file.percent > before else { return [] }
            return [.fileProgress(id: id, name: file.name, bytes: file.bytes, written: file.written)]
        case .end:
            guard file.written == file.bytes else { return refuse(id, "fileShort", now: now) }
            guard (try? file.handle.close()) != nil else { return refuse(id, "fileWrite", now: now) }
            files[id] = nil
            done.insert(id)
            return [.file(FileArrival(id: id, machine: machine, sentAt: file.sentAt, name: file.name, url: file.url))]
        case .cancel:
            dropFile(id)
            done.insert(id)
            return [.ended(id: id)]
        case .start, .audio, .text, .note, .clip, .file:
            return refuse(id, "fileOrder", now: now)
        }
    }

    /// Drops voices and files whose sender went quiet on a live link. Its next launch cancels them anyway.
    public func sweep(now: Date) -> [VoiceInboxEvent] {
        let quiet = (pending.filter { now.timeIntervalSince($0.value.heardAt) > limits.silence }.keys.sorted()
            + files.filter { now.timeIntervalSince($0.value.heardAt) > limits.silence }.keys.sorted())
        guard !quiet.isEmpty else { return [] }
        for id in quiet {
            dropFile(id)
            pending[id] = nil
            done.insert(id)
            throttle.record(.rejected, machine: machine.id, detail: "voiceSilent", now: now)
        }
        advance()
        return quiet.map { .ended(id: $0) }
    }

    private func refuse(_ id: String, _ code: String, now: Date) -> [VoiceInboxEvent] {
        pending[id] = nil
        dropFile(id)
        done.insert(id)
        throttle.record(.rejected, machine: machine.id, detail: code, now: now)
        return [.ended(id: id)]
    }

    /// One path component for the spool: the machine's id with nothing but letters, digits, `-` and `_`, then the hub's.
    static func folderName(machine: String, hub: String) -> String {
        let safe = String(machine.unicodeScalars.map { scalar -> Character in
            scalar.isASCII && (CharacterSet.alphanumerics.contains(scalar) || scalar == "-" || scalar == "_") ? Character(scalar) : "_"
        })
        return "\(safe.prefix(64))-\(hub)"
    }

    /// Forgets a file that's coming in, and what of it was written.
    private func dropFile(_ id: String) {
        guard let file = files.removeValue(forKey: id) else { return }
        try? file.handle.close()
        try? FileManager.default.removeItem(at: file.url)
    }

    private func dropFiles() {
        for id in Array(files.keys) { dropFile(id) }
    }

    private func advance() {
        cursor = (pending.values.map { $0.start - 1 } + files.values.map { $0.start - 1 }).min() ?? seen
    }
}
