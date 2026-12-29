import SwiftUI

struct SentenceAudioButton: View {
    let text: String
    var player: PronunciationPlayer = .shared
    @State private var owner = UUID()

    var body: some View {
        if PronunciationPlayer.canRead(text) {
            HStack(spacing: 6) {
                if let message = player.error(for: owner) {
                    Button("暂无英语语音 · 重试") {
                        player.toggle(.normal, text: text, owner: owner)
                    }
                    .font(.caption)
                    .foregroundStyle(HubColor.warn)
                    .frame(width: 122, height: 26)
                    .help(message)
                    .accessibilityHint(message)
                } else {
                    control(.normal, title: "朗读", icon: "speaker.wave.2.fill")
                    control(.slow, title: "慢速", icon: "tortoise.fill")
                }
            }
            .buttonStyle(.plain)
            .fixedSize()
            .onChange(of: text) { player.stop(owner: owner) }
            .onDisappear { player.stop(owner: owner) }
        }
    }

    private func control(_ speed: PronunciationSpeed, title: String, icon: String) -> some View {
        let active = player.speed(for: owner) == speed
        return Button {
            player.toggle(speed, text: text, owner: owner)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: active ? "stop.fill" : icon)
                    .font(.system(size: 11, weight: .medium))
                Text(active ? "停止" : title)
                    .font(.system(size: 12, weight: .medium))
            }
            .foregroundStyle(HubColor.accentText)
            .frame(width: 58, height: 26)
            .background(active ? HubColor.selectedFill : HubColor.chip, in: RoundedRectangle(cornerRadius: 7))
        }
        .accessibilityLabel(active ? "停止朗读" : speed == .slow ? "慢速朗读英文" : "朗读英文")
        .accessibilityIdentifier(speed == .slow ? "sentenceAudio.slow" : "sentenceAudio.normal")
    }
}
