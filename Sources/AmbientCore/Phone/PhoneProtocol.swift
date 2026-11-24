import AmbientContracts
import Foundation

/// What the relay carries: phone/PROTOCOL.md, "Envelopes".
public struct PhoneEnvelope: Codable, Equatable, Sendable {
    public var v = 1
    public var kind: String
    public var from: String
    public var to: String
    public var n: String?
    public var c: String?
    public var proof: String?
    public var name: String?

    public init(kind: String, from: String, to: String, n: String? = nil, c: String? = nil, proof: String? = nil,
                name: String? = nil) {
        self.kind = kind
        self.from = from
        self.to = to
        self.n = n
        self.c = c
        self.proof = proof
        self.name = name
    }

    public static let mac = "mac"
}

/// What the Mac tells a device: phone/PROTOCOL.md, "Mac → device".
public struct PhoneState: Codable, Equatable, Sendable {
    public var type = "state"
    public var id: String
    public var at: Date
    public var mac: String
    public var mood: String
    public var sessions: [PhoneSession]
    public var asks: [PhoneAsk]
    public var reviews: [PhoneReview]
}

public struct PhoneSession: Codable, Equatable, Sendable {
    public var id, agent, project, title, machine, state: String
    public var since: Date
}

public struct PhoneAsk: Codable, Equatable, Sendable {
    public var id, sessionId, agent, project, machine, headline, tool: String
    public var hint: String?
    public var showsAll: Bool
    public var askedAt: Date
    public var deadline: Date
}

public struct PhoneFileChange: Codable, Equatable, Sendable {
    public var path: String
    public var added: Int
    public var removed: Int

    public init(path: String, added: Int, removed: Int) {
        self.path = path
        self.added = added
        self.removed = removed
    }
}

public struct PhoneChecks: Codable, Equatable, Sendable {
    public var state: String
    public var passed: Int
    public var failed: Int
    public var failing: [String]

    public static let none = PhoneChecks(state: "none", passed: 0, failed: 0, failing: [])
}

/// A finished turn waiting to be reviewed.
public struct PhoneReview: Codable, Equatable, Sendable {
    public var id, sessionId, agent, project, machine, title: String
    public var finishedAt: Date
    public var asked: String?
    public var did: String?
    public var summarizer: String?
    public var added: Int
    public var removed: Int
    public var files: [PhoneFileChange]
    public var checks: PhoneChecks
    public var risks: [String]
    public var diff: String
    public var diffCut: Bool
    public var canSendBack: Bool
}

/// The Mac's answer to a device's request.
public struct PhoneResult: Codable, Equatable, Sendable {
    public var type = "result"
    public var id = UUID().uuidString
    public var re: String
    public var ok: Bool
    public var message: String?

    public init(re: String, ok: Bool, message: String? = nil) {
        self.re = re
        self.ok = ok
        self.message = message
    }
}

/// What a device asks of the Mac: phone/PROTOCOL.md, "Device → Mac".
public enum PhoneRequest: Equatable, Sendable {
    case answer(id: String, ask: String, allow: Bool)
    case reviewed(id: String, review: String)
    case sendBack(id: String, review: String, text: String)
    case refresh(id: String)

    public var id: String {
        switch self {
        case let .answer(id, _, _), let .reviewed(id, _), let .sendBack(id, _, _), let .refresh(id): id
        }
    }

    /// Reads a request payload; nil for anything malformed or unknown.
    public static func decode(_ data: Data) -> PhoneRequest? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = json["type"] as? String, let id = json["id"] as? String, !id.isEmpty, id.count <= 64
        else { return nil }
        switch type {
        case "answer":
            guard let ask = json["ask"] as? String, let answer = json["answer"] as? String,
                  answer == "allow" || answer == "deny" else { return nil }
            return .answer(id: id, ask: ask, allow: answer == "allow")
        case "reviewed":
            guard let review = json["review"] as? String else { return nil }
            return .reviewed(id: id, review: review)
        case "sendBack":
            guard let review = json["review"] as? String, let text = json["text"] as? String,
                  !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return .sendBack(id: id, review: review, text: String(text.prefix(2000)))
        case "refresh":
            return .refresh(id: id)
        default:
            return nil
        }
    }
}

public enum PhoneJSON {
    public static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys]
        return e
    }()

    public static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()
}

extension Mood {
    /// The protocol's name for a mood.
    public var phoneName: String {
        switch self {
        case .idle: "idle"
        case .working: "working"
        case .waiting: "waiting"
        case .done: "done"
        case .error: "error"
        }
    }
}

extension PhoneState {
    /// The state for a device: local sessions, the prompts the island queue holds, and unreviewed turns.
    public static func make(mac: String, sessions: [Session], asks: [(ask: PermissionAsk, deadline: Date)],
                            reviews: [PhoneReview], now: Date) -> PhoneState {
        let mood = sessions.map(\.mood).max() ?? .idle
        let phoneSessions = sessions.map { s in
            PhoneSession(id: s.id, agent: s.agent.rawValue, project: s.project ?? "", title: s.title ?? "",
                         machine: s.origin?.machine.label ?? mac, state: s.mood.phoneName, since: s.activitySince)
        }
        let phoneAsks = asks.map { entry in
            let ask = entry.ask
            let need: Need
            if case let .needsInput(reason, _) = ask.event.kind { need = Need(reason: reason) } else { need = .permission }
            return PhoneAsk(id: ask.id, sessionId: "\(ask.event.agent.rawValue):\(ask.event.sessionId)",
                            agent: ask.event.agent.rawValue, project: ask.event.project ?? "", machine: mac,
                            headline: need.headline, tool: ask.tool, hint: ask.hint, showsAll: ask.showsAll,
                            askedAt: ask.event.timestamp, deadline: entry.deadline)
        }
        return PhoneState(id: UUID().uuidString, at: now, mac: mac,
                          mood: phoneAsks.isEmpty ? (mood == .waiting ? Mood.working.phoneName : mood.phoneName) : "waiting",
                          sessions: phoneSessions, asks: phoneAsks,
                          reviews: Array(reviews.sorted { $0.finishedAt < $1.finishedAt }.prefix(50)))
    }
}
