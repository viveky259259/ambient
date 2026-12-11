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
        let bytes: Int64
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
        return SentFile(id: id, name: sendName, at: at, bytes: Int64(data.count))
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
        follow(sent, to: peer)
        reloadVoices()
        try? FileManager.default.removeItem(at: drop.folder)

        if let error {
            return show("\(sent.isEmpty ? "The share" : "Part of the share") couldn't be sent. \(error)")
        }
        let online = destinations.first { $0.id == destination.id }?.isOnline() ?? false
        show(Self.sentNotice(files: sent.map(\.name), note: noted, to: destination.label, online: online), for: 4)
    }

    /// "Sending photo.jpg to Daily", "Sent the note to Daily", "Daily gets 3 files and a note when it's back". A file is
    /// only on its way: the other Mac takes it at the link's pace, which the wings by the notch show.
    static func sentNotice(files: [String], note: Bool, to label: String, online: Bool) -> String {
        var what: [String] = []
        if files.count == 1 { what.append(files[0]) } else if files.count > 1 { what.append("\(files.count) files") }
        if note { what.append(what.isEmpty ? "the note" : "a note") }
        let things = what.joined(separator: " and ")
        guard !things.isEmpty else { return "Nothing was sent." }
        guard online else { return "\(label) gets \(things) when it's back" }
        return files.isEmpty ? "Sent \(things) to \(label)" : "Sending \(things) to \(label)"
    }

    // MARK: - Progress

    /// A file on its way: from here, as far as the other Mac says it has it, or to here, as far as it's written.
    struct Transfer: Equatable, Identifiable {
        enum Direction: Equatable {
            case sending
            case receiving
        }

        let id: String
        let direction: Direction
        let peer: MachineRef
        let name: String
        let bytes: Int64
        var done: Int64 = 0
        /// Sending: the other Mac has said how much it has at least once.
        var heard = false
        let since: Date

        var fraction: Double { bytes > 0 ? min(1, Double(done) / Double(bytes)) : 0 }
    }

    /// How long a file sent from here shows before the other Mac says anything of it: a Mac that's away, or one whose
    /// Ambient doesn't say, would leave it at nothing for a day. It's still followed, and shows again once that Mac
    /// starts taking it.
    static let unheardShown: TimeInterval = 120
    /// As long as the outbox keeps a file for a Mac that's away.
    static let sentFollowed: TimeInterval = 86_400

    /// What's shown: every file coming in, and the files going out that are moving or new.
    static func shown(_ tracked: [Transfer], now: Date) -> [Transfer] {
        tracked.filter { $0.direction == .receiving || $0.heard || now.timeIntervalSince($0.since) < unheardShown }
    }

    /// The wings' summary of what's shown: how much of it all is there, and the one file's name or how many.
    static func summary(_ transfers: [Transfer]) -> (fraction: Double, label: String)? {
        guard let first = transfers.first else { return nil }
        let bytes = transfers.reduce(Int64(0)) { $0 + $1.bytes }, done = transfers.reduce(Int64(0)) { $0 + min($1.done, $1.bytes) }
        let fraction = bytes > 0 ? Double(done) / Double(bytes) : 0
        let percent = "\(Int((fraction * 100).rounded(.down)))%"
        guard transfers.count == 1 else {
            let sending = transfers.allSatisfy { $0.direction == .sending }, receiving = transfers.allSatisfy { $0.direction == .receiving }
            let verb = sending ? "Sending" : receiving ? "Receiving" : "Moving"
            return (fraction, "\(verb) \(transfers.count) files, \(percent)")
        }
        let label = first.direction == .sending
            ? (first.heard ? "Sending \(first.name) to \(first.peer.label), \(percent)" : "Sending \(first.name) to \(first.peer.label)")
            : "Receiving \(first.name) from \(first.peer.label), \(percent)"
        return (fraction, label)
    }

    func publishTransfers(now: Date = Date()) {
        let next = Self.shown(tracked, now: now)
        if next != transfers { transfers = next }
    }

    /// A file coming in from `machine`, as far as it's written.
    func fileProgress(id: String, name: String, bytes: Int64, written: Int64, from machine: MachineRef) {
        if let i = tracked.firstIndex(where: { $0.id == id && $0.direction == .receiving }) {
            tracked[i].done = written
        } else {
            tracked.append(Transfer(id: id, direction: .receiving, peer: machine, name: name, bytes: bytes, done: written,
                                    since: Date()))
        }
        publishTransfers()
    }

    /// Arrived, called off or cut off: a cut-off file starts again with the replay.
    func transferEnded(_ id: String) {
        guard tracked.contains(where: { $0.id == id && $0.direction == .receiving }) else { return }
        tracked.removeAll { $0.id == id && $0.direction == .receiving }
        publishTransfers()
    }

    func forgetTransfers(machine id: String) {
        for transfer in tracked where transfer.peer.id == id && transfer.direction == .sending { acks.clear(transfer.id) }
        tracked.removeAll { $0.peer.id == id }
        publishTransfers()
    }

    /// Files just put in the outbox: followed by what the other Mac says it has.
    private func follow(_ sent: [SentFile], to peer: MachineRef) {
        guard !sent.isEmpty else { return }
        for file in sent {
            tracked.append(Transfer(id: file.id, direction: .sending, peer: peer, name: file.name, bytes: file.bytes,
                                    since: file.at))
        }
        publishTransfers()
        guard transferTimer == nil else { return }
        transferTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.readAcks() }
        transferTimer?.tolerance = 0.3
    }

    /// What the other Macs say of the files sent from here. One that's there whole goes, with a word to say so.
    func readAcks(now: Date = Date()) {
        var delivered: [Transfer] = []
        for i in tracked.indices.reversed() where tracked[i].direction == .sending {
            let transfer = tracked[i]
            if let got = acks.got(transfer.id) {
                tracked[i].done = min(got, transfer.bytes)
                tracked[i].heard = true
                if got >= transfer.bytes {
                    delivered.insert(tracked.remove(at: i), at: 0)
                    acks.clear(transfer.id)
                    continue
                }
            }
            if now.timeIntervalSince(transfer.since) > Self.sentFollowed { tracked.remove(at: i) }
        }
        publishTransfers(now: now)
        if let notice = Self.deliveredNotice(delivered) { show(notice, for: 4) }
        if !tracked.contains(where: { $0.direction == .sending }) {
            transferTimer?.invalidate()
            transferTimer = nil
        }
    }

    /// "Daily has photo.jpg", "Daily has 3 files".
    static func deliveredNotice(_ delivered: [Transfer]) -> String? {
        guard let first = delivered.first else { return nil }
        let peers = Set(delivered.map(\.peer.id))
        guard peers.count == 1 else { return "\(delivered.count) files arrived" }
        return delivered.count == 1 ? "\(first.peer.label) has \(first.name)" : "\(first.peer.label) has \(delivered.count) files"
    }

    // MARK: - Receiving

    /// Saves a file from another Mac to Downloads, marked as downloaded so opening an app or script in it asks first,
    /// and shows it. One that can't be saved holds the machine's cursor, so it comes again when Ambient starts.
    func receiveFile(_ file: FileArrival, from machine: MachineRef) {
        transferEnded(file.id)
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
