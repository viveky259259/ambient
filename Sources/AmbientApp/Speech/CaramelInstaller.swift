import AmbientCore
import Foundation

/// Sets up Caramel-2 in `~/.ambient/voice/caramel-2` (its code, a Python environment and the model), and removes it.
/// The setup is a shell script run with git and uv from Homebrew; its `STEP` lines become the status. Used from the
/// main thread; the script's output hops back to it.
final class CaramelInstaller: ObservableObject, @unchecked Sendable {
    enum Status: Equatable {
        case unsupported(String)
        case notInstalled
        /// git or uv isn't installed; the message says how to get it.
        case needsTool(String)
        case installing(String)
        case installed
        case failed(String)
    }

    @Published private(set) var status: Status = .notInstalled
    let folder: URL
    let log: URL
    private var process: Process?
    private var cancelled = false

    init(paths: AmbientPaths) {
        #if AMBIENT_DEV
        if let dev = ProcessInfo.processInfo.environment["AMBIENT_CARAMEL_DIR"] {
            folder = URL(fileURLWithPath: dev, isDirectory: true)
        } else {
            folder = paths.voice.appendingPathComponent(Caramel.folderName, isDirectory: true)
        }
        #else
        folder = paths.voice.appendingPathComponent(Caramel.folderName, isDirectory: true)
        #endif
        log = paths.logs.appendingPathComponent("caramel-install.log")
        refresh()
    }

    var python: URL { Caramel.python(in: folder) }

    func refresh() {
        guard process == nil else { return }
        var appleSilicon = false
        #if arch(arm64)
        appleSilicon = true
        #endif
        if !appleSilicon {
            status = .unsupported("Caramel-2 needs a Mac with Apple silicon.")
        } else if ProcessInfo.processInfo.operatingSystemVersion.majorVersion < Caramel.minimumMacOS {
            status = .unsupported("Caramel-2 needs macOS \(Caramel.minimumMacOS) or later.")
        } else if Caramel.isInstalled(at: folder) {
            status = .installed
        } else if case .needsTool = status {
            // Kept until the next try, so the message stays up while the user installs the tool.
        } else if case .failed = status {
        } else {
            status = .notInstalled
        }
    }

    func install() {
        guard process == nil else { return }
        switch status {
        case .notInstalled, .needsTool, .failed: break
        default: return
        }
        let fm = FileManager.default
        try? fm.createDirectory(at: folder.deletingLastPathComponent(), withIntermediateDirectories: true,
                                attributes: [.posixPermissions: 0o700])
        try? fm.createDirectory(at: log.deletingLastPathComponent(), withIntermediateDirectories: true)
        fm.createFile(atPath: log.path, contents: nil)

        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = ["-f", "-c", Caramel.installScript(folder: folder)]
        var env = ProcessInfo.processInfo.environment
        // Apps started from Finder get a bare PATH; git and uv usually live in Homebrew's folders.
        let extra = ["/opt/homebrew/bin", "/usr/local/bin", "\(NSHomeDirectory())/.local/bin", "\(NSHomeDirectory())/.cargo/bin"]
        env["PATH"] = (extra + [env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"]).joined(separator: ":")
        env["HF_HUB_DISABLE_TELEMETRY"] = "1"
        p.environment = env
        let stdout = Pipe()
        p.standardOutput = stdout
        let logHandle = try? FileHandle(forWritingTo: log)
        p.standardError = logHandle ?? FileHandle.nullDevice

        var missing: String?
        stdout.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            try? logHandle?.write(contentsOf: data)
            for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
                if line.hasPrefix("STEP ") {
                    let step = String(line.dropFirst(5))
                    DispatchQueue.main.async { if self?.process != nil { self?.status = .installing(step) } }
                } else if line.hasPrefix("MISSING ") {
                    missing = String(line.dropFirst(8))
                }
            }
        }
        p.terminationHandler = { [weak self] p in
            let code = p.terminationStatus
            DispatchQueue.main.async {
                stdout.fileHandleForReading.readabilityHandler = nil
                try? logHandle?.close()
                guard let self else { return }
                self.process = nil
                if self.cancelled {
                    self.cancelled = false
                    self.status = .notInstalled
                    self.refresh()
                } else if code == 0, Caramel.isInstalled(at: self.folder) {
                    self.status = .installed
                } else if let missing {
                    self.status = .needsTool("Caramel-2 needs \(missing). Install it with Homebrew: brew install \(missing)")
                } else {
                    self.status = .failed("The setup stopped. The log is in \(self.log.path).")
                }
            }
        }
        do {
            try p.run()
        } catch {
            status = .failed("Couldn't start the setup: \(error.localizedDescription)")
            return
        }
        cancelled = false
        process = p
        status = .installing("Starting")
    }

    func cancel() {
        guard let process else { return }
        cancelled = true
        // The script ends the step it's running (git, uv or the download) before it exits.
        process.terminate()
    }

    /// Called before the folder is deleted, so the running helper lets go of the model.
    var onRemove: () -> Void = {}

    func remove() {
        cancel()
        onRemove()
        try? FileManager.default.removeItem(at: folder)
        status = .notInstalled
        refresh()
    }
}
