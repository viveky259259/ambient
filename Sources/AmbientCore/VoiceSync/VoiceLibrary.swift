import Foundation
import AmbientBase
import AmbientContracts

/// One voice, typed note or shared file, sent or received, as the library keeps it.
public struct VoiceRecord: Codable, Equatable, Identifiable, Sendable {
    public enum Direction: String, Codable, Sendable { case sent, received }

    public let id: String
    public let direction: Direction
    /// The other Mac: the machine it came from, or the hub it went to.
    public var peer: MachineRef
    public let recordedAt: Date
    public var seconds: Double
    /// Nil when this Mac couldn't transcribe it. A note's words.
    public var text: String?
    /// True for a typed note, which has no audio. Left out for a voice, so a library from before notes reads the same.
    private var note: Bool?
    /// A shared file's name, which has no audio either. The library doesn't keep the file.
    public private(set) var file: String?
    /// Where a received file was saved, which the user may since have moved.
    public private(set) var path: String?

    public init(id: String, direction: Direction, peer: MachineRef, recordedAt: Date, seconds: Double, text: String?,
                note: Bool = false) {
        self.id = id
        self.direction = direction
        self.peer = peer
        self.recordedAt = recordedAt
        self.seconds = seconds
        self.text = text
        self.note = note ? true : nil
    }

    /// A file shared with, or by, this Mac: `path` is where a received one was saved.
    public static func file(id: String, direction: Direction, peer: MachineRef, at: Date, name: String,
                            path: String? = nil) -> VoiceRecord {
        var record = VoiceRecord(id: id, direction: direction, peer: peer, recordedAt: at, seconds: 0, text: nil)
        record.file = name
        record.path = path
        return record
    }

    public var isNote: Bool { note == true }
    public var isFile: Bool { file != nil }
    /// A voice, which plays. A note or a file doesn't.
    public var hasAudio: Bool { !isNote && !isFile }

    /// The audio's file name in the library's `audio` folder.
    public var audioFile: String { "\(id).aac" }
}

/// Why the library couldn't do what was asked, in words the user can act on.
public struct VoiceLibraryError: Error, Equatable, LocalizedError {
    public let message: String

    public init(message: String) {
        self.message = message
    }

    public var errorDescription: String? { message }
}

/// Every voice this Mac sent or received, kept until the user deletes it: `library.json` for what each one is and how far
/// each machine's voices have been received, `audio/<id>.aac` for the sound. A cursor is saved with the voice that moves
/// it, or after it, never before, so a hub killed at any point loses no voice; one it gets again is already known. Not
/// thread-safe: one owner.
public final class VoiceLibrary {
    private struct Envelope: Codable {
        var version = 1
        var voices: [VoiceRecord]
        var cursors: [String: Int64]
        /// Not in a library from before epochs, and a version from then leaves it out when it saves.
        var epochs: [String: String]?
    }

    public let url: URL
    public let audioDir: URL
    /// Newest first.
    public private(set) var voices: [VoiceRecord] = []
    /// The `vseq` each machine's voices have been received up to.
    public private(set) var cursors: [String: Int64] = [:]
    /// The outbox each machine's cursor counts in, once its shim has said.
    public private(set) var epochs: [String: String] = [:]
    /// `library.json` is there, but this version can't read it.
    private var unreadable = false

    public init(paths: AmbientPaths) {
        url = paths.voiceLibrary
        audioDir = paths.voiceAudio
        reload()
    }

    /// Reads the file again. A missing one is an empty library. So is one this version can't read, which may be a newer
    /// version's or damaged: the first save moves it aside, to `library.unreadable-<time>.json`, rather than replace it.
    public func reload() {
        guard let data = try? Data(contentsOf: url) else { return }
        guard let envelope = try? JSONDecoder.voice.decode(Envelope.self, from: data), envelope.version == 1 else {
            unreadable = true
            return
        }
        unreadable = false
        voices = envelope.voices.filter { VoiceLine.isID($0.id) }.sorted { $0.recordedAt > $1.recordedAt }
        cursors = envelope.cursors
        epochs = envelope.epochs ?? [:]
    }

    public func audioURL(for record: VoiceRecord) -> URL {
        audioDir.appendingPathComponent(record.audioFile)
    }

    /// Where a voice being recorded here collects its audio until it's added.
    public func partURL(for id: String) -> URL {
        audioDir.appendingPathComponent("\(id).aac.part")
    }

    public func record(_ id: String) -> VoiceRecord? {
        voices.first { $0.id == id }
    }

    /// The voices already received from `machine`, so a replay doesn't keep one twice.
    public func received(from machine: String) -> Set<String> {
        Set(voices.filter { $0.direction == .received && $0.peer.id == machine }.map(\.id))
    }

