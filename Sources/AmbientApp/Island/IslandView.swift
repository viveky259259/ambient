import AmbientCore
import SwiftUI

struct IslandView: View {
    @ObservedObject var model: IslandViewModel

    private var size: CGSize { model.currentSize }
    private var expandedLike: Bool {
        switch model.presentation {
        case .bloom, .expanded, .speech, .dictation, .permission, .voice: true
        default: false
        }
    }

    var body: some View {
        let shape = NotchShape(topRadius: expandedLike ? 10 : 6, bottomRadius: expandedLike ? 22 : 10)
        ZStack(alignment: .top) {
            IslandBackground(shape: shape, glass: expandedLike, geometry: model.geometry)
                .shadow(color: .black.opacity(expandedLike ? 0.35 : 0), radius: 18, y: 8)
            content
                .frame(width: size.width, height: size.height, alignment: .top)
                .clipShape(shape)
        }
        .frame(width: size.width, height: size.height)
        .opacity(!model.geometry.hasNotch && model.presentation == .hidden ? 0 : 1)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(.spring(response: 0.42, dampingFraction: 0.8), value: model.presentation)
        .animation(.spring(response: 0.42, dampingFraction: 0.8), value: model.sessions.count)
        .animation(.spring(response: 0.42, dampingFraction: 0.8), value: model.showingAll)
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder private var content: some View {
        switch model.presentation {
        case .hidden:
            Color.clear
        case .collapsed:
            wings
        case .voiceIncoming:
            if let incoming = model.voice?.incoming.first {
                VoiceIncomingWings(incoming: incoming, notchWidth: model.geometry.notchWidth, height: model.geometry.notchHeight)
            }
        case .transfer:
            if let voice = model.voice {
                VoiceTransferWings(voice: voice, notchWidth: model.geometry.notchWidth, height: model.geometry.notchHeight)
            }
        case .voice:
            VStack(spacing: 0) {
                Color.clear.frame(height: model.geometry.notchHeight)
                if let voice = model.voice { VoiceCard(voice: voice) }
            }
            .transition(.opacity)
        case .bloom:
            VStack(spacing: 0) {
                Color.clear.frame(height: model.geometry.notchHeight)
                if let s = model.bloomSession { BloomCard(session: s).onTapGesture { model.onOpen(s) } }
            }
            .transition(.opacity)
        case .speech:
            VStack(spacing: 0) {
                Color.clear.frame(height: model.geometry.notchHeight)
                SpeechRow(state: model.speech, level: model.speechLevel,
                          onStop: model.onStopSpeech, onPause: model.onPauseSpeech,
                          onResume: model.onResumeSpeech, onUseMacVoice: model.onUseMacVoice)
            }
            .transition(.opacity)
        case .dictation:
            VStack(spacing: 0) {
                Color.clear.frame(height: model.geometry.notchHeight)
                if let dictation = model.dictation { DictationRow(dictation: dictation) }
            }
            .transition(.opacity)
        case .permission:
            VStack(spacing: 0) {
                Color.clear.frame(height: model.geometry.notchHeight)
                if let dictation = model.dictation, dictation.state != .idle { DictationRow(dictation: dictation) }
                if let entry = model.permission {
                    PermissionCard(entry: entry, count: model.permissionCount,
                                   onAnswer: { model.onAnswer(entry.ask.id, $0) },
                                   onAnswerInAgent: { model.onAnswerInAgent(entry.ask) })
                        // A new view per prompt, so each one starts disarmed.
                        .id(entry.ask.id)
                }
            }
            .transition(.opacity)
        case .expanded:
            VStack(spacing: 0) {
                Color.clear.frame(height: model.geometry.notchHeight)
                ExpandedList(model: model)
            }
            .transition(.opacity)
        }
    }

    /// The glyph and label that flank the notch.
    private var wings: some View {
        HStack(spacing: 0) {
            if let s = model.primary {
                StateGlyph(mood: s.mood, color: s.moodTint, size: 13)
                    .frame(width: IslandViewModel.wing + 6)
                Spacer(minLength: model.geometry.notchWidth - 12)
                WingLabel(primary: s, active: model.sessions.filter { $0.mood != .idle })
                    .frame(width: IslandViewModel.wing + 6)
            } else {
                Spacer()
            }
        }
        .frame(height: model.geometry.notchHeight)
        .contentShape(Rectangle())
        .onTapGesture { if let s = model.primary { model.onOpen(s) } }
    }
}

/// Right wing: with one active session, how long it has been at it (or what it needs);
/// with several, a dot per session in its color.
private struct WingLabel: View {
    let primary: Session
    let active: [Session]

