import Foundation
import Testing
@testable import AmbientShareDrop

@Suite struct ShareDropTests {
    let home: URL

    init() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("share-drop-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    private func file(_ name: String, _ contents: String) throws -> URL {
        let url = home.appendingPathComponent(name)
        try Data(contents.utf8).write(to: url)
        return url
    }

    private let hub = String(repeating: "ab", count: 16)

    @Test func aFinishedDraftIsADrop() throws {
        var draft = try ShareDrop.Draft(home: home)
        // Gathering: the app leaves it alone.
        #expect(ShareDrop.drops(home: home).ready.isEmpty)
        try draft.add(try file("a.txt", "one"), name: "photo.jpg")
        try draft.add(try file("b.txt", "two"), name: "photo.jpg")
        _ = try draft.finish(to: hub, text: "a link")

        let (ready, broken) = ShareDrop.drops(home: home)
        #expect(broken.isEmpty)
        #expect(ready.count == 1)
        let drop = try #require(ready.first)
        #expect(drop.id == draft.id)
        #expect(drop.manifest == ShareDrop.Manifest(to: hub, text: "a link", files: ["photo.jpg", "photo 2.jpg"]))
        #expect(try String(contentsOf: drop.url(of: "photo 2.jpg"), encoding: .utf8) == "two")
    }

    @Test func aDraftStaysUnderItsLimits() throws {
        var draft = try ShareDrop.Draft(home: home)
        let big = home.appendingPathComponent("big")
        FileManager.default.createFile(atPath: big.path, contents: nil)
        let handle = try FileHandle(forWritingTo: big)
        try handle.truncate(atOffset: UInt64(ShareDrop.maxBytes + 1))
        try handle.close()
        #expect(throws: ShareDropError.tooBig) { try draft.add(big, name: "big") }
        #expect(draft.files.isEmpty)
    }

    @Test func aLinkInADropIsBroken() throws {
        var draft = try ShareDrop.Draft(home: home)
        try draft.add(try file("a.txt", "one"), name: "a.txt")
        let folder = try draft.finish(to: hub, text: nil)
        // Something else swaps the file for a link to a secret.
        let secret = try file("secret", "key")
        try FileManager.default.removeItem(at: folder.appendingPathComponent("a.txt"))
        try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("a.txt"), withDestinationURL: secret)

        let (ready, broken) = ShareDrop.drops(home: home)
        #expect(ready.isEmpty)
        #expect(broken == [folder])
    }

    @Test func aManifestNamingAPathIsBroken() throws {
        let draft = try ShareDrop.Draft(home: home)
        let folder = try draft.finish(to: hub, text: nil)
        let manifest = ShareDrop.Manifest(to: hub, text: nil, files: ["../../targets.json"])
        try ShareDrop.encoder.encode(manifest).write(to: folder.appendingPathComponent(ShareDrop.manifestName))
        #expect(ShareDrop.drops(home: home).broken == [folder])
    }

    @Test func targetsRoundTrip() throws {
        let now = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded())
        let away = ShareDrop.Target(id: hub, label: "Daily", lastSeen: now.addingTimeInterval(-600))
        let here = ShareDrop.Target(id: String(repeating: "cd", count: 16), label: "Studio", lastSeen: now)
        try ShareDrop.Targets(targets: [away, here], chosen: nil).save(home: home)
        let loaded = ShareDrop.Targets.load(home: home)
        #expect(loaded.targets == [away, here])
        // Nothing chosen: the one that's connected.
        #expect(loaded.preferred == here)
        #expect(ShareDrop.Targets(targets: [away, here], chosen: hub).preferred == away)
        // No file yet: no Macs.
        #expect(ShareDrop.Targets.load(home: home.appendingPathComponent("none")).targets.isEmpty)
    }

    @Test func staleDraftsAreFound() throws {
        let draft = try ShareDrop.Draft(home: home)
        #expect(ShareDrop.stale(home: home).isEmpty)
        #expect(ShareDrop.stale(home: home, now: Date().addingTimeInterval(7_200)) == [draft.folder])
    }

    @Test(arguments: [("photo.jpg", "photo.jpg"), ("../etc/passwd", "-etc-passwd"), (".hidden", "hidden"),
                      ("a:b", "a-b"), ("  ", "File"), ("tab\there", "tabhere")])
    func safeNames(_ given: String, _ expected: String) {
        #expect(ShareDrop.safeName(given) == expected)
    }
}
