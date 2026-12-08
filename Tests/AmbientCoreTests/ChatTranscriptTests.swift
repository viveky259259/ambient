import Foundation
import XCTest
@testable import AmbientCore

final class ChatTranscriptTests: XCTestCase {
    private var home: URL!

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("chat-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: home)
    }

    private func write(_ lines: [String], to path: String) throws {
        let file = home.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try (lines.joined(separator: "\n") + "\n").write(to: file, atomically: true, encoding: .utf8)
    }

    func testReadsAClaudeChatWithoutTheAgentsOwnNotes() throws {
        try write([
            #"{"type":"user","timestamp":"2026-12-06T10:00:00.000Z","message":{"role":"user","content":"fix the flaky test"}}"#,
            #"{"type":"user","isMeta":true,"message":{"role":"user","content":"hidden note"}}"#,
            #"{"type":"user","message":{"role":"user","content":"<system-reminder>ignore</system-reminder>"}}"#,
            #"{"type":"assistant","message":{"content":[{"type":"thinking","thinking":"hmm"}]}}"#,
            #"{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"npm test\nmore","description":"Run the tests"}}]}}"#,
            #"{"type":"user","message":{"role":"user","content":[{"type":"tool_result","content":"142 passed"}]}}"#,
            #"{"type":"assistant","isSidechain":true,"message":{"content":[{"type":"text","text":"subagent talk"}]}}"#,
            #"{"type":"assistant","message":{"content":[{"type":"tool_use","name":"mcp__Claude_Browser__navigate","input":{"url":"http://x"}}]}}"#,
            #"{"type":"assistant","message":{"content":[{"type":"text","text":"Fixed it:\n\n- 142 pass."}]}}"#,
            #"{"type":"attachment","attachment":{}}"#,
            "not json",
        ], to: ".claude/projects/-p/abc-123.jsonl")

        let session = Session(agent: .claude, sessionId: "abc-123", at: Date())
        let lines = try XCTUnwrap(ChatTranscript(userHome: home).lines(for: session))
        XCTAssertEqual(lines.map(\.role), [.user, .tool, .tool, .agent])
        XCTAssertEqual(lines.map(\.text),
                       ["fix the flaky test", "Bash: Run the tests", "navigate: http://x", "Fixed it:\n\n- 142 pass."])
        XCTAssertEqual(lines[0].at, 1_796_551_200_000)
    }

    func testReadsACodexRollout() throws {
        try write([
            #"{"type":"session_meta","payload":{"id":"01a2-b3"}}"#,
            #"{"type":"response_item","payload":{"type":"message","role":"developer","content":[{"type":"input_text","text":"rules"}]}}"#,
            #"{"type":"response_item","payload":{"type":"message","role":"user","content":[{"type":"input_text","text":"<environment_context>x</environment_context>"},{"type":"input_text","text":"add a README"}]}}"#,
            #"{"type":"response_item","payload":{"type":"function_call","name":"exec_command","arguments":"{\"cmd\":\"ls -la\"}"}}"#,
            #"{"type":"response_item","payload":{"type":"custom_tool_call","name":"apply_patch","input":"*** Begin Patch\n+ hi"}}"#,
            #"{"type":"response_item","payload":{"type":"message","role":"assistant","content":[{"type":"output_text","text":"Added README.md."}]}}"#,
        ], to: ".codex/sessions/2026/12/06/rollout-2026-12-06T10-00-00-01a2-b3.jsonl")

        let session = Session(agent: .codex, sessionId: "01a2-b3", at: Date())
        let lines = try XCTUnwrap(ChatTranscript(userHome: home).lines(for: session))
        XCTAssertEqual(lines.map(\.role), [.user, .tool, .tool, .agent])
        XCTAssertEqual(lines.map(\.text),
                       ["add a README", "exec_command: ls -la", "apply_patch: *** Begin Patch", "Added README.md."])
    }

    func testAgentsWithoutATranscriptHereGiveNothing() {
        let reader = ChatTranscript(userHome: home)
        XCTAssertNil(reader.lines(for: Session(agent: .claude, sessionId: "missing", at: Date())))
        XCTAssertNil(reader.lines(for: Session(agent: .gemini, sessionId: "g", at: Date())))
        XCTAssertNil(reader.lines(for: Session(agent: .claude, sessionId: "../../etc/passwd", at: Date())), "bad id")
    }

    func testReadsOnlyTheEndOfABigTranscriptAndKeepsUnderTheFrameLimit() throws {
        let long = String(repeating: "x", count: 9000)
        var lines: [String] = []
        for i in 0..<400 {
            lines.append(#"{"type":"user","message":{"role":"user","content":"ask \#(i) \#(long)"}}"#)
        }
        lines.append(#"{"type":"user","message":{"role":"user","content":"last ask"}}"#)
        try write(lines, to: ".claude/projects/-p/big.jsonl")

        let read = try XCTUnwrap(ChatTranscript(userHome: home).lines(for: Session(agent: .claude, sessionId: "big", at: Date())))
        XCTAssertEqual(read.last?.text, "last ask")
        XCTAssertLessThan(read.count, 400)
        XCTAssertLessThanOrEqual(read.dropLast().map(\.text.count).max() ?? 0, ChatTranscript.maxLineChars)
        XCTAssertLessThanOrEqual(try JSONEncoder().encode(read).count, ChatTranscript.maxJSONBytes)
    }

    func testDecodesChatRequestsAndCarriesTheLinesBack() throws {
        XCTAssertEqual(PhoneRequest.decode(Data(#"{"type":"chat","id":"c1","session":"claude:abc"}"#.utf8)),
                       .chat(id: "c1", session: "claude:abc"))
        XCTAssertNil(PhoneRequest.decode(Data(#"{"type":"chat","id":"c2"}"#.utf8)))

        let lines = [PhoneChatLine(role: .user, text: "hi", at: 5), PhoneChatLine(role: .agent, text: "hello")]
        let data = try PhoneJSON.encoder.encode(PhoneResult(re: "c1", ok: true, lines: lines))
        XCTAssertTrue(String(decoding: data, as: UTF8.self).contains(#""role":"agent""#))
        XCTAssertEqual(try PhoneJSON.decoder.decode(PhoneResult.self, from: data).lines, lines)
    }
}
