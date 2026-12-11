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
    /// Whether the Mac can put a message into this chat (see `ChatDelivery`).
    public var canMessage: Bool
}

/// Keeps each chat's `since` at the moment its state on the phone last changed. A working agent's activity changes
/// with every tool call, and passing that through would resend the state every few seconds and reorder the phone's
/// chat list under the user's finger.
public struct PhoneSessionClock: Sendable {
    private var shown: [String: (state: String, since: Date)] = [:]

    public init() {}

    public mutating func pin(_ sessions: [PhoneSession]) -> [PhoneSession] {
        var next: [String: (state: String, since: Date)] = [:]
        let pinned = sessions.map { session -> PhoneSession in
            var session = session
            if let was = shown[session.id], was.state == session.state { session.since = was.since }
            next[session.id] = (session.state, session.since)
            return session
        }
        shown = next
        return pinned
    }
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
    /// For a screenshot: the chat's window as a JPEG, base64, or its terminal's text for a tmux pane.
    public var image: String?
    public var text: String?
    /// For a chat: its latest messages, oldest first.
    public var lines: [PhoneChatLine]?

    public init(re: String, ok: Bool, message: String? = nil, image: String? = nil, text: String? = nil,
                lines: [PhoneChatLine]? = nil) {
        self.re = re
        self.ok = ok
        self.message = message
        self.image = image
        self.text = text
        self.lines = lines
    }

    /// The largest screenshot sent: sealed and encoded twice over, it must still fit one relay frame (1 MiB).
    public static let maxImageBytes = 450_000
}

/// What a device asks of the Mac: phone/PROTOCOL.md, "Device → Mac".
public enum PhoneRequest: Equatable, Sendable {
    case answer(id: String, ask: String, allow: Bool)
    case reviewed(id: String, review: String)
    case sendBack(id: String, review: String, text: String)
    /// A message for a chat, typed into it on the Mac as if the user had.
    case message(id: String, session: String, text: String)
    /// A look at the chat as it is on the Mac right now.
    case screenshot(id: String, session: String)
    /// The chat's latest messages, read from its agent's transcript.
    case chat(id: String, session: String)
    case refresh(id: String)

    /// The request's type, for logs: never its text.
    public var kind: String {
        switch self {
        case .answer: "answer"
        case .reviewed: "reviewed"
        case .sendBack: "sendBack"
        case .message: "message"
        case .screenshot: "screenshot"
        case .chat: "chat"
        case .refresh: "refresh"
        }
    }

    public var id: String {
        switch self {
        case let .answer(id, _, _), let .reviewed(id, _), let .sendBack(id, _, _), let .message(id, _, _),
             let .screenshot(id, _), let .chat(id, _), let .refresh(id): id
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
        case "message":
            guard let session = json["session"] as? String, !session.isEmpty, session.count <= 200,
                  let text = json["text"] as? String,
                  !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return .message(id: id, session: session, text: String(text.prefix(2000)))
        case "screenshot":
            guard let session = json["session"] as? String, !session.isEmpty, session.count <= 200 else { return nil }
            return .screenshot(id: id, session: session)
        case "chat":
            guard let session = json["session"] as? String, !session.isEmpty, session.count <= 200 else { return nil }
            return .chat(id: id, session: session)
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
    /// `canMessage` says which chats the Mac can put a message into; a review can be sent back when its chat can, or
    /// when `canReopen` says its chat has ended but can be opened again in its app (by the review's `agent:session` id).
    public static func make(mac: String, sessions: [Session], asks: [(ask: PermissionAsk, deadline: Date)],
                            reviews: [PhoneReview], now: Date,
                            canMessage: (Session) -> Bool = { _ in false },
                            canReopen: (String) -> Bool = { _ in false }) -> PhoneState {
        let mood = sessions.map(\.mood).max() ?? .idle
        let phoneSessions = sessions.map { s in
            PhoneSession(id: s.id, agent: s.agent.rawValue, project: s.project ?? "", title: s.title ?? "",
                         machine: s.origin?.machine.label ?? mac, state: s.mood.phoneName, since: s.activitySince,
                         canMessage: canMessage(s))
        }
        let reachable = Set(phoneSessions.filter(\.canMessage).map(\.id))
        let phoneReviews = reviews.map { review in
            var review = review
            review.canSendBack = reachable.contains(review.sessionId) || canReopen(review.sessionId)
            return review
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
                          reviews: fitDiffs(Array(phoneReviews.sorted { $0.finishedAt < $1.finishedAt }.prefix(50))))
            .fitted()
    }

    /// The most a state's JSON may take. Sealed and base64-encoded (a third more), it must fit the relay's 1 MiB frame,
    /// or the relay drops the connection; and a phone must open each one quickly: the web app decrypts in JavaScript,
    /// and its link may be one of Tailscale's slower relays.
    public static let maxBytes = 80_000

    /// How many files a review lists when the state is too big: the biggest changes.
    static let filesWhenCut = 20

    /// This state, made small enough for one relay frame: long file lists are cut to their biggest changes, then
    /// diffs to a smaller share, then the oldest reviews wait for a later state.
    func fitted(maxBytes: Int = PhoneState.maxBytes) -> PhoneState {
        func size(_ state: PhoneState) -> Int { (try? PhoneJSON.encoder.encode(state).count) ?? .max }
        var state = self
        guard size(state) > maxBytes else { return state }
        state.reviews = state.reviews.map { review in
            guard review.files.count > Self.filesWhenCut else { return review }
            var review = review
            review.files = Array(review.files.sorted { $0.added + $0.removed > $1.added + $1.removed }
                .prefix(Self.filesWhenCut))
            return review
        }
        var budget = Self.diffBudget / 2
        while size(state) > maxBytes, budget >= 8 * 1024 {
            state.reviews = Self.fitDiffs(state.reviews, budget: budget)
            budget /= 2
        }
        while size(state) > maxBytes, !state.reviews.isEmpty {
            state.reviews.removeFirst()
        }
        return state
    }

    /// How many bytes of diff one state carries in all: enough for small turns whole, and the start of big ones.
    public static let diffBudget = 48 * 1024

    /// Shares `budget` among the reviews' diffs: small ones stay whole, and the rest are cut at a file boundary to
    /// an even share of what's left.
    static func fitDiffs(_ reviews: [PhoneReview], budget: Int = diffBudget) -> [PhoneReview] {
        var fitted = reviews
        var left = budget
        let smallestFirst = reviews.indices.sorted { reviews[$0].diff.utf8.count < reviews[$1].diff.utf8.count }
        for (done, index) in smallestFirst.enumerated() {
            let share = max(0, left / (smallestFirst.count - done))
            let (diff, cut) = ReviewDiff.cut(reviews[index].diff, limit: share)
            fitted[index].diff = diff
            fitted[index].diffCut = reviews[index].diffCut || cut
            left -= diff.utf8.count
        }
        return fitted
    }
}
