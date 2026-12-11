import Foundation

/// Writes a review's "You asked" and "It did" with Antigravity's CLI (`agy`) and a fast Gemini model. Off unless
/// the user turns it on in Settings › Phone, because it sends the diff to Google.
public struct ReviewSummarizer: Sendable {
    public let agy: URL
    public var model = "gemini-3.8-flash-low"
    public var timeout: TimeInterval = 120

    public static let label = "Gemini 3.8 Flash through agy"
    /// The most diff text the model sees.
    static let maxPromptDiff = 40 * 1024

    public init(agy: URL) {
        self.agy = agy
    }

    /// agy where the installer puts it, or nil when it isn't installed.
    public static func find(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> ReviewSummarizer? {
        let candidates = [home.appendingPathComponent(".local/bin/agy"), URL(fileURLWithPath: "/opt/homebrew/bin/agy"),
                          URL(fileURLWithPath: "/usr/local/bin/agy")]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0.path) }.map(ReviewSummarizer.init)
    }

    static let schema = #"{"type":"object","properties":{"asked":{"type":"string"},"did":{"type":"string"}},"required":["asked","did"]}"#

    static func prompt(for review: PhoneReview) -> String {
        let files = review.files.prefix(40).map { "\($0.path) +\($0.added) -\($0.removed)" }.joined(separator: "\n")
        let diff = ReviewDiff.cut(review.diff, limit: maxPromptDiff).0
        return """
        A coding agent (\(review.agent)) just finished a turn in the project "\(review.project)". The session is titled \
        "\(review.title)". Below are the files it changed and the diff.

        Reply with JSON: "asked" is what the user most likely asked for, in one sentence; "did" is what the change \
        actually does, in at most two sentences, plain and specific, naming anything that looks unfinished or risky. \
        Don't use markdown. Don't run any tools.

        Files:
        \(files)

        Diff:
        \(diff)
        """
    }

    /// Reads agy's `--output-format json` result: its `response` holds the model's JSON.
    static func parse(_ output: Data) -> (asked: String, did: String)? {
        guard let outer = try? JSONSerialization.jsonObject(with: output) as? [String: Any],
              let response = outer["response"] as? String else { return nil }
        var text = response.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("```") {
            text = text.split(separator: "\n").dropFirst().filter { !$0.hasPrefix("```") }.joined(separator: "\n")
        }
        guard let inner = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
              let asked = inner["asked"] as? String, let did = inner["did"] as? String,
              !asked.isEmpty, !did.isEmpty else { return nil }
        return (String(asked.prefix(400)), String(did.prefix(600)))
    }

    /// Runs agy once in a scratch folder, with no tools allowed. Nil when it fails or takes too long.
    public func summarize(_ review: PhoneReview) -> (asked: String, did: String)? {
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("ambient-summary-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let process = Process()
        process.executableURL = agy
        process.currentDirectoryURL = scratch
        process.arguments = ["--model", model, "--output-format", "json", "--json-schema", Self.schema,
                             "--print-timeout", "\(Int(timeout))s", "--disable-slash-commands",
                             "-p", Self.prompt(for: review)]
        let out = Pipe()
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let reader = OutputReader(out.fileHandleForReading)
        guard reader.wait(seconds: timeout + 10) else {
            process.terminate()
            return nil
        }
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        return Self.parse(reader.data)
    }
}

/// Reads a pipe to its end on another thread, so a chatty child can't block on a full pipe.
final class OutputReader: @unchecked Sendable {
    private let done = DispatchSemaphore(value: 0)
    private(set) var data = Data()

    init(_ handle: FileHandle) {
        DispatchQueue.global().async { [self] in
            data = handle.readDataToEndOfFile()
            done.signal()
        }
    }

    func wait(seconds: TimeInterval) -> Bool {
        done.wait(timeout: .now() + seconds) == .success
    }
}
