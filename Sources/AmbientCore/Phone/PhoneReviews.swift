import AmbientContracts
import Foundation

/// Turns a finished agent turn into something to review on the phone: what changed since the prompt, how big it is,
/// and what in it deserves a careful look. Reads the project's git repository and never writes to it.
public enum ReviewDiff {
    /// The most diff text a review carries.
    public static let maxDiffBytes = 256 * 1024

    /// One line of `git diff --numstat`: added, removed, path. Binary files ("-") count as 0.
    public static func parseNumstat(_ text: String) -> [PhoneFileChange] {
        text.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
            guard parts.count == 3 else { return nil }
            return PhoneFileChange(path: renamedPath(String(parts[2])), added: Int(parts[0]) ?? 0,
                                   removed: Int(parts[1]) ?? 0)
        }
    }

    /// `a/{old => new}/b` and `old => new` become the new path.
    static func renamedPath(_ path: String) -> String {
        if let open = path.firstIndex(of: "{"), let close = path.firstIndex(of: "}"), open < close,
           let arrow = path.range(of: " => ", range: open..<close) {
            let joined = String(path[..<open]) + String(path[arrow.upperBound..<close]) + String(path[path.index(after: close)...])
            return joined.replacingOccurrences(of: "//", with: "/")
        }
        if let arrow = path.range(of: " => ") { return String(path[arrow.upperBound...]) }
        return path
    }

    /// Cuts a unified diff at the last file boundary under the limit. Returns the text and whether it was cut.
    public static func cut(_ diff: String, limit: Int = maxDiffBytes) -> (String, Bool) {
        guard diff.utf8.count > limit else { return (diff, false) }
        let bytes = Array(diff.utf8.prefix(limit))
        let head = String(decoding: bytes, as: UTF8.self)
        if let boundary = head.range(of: "\ndiff --git ", options: .backwards) {
            return (String(head[..<boundary.lowerBound]) + "\n", true)
        }
        // A single file bigger than the limit: keep whole lines of it.
        if let lastLine = head.lastIndex(of: "\n") { return (String(head[...lastLine]), true) }
        return ("", true)
    }

    /// What a careful reviewer would want flagged, from the paths and sizes alone.
    public static func risks(_ files: [PhoneFileChange], deleted: Set<String> = []) -> [String] {
        var risks: [String] = []
        func any(_ test: (PhoneFileChange) -> Bool) -> Bool { files.contains(where: test) }
        let name = { (f: PhoneFileChange) in (f.path as NSString).lastPathComponent.lowercased() }
        let lower = { (f: PhoneFileChange) in f.path.lowercased() }

        if any({ lower($0).contains("migration") || lower($0).contains("/migrate/") }) { risks.append("Migration") }
        let locks: Set<String> = ["package.resolved", "package-lock.json", "yarn.lock", "pnpm-lock.yaml", "cargo.lock",
                                  "pubspec.lock", "gemfile.lock", "poetry.lock", "go.sum", "podfile.lock"]
        let manifests: Set<String> = ["package.swift", "package.json", "pubspec.yaml", "cargo.toml", "gemfile",
                                      "pyproject.toml", "requirements.txt", "go.mod", "podfile"]
        if any({ locks.contains(name($0)) || (manifests.contains(name($0)) && $0.added > 0) }) {
            risks.append("New dependency")
        }
        if any({ lower($0).hasPrefix(".github/workflows/") || name($0) == ".gitlab-ci.yml" || lower($0).hasPrefix(".circleci/") }) {
            risks.append("CI config")
        }
        if any({ let n = name($0); return n == ".env" || n.hasPrefix(".env.") || n.hasSuffix(".pem") || n.hasSuffix(".p12")
                 || n.contains("secret") || n.contains("credential") }) {
            risks.append("Secrets")
        }
        let isTest = { (path: String) in
            let p = path.lowercased()
            return p.contains("/test/") || p.contains("/tests/") || p.hasPrefix("test/") || p.hasPrefix("tests/")
                || p.contains("_test.") || p.contains(".test.") || p.contains("tests.swift") || p.contains(".spec.")
        }
        if deleted.contains(where: isTest) || any({ isTest($0.path) && $0.removed > 0 && $0.removed > $0.added * 2 }) {
            risks.append("Tests removed")
        }
        if files.reduce(0, { $0 + $1.added + $1.removed }) > 1000 { risks.append("Large change") }
        return risks
    }
}

