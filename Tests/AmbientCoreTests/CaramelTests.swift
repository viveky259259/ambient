import Foundation
import Testing
@testable import AmbientCore

@Suite struct CaramelTests {
    @Test func kokoroRequestsLeaveTheCaramelFieldsOut() throws {
        let line = VoiceWire.line(VoiceWire.Request(id: "1", text: "Hi", voice: "af_heart", speed: 1))
        let json = String(decoding: line, as: UTF8.self)
        #expect(!json.contains("tone"))
        #expect(!json.contains("bestOf"))
    }

    @Test func caramelRequestsCarryToneAndTakes() throws {
        let r = VoiceWire.Request(id: "2", text: "Hi", voice: "caramel-2-male", speed: 1, tone: "happy", bestOf: 4)
        let line = VoiceWire.line(r)
        #expect(VoiceWire.request(from: line.dropLast()) == r)
        let json = try #require(try JSONSerialization.jsonObject(with: line.dropLast()) as? [String: Any])
        #expect(json["tone"] as? String == "happy")
        #expect(json["bestOf"] as? Int == 4)
    }

    @Test func unknownVoicesAndTonesFallBack() {
        #expect(Caramel.voice("caramel-2-male") == "caramel-2-male")
        #expect(Caramel.voice("af_heart") == Caramel.defaultVoice)
        #expect(Caramel.tone("serious") == "serious")
        #expect(Caramel.tone("whisper") == "normal")
    }

    @Test func installedOnlyWithPythonCodeAndEveryWeight() throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("caramel-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: folder) }
        try fm.createDirectory(at: folder.appendingPathComponent(".venv/bin"), withIntermediateDirectories: true)
        try fm.createDirectory(at: folder.appendingPathComponent("weights"), withIntermediateDirectories: true)
        #expect(!Caramel.isInstalled(at: folder))

        let python = Caramel.python(in: folder)
        fm.createFile(atPath: python.path, contents: Data("#!/bin/sh\n".utf8), attributes: [.posixPermissions: 0o755])
        fm.createFile(atPath: folder.appendingPathComponent("caramel.py").path, contents: Data())
        for file in Caramel.weightFiles.dropLast() {
            fm.createFile(atPath: folder.appendingPathComponent("weights/\(file)").path, contents: Data())
        }
        #expect(!Caramel.isInstalled(at: folder))
        fm.createFile(atPath: folder.appendingPathComponent("weights/\(Caramel.weightFiles.last!)").path, contents: Data())
        #expect(Caramel.isInstalled(at: folder))
    }

    @Test func installScriptPinsBothRevisionsAndQuotesTheFolder() {
        let script = Caramel.installScript(folder: URL(fileURLWithPath: "/tmp/it's here/caramel-2"))
        #expect(script.contains("DIR='/tmp/it'\\''s here/caramel-2'"))
        #expect(script.contains("checkout --quiet --force \(Caramel.commit)"))
        #expect(script.contains("--revision \(Caramel.weightsRevision)"))
        #expect(script.contains("STEP Downloading the model"))
        #expect(!script.contains("rm -rf"))
        #expect(script.contains("scipy==\(Caramel.scipyVersion)"))
    }

    @Test func helperKeepsStdoutForAudio() {
        let script = Caramel.helperScript
        #expect(script.hasPrefix("import json"))
        #expect(script.contains("sys.stdout = sys.stderr"))
        #expect(script.contains("engine = caramel.CaramelEngine()"))
    }
}
