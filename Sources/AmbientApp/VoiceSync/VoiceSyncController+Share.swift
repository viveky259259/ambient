import AmbientCore
import AmbientShareDrop
import AppKit

/// Ambient in the Share menu. The extension, in `AmbientShare.appex`, drops what was shared under `~/.ambient/share/`;
/// this sends it: words as a note, files in chunks through the outbox, as voices go. Files from another Mac are saved to
/// Downloads, as AirDrop does. Main thread only.
extension VoiceSyncController {
    func startSharing() {
        shareObserver = DistributedNotificationCenter.default().addObserver(
            forName: .init(ShareDrop.notification), object: nil, queue: .main
        ) { [weak self] _ in self?.collectShares() }
        publishTargets()
        collectShares()
    }

    func stopSharing() {
        if let shareObserver { DistributedNotificationCenter.default().removeObserver(shareObserver) }
        shareObserver = nil
    }

    /// Tells the extension which Macs a share can go to. Ambient shows in the Share menu while there's one.
    func publishTargets() {
        let targets = ShareDrop.Targets(
            targets: destinations.map { ShareDrop.Target(id: $0.id, label: $0.label, lastSeen: $0.lastSeen) },
            chosen: destination?.id)
        guard targets != publishedTargets else { return }
        publishedTargets = targets
        do {
            try targets.save(home: paths.userHome)
        } catch {
            log.error("Couldn't list the Macs for the Share menu: \(error.localizedDescription, privacy: .public)")
        }
        ShareMenu.show(!targets.targets.isEmpty)
    }

