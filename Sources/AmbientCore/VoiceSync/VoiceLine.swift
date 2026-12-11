import Foundation
import AmbientBase
import AmbientContracts

/// One line of a voice, or a whole typed note, in the sender's outbox, which `follow` streams to the hub it's addressed to. Like a `RemoteEvent`,
/// it can't ask the hub to do anything: the most it can become is a recording in the voice library.
public struct VoiceLine: Equatable, Sendable {
    public enum Part: Equatable, Sendable {
        /// Recording began, by the sender's clock.
        case start(at: Date)
        /// Chunk `n` of the audio: whole ADTS frames.
        case audio(n: Int, data: Data)
        /// The whole transcript so far, which replaces the one before.
        case text(String)
        /// Recording ended, with the final transcript when there is one.
        case end(text: String?)
        case cancel
        /// A typed note, whole on one line: when it was written, by the sender's clock, and what it says.
        case note(at: Date, text: String)
        /// What was copied on the sender, by its clock, for this Mac's clipboard.
        case clip(at: Date, text: String)
        /// A shared file begins: when it was sent, by the sender's clock, its name, and how many bytes follow in its
        /// chunks. An `end` finishes it and a `cancel` calls it off, as for a voice.
        case file(at: Date, name: String, bytes: Int)
        /// Chunk `n` of a file's bytes.
        case chunk(n: Int, data: Data)

        var name: String {
            switch self {
            case .start: "start"
            case .audio: "audio"
            case .text: "text"
            case .end: "end"
            case .cancel: "cancel"
            case .note: "note"
            case .clip: "clip"
            case .file: "file"
            case .chunk: "chunk"
            }
        }
    }

    /// Characters of transcript a voice may carry: about ten minutes of speech.
    public static let maxText = 10_000
    /// Base64 characters in one chunk: 36 KB of audio, many times what half a second takes.
    public static let maxData = 48 * 1024
    public static let maxChunk = 100_000

    public let v: Int
    /// The outbox's own order.
    public let vseq: Int64
    /// The hub this voice is for.
    public let to: String
    public let voice: String
    public let part: Part

    public init(v: Int = RemoteEvent.currentVersion, vseq: Int64, to: String, voice: String, part: Part) {
        self.v = v
        self.vseq = vseq
        self.to = to
        self.voice = voice
        self.part = part
    }

    /// The line as the outbox holds it, without its newline. The fields up to `to` come first and in this order, since
    /// that's what `follow` matches to pick a hub's lines.
    public func encoded() -> Data {
        var s = #"{"v":\#(v),"type":"voice","vseq":\#(vseq),"to":"\#(to)","voice":"\#(voice)","part":"\#(part.name)""#
        switch part {
        case let .start(at):
            s += #","ts":\#(Int64(at.timeIntervalSince1970))"#
        case let .audio(n, data):
            s += #","n":\#(n),"data":"\#(data.base64EncodedString())""#
        case let .text(text):
            s += #","text":"# + JSONValue.string(text).serialized()
        case let .end(text):
            if let text { s += #","text":"# + JSONValue.string(text).serialized() }
        case .cancel:
            break
        case let .note(at, text), let .clip(at, text):
            s += #","ts":\#(Int64(at.timeIntervalSince1970)),"text":"# + JSONValue.string(text).serialized()
        case let .file(at, name, bytes):
            s += #","ts":\#(Int64(at.timeIntervalSince1970)),"name":"# + JSONValue.string(name).serialized() + #","bytes":\#(bytes)"#
        case let .chunk(n, data):
            s += #","n":\#(n),"data":"\#(data.base64EncodedString())""#
        }
        return Data((s + "}").utf8)
    }

    /// A transcript the sender may put on a line: under `maxText` characters and well under the line cap however it's
    /// written.
    public static func cap(_ text: String) -> String {
        var cut = Trim.truncate(text, max: maxText)
        while cut.utf8.count > 40_000 { cut.removeLast(max(1, cut.count / 10)) }
        return cut
    }

    /// A note as it may go on a line, or arrive from one: plain text, as `Trim.plainText` leaves it, except that its line
    /// breaks, tabs and indentation stay, since a note is often a command or a list. Lines end in no spaces, there are no
    /// blank lines before or after it, never more than one blank line in a row, and it's under `maxText` characters and
    /// well under the line cap. Nil when nothing's left to read.
    public static func noteText(_ text: String) -> String? {
        let kept = text.replacingOccurrences(of: "\r\n", with: "\n").unicodeScalars.filter { scalar in
            switch scalar.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator, .privateUse, .surrogate, .unassigned:
                return scalar == "\t" || scalar == "\n"
            default:
                return true
            }
        }
        var thin = String.UnicodeScalarView()
        for character in String(String.UnicodeScalarView(kept)) {
            thin.append(contentsOf: character.unicodeScalars.prefix(Trim.maxScalarsPerCharacter))
        }
        var lines: [Substring] = []
        for line in String(thin).split(separator: "\n", omittingEmptySubsequences: false) {
            var line = line
            while let last = line.last, last.isWhitespace { line.removeLast() }
            if line.isEmpty, lines.last?.isEmpty ?? true { continue }
            lines.append(line)
        }
        while lines.last?.isEmpty == true { lines.removeLast() }
        var note = lines.joined(separator: "\n")
        guard !note.isEmpty else { return nil }
        if note.count > maxText { note = String(note.prefix(maxText - 1)) + "…" }
        while note.utf8.count > 40_000 { note.removeLast(max(1, note.count / 10)) }
        return note
    }

