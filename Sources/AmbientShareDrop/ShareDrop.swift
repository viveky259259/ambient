import Darwin
import Foundation

/// How the Share menu's extension hands what was shared to the app. The extension is sandboxed, and may only write under
/// `~/.ambient/share/`. It writes each share in a folder of its own, names the folder when it's complete, and tells the app.
/// The app reads `targets.json`, which it writes, to say which Macs a share can go to.
///
///     ~/.ambient/share/targets.json      the Macs, from the app
///     ~/.ambient/share/drops/.<id>/      a share being gathered: the app leaves it alone
///     ~/.ambient/share/drops/<id>/       a share, complete: `share.json` and its files
///
/// Nothing in here imports the rest of Ambient, so the extension stays small.
public enum ShareDrop {
    /// What the extension posts when a share is ready, and the app listens for. A sandboxed process may post a name, no more.
    public static let notification = "com.viveky259259.Ambient.share-dropped"
    /// The released extension's bundle id, which `pluginkit` takes. Dev builds use `….share.dev` and the QA app
    /// `….qa.share`; the app reads its own from the bundled extension.
    public static let extensionID = "com.viveky259259.Ambient.share"
    /// The app's, which the extension opens when it isn't running.
    public static let appID = "com.viveky259259.Ambient"
    /// All the files of one share together. The outbox they wait in keeps 40 MB, as base64.
    public static let maxBytes = 20 << 20
    /// Files one share may have.
    public static let maxFiles = 20
    public static let manifestName = "share.json"

    /// The user's real home. A sandboxed process's home is its container.
    public static var userHome: URL {
        if let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir {
            return URL(fileURLWithPath: String(cString: dir), isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
    }

    public static func folder(home: URL = userHome) -> URL {
        home.appendingPathComponent(".ambient/share", isDirectory: true)
    }

    public static func targetsFile(home: URL = userHome) -> URL {
        folder(home: home).appendingPathComponent("targets.json")
    }

    public static func dropsFolder(home: URL = userHome) -> URL {
        folder(home: home).appendingPathComponent("drops", isDirectory: true)
    }

    /// A Mac a share can go to.
    public struct Target: Codable, Equatable, Sendable {
        public let id: String
        public let label: String
        /// When its link last said so.
        public let lastSeen: Date

        public init(id: String, label: String, lastSeen: Date) {
            self.id = id
            self.label = label
            self.lastSeen = lastSeen
        }

        /// As `VoiceDestination.isOnline`: connected now, so a share reaches it at once.
        public func isOnline(now: Date = Date()) -> Bool {
            now.timeIntervalSince(lastSeen) < 45
        }
    }

    /// The Macs as the app last saw them, with the one voices go to.
    public struct Targets: Codable, Equatable, Sendable {
        public var version = 1
        public var targets: [Target]
        public var chosen: String?

        public init(targets: [Target], chosen: String?) {
            self.targets = targets
            self.chosen = chosen
        }

        public static func load(home: URL = userHome) -> Targets {
            guard let data = try? Data(contentsOf: targetsFile(home: home)),
                  let saved = try? decoder.decode(Targets.self, from: data), saved.version == 1 else {
                return Targets(targets: [], chosen: nil)
            }
            return Targets(targets: saved.targets.filter { isID($0.id) }, chosen: saved.chosen)
        }

        public func save(home: URL = userHome) throws {
            try prepare(folder(home: home))
            let url = targetsFile(home: home)
            try encoder.encode(self).write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        }

        /// The one to offer first: the chosen one, else one that's connected, else the first.
        public var preferred: Target? {
            targets.first { $0.id == chosen } ?? targets.first { $0.isOnline() } ?? targets.first
        }
    }

    /// What a share is: who it's for, its words, and its files, by name, in its folder.
    public struct Manifest: Codable, Equatable, Sendable {
        public var version = 1
        public var to: String
        public var text: String?
        public var files: [String]

        public init(to: String, text: String?, files: [String]) {
            self.to = to
            self.text = text
            self.files = files
        }
    }

    /// A share being gathered, in its hidden folder until `finish` names it.
    public struct Draft {
        public let id: String
        public let folder: URL
        public let home: URL
        public private(set) var files: [String] = []
        public private(set) var bytes = 0

        public init(home: URL = userHome) throws {
            self.home = home
            id = ShareDrop.randomID()
            folder = dropsFolder(home: home).appendingPathComponent("." + id, isDirectory: true)
            try prepare(dropsFolder(home: home))
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false,
                                                    attributes: [.posixPermissions: 0o700])
        }

        /// Copies a file into the share under a name of its own, `name` when it's free. Returns the name it got.
        @discardableResult
        public mutating func add(_ source: URL, name: String) throws -> String {
            let size = (try source.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            guard files.count < maxFiles else { throw ShareDropError.tooMany }
            guard bytes + size <= maxBytes else { throw ShareDropError.tooBig }
            let unique = Self.unique(ShareDrop.safeName(name), taken: Set(files))
            try FileManager.default.copyItem(at: source, to: folder.appendingPathComponent(unique))
            files.append(unique)
            bytes += size
            return unique
        }

        /// Names the folder, which tells the app it's complete.
        public func finish(to target: String, text: String?) throws -> URL {
            let manifest = Manifest(to: target, text: text, files: files)
            try encoder.encode(manifest).write(to: folder.appendingPathComponent(manifestName), options: .atomic)
            let done = dropsFolder(home: home).appendingPathComponent(id, isDirectory: true)
            try FileManager.default.moveItem(at: folder, to: done)
            return done
        }

        public func discard() {
            try? FileManager.default.removeItem(at: folder)
        }

        static func unique(_ name: String, taken: Set<String>) -> String {
            guard taken.contains(name) else { return name }
            let ext = (name as NSString).pathExtension, base = (name as NSString).deletingPathExtension
            var n = 2
            while true {
                let candidate = ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)"
                if !taken.contains(candidate) { return candidate }
                n += 1
            }
        }
    }

    /// A complete share, as the app reads it. Its files are regular files in its folder, never links, which could
    /// point anywhere.
    public struct Drop: Equatable {
        public let id: String
        public let folder: URL
        public let manifest: Manifest

        public func url(of file: String) -> URL { folder.appendingPathComponent(file) }
    }

    /// The complete shares, oldest first, and the folders that can't be read as one, which the app throws away.
    public static func drops(home: URL = userHome) -> (ready: [Drop], broken: [URL]) {
        let dir = dropsFolder(home: home)
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: dir.path) else { return ([], []) }
        var ready: [(Date, Drop)] = [], broken: [URL] = []
        for name in names where isID(name) {
            let folder = dir.appendingPathComponent(name, isDirectory: true)
            guard let data = try? Data(contentsOf: folder.appendingPathComponent(manifestName)),
                  let manifest = try? decoder.decode(Manifest.self, from: data), manifest.version == 1,
                  isID(manifest.to), manifest.files.count <= maxFiles,
                  manifest.files.allSatisfy({ safeName($0) == $0 && isRegularFile(folder.appendingPathComponent($0)) }) else {
                broken.append(folder)
                continue
            }
            let made = (try? fm.attributesOfItem(atPath: folder.path))?[.creationDate] as? Date ?? .distantPast
            ready.append((made, Drop(id: name, folder: folder, manifest: manifest)))
        }
        return (ready.sorted { $0.0 < $1.0 }.map(\.1), broken)
    }

