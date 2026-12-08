import AmbientCore
import SwiftUI

/// Under the notch while dictating: the words so far and the level, or a short note about why nothing was typed.
struct DictationRow: View {
    @ObservedObject var dictation: DictationController

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(isNotice ? Color.orange : Palette.error.color)
                .accessibilityHidden(true)
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.white)
                .lineLimit(2)
                .truncationMode(.head)
            Spacer(minLength: 8)
            if dictation.isListening {
                LevelMeter(level: dictation.level)
                Button(action: dictation.cancel) {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white.opacity(0.7))
                .accessibilityLabel("Cancel dictation")
            }
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, minHeight: 40)
        .accessibilityElement(children: .contain)
    }

    private var isNotice: Bool {
        if case .notice = dictation.state { return true }
        return false
    }

    private var icon: String { isNotice ? "mic.slash.fill" : "mic.fill" }

    private var title: String {
        switch dictation.state {
        case .idle: ""
        case .listening(let text): text.isEmpty ? "Listening…" : Dictation.tail(text)
        case .finishing: "Typing…"
        case .notice(let message): message
        }
    }
}
