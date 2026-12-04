// A stand-in for Ambient on the Mac, for testing the relay and the app end to end without touching the real
// Ambient or its hooks. It uses Ambient's own PhoneCrypto.swift, so the wire format is the real one.
//
//   cp phone/tool/fake-mac.swift phone/.loop/main.swift   # top-level code must live in main.swift
//   swiftc -O Sources/AmbientCore/Phone/PhoneCrypto.swift phone/.loop/main.swift -o phone/.loop/fake-mac
//   phone/.loop/fake-mac ws://127.0.0.1:8787
//
// Prints the pairing code, accepts one device, sends it a sample state, and logs and answers its requests.
import CryptoKit
import Foundation

setvbuf(stdout, nil, _IOLBF, 0)
let relay = CommandLine.arguments.dropFirst().first ?? "ws://127.0.0.1:8787"
let macKey = Curve25519.KeyAgreement.PrivateKey()
let macPublic = macKey.publicKey.rawRepresentation
func random(_ n: Int) -> Data { Data((0..<n).map { _ in UInt8.random(in: 0...255) }) }
let room = random(16)
let token = random(16)
var devices: [String: SymmetricKey] = [:]

func iso(_ offset: TimeInterval) -> String { ISO8601DateFormatter().string(from: Date().addingTimeInterval(offset)) }

var asks: [[String: Any]] = [
    ["id": "ask-1", "sessionId": "claude:1", "agent": "claude", "project": "ambient", "machine": "Fake Mac",
     "headline": "Approve a command", "tool": "Bash", "hint": "swift test --filter TaskStoreTests", "showsAll": true,
     "askedAt": iso(-240), "deadline": iso(55)],
]
var reviews: [[String: Any]] = [
    ["id": "rev-1", "sessionId": "codex:2", "agent": "codex", "project": "ambient", "machine": "Fake Mac",
     "title": "Shared clipboard between Macs", "finishedAt": iso(-540),
     "asked": "Share the clipboard between Studio and Daily.", "did": "Added a clipboard frame; the epoch check is untouched.",
     "summarizer": "Gemini 3.8 Flash through agy", "added": 61, "removed": 7,
     "files": [["path": "Sources/AmbientCore/VoiceSync/VoiceWire.swift", "added": 38, "removed": 5],
               ["path": "Sources/AmbientApp/ClipboardSync.swift", "added": 21, "removed": 0],
               ["path": "Sources/AmbientCore/VoiceSync/VoiceInbox.swift", "added": 2, "removed": 2]],
     "checks": ["state": "fail", "passed": 212, "failed": 2,
                "failing": ["VoiceSyncTests.clipboardRoundTrip", "VoiceSyncTests.epochReset"]],
     "risks": [String](),
     "diff": "diff --git a/VoiceWire.swift b/VoiceWire.swift\n--- a/VoiceWire.swift\n+++ b/VoiceWire.swift\n@@ -41,3 +41,4 @@ enum VoiceFrame\n     case transcript(String)\n-    case end\n+    case clipboard(ClipItem)\n+    case end(epoch: UInt64)\n",
     "diffCut": false, "canSendBack": false],
]

func stateJSON() -> Data {
    let state: [String: Any] = ["type": "state", "id": UUID().uuidString, "at": iso(0), "mac": "Fake Mac",
                                "mood": asks.isEmpty ? "done" : "waiting", "sessions": [[String: Any]](),
                                "asks": asks, "reviews": reviews]
    return try! JSONSerialization.data(withJSONObject: state)
}

let task = URLSession.shared.webSocketTask(with: URL(string: "\(relay)/v1/rooms/\(Base64URL.encode(room))?as=mac")!)

func send(_ object: [String: Any]) {
    let text = String(decoding: try! JSONSerialization.data(withJSONObject: object), as: UTF8.self)
    task.send(.string(text)) { error in if let error { print("send failed:", error) } }
}

func seal(_ plain: Data, to device: String, kind: String) {
    guard let key = devices[device], let sealed = try? PhoneCrypto.seal(plain, key: key, from: "mac", to: device, kind: kind) else { return }
    send(["v": 1, "kind": kind, "from": "mac", "to": device, "n": Base64URL.encode(sealed.nonce), "c": Base64URL.encode(sealed.sealed)])
}

func broadcastState() { for device in devices.keys { seal(stateJSON(), to: device, kind: "state") } }

func handle(_ text: String) {
    guard let env = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
          let kind = env["kind"] as? String, let from = env["from"] as? String else { return }
    if kind == "hello" {
        guard let devicePublic = Base64URL.decode(from), let proof = (env["proof"] as? String).flatMap(Base64URL.decode),
              PhoneCrypto.verify(proof: proof, token: token, devicePublic: devicePublic, room: room),
              let key = try? PhoneCrypto.sessionKey(own: macKey, other: .init(rawRepresentation: devicePublic), room: room,
                                                    macPublic: macPublic, devicePublic: devicePublic) else {
            print("HELLO rejected")
            return
        }
        devices[from] = key
        print("PAIRED \(env["name"] ?? "?") \(from.prefix(8))")
        seal(stateJSON(), to: from, kind: "state")
        return
    }
    guard kind == "msg", let key = devices[from], let n = (env["n"] as? String).flatMap(Base64URL.decode),
          let c = (env["c"] as? String).flatMap(Base64URL.decode),
          let plain = try? PhoneCrypto.open(c, nonce: n, key: key, from: from, to: "mac", kind: "msg"),
          let request = try? JSONSerialization.jsonObject(with: plain) as? [String: Any],
          let type = request["type"] as? String, let id = request["id"] as? String else {
        print("MSG dropped")
        return
    }
    print("REQUEST \(type) \(request["ask"] ?? request["review"] ?? "") \(request["answer"] ?? "")")
    var ok = true
    var message: String?
    switch type {
    case "answer": asks.removeAll { $0["id"] as? String == request["ask"] as? String }
    case "reviewed": reviews.removeAll { $0["id"] as? String == request["review"] as? String }
    case "sendBack": ok = false; message = "Sending back isn't available yet. Open it on your Mac."
    default: break
    }
    var result: [String: Any] = ["type": "result", "id": UUID().uuidString, "re": id, "ok": ok]
    if let message { result["message"] = message }
    seal(try! JSONSerialization.data(withJSONObject: result), to: from, kind: "msg")
    broadcastState()
}

func receive() {
    task.receive { result in
        switch result {
        case let .success(.string(text)): handle(text)
        case .success: break
        case let .failure(error): print("socket closed:", error); exit(1)
        }
        receive()
    }
}

task.resume()
receive()
var parts = URLComponents()
parts.queryItems = [URLQueryItem(name: "relay", value: relay), URLQueryItem(name: "room", value: Base64URL.encode(room)),
                    URLQueryItem(name: "mac", value: Base64URL.encode(macPublic)),
                    URLQueryItem(name: "token", value: Base64URL.encode(token)), URLQueryItem(name: "name", value: "Fake Mac")]
let code = "ambient-pair:v1?" + (parts.percentEncodedQuery ?? "").replacingOccurrences(of: ":", with: "%3A").replacingOccurrences(of: "/", with: "%2F")
print("PAIRING \(code)")
Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { _ in broadcastState() }
RunLoop.main.run()