    /// Hidden folders a share was gathered in, older than `age`: the extension was closed before it finished.
    public static func stale(home: URL = userHome, now: Date = Date(), age: TimeInterval = 3_600) -> [URL] {
        let dir = dropsFolder(home: home)
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: dir.path) else { return [] }
        return names.filter { $0.hasPrefix(".") && isID(String($0.dropFirst())) }.compactMap { name in
            let url = dir.appendingPathComponent(name)
            let made = (try? fm.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date ?? .distantPast
            return now.timeIntervalSince(made) > age ? url : nil
        }
    }

    /// A file name that's one visible path component.
    public static func safeName(_ name: String) -> String {
        var clean = String(name.unicodeScalars.filter { $0.properties.generalCategory != .control }.map(Character.init))
            .replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespaces)
        while clean.hasPrefix(".") { clean.removeFirst() }
        clean = String(clean.prefix(200)).trimmingCharacters(in: .whitespaces)
        return clean.isEmpty ? "File" : clean
    }

    static func isRegularFile(_ url: URL) -> Bool {
        var info = stat()
        return lstat(url.path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFREG
    }

    public static func isID(_ s: String) -> Bool {
        s.range(of: #"\A[0-9a-f]{32}\z"#, options: .regularExpression) != nil
    }

    static func randomID() -> String {
        (0..<16).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
    }

    static func prepare(_ dir: URL) throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
    }

    static var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .secondsSince1970
        e.outputFormatting = [.sortedKeys]
        return e
    }

    static var decoder: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .secondsSince1970
        return d
    }
}

public enum ShareDropError: Error, Equatable, LocalizedError {
    case tooBig
    case tooMany

    public var errorDescription: String? {
        switch self {
        case .tooBig: "Ambient sends up to \(ShareDrop.maxBytes >> 20) MB at a time."
        case .tooMany: "Ambient sends up to \(ShareDrop.maxFiles) files at a time."
        }
    }
}