/// Runs git in a project folder. Short timeouts: a review is never worth a hung git.
public struct GitReader: Sendable {
    public let folder: URL
    public var git = URL(fileURLWithPath: "/usr/bin/git")
    public var timeout: TimeInterval = 10

    public init(folder: URL) {
        self.folder = folder
    }

    /// git's output, or nil when it fails, times out, or the folder isn't a repository. `okCodes` accepts exit
    /// codes besides 0 (`diff --no-index` exits 1 when files differ).
    public func run(_ arguments: [String], okCodes: Set<Int32> = [0]) -> String? {
        let process = Process()
        process.executableURL = git
        process.arguments = ["-C", folder.path, "-c", "core.quotepath=off", "--no-pager"] + arguments
        var environment = ProcessInfo.processInfo.environment
        environment["GIT_OPTIONAL_LOCKS"] = "0"  // read-only: never take the index lock from the agent
        environment["GIT_TERMINAL_PROMPT"] = "0"
        process.environment = environment
        let out = Pipe()
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let reader = OutputReader(out.fileHandleForReading)
        guard reader.wait(seconds: timeout) else {
            process.terminate()
            return nil
        }
        process.waitUntilExit()
        guard okCodes.contains(process.terminationStatus) else { return nil }
        return String(decoding: reader.data, as: UTF8.self)
    }

    public func head() -> String? {
        run(["rev-parse", "--verify", "HEAD"])?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Everything that changed since `base`: commits and uncommitted edits, plus new untracked files.
    public func changes(since base: String) -> (files: [PhoneFileChange], deleted: Set<String>, diff: String)? {
        guard let numstat = run(["diff", "--numstat", "-M", base]),
              var diff = run(["diff", "-M", "--no-color", "--no-ext-diff", base]) else { return nil }
        var files = ReviewDiff.parseNumstat(numstat)
        let deleted = Set((run(["diff", "--name-only", "--diff-filter=D", base]) ?? "")
            .split(separator: "\n").map(String.init))
        let untracked = (run(["ls-files", "--others", "--exclude-standard"]) ?? "")
            .split(separator: "\n").map(String.init).prefix(200)
        for path in untracked {
            guard let patch = run(["diff", "--no-index", "--no-color", "--", "/dev/null", path], okCodes: [0, 1]) else { continue }
            let added = patch.split(separator: "\n", omittingEmptySubsequences: false)
                .filter { $0.hasPrefix("+") && !$0.hasPrefix("+++") }.count
            files.append(PhoneFileChange(path: path, added: added, removed: 0))
            diff += patch
        }
        return (files, deleted, diff)
    }
}

/// Finished turns waiting to be reviewed, with the commit each turn started from. Kept in
/// ~/.ambient/phone/reviews.json so a restart doesn't lose them.
public struct ReviewBook: Codable, Equatable, Sendable {
    public var reviews: [PhoneReview] = []
    /// The HEAD each local session's current turn started from, by session id.
    public var bases: [String: String] = [:]

    public static let capacity = 50

    public init() {}

    public mutating func add(_ review: PhoneReview) {
        reviews.removeAll { $0.sessionId == review.sessionId }
        reviews.append(review)
        if reviews.count > Self.capacity { reviews.removeFirst(reviews.count - Self.capacity) }
    }

    @discardableResult
    public mutating func remove(_ id: String) -> PhoneReview? {
        guard let i = reviews.firstIndex(where: { $0.id == id }) else { return nil }
        return reviews.remove(at: i)
    }

    /// The review for a finished turn of `session`, or nil when nothing changed or the folder isn't a repository.
    public static func review(of session: Session, base: String, git: GitReader, machine: String,
                              now: Date) -> PhoneReview? {
        guard let changes = git.changes(since: base), !changes.files.isEmpty else { return nil }
        let (diff, cut) = ReviewDiff.cut(changes.diff)
        let title = session.title.flatMap { $0.isEmpty ? nil : $0 } ?? session.project ?? session.agentLabel
        return PhoneReview(id: UUID().uuidString, sessionId: session.id, agent: session.agent.rawValue,
                           project: session.project ?? "", machine: machine, title: title, finishedAt: now,
                           asked: nil, did: nil, summarizer: nil,
                           added: changes.files.reduce(0) { $0 + $1.added },
                           removed: changes.files.reduce(0) { $0 + $1.removed },
                           files: changes.files, checks: .none,
                           risks: ReviewDiff.risks(changes.files, deleted: changes.deleted),
                           diff: diff, diffCut: cut, canSendBack: false)
    }
}