    /// Sends the shares the extension finished, oldest first. A batch at a time: one that comes meanwhile waits for the
    /// next look, which the end of this one takes.
    func collectShares() {
        guard !sharing else { return }
        let home = paths.userHome, fm = FileManager.default
        for url in ShareDrop.stale(home: home) { try? fm.removeItem(at: url) }
        let (ready, broken) = ShareDrop.drops(home: home)
        for url in broken {
            log.error("A share couldn't be read: \(url.lastPathComponent, privacy: .public)")
            try? fm.removeItem(at: url)
        }
        guard !ready.isEmpty else { return }
        refreshDestinations()

        var batch: [(drop: ShareDrop.Drop, to: VoiceDestination)] = []
        for drop in ready {
            guard let destination = destinations.first(where: { $0.id == drop.manifest.to }) else {
                show("That Mac doesn't follow this one any more, so the share wasn't sent.")
                try? fm.removeItem(at: drop.folder)
                continue
            }
            batch.append((drop, destination))
        }
        guard !batch.isEmpty else { return }
        sharing = true
        let outbox = self.outbox, log = self.log
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var results: [(drop: ShareDrop.Drop, to: VoiceDestination, sent: [SentFile], error: String?)] = []
            for (drop, destination) in batch {
                var sent: [SentFile] = [], failure: String?
                for name in drop.manifest.files {
                    do {
                        sent.append(try Self.sendFile(drop.url(of: name), name: name, to: destination.id, outbox: outbox))
                    } catch {
                        log.error("Couldn't send a shared file: \(error.localizedDescription, privacy: .public)")
                        failure = error.localizedDescription
                        break
                    }
                }
                results.append((drop, destination, sent, failure))
            }
            DispatchQueue.main.async {
                guard let self else { return }
                for result in results {
                    self.finish(result.drop, to: result.to, sent: result.sent, error: result.error)
                }
                self.sharing = false
                self.collectShares()
            }
        }
    }

    struct SentFile {
        let id: String
        let name: String
        let at: Date
    }

    /// Chunks the outbox takes in one write: about 2 MB of the file.
    static let chunksPerWrite = 64

    /// One file into the outbox: its start, its chunks, its end. Any size: it's mapped, not read, and goes in runs of
    /// chunks, so it's never all in memory. A file that can't go whole is called off.
    static func sendFile(_ url: URL, name: String, to hub: String, outbox: VoiceOutbox) throws -> SentFile {
        let data = try Data(contentsOf: url, options: .alwaysMapped)
        guard !data.isEmpty else { throw VoiceLibraryError(message: "\(name) is empty.") }
        let id = VoiceHub.randomID(), at = Date()
        let sendName = VoiceLine.fileName(name) ?? "File"
        try outbox.append(to: hub, voice: id, .file(at: at, name: sendName, bytes: data.count))
        do {
            var offset = 0, n = 0
            while offset < data.count {
                try autoreleasepool {
                    var run: [VoiceLine.Part] = []
                    while offset < data.count, run.count < chunksPerWrite {
                        let end = min(offset + VoiceLine.fileChunkBytes, data.count)
                        run.append(.chunk(n: n, data: data.subdata(in: offset..<end)))
                        offset = end
                        n += 1
                    }
                    try outbox.append(to: hub, voice: id, run)
                }
            }
            try outbox.append(to: hub, voice: id, .end(text: nil))
        } catch {
            _ = try? outbox.append(to: hub, voice: id, .cancel)
            throw error
        }
        return SentFile(id: id, name: sendName, at: at)
    }

    /// Words go as a note. Files sent are kept in the library, by name. The share's folder goes either way: it isn't
    /// tried twice.
    private func finish(_ drop: ShareDrop.Drop, to destination: VoiceDestination, sent: [SentFile], error: String?) {
        let peer = MachineRef(id: destination.id, label: destination.label)
        for file in sent {
            let record = VoiceRecord.file(id: file.id, direction: .sent, peer: peer, at: file.at, name: file.name)
            do {
                try library.add(record, audio: Data())
            } catch {
                log.error("Couldn't keep the sent file: \(error.localizedDescription, privacy: .public)")
            }
        }
        let noted = drop.manifest.text.map { postNote($0, to: destination) } ?? false
        reloadVoices()
        try? FileManager.default.removeItem(at: drop.folder)

        if let error {
            return show("\(sent.isEmpty ? "The share" : "Part of the share") couldn't be sent. \(error)")
        }
        let online = destinations.first { $0.id == destination.id }?.isOnline() ?? false
        show(Self.sentNotice(files: sent.map(\.name), note: noted, to: destination.label, online: online), for: 4)
    }

    /// "Sent photo.jpg to Daily", "Daily gets 3 files and a note when it's back".
    static func sentNotice(files: [String], note: Bool, to label: String, online: Bool) -> String {
        var what: [String] = []
        if files.count == 1 { what.append(files[0]) } else if files.count > 1 { what.append("\(files.count) files") }
        if note { what.append(what.isEmpty ? "the note" : "a note") }
        let things = what.joined(separator: " and ")
        guard !things.isEmpty else { return "Nothing was sent." }
        return online ? "Sent \(things) to \(label)" : "\(label) gets \(things) when it's back"
    }

    // MARK: - Receiving

    /// Saves a file from another Mac to Downloads, marked as downloaded so opening an app or script in it asks first,
    /// and shows it. One that can't be saved holds the machine's cursor, so it comes again when Ambient starts.
    func receiveFile(_ file: FileArrival, from machine: MachineRef) {
        guard let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first else { return }
        do {
            let url = try Self.save(file, in: downloads)
            let record = VoiceRecord.file(id: file.id, direction: .received, peer: machine, at: file.sentAt,
                                          name: url.lastPathComponent, path: url.path)
            try library.add(record, audio: Data())
            show(arrival: record)
        } catch {
            held.insert(machine.id)
            log.error("Couldn't keep a file from \(machine.id, privacy: .public): \(error.localizedDescription, privacy: .public)")
            show("\(file.name) from \(machine.label) couldn't be saved. \(error.localizedDescription)")
        }
    }

    /// Moves the file under its own name into `folder`, or "name 2.ext" and on when that's taken. Never replaces one.
    /// One that can't be saved is deleted: it comes again when the cursor that holds it replays.
    static func save(_ file: FileArrival, in folder: URL) throws -> URL {
        do {
            return try place(file, in: folder)
        } catch {
            try? FileManager.default.removeItem(at: file.url)
            throw error
        }
    }

    private static func place(_ file: FileArrival, in folder: URL) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = VoiceLine.fileName(file.name) ?? "File"
        let ext = (name as NSString).pathExtension, base = (name as NSString).deletingPathExtension
        for n in 1...999 {
            let candidate = n == 1 ? name : (ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)")
            var url = folder.appendingPathComponent(candidate)
            // Never over a file that's there: a hard link fails if the name's taken, then the inbox's name goes. On
            // another volume, where a link can't go, a copy that also never replaces one.
            if link(file.url.path, url.path) == 0 {
                try? FileManager.default.removeItem(at: file.url)
            } else if errno == EEXIST {
                continue
            } else if errno == EXDEV {
                do {
                    try FileManager.default.copyItem(at: file.url, to: url)
                } catch CocoaError.fileWriteFileExists {
                    continue
                }
                try? FileManager.default.removeItem(at: file.url)
            } else {
                throw CocoaError(.fileWriteUnknown, userInfo: [NSUnderlyingErrorKey: POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)])
            }
            var values = URLResourceValues()
            values.quarantineProperties = [
                kLSQuarantineAgentNameKey as String: "Ambient",
                kLSQuarantineTypeKey as String: kLSQuarantineTypeOtherDownload as String,
            ]
            try? url.setResourceValues(values)
            return url
        }
        throw CocoaError(.fileWriteFileExists)
    }

    /// Where a received file was saved, if it's still there.
    func savedURL(for record: VoiceRecord) -> URL? {
        guard let path = record.path, FileManager.default.fileExists(atPath: path) else { return nil }
        return URL(fileURLWithPath: path)
    }

    func openFile(_ record: VoiceRecord) {
        guard let url = savedURL(for: record) else { return show("\(record.file ?? "The file") isn't where it was saved any more.") }
        NSWorkspace.shared.open(url)
    }

    func revealFile(_ record: VoiceRecord) {
        guard let url = savedURL(for: record) else { return show("\(record.file ?? "The file") isn't where it was saved any more.") }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}

/// Whether Ambient shows in the Share menu, set with `pluginkit` as the Extensions pane in System Settings sets it. Only
/// a change is applied, so turning it off there sticks until the paired Macs come or go.
enum ShareMenu {
    static let shownKey = "shareMenuShown"

    static func show(_ on: Bool, defaults: UserDefaults = .standard) {
        guard defaults.object(forKey: shownKey) as? Bool != on else { return }
        guard let plugins = Bundle.main.builtInPlugInsURL?.appendingPathComponent("AmbientShare.appex"),
              FileManager.default.fileExists(atPath: plugins.path) else { return }  // not a bundled build
        // This build's own extension: dev and QA builds bundle it under an id of their own, so switching it never
        // touches the installed app's.
        let id = Bundle(url: plugins)?.bundleIdentifier ?? ShareDrop.extensionID
        defaults.set(on, forKey: shownKey)
        DispatchQueue.global(qos: .utility).async {
            if on { run(["-a", plugins.path]) }
            run(["-e", on ? "use" : "ignore", "-i", id])
        }
    }

    private static func run(_ arguments: [String]) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pluginkit")
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
        process.waitUntilExit()
    }
}
