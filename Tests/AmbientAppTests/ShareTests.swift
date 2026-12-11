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
        #expect(VoiceSyncController.sentNotice(files: ["a.pdf"], note: false, to: "Daily", online: true) == "Sending a.pdf to Daily",
                "on its way, not there yet")
        #expect(VoiceSyncController.sentNotice(files: ["a", "b"], note: true, to: "Daily", online: false)
            == "Daily gets 2 files and a note when it's back")
        #expect(VoiceSyncController.sentNotice(files: [], note: true, to: "Daily", online: true) == "Sent the note to Daily")
    }

    private func transfer(_ id: Int, _ direction: VoiceSyncController.Transfer.Direction, bytes: Int64 = 1_000,
                          done: Int64 = 0, heard: Bool = false, since: Date = Date(), peer: MachineRef? = nil)
        -> VoiceSyncController.Transfer {
        VoiceSyncController.Transfer(id: String(format: "%032d", id), direction: direction, peer: peer ?? daily,
                                     name: "file\(id).bin", bytes: bytes, done: done, heard: heard, since: since)
    }

    @Test func aFileSentShowsUntilTheOtherMacSaysAndThenAsFarAsItSays() {
        let now = Date()
        let new = transfer(1, .sending, since: now.addingTimeInterval(-30))
        let quiet = transfer(2, .sending, since: now.addingTimeInterval(-600))
        let moving = transfer(3, .sending, done: 400, heard: true, since: now.addingTimeInterval(-600))
        let coming = transfer(4, .receiving, done: 10, since: now.addingTimeInterval(-600))
        #expect(VoiceSyncController.shown([new, quiet, moving, coming], now: now).map(\.id) == [new, moving, coming].map(\.id),
                "one the other Mac hasn't said anything of goes quiet after two minutes")

        #expect(VoiceSyncController.summary([])  == nil)
        #expect(VoiceSyncController.summary([new])?.label == "Sending file1.bin to Daily", "no percent before it's heard")
        #expect(VoiceSyncController.summary([moving])?.label == "Sending file3.bin to Daily, 40%")
        #expect(VoiceSyncController.summary([coming])?.label == "Receiving file4.bin from Daily, 1%")
        let both = VoiceSyncController.summary([moving, transfer(5, .sending, bytes: 3_000, done: 3_000, heard: true)])
        #expect(both?.label == "Sending 2 files, 85%")
        #expect(both?.fraction == 0.85)
        #expect(VoiceSyncController.summary([moving, coming])?.label == "Moving 2 files, 20%")
    }

    @Test func theWordOnArrivalSaysWhoHasWhat() {
        let studio = MachineRef(id: "studio", label: "Studio")
        #expect(VoiceSyncController.deliveredNotice([]) == nil)
        #expect(VoiceSyncController.deliveredNotice([transfer(1, .sending)]) == "Daily has file1.bin")
        #expect(VoiceSyncController.deliveredNotice([transfer(1, .sending), transfer(2, .sending)]) == "Daily has 2 files")
        #expect(VoiceSyncController.deliveredNotice([transfer(1, .sending), transfer(2, .sending, peer: studio)]) == "2 files arrived")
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
        guard case let .file(file)? = events.last else { Issue.record("no file"); return }
        #expect(events.dropLast().allSatisfy { if case .fileProgress = $0 { true } else { false } }, "then nothing but progress")
        #expect(sent.bytes == Int64(data.count))
        #expect(file.id == sent.id)
        #expect(file.name == "big.bin")
        #expect(try Data(contentsOf: file.url) == data)
    }
}
