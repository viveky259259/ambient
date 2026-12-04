@testable import AmbientCore
import CryptoKit
import XCTest

final class PhoneLinkCoreTests: XCTestCase {
    // MARK: Requests

    func testDecodesRequests() {
        XCTAssertEqual(PhoneRequest.decode(Data(#"{"type":"answer","id":"r1","ask":"a1","answer":"allow"}"#.utf8)),
                       .answer(id: "r1", ask: "a1", allow: true))
        XCTAssertEqual(PhoneRequest.decode(Data(#"{"type":"answer","id":"r1","ask":"a1","answer":"deny"}"#.utf8)),
                       .answer(id: "r1", ask: "a1", allow: false))
        XCTAssertEqual(PhoneRequest.decode(Data(#"{"type":"reviewed","id":"r2","review":"v"}"#.utf8)),
                       .reviewed(id: "r2", review: "v"))
        XCTAssertEqual(PhoneRequest.decode(Data(#"{"type":"refresh","id":"r3"}"#.utf8)), .refresh(id: "r3"))
        let long = String(repeating: "x", count: 3000)
        XCTAssertEqual(PhoneRequest.decode(Data(#"{"type":"sendBack","id":"r4","review":"v","text":"\#(long)"}"#.utf8)),
                       .sendBack(id: "r4", review: "v", text: String(long.prefix(2000))))
    }

    func testRejectsMalformedRequests() {
        for text in [#"{"type":"answer","id":"r","ask":"a","answer":"always"}"#, #"{"type":"answer","ask":"a","answer":"allow"}"#,
                     #"{"type":"sendBack","id":"r","review":"v","text":"   "}"#, #"{"type":"format-disk","id":"r"}"#,
                     "not json", "[]"] {
            XCTAssertNil(PhoneRequest.decode(Data(text.utf8)), text)
        }
    }

    // MARK: Pairing

    func testPairingOfferAcceptsOnlyItsOwnProof() throws {
        var identity = PhoneIdentity.make()
        identity.relay = URL(string: "wss://relay.example/base/")
        let offer = PairingOffer.make(now: Date(timeIntervalSince1970: 0))
        let device = Curve25519.KeyAgreement.PrivateKey()
        let devicePublic = device.publicKey.rawRepresentation
        let proof = PhoneCrypto.pairingProof(token: offer.token, devicePublic: devicePublic, room: try identity.roomBytes)
        let hello = PhoneEnvelope(kind: "hello", from: Base64URL.encode(devicePublic), to: "mac",
                                  proof: Base64URL.encode(proof), name: "Phone")
        XCTAssertTrue(offer.accepts(hello, identity: identity, now: Date(timeIntervalSince1970: 10)))
        XCTAssertFalse(offer.accepts(hello, identity: identity, now: Date(timeIntervalSince1970: 601)), "expired")
        XCTAssertFalse(PairingOffer.make().accepts(hello, identity: identity), "another code")
        var other = hello
        other.from = Base64URL.encode(Curve25519.KeyAgreement.PrivateKey().publicKey.rawRepresentation)
        XCTAssertFalse(offer.accepts(other, identity: identity, now: Date(timeIntervalSince1970: 10)), "another device")

        // Both sides derive the same key.
        let macSide = try identity.key(for: Base64URL.encode(devicePublic))
        let deviceSide = try PhoneCrypto.sessionKey(own: device, other: identity.privateKey.publicKey,
                                                    room: identity.roomBytes, macPublic: identity.macPublic,
                                                    devicePublic: devicePublic)
        XCTAssertEqual(macSide, deviceSide)
    }

    func testPairingURIAndSocketURL() throws {
        var identity = PhoneIdentity.make()
        XCTAssertThrowsError(try PairingOffer.make().uri(identity: identity, macName: "Studio"))
        identity.relay = URL(string: "wss://relay.example/base/")
        let uri = try PairingOffer.make().uri(identity: identity, macName: "Vivek's Studio")
        XCTAssertTrue(uri.hasPrefix("ambient-pair:v1?relay=wss%3A%2F%2Frelay.example%2Fbase%2F&room=\(identity.room)&mac="))
        XCTAssertTrue(uri.contains("&name=Vivek's%20Studio"))
        XCTAssertEqual(identity.socketURL?.absoluteString, "wss://relay.example/base/v1/rooms/\(identity.room)?as=mac")
    }

    func testIdentityStoreKeepsOneIdentityPrivate() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = PhoneIdentityStore(url: folder.appendingPathComponent("phone/identity.json"))
        let first = try store.load()
        XCTAssertEqual(try store.load(), first)
        let mode = try FileManager.default.attributesOfItem(atPath: store.url.path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600)
    }

    // MARK: Reviews

    func testParsesNumstatAndRenames() {
        let files = ReviewDiff.parseNumstat("3\t1\tSources/A.swift\n-\t-\tlogo.png\n2\t0\tSources/{Old => New}/B.swift\n1\t1\told.txt => new.txt\n")
        XCTAssertEqual(files, [PhoneFileChange(path: "Sources/A.swift", added: 3, removed: 1),
                               PhoneFileChange(path: "logo.png", added: 0, removed: 0),
                               PhoneFileChange(path: "Sources/New/B.swift", added: 2, removed: 0),
                               PhoneFileChange(path: "new.txt", added: 1, removed: 1)])
    }

    func testCutsDiffAtAFileBoundary() {
        let one = "diff --git a/a b/a\n" + String(repeating: "+line\n", count: 10)
        let two = "diff --git a/b b/b\n" + String(repeating: "+more\n", count: 10)
        XCTAssertEqual(ReviewDiff.cut(one + two, limit: 10_000).1, false)
        let (cut, wasCut) = ReviewDiff.cut(one + two, limit: one.utf8.count + 20)
        XCTAssertTrue(wasCut)
        XCTAssertEqual(cut, one)
        let (single, singleCut) = ReviewDiff.cut(one, limit: 30)
        XCTAssertTrue(singleCut)
        XCTAssertTrue(single.hasSuffix("\n"))
        XCTAssertLessThanOrEqual(single.utf8.count, 30)
    }

    func testFlagsRisks() {
        let f = { (path: String, added: Int, removed: Int) in PhoneFileChange(path: path, added: added, removed: removed) }
        XCTAssertEqual(ReviewDiff.risks([f("Sources/A.swift", 10, 2)]), [])
        XCTAssertEqual(ReviewDiff.risks([f("db/migrations/002_add.sql", 5, 0), f("Package.resolved", 3, 1)]),
                       ["Migration", "New dependency"])
        XCTAssertEqual(ReviewDiff.risks([f(".github/workflows/ci.yml", 1, 1), f("config/.env", 1, 0)]), ["CI config", "Secrets"])
        XCTAssertEqual(ReviewDiff.risks([f("Tests/AmbientCoreTests/TaskStoreTests.swift", 1, 40)]), ["Tests removed"])
        XCTAssertEqual(ReviewDiff.risks([f("a", 1, 0)], deleted: ["test/old_test.dart"]), ["Tests removed"])
        XCTAssertEqual(ReviewDiff.risks([f("big.swift", 900, 200)]), ["Large change"])
    }

    func testReviewsAFinishedTurnInARealRepository() throws {
        let repo = FileManager.default.temporaryDirectory.appendingPathComponent("ambient-review-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: repo) }
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        let git = GitReader(folder: repo)
        XCTAssertNil(git.head(), "not a repository yet")
        _ = git.run(["init", "-q"])
        _ = git.run(["-c", "user.email=a@b", "-c", "user.name=t", "commit", "-q", "--allow-empty", "-m", "start"])
        let base = try XCTUnwrap(git.head())

        try "one\ntwo\n".write(to: repo.appendingPathComponent("kept.txt"), atomically: true, encoding: .utf8)
        _ = git.run(["add", "kept.txt"])
        _ = git.run(["-c", "user.email=a@b", "-c", "user.name=t", "commit", "-q", "-m", "agent commit"])
        try "one\nTWO\nthree\n".write(to: repo.appendingPathComponent("kept.txt"), atomically: true, encoding: .utf8)
        try "fresh\n".write(to: repo.appendingPathComponent("new.txt"), atomically: true, encoding: .utf8)

        var session = Session(agent: .codex, sessionId: "s1", at: Date())
        session.cwd = repo.path
        session.title = "Tidy the files"
        let review = try XCTUnwrap(ReviewBook.review(of: session, base: base, git: git, machine: "Studio", now: Date()))
        XCTAssertEqual(review.title, "Tidy the files")
        XCTAssertEqual(review.files.map(\.path).sorted(), ["kept.txt", "new.txt"])
        XCTAssertEqual(review.added, 4)  // kept.txt: 3 lines since base; new.txt: 1
        XCTAssertTrue(review.diff.contains("+three"))
        XCTAssertTrue(review.diff.contains("+fresh"))
        XCTAssertEqual(review.checks, .none)

        // Nothing changed: no review.
        _ = git.run(["add", "-A"])
        _ = git.run(["-c", "user.email=a@b", "-c", "user.name=t", "commit", "-q", "-m", "all"])
        XCTAssertNil(ReviewBook.review(of: session, base: try XCTUnwrap(git.head()), git: git, machine: "Studio", now: Date()))
    }

    func testReviewBookKeepsOnePerSessionAndAtMostFifty() {
        var book = ReviewBook()
        func review(_ id: String, session: String) -> PhoneReview {
            PhoneReview(id: id, sessionId: session, agent: "claude", project: "p", machine: "m", title: "t",
                        finishedAt: Date(), added: 1, removed: 0, files: [], checks: .none, risks: [], diff: "",
                        diffCut: false, canSendBack: false)
        }
        book.add(review("1", session: "a"))
        book.add(review("2", session: "a"))
        XCTAssertEqual(book.reviews.map(\.id), ["2"])
        for i in 0..<60 { book.add(review("x\(i)", session: "s\(i)")) }
        XCTAssertEqual(book.reviews.count, 50)
        XCTAssertEqual(book.remove("x59")?.id, "x59")
        XCTAssertNil(book.remove("x59"))
    }

    // MARK: Summaries

    func testParsesAgySummaries() {
        let ok = Data(#"{"status":"SUCCESS","response":"{\"asked\":\"Share the clipboard\",\"did\":\"Added a frame\"}"}"#.utf8)
        XCTAssertEqual(ReviewSummarizer.parse(ok)?.asked, "Share the clipboard")
        let fenced = Data(#"{"response":"```json\n{\"asked\":\"a\",\"did\":\"b\"}\n```"}"#.utf8)
        XCTAssertEqual(ReviewSummarizer.parse(fenced)?.did, "b")
        XCTAssertNil(ReviewSummarizer.parse(Data(#"{"response":""}"#.utf8)))
        XCTAssertNil(ReviewSummarizer.parse(Data("nope".utf8)))
    }

    // MARK: State

    func testStateListsAsksAndOldestReviewsFirst() {
        var s = Session(agent: .claude, sessionId: "1", at: Date(timeIntervalSince1970: 0))
        s.cwd = "/Users/me/ambient"
        let event = AgentEvent(agent: .claude, sessionId: "1", cwd: "/Users/me/ambient",
                               kind: .needsInput(reason: "command", message: nil), timestamp: Date(timeIntervalSince1970: 5))
        let ask = PermissionAsk(id: "a1", event: event, toolName: "Bash", hint: "swift test")
        func review(_ id: String, at t: TimeInterval) -> PhoneReview {
            PhoneReview(id: id, sessionId: id, agent: "claude", project: "p", machine: "m", title: "t",
                        finishedAt: Date(timeIntervalSince1970: t), added: 1, removed: 0, files: [], checks: .none,
                        risks: [], diff: "", diffCut: false, canSendBack: false)
        }
        let state = PhoneState.make(mac: "Studio", sessions: [s], asks: [(ask, Date(timeIntervalSince1970: 25))],
                                    reviews: [review("new", at: 20), review("old", at: 10)], now: Date())
        XCTAssertEqual(state.mood, "waiting")
        XCTAssertEqual(state.asks.first?.headline, "Approve a command")
        XCTAssertEqual(state.asks.first?.sessionId, "claude:1")
        XCTAssertEqual(state.asks.first?.project, "ambient")
        XCTAssertEqual(state.reviews.map(\.id), ["old", "new"])
        XCTAssertEqual(state.sessions.first?.project, "ambient")
    }
}

final class PhoneTailscaleTests: XCTestCase {
    private func status(_ json: String) -> Tailscale.Status? { Tailscale.Status.parse(Data(json.utf8)) }

    func testReadyWhenRunningWithCertificates() {
        let s = status(#"{"BackendState":"Running","Self":{"DNSName":"Studio.tail1.ts.net."},"CertDomains":["studio.tail1.ts.net"]}"#)
        XCTAssertEqual(s?.state, .ready(host: "studio.tail1.ts.net"))
        XCTAssertEqual(s?.relayURL?.absoluteString, "wss://studio.tail1.ts.net/ambient")
    }

    func testNeedsHTTPSWhenTheTailnetHasNoCertificates() {
        let s = status(#"{"BackendState":"Running","Self":{"DNSName":"studio.tail1.ts.net."},"CertDomains":null}"#)
        XCTAssertEqual(s?.state, .noHTTPS(host: "studio.tail1.ts.net"))
        XCTAssertNil(s?.relayURL)
    }

    func testNotRunningWhenLoggedOutOrStopped() {
        XCTAssertEqual(status(#"{"BackendState":"NeedsLogin","Self":{}}"#)?.state, .notRunning("NeedsLogin"))
        XCTAssertEqual(status(#"{"BackendState":"Stopped"}"#)?.state, .notRunning("Stopped"))
        XCTAssertEqual(status(#"{"BackendState":"Running","Self":{"DNSName":""}}"#)?.state, .notRunning("NoDNSName"))
        XCTAssertNil(status("not json"))
    }

    func testServeTouchesOnlyAmbientsPath() {
        XCTAssertEqual(Tailscale.serveArguments(port: 47878),
                       ["serve", "--bg", "--https=443", "--set-path=/ambient", "http://127.0.0.1:47878"])
        XCTAssertEqual(Tailscale.unserveArguments(), ["serve", "--https=443", "--set-path=/ambient", "off"])
    }

    func testReadsTheRelaysPort() {
        XCTAssertEqual(RelayOutput.port(in: "ambient_relay listening on 127.0.0.1:52344"), 52344)
        XCTAssertNil(RelayOutput.port(in: "connect room=abcdef role=mac"))
    }
}
