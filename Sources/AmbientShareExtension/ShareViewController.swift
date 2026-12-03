import AmbientShareDrop
import AppKit
import UniformTypeIdentifiers

/// Ambient in the Share menu: picks a paired Mac and hands what was shared to the app, which sends it. Text and links go
/// as a note, anything else as files. Folders go zipped.
@objc(AmbientShareViewController)
final class ShareViewController: NSViewController {
    private let targets = ShareDrop.Targets.load()
    private var draft: ShareDrop.Draft?
    private var texts: [String] = []
    private var problem: String?

    private let title_ = NSTextField(labelWithString: "Send with Ambient")
    private let summary = NSTextField(wrappingLabelWithString: "Getting it ready…")
    private let picker = NSPopUpButton()
    private let sendButton = NSButton(title: "Send", target: nil, action: nil)
    private let cancelButton = NSButton(title: "Cancel", target: nil, action: nil)

    override var nibName: NSNib.Name? { nil }

    override func loadView() {
        title_.font = .boldSystemFont(ofSize: 13)
        summary.font = .systemFont(ofSize: 12)
        summary.textColor = .secondaryLabelColor
        summary.maximumNumberOfLines = 3
        summary.preferredMaxLayoutWidth = 320

        let label = NSTextField(labelWithString: "To:")
        for target in targets.targets {
            picker.addItem(withTitle: target.isOnline() ? target.label : "\(target.label) (away)")
            picker.lastItem?.representedObject = target.id
        }
        if let preferred = targets.preferred, let index = targets.targets.firstIndex(of: preferred) {
            picker.selectItem(at: index)
        }
        let row = NSStackView(views: [label, picker])
        row.spacing = 8

        cancelButton.target = self
        cancelButton.action = #selector(cancel)
        cancelButton.keyEquivalent = "\u{1b}"
        sendButton.target = self
        sendButton.action = #selector(send)
        sendButton.keyEquivalent = "\r"
        sendButton.isEnabled = false
        let buttons = NSStackView(views: [NSView(), cancelButton, sendButton])
        buttons.spacing = 8

        let stack = NSStackView(views: [title_, summary, row, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 20, bottom: 16, right: 20)
        stack.translatesAutoresizingMaskIntoConstraints = false
        buttons.translatesAutoresizingMaskIntoConstraints = false
        summary.translatesAutoresizingMaskIntoConstraints = false

        if targets.targets.isEmpty {
            row.isHidden = true
            summary.stringValue = "No Mac to send to yet. Pair one in Ambient's Settings › Agents › Other Machines."
            cancelButton.title = "Close"
        }

        // The Share sheet sizes itself from the view's frame, so the view starts at the size its contents need. A view
        // with no frame is pinned to zero height and the sheet comes up empty. The summary keeps room for its three
        // lines, since its text arrives after the sheet is up.
        NSLayoutConstraint.activate([
            stack.widthAnchor.constraint(equalToConstant: Self.width),
            buttons.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -40),
            summary.widthAnchor.constraint(equalToConstant: Self.width - 40),
            summary.heightAnchor.constraint(greaterThanOrEqualToConstant: 48),
        ])
        let size = stack.fittingSize
        let root = NSView(frame: NSRect(origin: .zero, size: size))
        root.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            stack.topAnchor.constraint(equalTo: root.topAnchor),
            stack.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
        view = root
        preferredContentSize = size
    }

    private static let width: CGFloat = 360

    override func viewDidLoad() {
        super.viewDidLoad()
        guard !targets.targets.isEmpty else { return }
        gather()
    }

    // MARK: - Gathering

