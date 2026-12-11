import AmbientCore
import Combine
import SwiftUI

/// What the island is showing and how big it is.
final class IslandViewModel: ObservableObject {
    enum Presentation: Equatable {
        case hidden
        case collapsed
        /// Announcing a transition of one session.
        case bloom(String)
        /// Reading a selection aloud, or why it couldn't.
        case speech
        /// Dictating into another app, or why it couldn't.
        case dictation
        /// A permission prompt to answer, by its id.
        case permission(String)
        /// A voice being recorded here for another Mac, one that just arrived, or a note about either.
        case voice
        /// Another Mac is recording a voice for this one: shown in the wings.
        case voiceIncoming
        /// A file is on its way to or from another Mac: which way and how far, in the wings.
        case transfer
        /// Hovered: every session.
        case expanded
    }

    @Published var presentation: Presentation = .hidden
    @Published var sessions: [Session] = []
    @Published var geometry: IslandGeometry
    @Published var quiet = false
    /// Expanded, list every session rather than the first few.
    @Published var showingAll = false
    @Published var speech: SpeechState = .idle
    @Published var speechLevel: Float = 0
    /// The permission prompt on show, and how many are waiting in all.
    @Published var permission: PermissionQueue.Entry?
    @Published var permissionCount = 0
    /// Voice sync, for the voice card and the incoming wings. None in the Settings preview.
    let voice: VoiceSyncController?
    /// Dictation, for its row. None in the Settings preview.
    let dictation: DictationController?

    var onOpen: (Session) -> Void = { _ in }
    var onStopSpeech: () -> Void = {}
    var onPauseSpeech: () -> Void = {}
    var onResumeSpeech: () -> Void = {}
    var onUseMacVoice: () -> Void = {}
    var onAcknowledgeAll: () -> Void = {}
    var onToggleQuiet: () -> Void = {}
    var onSettings: () -> Void = {}
    var onToggleShowAll: () -> Void = {}
    var onAnswer: (String, PermissionAnswer) -> Void = { _, _ in }
    /// Go to the agent and answer there.
    var onAnswerInAgent: (PermissionAsk) -> Void = { _ in }

    static let wing: CGFloat = 42
    static let maxRows = 5
    /// Showing every session, the island grows to this many rows and scrolls the rest.
    static let maxAllRows = 10

    init(geometry: IslandGeometry, voice: VoiceSyncController? = nil, dictation: DictationController? = nil) {
        self.geometry = geometry
        self.voice = voice
        self.dictation = dictation
    }

    var primary: Session? { IslandPolicy.primary(sessions) }

    var bloomSession: Session? {
        guard case let .bloom(id) = presentation else { return nil }
        return sessions.first { $0.id == id }
    }

    /// Sessions listed when expanded: the first few, or every one.
    var listed: [Session] { showingAll ? sessions : Array(sessions.prefix(Self.maxRows)) }

    /// Whether the expanded list leaves sessions out, so it offers to show them all.
    var hasMore: Bool { sessions.count > Self.maxRows }

    func size(for p: Presentation) -> CGSize {
        let h = geometry.notchHeight
        let collapsed = geometry.notchWidth + 2 * Self.wing
        switch p {
        case .hidden: return CGSize(width: geometry.notchWidth, height: h)
        case .collapsed: return CGSize(width: collapsed, height: h)
        case .bloom: return CGSize(width: max(collapsed, 400), height: h + 74)
        case .speech: return CGSize(width: max(collapsed, 360), height: h + 48)
        case .dictation: return CGSize(width: max(collapsed, 440), height: h + 48)
        case .voice: return CGSize(width: max(collapsed, 440), height: h + (voice.map(VoiceCard.height(for:)) ?? 52))
        case .voiceIncoming, .transfer: return CGSize(width: collapsed, height: h)
        case .permission:
            let hintLines = permission?.ask.hintLines ?? 1
            // Dictation's row stays above the prompt, so what's being said can still be thrown away.
            let dictating: CGFloat = dictation.map { $0.state == .idle ? 0 : 48 } ?? 0
            return CGSize(width: max(collapsed, 440), height: h + 100 + CGFloat(hintLines) * 15 + dictating)
        case .expanded:
            let rows = CGFloat(min(max(1, listed.count), Self.maxAllRows))
            return CGSize(width: max(collapsed, 440), height: h + 12 + rows * 52 + 44)
        }
    }

    var currentSize: CGSize { size(for: presentation) }
}