    /// Adds a voice with its audio, or a note or file, which have none. `cursor`, when given, is saved in the same write.
    public func add(_ record: VoiceRecord, audio: Data, cursor: (machine: String, cursor: VoiceCursor)? = nil) throws {
        try prepare()
        if record.hasAudio {
            let file = audioURL(for: record)
            try audio.write(to: file, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        }
        try insert(record, cursor: cursor)
    }

    /// Adds a voice recorded here, whose audio is already at `partURL(for:)`.
    public func addRecorded(_ record: VoiceRecord) throws {
        try prepare()
        let part = partURL(for: record.id), file = audioURL(for: record)
        try? FileManager.default.removeItem(at: file)
        try FileManager.default.moveItem(at: part, to: file)
        try insert(record, cursor: nil)
    }

    public func cursor(for machine: String) -> VoiceCursor {
        VoiceCursor(vseq: cursors[machine] ?? 0, epoch: epochs[machine])
    }

    public func setCursor(_ cursor: VoiceCursor, machine: String) throws {
        guard cursors[machine] != cursor.vseq || epochs[machine] != cursor.epoch else { return }
        try commit { put(cursor, machine: machine) }
    }

    public func delete(_ id: String) throws {
        guard let record = record(id) else { return }
        try commit { voices.removeAll { $0.id == id } }
        try? FileManager.default.removeItem(at: audioURL(for: record))
    }

    public func deleteAll() throws {
        let gone = voices
        try commit { voices = [] }
        for record in gone { try? FileManager.default.removeItem(at: audioURL(for: record)) }
    }

    /// Unpairing: the machine's voices stay, but where it got to goes, as its sessions' cursor does.
    public func forget(machine: String) throws {
        guard cursors[machine] != nil || epochs[machine] != nil else { return }
        try commit {
            cursors[machine] = nil
            epochs[machine] = nil
        }
    }

    /// Purging: every voice received from the machine goes too. A library this version can't read may hold some, so
    /// purging fails rather than look done.
    public func purge(machine: String) throws {
        guard !unreadable else {
            throw VoiceLibraryError(message: "This version of Ambient can't read the voice library, so the voices from \(machine) weren't deleted.")
        }
        let gone = voices.filter { $0.direction == .received && $0.peer.id == machine }
        guard !gone.isEmpty || cursors[machine] != nil || epochs[machine] != nil else { return }
        try commit {
            voices.removeAll { $0.direction == .received && $0.peer.id == machine }
            cursors[machine] = nil
            epochs[machine] = nil
        }
        for record in gone { try? FileManager.default.removeItem(at: audioURL(for: record)) }
    }

    /// Partial recordings a crash left behind.
    public func removeParts() {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: audioDir.path) else { return }
        for name in names where name.hasSuffix(".aac.part") {
            try? FileManager.default.removeItem(at: audioDir.appendingPathComponent(name))
        }
    }

    private func insert(_ record: VoiceRecord, cursor: (machine: String, cursor: VoiceCursor)?) throws {
        try commit {
            voices.removeAll { $0.id == record.id }
            voices.append(record)
            voices.sort { $0.recordedAt > $1.recordedAt }
            if let cursor { put(cursor.cursor, machine: cursor.machine) }
        }
    }

    private func put(_ cursor: VoiceCursor, machine: String) {
        cursors[machine] = cursor.vseq
        epochs[machine] = cursor.epoch
    }

    /// Makes `change` and saves it. If saving fails, what's held goes back to what's on disk, so a voice that wasn't kept
    /// isn't listed, and a cursor that wasn't saved is saved the next time it's set.
    private func commit(_ change: () -> Void) throws {
        let before = (voices, cursors, epochs)
        change()
        do {
            try save()
        } catch {
            (voices, cursors, epochs) = before
            throw error
        }
    }

    private func prepare() throws {
        for dir in [url.deletingLastPathComponent(), audioDir] {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
        }
    }

    private func save() throws {
        try prepare()
        if unreadable {
            try setAside()
            unreadable = false
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(Envelope(voices: voices, cursors: cursors, epochs: epochs)).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    /// Moves the unreadable file to a name of its own, next to it. One set aside before stays as it is.
    private func setAside() throws {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        let dir = url.deletingLastPathComponent(), stamp = Int(Date().timeIntervalSince1970)
        var aside = dir.appendingPathComponent("library.unreadable-\(stamp).json")
        var n = 1
        while FileManager.default.fileExists(atPath: aside.path) {
            aside = dir.appendingPathComponent("library.unreadable-\(stamp)-\(n).json")
            n += 1
        }
        try FileManager.default.moveItem(at: url, to: aside)
    }
}

private extension JSONDecoder {
    static var voice: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }
}