    private func gather() {
        do {
            draft = try ShareDrop.Draft()
        } catch {
            return show("Ambient can't keep what you shared: \(error.localizedDescription)")
        }
        let items = (extensionContext?.inputItems as? [NSExtensionItem]) ?? []
        // Words the sharing app adds, such as a page's title or selected text.
        for item in items {
            if let text = item.attributedContentText?.string.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                texts.append(text)
            }
        }
        let group = DispatchGroup()
        for provider in items.flatMap({ $0.attachments ?? [] }) {
            group.enter()
            load(provider) { group.leave() }
        }
        group.notify(queue: .main) { [weak self] in self?.ready() }
    }

    /// Takes one attachment: a file, a link, text, or data the sharing app has as a file. Calls `done` on any thread.
    private func load(_ provider: NSItemProvider, done: @escaping () -> Void) {
        if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier) { [weak self] item, error in
                let url = (item as? URL) ?? (item as? Data).flatMap { URL(dataRepresentation: $0, relativeTo: nil) }
                guard let url else { self?.fail(error); return done() }
                self?.addFile(url, name: url.lastPathComponent)
                done()
            }
        } else if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
            provider.loadItem(forTypeIdentifier: UTType.url.identifier) { [weak self] item, _ in
                let url = (item as? URL) ?? (item as? Data).flatMap { URL(dataRepresentation: $0, relativeTo: nil) }
                if let url { DispatchQueue.main.async { self?.texts.append(url.absoluteString) } }
                done()
            }
        } else if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
            provider.loadItem(forTypeIdentifier: UTType.plainText.identifier) { [weak self] item, _ in
                let text = (item as? String) ?? (item as? NSAttributedString)?.string
                    ?? (item as? Data).flatMap { String(data: $0, encoding: .utf8) }
                if let text { DispatchQueue.main.async { self?.texts.append(text) } }
                done()
            }
        } else if let type = provider.registeredTypeIdentifiers.first(where: { UTType($0)?.conforms(to: .data) == true }) {
            // The file is gone once the handler returns, so it's copied in the handler.
            provider.loadFileRepresentation(forTypeIdentifier: type) { [weak self] url, error in
                guard let url else { self?.fail(error); return done() }
                var name = provider.suggestedName ?? url.deletingPathExtension().lastPathComponent
                if (name as NSString).pathExtension.isEmpty, let ext = UTType(type)?.preferredFilenameExtension {
                    name += "." + ext
                }
                self?.addFile(url, name: name)
                done()
            }
        } else {
            done()
        }
    }

    /// Copies a file into the share, from whatever thread the provider called back on. A folder goes as a zip.
    private func addFile(_ shared: URL, name: String) {
        // A link is sent as what it points to: the app takes only regular files.
        let url = shared.resolvingSymlinksInPath()
        let isFolder = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        // The draft is the main thread's. The copy finishes before the provider's file goes away.
        let copy = { (source: URL, name: String) in
            let add = {
                guard self.draft != nil, self.problem == nil else { return }
                do {
                    try self.draft?.add(source, name: name)
                } catch {
                    self.problem = error.localizedDescription
                }
            }
            if Thread.isMainThread { add() } else { DispatchQueue.main.sync(execute: add) }
        }
        let scoped = shared.startAccessingSecurityScopedResource()
        defer { if scoped { shared.stopAccessingSecurityScopedResource() } }
        guard isFolder else { return copy(url, name) }
        var failure: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: .forUploading, error: &failure) { zipped in
            copy(zipped, name + ".zip")
        }
        if let failure { fail(failure) }
    }

    private func fail(_ error: Error?) {
        let message = error?.localizedDescription ?? "Something you shared couldn't be read."
        DispatchQueue.main.async { if self.problem == nil { self.problem = message } }
    }

    private func ready() {
        if let problem { return show(problem) }
        let files = draft?.files ?? []
        let text = note
        guard !files.isEmpty || text != nil else { return show("There's nothing here Ambient can send.") }
        var parts: [String] = []
        if let first = files.first {
            let size = ByteCountFormatter.string(fromByteCount: Int64(draft?.bytes ?? 0), countStyle: .file)
            parts.append(files.count == 1 ? "\(first), \(size)" : "\(first) and \(files.count - 1) more, \(size)")
        }
        if let text { parts.append(text.split(separator: "\n").first.map(String.init) ?? text) }
        summary.stringValue = parts.joined(separator: "\n")
        sendButton.isEnabled = true
    }

    /// The words to send: each once, in the order they came.
    private var note: String? {
        var seen = Set<String>()
        let kept = texts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty && seen.insert($0).inserted }
        return kept.isEmpty ? nil : kept.joined(separator: "\n")
    }

    private func show(_ message: String) {
        summary.stringValue = message
        summary.textColor = .systemRed
        sendButton.isEnabled = false
    }

    // MARK: - Done

    @objc private func send() {
        guard let draft, let target = picker.selectedItem?.representedObject as? String else { return }
        do {
            _ = try draft.finish(to: target, text: note)
        } catch {
            return show("Ambient couldn't take it: \(error.localizedDescription)")
        }
        self.draft = nil
        DistributedNotificationCenter.default().postNotificationName(.init(ShareDrop.notification), object: nil,
                                                                     userInfo: nil, deliverImmediately: true)
        openAmbient()
        extensionContext?.completeRequest(returningItems: nil)
    }

    @objc private func cancel() {
        draft?.discard()
        draft = nil
        extensionContext?.cancelRequest(withError: NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError))
    }

    /// The share waits until Ambient runs, so it's started when it isn't. This extension lives inside it.
    private func openAmbient() {
        guard NSRunningApplication.runningApplications(withBundleIdentifier: ShareDrop.appID).isEmpty else { return }
        let app = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        guard app.pathExtension == "app" else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        NSWorkspace.shared.openApplication(at: app, configuration: configuration)
    }
}