    var body: some View {
        if active.count > 1 {
            HStack(spacing: 4) {
                ForEach(active.prefix(4)) { s in
                    Circle().fill(s.moodTint.color).frame(width: 6, height: 6)
                }
            }
        } else {
            Group {
                switch primary.mood {
                case .waiting:
                    Image(systemName: "hand.raised.fill").accessibilityLabel(Describe.status(primary))
                case .error: Image(systemName: "exclamationmark.triangle.fill")
                case .working, .idle, .done:
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        Text(Describe.clock(primary, now: ctx.date, compact: true) ?? "")
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                }
            }
            .font(.system(size: 11, weight: .semibold, design: .rounded))
            .foregroundStyle(primary.moodTint.color)
        }
    }
}

/// The machine a remote session runs on. Remote text is plain text, and a label is the user's own.
struct MachineTag: View {
    let session: Session

    var body: some View {
        if let machine = Describe.machine(session) {
            HStack(spacing: 3) {
                Image(systemName: "network").font(.system(size: 8, weight: .semibold)).accessibilityHidden(true)
                Text(verbatim: machine).lineLimit(1)
            }
            .font(.system(size: 9.5, weight: .medium))
            .foregroundStyle(.white.opacity(0.55))
            .accessibilityLabel("on \(machine)")
        }
    }
}

struct AgentTag: View {
    let agent: AgentKind
    let label: String

    var body: some View {
        Text(label.uppercased())
            .font(.system(size: 8.5, weight: .bold, design: .rounded))
            .tracking(0.6)
            .foregroundStyle(Palette.agent(agent).color)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(Capsule().fill(Palette.agent(agent).color.opacity(0.16)))
    }
}

/// The card that drops out of the notch when something happens.
private struct BloomCard: View {
    let session: Session

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            StateGlyph(mood: session.activity.rawMood, color: session.tint, size: 22)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(Describe.title(session))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    AgentTag(agent: session.agent, label: session.agentLabel)
                    MachineTag(session: session)
                }
                Text(Describe.status(session))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.white.opacity(0.72))
                    .lineLimit(2)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 4) {
                if let clock = Describe.clock(session, now: Date()) {
                    Text([clock, Describe.took(session)].compactMap { $0 }.joined(separator: " · ")).font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.5))
                }
                if let app = HostActivator.appName(for: session.host) {
                    Text("Open \(app)").font(.system(size: 10, weight: .medium))
                        .foregroundStyle(session.tint.color.opacity(0.9))
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
    }
}

/// A permission prompt the island can answer. Its buttons arm after a moment, so a card that appears under the
/// pointer can't be approved by a click meant for something else. Nobody answering sends it back to the agent.
private struct PermissionCard: View {
    let entry: PermissionQueue.Entry
    let count: Int
    let onAnswer: (PermissionAnswer) -> Void
    let onAnswerInAgent: () -> Void
    @State private var armed = false

    private var ask: PermissionAsk { entry.ask }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "hand.raised.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Palette.waiting.color)
                Text(ask.event.project ?? ask.event.agent.displayName)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                AgentTag(agent: ask.event.agent, label: ask.event.agentName ?? ask.event.agent.displayName)
                Spacer(minLength: 8)
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    let left = max(0, Int(entry.deadline.timeIntervalSince(ctx.date).rounded(.up)))
                    Text(count > 1 ? "1 of \(count) · \(left)s" : "\(left)s")
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.5))
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("wants to use \(ask.tool)")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.white.opacity(0.72))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                // Wrapped, never trimmed by the view: this is the text the user decides on.
                if let hint = ask.hint {
                    Text(hint)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.92))
                        .lineLimit(PermissionAsk.maxHintLines)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("Its details aren't shown here.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Palette.waiting.color)
                }
            }
            HStack(spacing: 8) {
                Button(action: onAnswerInAgent) {
                    let app = HostActivator.appName(for: ask.event.host) ?? ask.event.agent.displayName
                    Text(ask.showsAll ? "Answer in \(app)" : "See it all in \(app)")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(ask.showsAll ? .white.opacity(0.6) : Palette.waiting.color)
                }
                .buttonStyle(.plain)
                Spacer()
                CardButton(title: "Deny", prominent: false) { onAnswer(.deny) }
                CardButton(title: "Allow once", prominent: true) { onAnswer(.allow) }
            }
            .disabled(!armed)
            .padding(.top, 2)
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .task(id: ask.id) {
            armed = false
            try? await Task.sleep(for: .milliseconds(600))
            armed = true
        }
    }
}

