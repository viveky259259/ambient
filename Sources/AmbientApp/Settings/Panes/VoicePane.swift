import AmbientCore
import AppKit
import SwiftUI

struct VoicePane: View {
    @ObservedObject var prefs: Preferences
    @ObservedObject var voicePack: VoicePackInstaller
    @ObservedObject var caramel: CaramelInstaller
    @ObservedObject var speech: SpeechController
    @ObservedObject var shortcuts: ShortcutCenter
    @ObservedObject var dictationShortcuts: ShortcutCenter

    @State private var apiKey = ""
    @State private var loadedKey = ""
    @State private var accessGranted = SelectionReader.isTrusted

    private var kind: SpeechEngineKind { prefs.speechEngineKind ?? .mac }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.lg) {
            SettingsSection(footer: "In apps that support it, also under the app's menu › Services › Speak with Ambient.") {
                SettingsRow(title: "Shortcut", subtitle: "Select text and press it. Press it again to stop.") {
                    ShortcutRecorder(center: shortcuts)
                }
                SettingsDivider()
                SettingsRow(title: "Accessibility",
                            subtitle: "Lets Ambient read the selected text when you press the shortcut.") {
                    PermissionControl(allowed: accessGranted ? true : nil, ask: { SelectionReader.askForAccess() },
                                      openSettings: { SelectionReader.askForAccess() })
                }
            }
            SettingsSection(header: "Dictation",
                            footer: "Works in any app's text field. Your words are recognized on this Mac and typed where the cursor is. Uses the Accessibility access above, the microphone and speech recognition.") {
                SettingsRow(title: "Shortcut",
                            subtitle: "Hold it and talk, then let go. Or tap it, talk, and press it again.") {
                    ShortcutRecorder(center: dictationShortcuts, name: "Dictation shortcut")
                }
            }
            SettingsSection(footer: nil) {
                SettingsRow(title: "Read with", subtitle: EngineSection.summary(kind)) {
                    Picker("Read with", selection: Binding(get: { kind }, set: { prefs.speechEngine = $0.rawValue })) {
                        ForEach(SpeechEngineKind.allCases, id: \.self) { Text($0.displayName).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
                SettingsDivider()
                EngineSection(kind: kind, prefs: prefs, voicePack: voicePack, caramel: caramel, apiKey: $apiKey, loadedKey: $loadedKey,
                              asRows: true)
                if kind == .kokoro, voicePack.status == .installed {
                    SettingsDivider()
                    SettingsRow(title: "Offline model", subtitle: voicePack.downloadSize + " on this Mac.") {
                        Button("Remove") { voicePack.remove() }.buttonStyle(.pill)
                    }
                }
                if kind == .caramel, caramel.status == .installed {
                    SettingsDivider()
                    SettingsRow(title: "Caramel-2", subtitle: "Installed in \(caramel.folder.path). Speed doesn't change it.") {
                        Button("Remove") { caramel.remove() }.buttonStyle(.pill)
                    }
                }
            }
            SettingsSection(footer: nil) {
                SettingsRow(title: "Speed") {
                    HStack(spacing: Theme.Space.xs) {
                        Image(systemName: "tortoise").foregroundStyle(.secondary)
                        Slider(value: $prefs.speechRate, in: 0.5...2, step: 0.1) { Text("Speed") }
                            .labelsHidden()
                            .controlSize(.small)
                            .frame(width: 180)
                        Image(systemName: "hare").foregroundStyle(.secondary)
                    }
                }
                SettingsDivider()
                SettingsToggleRow(title: "Read code blocks",
                                  subtitle: "Off: a code block is read as \u{201C}code block, 12 lines\u{201D}.",
                                  isOn: $prefs.speechReadsCode)
                SettingsDivider()
                SettingsRow(title: "Try it") {
                    Button(speech.isActive ? "Stop" : "Preview") {
                        if speech.isActive {
                            speech.stop()
                        } else {
                            EngineSection.saveKey(apiKey, loaded: $loadedKey, prefs: prefs)
                            speech.preview(kind)
                        }
                    }
                    .buttonStyle(.pill)
                    .disabled(!EngineSection.ready(kind, prefs: prefs, voicePack: voicePack, caramel: caramel, apiKey: apiKey))
                }
            }
        }
        .onAppear {
            EngineSection.loadKey(prefs: prefs, into: $apiKey, loaded: $loadedKey)
            voicePack.refresh()
            caramel.refresh()
            accessGranted = SelectionReader.isTrusted
        }
        // Granted in System Settings, then back here.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            accessGranted = SelectionReader.isTrusted
        }
        // Saved when you try it or leave the pane, not on every keystroke.
        .onDisappear { EngineSection.saveKey(apiKey, loaded: $loadedKey, prefs: prefs) }
    }
}
