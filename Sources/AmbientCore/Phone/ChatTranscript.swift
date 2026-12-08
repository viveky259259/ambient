import Foundation
import AmbientBase
import AmbientContracts

/// One line of a chat as the phone shows it: something the user said, the agent's answer, or a tool it ran.
public struct PhoneChatLine: Codable, Equatable, Sendable {
    public enum Role: String, Codable, Sendable { case user, agent, tool }

    public var role: Role
    public var text: String
    /// When it was said, in milliseconds since 1970, if the transcript records it.
    public var at: Int64?

    public init(role: Role, text: String, at: Int64? = nil) {
        self.role = role
        self.text = text
        self.at = at
    }
}

/// Reads a chat's latest messages from its agent's own transcript, for the phone. Reads only the end of the file
/// (transcripts grow to tens of megabytes), and only Claude Code and Codex, whose transcripts are on this Mac.
/// Ids from hooks are validated before they become part of a path.
public struct ChatTranscript: Sendable {
    /// How much of a transcript's end is read.
    public static let tailBytes = 3 << 20
    /// The most text one line carries; longer answers end in "…".
    public static let maxLineChars = 6000
    /// The most the lines take as JSON: sealed and encoded twice over they must fit one relay frame (1 MiB).
    public static let maxJSONBytes = 300_000

    let userHome: URL

    public init(userHome: URL) {
        self.userHome = userHome
    }

    /// The chat's latest lines, oldest first, or nil when this agent's transcript can't be read here.
    public func lines(for s: Session, limit: Int = 120) -> [PhoneChatLine]? {
        guard s.origin == nil, Self.matches(s.sessionId, "^[A-Za-z0-9-]{1,64}$") else { return nil }
        let lines: [PhoneChatLine]
        switch s.agent {
        case .claude:
            guard let file = claudeFile(s.sessionId) else { return nil }
            lines = Self.claudeLines(Self.tail(of: file, bytes: Self.tailBytes))
        case .codex:
            guard let file = codexFile(s.sessionId) else { return nil }
            lines = Self.codexLines(Self.tail(of: file, bytes: Self.tailBytes))
        case .gemini, .antigravity, .cursor, .copilot, .opencode, .custom:
            return nil
        }
        return Self.fit(Array(lines.suffix(limit)), under: Self.maxJSONBytes)
    }

    /// ~/.claude/projects/<project>/<session id>.jsonl
    func claudeFile(_ id: String) -> URL? {
        let root = userHome.appendingPathComponent(".claude/projects", isDirectory: true)
        for project in Self.directories(in: root) {
            let file = project.appendingPathComponent(id + ".jsonl")
            if FileManager.default.fileExists(atPath: file.path) { return file }
        }
        return nil
    }

    /// ~/.codex/sessions/<year>/<month>/<day>/rollout-<time>-<session id>.jsonl, newest days first.
    func codexFile(_ id: String) -> URL? {
        let root = userHome.appendingPathComponent(".codex/sessions", isDirectory: true)
        let suffix = "-\(id).jsonl"
        var days = 0
        for year in Self.directories(in: root).sorted(by: Self.newestFirst) {
            for month in Self.directories(in: year).sorted(by: Self.newestFirst) {
                for day in Self.directories(in: month).sorted(by: Self.newestFirst) {
                    days += 1
                    if days > 400 { return nil }
                    let names = (try? FileManager.default.contentsOfDirectory(atPath: day.path)) ?? []
                    if let name = names.first(where: { $0.hasSuffix(suffix) }) {
                        return day.appendingPathComponent(name)
                    }
                }
            }
        }
        return nil
    }

    // MARK: Reading