    /// Characters of copied text that go to the other Macs. More is left out rather than cut, since a clipboard that's
    /// half of what was copied would paste the wrong thing.
    public static let maxClip = 20_000

    /// Copied text as it may go on a line: exactly as copied, but for control characters other than tabs and line breaks.
    /// Nil when there's nothing but whitespace, or more than `maxClip` characters.
    public static func clipText(_ text: String) -> String? {
        let kept = text.unicodeScalars.filter { scalar in
            scalar.properties.generalCategory != .control || scalar == "\t" || scalar == "\n" || scalar == "\r"
        }
        let clip = String(String.UnicodeScalarView(kept))
        guard clip.count <= maxClip, !clip.allSatisfy(\.isWhitespace) else { return nil }
        return clip
    }

    /// Bytes a shared file may say it has: any size, up to the largest whole number JSON carries exactly. The disk is
    /// the real limit: the receiving Mac writes a file to disk as its chunks come in.
    public static let maxFileBytes: Int64 = 1 << 53
    /// Bytes of a file in one chunk, which base64 makes `maxData` characters.
    public static let fileChunkBytes = maxData / 4 * 3
    /// Characters a file's name may have.
    public static let maxFileName = 200

    /// A shared file's name as it may go on a line, or arrive from one: one path component, without control or format
    /// characters, `/` or `:`, not starting with a dot, so it's never hidden or a path, and at most `maxFileName`
    /// characters, keeping its extension. Nil when nothing's left.
    public static func fileName(_ name: String) -> String? {
        let kept = name.unicodeScalars.filter { scalar in
            switch scalar.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator, .privateUse, .surrogate, .unassigned: false
            default: true
            }
        }
        var clean = String(String.UnicodeScalarView(kept))
            .replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespaces)
        while clean.hasPrefix(".") { clean.removeFirst() }
        clean = clean.trimmingCharacters(in: .whitespaces)
        guard !clean.isEmpty else { return nil }
        guard clean.count > maxFileName else { return clean }
        let ext = (clean as NSString).pathExtension
        let keep = ext.isEmpty || ext.count > 20 ? "" : "." + ext
        let base = String(clean.dropLast(keep.count).prefix(maxFileName - keep.count)).trimmingCharacters(in: .whitespaces)
        return base.isEmpty ? String(clean.prefix(maxFileName)) : base + keep
    }

    static func isID(_ s: String) -> Bool {
        s.range(of: #"\A[0-9a-f]{32}\z"#, options: .regularExpression) != nil
    }
}

/// The strict decoder for voice lines: the fields each part allows and no others, ids as 32 lowercase hex, audio that's
/// base64 of well-formed ADTS, and a plain-text transcript under its cap. Anything else rejects the line.
enum VoiceLineDecoder {
    static let common: Set<String> = ["v", "type", "vseq", "to", "voice", "part"]
    static let extra: [String: Set<String>] = [
        "start": ["ts"], "audio": ["n", "data"], "text": ["text"], "end": ["text"], "cancel": [], "note": ["ts", "text"], "clip": ["ts", "text"],
        "file": ["ts", "name", "bytes"], "chunk": ["n", "data"],
    ]