struct CardButton: View {
    let title: String
    let prominent: Bool
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(prominent ? .black : .white)
                .padding(.horizontal, 14)
                .frame(height: 26)
                .background(Capsule().fill(prominent ? Color.white.opacity(hovered ? 1 : 0.88)
                                                     : Color.white.opacity(hovered ? 0.22 : 0.14)))
        }
        .buttonStyle(.plain)
        .opacity(enabled ? 1 : 0.45)
        .onHover { hovered = $0 }
    }
}

private struct ExpandedList: View {
    @ObservedObject var model: IslandViewModel

    var body: some View {
        VStack(spacing: 0) {
            if model.listed.isEmpty {
                Text("No agent sessions")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.5))
                    .frame(maxWidth: .infinity, minHeight: 52)
            }
            if model.showingAll {
                ScrollView(.vertical) { rows }
                    .scrollIndicators(.never)
            } else {
                rows
            }
            Spacer(minLength: 0)
            HStack(spacing: 14) {
                FooterButton(title: model.quiet ? "Resume alerts" : "Quiet 1h",
                             symbol: model.quiet ? "bell" : "bell.slash", action: model.onToggleQuiet)
                FooterButton(title: "Mark all seen", symbol: "checkmark.circle", action: model.onAcknowledgeAll)
                if model.hasMore {
                    FooterButton(title: model.showingAll ? "Show fewer" : "View all \(model.sessions.count)",
                                 symbol: model.showingAll ? "chevron.up" : "list.bullet", action: model.onToggleShowAll)
                }
                Spacer()
                FooterButton(title: "Settings", symbol: "gearshape", action: model.onSettings)
            }
            .padding(.horizontal, 18)
            .frame(height: 40)
        }
        .padding(.top, 8)
    }

    private var rows: some View {
        LazyVStack(spacing: 0) {
            ForEach(model.listed) { s in
                SessionRow(session: s) { model.onOpen(s) }
            }
        }
    }
}

private struct SessionRow: View {
    let session: Session
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 11) {
                StateGlyph(mood: session.activity.rawMood, color: session.tint, size: 15)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(Describe.title(session)).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.white)
                        AgentTag(agent: session.agent, label: session.agentLabel)
                        MachineTag(session: session)
                        if session.subagents > 0 {
                            Text("+\(session.subagents) agents").font(.system(size: 9.5)).foregroundStyle(.white.opacity(0.5))
                        }
                    }
                    Text([Describe.place(session), Describe.status(session)].compactMap { $0 }.joined(separator: " · "))
                        .font(.system(size: 11)).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
                }
                Spacer(minLength: 6)
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    Text(Describe.clock(session, now: ctx.date) ?? "")
                        .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.45))
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 48)
            .background(RoundedRectangle(cornerRadius: 12).fill(.white.opacity(hovered ? 0.09 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 8)
        .padding(.vertical, 2)
        .onHover { hovered = $0 }
    }
}

private struct FooterButton: View {
    let title: String
    let symbol: String
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(hovered ? 0.95 : 0.6))
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }
}

/// Black while the island hugs the notch, so it reads as the hardware; frosted glass once it opens into the menu or a
/// card. Open, only the hardware notch's own footprint stays black: beside it the glass runs to the top edge.
struct IslandBackground: View {
    let shape: NotchShape
    let glass: Bool
    let geometry: IslandGeometry

    var body: some View {
        ZStack(alignment: .top) {
            glassLayer
                .opacity(glass ? 1 : 0)
            if geometry.hasNotch {
                // A point wider than the notch, so no glass shows between it and the hardware's edge.
                UnevenRoundedRectangle(bottomLeadingRadius: 9, bottomTrailingRadius: 9)
                    .fill(Color.black)
                    .frame(width: geometry.notchWidth + 2, height: geometry.notchHeight)
                    .opacity(glass ? 1 : 0)
            }
            Color.black
                .opacity(glass ? 0 : 1)
        }
        .clipShape(shape)
    }

    @ViewBuilder private var glassLayer: some View {
        if #available(macOS 26.0, *) {
            // Tinted dark, so the island's white text reads over any wallpaper or window behind it.
            Color.clear.glassEffect(.regular.tint(.black.opacity(0.35)), in: shape)
        } else {
            ZStack {
                FrostedBackdrop()
                Color.black.opacity(0.35)
            }
        }
    }
}

/// The system's behind-window blur, for macOS before Liquid Glass.
struct FrostedBackdrop: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}
