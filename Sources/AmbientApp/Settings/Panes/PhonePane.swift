import AmbientCore
import AppKit
import CoreImage.CIFilterBuiltins
import SwiftUI

/// Pairing a phone or browser with this Mac, through a relay that only ever sees sealed messages.
struct PhonePane: View {
    @ObservedObject var link: PhoneLink
    @ObservedObject var relayHost: RelayHost
    @ObservedObject var prefs: Preferences
    @State private var relay = ""
    @State private var now = Date()
    private let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.lg) {
            SettingsSection(header: "Connection",
                            footer: link.usesTailscale
                                ? "Your phone reaches this Mac over your own tailnet; it needs the Tailscale app, signed in to the same tailnet. Messages are also encrypted on this Mac for one device at a time."
                                : "Messages are encrypted on this Mac for one device at a time. The relay passes them on and can't read them.") {
                SettingsRow(title: "Reach this Mac through") {
                    Picker("Reach this Mac through", selection: Binding(get: { link.usesTailscale },
                                                                         set: { link.setConnection(tailscale: $0) })) {
                        Text("Tailscale").tag(true)
                        Text("A relay you run").tag(false)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .fixedSize()
                }
                SettingsDivider()
                if link.usesTailscale {
                    SettingsRow(title: "Tailscale", subtitle: tailscaleText, subtitleStatus: tailscaleTone) {
                        if case .failed = relayHost.state {
                            Button("Try Again") { link.retryRelay() }
                        } else {
                            EmptyView()
                        }
                    }
                } else {
                    SettingsRow(title: "Relay address", subtitle: statusText, subtitleStatus: statusTone) {
                        TextField("wss://relay.example.com", text: $relay)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 260)
                            .onSubmit { link.setRelay(relay) }
                    }
                }
            }

            SettingsSection(header: "Pair a device",
                            footer: "Open Ambient Review on your phone and scan the code, or paste the text in the web app. A code works once, for ten minutes.") {
                if let text = link.pairingText(), let offer = link.offer {
                    HStack(alignment: .top, spacing: Theme.Space.md) {
                        QRCode(text: text)
                            .frame(width: 168, height: 168)
                            .accessibilityLabel("Pairing code")
                        VStack(alignment: .leading, spacing: Theme.Space.sm) {
                            Text("Expires in \(remaining(offer.expires))")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                            Button("Copy as Text") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(text, forType: .string)
                            }
                            Button("Cancel") { link.cancelPairing() }
                        }
                    }
                    .padding(Theme.Space.sm)
                } else {
                    SettingsRow(title: "Show a pairing code", subtitle: pairHint) {
                        Button("Pair…") { link.startPairing() }
                            .disabled(!link.usesTailscale && link.identity.relay == nil)
                    }
                }
            }

            SettingsSection(header: "Paired") {
                if link.identity.devices.isEmpty {
                    SettingsRow(title: "No devices yet") { EmptyView() }
                } else {
                    ForEach(Array(link.identity.devices.enumerated()), id: \.element.id) { index, device in
                        if index > 0 { SettingsDivider() }
                        SettingsRow(title: device.name,
                                    subtitle: "Paired \(device.pairedAt.formatted(date: .abbreviated, time: .shortened))") {
                            Button("Forget") { link.forget(device) }
                        }
                    }
                }
            }

            SettingsSection(header: "Reviews",
                            footer: "A finished turn in a git project becomes a review: what changed since your prompt, with risky files flagged.") {
                SettingsRow(title: "Summarize with Gemini",
                            subtitle: ReviewSummarizer.find() == nil
                                ? "Needs Antigravity's agy command."
                                : "Writes what you asked and what it did, with agy. Sends the diff to Google.") {
                    Toggle("Summarize with Gemini", isOn: $prefs.phoneSummaries)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .disabled(ReviewSummarizer.find() == nil)
                }
                SettingsDivider()
                SettingsRow(title: "Answer prompts from the phone",
                            subtitle: prefs.answerPermissions
                                ? "Claude Code and Codex prompts wait up to a minute for your answer."
                                : "Turn on Answer prompts in Appearance › Notch first.") {
                    StatusBadge(prefs.answerPermissions ? "On" : "Off", prefs.answerPermissions ? .success : .neutral)
                }
            }
        }
        .onAppear { relay = prefs.phoneCustomRelay }
        .onReceive(tick) { now = $0 }
    }

    private var statusText: String {
        switch link.status {
        case .off: link.identity.relay == nil ? "Where your phone and this Mac meet." : "Not connected."
        case .connecting: "Connecting…"
        case .online: "Connected."
        case let .failed(message): message
        }
    }

    private var tailscaleText: String {
        switch relayHost.state {
        case .off: "Starts when you pair a device."
        case .starting: "Starting…"
        case let .running(_, url):
            link.status == .online ? "Serving at \(url.host ?? "")\(url.path)." : "Published at \(url.host ?? ""); connecting…"
        case let .failed(message): message
        }
    }

    private var tailscaleTone: Theme.Status {
        switch relayHost.state {
        case .running: link.status == .online ? .success : .neutral
        case .failed: .warning
        default: .neutral
        }
    }

    /// Why Pair… shows no code yet, if it doesn't.
    private var pairHint: String? {
        if !link.usesTailscale { return link.identity.relay == nil ? "Add a relay address first." : nil }
        if link.offer != nil, relayHost.url == nil { return "Starting the relay…" }
        return nil
    }

    private var statusTone: Theme.Status {
        switch link.status {
        case .online: .success
        case .failed: .warning
        default: .neutral
        }
    }

    private func remaining(_ date: Date) -> String {
        let seconds = max(0, Int(date.timeIntervalSince(now)))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

/// A crisp QR code for `text`.
private struct QRCode: View {
    let text: String

    var body: some View {
        if let image = Self.image(text) {
            Image(nsImage: image).interpolation(.none).resizable()
        } else {
            Color.secondary.opacity(0.1)
        }
    }

    static func image(_ text: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)),
              let cg = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: output.extent.width, height: output.extent.height))
    }
}