    static func line(from members: [JSONValue.Member]) throws(RemoteRejection) -> VoiceLine {
        let fields = try RemoteEventDecoder.flatFields(members, allowed: common.union(["ts", "n", "data", "text", "name", "bytes"]))
        for key in ["v", "vseq", "to", "voice", "part"] where fields[key] == nil || fields[key] == .null {
            throw .missingField(key)
        }
        let v = try RemoteEventDecoder.integer(fields, "v", in: 0...Int64(Int32.max))
        guard RemoteEvent.supportedVersions.contains(Int(v)) else { throw .unsupportedVersion(Int(v)) }
        let vseq = try RemoteEventDecoder.integer(fields, "vseq", in: 1...(1 << 53))
        guard let to = try RemoteEventDecoder.string(fields, "to"), VoiceLine.isID(to) else { throw .invalid("to") }
        guard let voice = try RemoteEventDecoder.string(fields, "voice"), VoiceLine.isID(voice) else { throw .invalid("voice") }
        guard let name = try RemoteEventDecoder.string(fields, "part"), let allowed = extra[name] else { throw .invalid("part") }
        if let stray = fields.keys.first(where: { !common.contains($0) && !allowed.contains($0) }) { throw .invalid(stray) }

        let part: VoiceLine.Part
        switch name {
        case "start":
            guard fields["ts"] != nil else { throw .missingField("ts") }
            part = .start(at: try RemoteEventDecoder.timestamp(fields))
        case "audio":
            let n = try RemoteEventDecoder.integer(fields, "n", in: 0...Int64(VoiceLine.maxChunk))
            guard let base64 = try RemoteEventDecoder.string(fields, "data") else { throw .missingField("data") }
            guard base64.utf8.count <= VoiceLine.maxData, let data = Data(base64Encoded: base64),
                  ADTS.frames(in: data) != nil else { throw .invalid("data") }
            part = .audio(n: Int(n), data: data)
        case "text":
            guard let text = try RemoteEventDecoder.string(fields, "text") else { throw .missingField("text") }
            part = .text(Trim.plainText(text, max: VoiceLine.maxText) ?? "")
        case "end":
            part = .end(text: try RemoteEventDecoder.string(fields, "text").map { Trim.plainText($0, max: VoiceLine.maxText) ?? "" })
        case "note":
            guard fields["ts"] != nil else { throw .missingField("ts") }
            guard let text = try RemoteEventDecoder.string(fields, "text") else { throw .missingField("text") }
            // A note with nothing left to read isn't one.
            guard let plain = VoiceLine.noteText(text) else { throw .invalid("text") }
            part = .note(at: try RemoteEventDecoder.timestamp(fields), text: plain)
        case "clip":
            guard fields["ts"] != nil else { throw .missingField("ts") }
            guard let text = try RemoteEventDecoder.string(fields, "text") else { throw .missingField("text") }
            guard let clip = VoiceLine.clipText(text) else { throw .invalid("text") }
            part = .clip(at: try RemoteEventDecoder.timestamp(fields), text: clip)
        case "file":
            guard fields["ts"] != nil else { throw .missingField("ts") }
            guard let raw = try RemoteEventDecoder.string(fields, "name") else { throw .missingField("name") }
            guard let name = VoiceLine.fileName(raw) else { throw .invalid("name") }
            let bytes = try RemoteEventDecoder.integer(fields, "bytes", in: 1...VoiceLine.maxFileBytes)
            part = .file(at: try RemoteEventDecoder.timestamp(fields), name: name, bytes: Int(bytes))
        case "chunk":
            let n = try RemoteEventDecoder.integer(fields, "n", in: 0...Int64(VoiceLine.maxChunk))
            guard let base64 = try RemoteEventDecoder.string(fields, "data") else { throw .missingField("data") }
            guard base64.utf8.count <= VoiceLine.maxData, let data = Data(base64Encoded: base64), !data.isEmpty else {
                throw .invalid("data")
            }
            part = .chunk(n: Int(n), data: data)
        default:
            part = .cancel
        }
        return VoiceLine(v: Int(v), vseq: vseq, to: to, voice: voice, part: part)
    }
}