    /// The last `bytes` of the file, starting at a line boundary.
    static func tail(of file: URL, bytes: Int) -> Data {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return Data() }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        let start = size > UInt64(bytes) ? size - UInt64(bytes) : 0
        try? handle.seek(toOffset: start)
        var data = (try? handle.readToEnd()) ?? Data()
        if start > 0, let newline = data.firstIndex(of: 0x0A) {
            data = data[(newline + 1)...]
        }
        return data
    }

    static func jsonLines(_ data: Data) -> [[String: Any]] {
        data.split(separator: 0x0A).compactMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }

    /// Claude Code: "user" lines with text the person typed, and "assistant" lines with text and tool calls.
    /// Lines the agent wrote for itself (meta, side chains, summaries) and wrapped system notes are left out.
    static func claudeLines(_ data: Data) -> [PhoneChatLine] {
        var lines: [PhoneChatLine] = []
        for object in jsonLines(data) {
            guard object["isSidechain"] as? Bool != true, object["isMeta"] as? Bool != true,
                  object["isCompactSummary"] as? Bool != true,
                  let message = object["message"] as? [String: Any] else { continue }
            let at = millis(object["timestamp"])
            switch object["type"] as? String {
            case "user":
                let text: String?
                if let content = message["content"] as? String {
                    text = content
                } else if let parts = message["content"] as? [[String: Any]] {
                    let texts = parts.filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }
                    text = texts.isEmpty ? nil : texts.joined(separator: "\n")
                } else {
                    text = nil
                }
                if let text = said(text) { lines.append(PhoneChatLine(role: .user, text: text, at: at)) }
            case "assistant":
                for part in message["content"] as? [[String: Any]] ?? [] {
                    switch part["type"] as? String {
                    case "text":
                        if let text = said(part["text"] as? String) {
                            lines.append(PhoneChatLine(role: .agent, text: text, at: at))
                        }
                    case "tool_use":
                        let name = part["name"] as? String ?? "tool"
                        lines.append(PhoneChatLine(role: .tool, text: toolLine(name, part["input"] as? [String: Any]),
                                                   at: at))
                    default:
                        continue
                    }
                }
            default:
                continue
            }
        }
        return lines
    }

    /// Codex rollouts: "response_item" messages from the user and the assistant, and the tools it called.
    static func codexLines(_ data: Data) -> [PhoneChatLine] {
        var lines: [PhoneChatLine] = []
        for object in jsonLines(data) {
            guard object["type"] as? String == "response_item", let payload = object["payload"] as? [String: Any]
            else { continue }
            let at = millis(object["timestamp"])
            switch payload["type"] as? String {
            case "message":
                let role: PhoneChatLine.Role
                switch payload["role"] as? String {
                case "user": role = .user
                case "assistant": role = .agent
                default: continue
                }
                let texts = (payload["content"] as? [[String: Any]] ?? []).compactMap { said($0["text"] as? String) }
                if !texts.isEmpty { lines.append(PhoneChatLine(role: role, text: texts.joined(separator: "\n"), at: at)) }
            case "function_call":
                let arguments = (payload["arguments"] as? String).flatMap {
                    try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any]
                }
                lines.append(PhoneChatLine(role: .tool, text: toolLine(payload["name"] as? String ?? "tool", arguments),
                                           at: at))
            case "custom_tool_call":
                let name = payload["name"] as? String ?? "tool"
                let input = (payload["input"] as? String).map { firstLine($0) } ?? ""
                lines.append(PhoneChatLine(role: .tool, text: input.isEmpty ? name : "\(name): \(input)", at: at))
            default:
                continue
            }
        }
        return lines
    }

    /// Text worth showing: not empty, and not a note the agent's app wrapped in a tag (`<system-reminder>`,
    /// `<command-name>`, `<environment_context>` and the like), which the person never typed.
    static func said(_ text: String?) -> String? {
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty,
              !trimmed.hasPrefix("<") else { return nil }
        // Line breaks stay: answers are lists and paragraphs. Only the length is cut.
        guard trimmed.count > maxLineChars else { return trimmed }
        return String(trimmed.prefix(maxLineChars - 1)) + "…"
    }

    /// A tool call in one short line: its name and what it was for, the command, or the file.
    static func toolLine(_ rawName: String, _ input: [String: Any]?) -> String {
        // An MCP tool is named mcp__<server>__<tool>: the tool's own name says enough.
        let name = rawName.hasPrefix("mcp__") ? rawName.components(separatedBy: "__").last ?? rawName : rawName
        let keys = ["description", "command", "cmd", "file_path", "path", "pattern", "query", "url", "prompt"]
        for key in keys {
            if let value = input?[key] as? String, !value.isEmpty {
                return "\(name): \(firstLine(value))"
            }
            if let parts = input?[key] as? [String], !parts.isEmpty {
                return "\(name): \(firstLine(parts.joined(separator: " ")))"
            }
        }
        return name
    }

    static func firstLine(_ text: String) -> String {
        let line = text.split(separator: "\n", maxSplits: 1).first.map(String.init) ?? ""
        return Trim.truncate(line.trimmingCharacters(in: .whitespaces), max: 160)
    }

    /// Drops the oldest lines until the rest take at most `limit` bytes as JSON.
    static func fit(_ lines: [PhoneChatLine], under limit: Int) -> [PhoneChatLine] {
        var kept = lines
        let encoder = JSONEncoder()
        var size = (try? encoder.encode(kept).count) ?? 0
        while size > limit, !kept.isEmpty {
            let drop = max(1, kept.count / 8)
            kept.removeFirst(min(drop, kept.count))
            size = (try? encoder.encode(kept).count) ?? 0
        }
        return kept
    }

    nonisolated(unsafe) private static let isoFractional: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    static func millis(_ value: Any?) -> Int64? {
        guard let text = value as? String else { return nil }
        let date = isoFractional.date(from: text) ?? ISO8601DateFormatter().date(from: text)
        return date.map { Int64($0.timeIntervalSince1970 * 1000) }
    }

    private static func newestFirst(_ a: URL, _ b: URL) -> Bool {
        a.lastPathComponent > b.lastPathComponent
    }

    private static func directories(in url: URL) -> [URL] {
        let items = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey],
                                                                  options: [.skipsHiddenFiles])) ?? []
        return items.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
    }

    private static func matches(_ s: String, _ pattern: String) -> Bool {
        s.range(of: pattern, options: .regularExpression) != nil
    }
}
