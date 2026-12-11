import AmbientCore
import AmbientShareDrop
import Foundation
import Testing
@testable import AmbientApp

@Suite struct ShareTests {
    private let daily = MachineRef(id: "daily", label: "Daily")

    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("share-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// A file as the inbox leaves it: on disk, in a folder of its own.
    private func arrival(_ name: String, _ text: String) throws -> FileArrival {
        let url = try folder().appendingPathComponent(String(repeating: "a", count: 32))
        try Data(text.utf8).write(to: url)
        return FileArrival(id: String(repeating: "a", count: 32), machine: daily, sentAt: Date(), name: name, url: url)
    }

    @Test func aReceivedFileNeverReplacesOneAndIsMarkedAsDownloaded() throws {
        let downloads = try folder()
        let one = try arrival("photo.jpg", "one")
        let first = try VoiceSyncController.save(one, in: downloads)
        let second = try VoiceSyncController.save(arrival("photo.jpg", "two"), in: downloads)
        let third = try VoiceSyncController.save(arrival("README", "three"), in: downloads)
        #expect(!FileManager.default.fileExists(atPath: one.url.path), "moved, not copied")
        #expect(first.lastPathComponent == "photo.jpg")
        #expect(second.lastPathComponent == "photo 2.jpg")
        #expect(third.lastPathComponent == "README")
        #expect(try String(contentsOf: first, encoding: .utf8) == "one")
        #expect(try String(contentsOf: second, encoding: .utf8) == "two")
        let quarantine = try second.resourceValues(forKeys: [.quarantinePropertiesKey]).quarantineProperties
        #expect(quarantine?["LSQuarantineAgentName"] as? String == "Ambient")
    }

    @Test func aNameFromAnotherMacStaysInTheFolder() throws {
        let downloads = try folder()
        let saved = try VoiceSyncController.save(try arrival("../../escape.sh", "x"), in: downloads)
        #expect(saved.deletingLastPathComponent().standardizedFileURL == downloads.standardizedFileURL)
    }

    @Test func theNoticeSaysWhatWentWhere() {
        #expect(VoiceSyncController.sentNotice(files: ["a.pdf"], note: false, to: "Daily", online: true) == "Sent a.pdf to Daily")
        #expect(VoiceSyncController.sentNotice(files: ["a", "b"], note: true, to: "Daily", online: false)
            == "Daily gets 2 files and a note when it's back")
        #expect(VoiceSyncController.sentNotice(files: [], note: true, to: "Daily", online: true) == "Sent the note to Daily")
    }

    @Test func aSharedFileGoesThroughTheOutboxInChunks() throws {
        let dir = try folder()
        let source = dir.appendingPathComponent("big.bin")
        let data = Data((0..<(VoiceLine.fileChunkBytes * 2 + 5)).map { UInt8($0 % 256) })
        try data.write(to: source)
        let outbox = VoiceOutbox(dir: dir.appendingPathComponent("outbox"))
        let hub = String(repeating: "ab", count: 16)
        let sent = try VoiceSyncController.sendFile(source, name: "big.bin", to: hub, outbox: outbox)

        // What the other Mac's inbox makes of the outbox.
        let inbox = VoiceInbox(machine: daily, hub: hub, cursor: VoiceCursor(), spool: dir.appendingPathComponent("spool"))
        var events: [VoiceInboxEvent] = []
        for raw in try Data(contentsOf: outbox.file).split(separator: UInt8(ascii: "\n")) {
            guard case let .voice(line) = try RemoteLineDecoder.decode(Data(raw)) else { continue }
            events += inbox.receive(line, now: Date())
        }
        #expect(events.count == 1)
        guard case let .file(file)? = events.first else { Issue.record("no file"); return }
        #expect(file.id == sent.id)
        #expect(file.name == "big.bin")
        #expect(try Data(contentsOf: file.url) == data)
    }
}
