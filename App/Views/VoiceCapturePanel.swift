import SwiftUI
import BabyLogKit

/// Half-height recording panel. Levels come from the live buffer; a denied or idle capture stays flat.
struct VoiceCapturePanel: View {
    @ObservedObject var voice: VoiceSession
    let language: ResolvedLanguage
    let onSend: (String) -> Void

    var body: some View {
        VStack(spacing: 14) {
            Capsule()
                .fill(Color.white.opacity(0.45))
                .frame(width: 36, height: 5)
            content
        }
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, minHeight: 196, maxHeight: 280)
        .background(
            LinearGradient(
                colors: [Color.black.opacity(0.58), Color.black.opacity(0.8)],
                startPoint: .top,
                endPoint: .bottom
            )
            .background(.ultraThinMaterial)
        )
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .padding(.horizontal, 8)
        .accessibilityIdentifier("voice-capture")
    }

    @ViewBuilder
    private var content: some View {
        switch voice.machine.phase {
        case .editing:
            editor
        case .denied:
            status(language == .zh ? "没有麦克风权限" : "Microphone permission was denied", "voice-denied")
        case .interrupted:
            status(language == .zh ? "录音中断了" : "Recording was interrupted", "voice-interrupted")
        case .holding, .recording, .idle:
            meter
        }
    }

    private var meter: some View {
        VStack(spacing: 16) {
            VoiceLevelDots(
                meter: voice.levelMeter,
                isRecording: voice.machine.phase == .recording,
                cancelArmed: voice.machine.cancelArmed,
                caption: caption,
                language: language
            )
            HStack(spacing: 16) {
                Button(language == .zh ? "取消" : "Cancel") { voice.discard() }
                    .foregroundStyle(.white)
                    .frame(minWidth: 44, minHeight: 44)
                    .accessibilityIdentifier("voice-discard")
                if voice.isCapturing {
                    Button(language == .zh ? "停止" : "Stop") { voice.release() }
                        .foregroundStyle(.white)
                        .frame(minWidth: 44, minHeight: 44)
                        .accessibilityIdentifier("voice-stop")
                }
            }
        }
        .padding(.horizontal, 16)
    }

    private var editor: some View {
        VStack(spacing: 12) {
            Text(language == .zh ? "转写可以改，确定后才发送" : "Edit the transcript, then send")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
            TextField(language == .zh ? "转写" : "Transcript", text: $voice.editorText, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .foregroundStyle(.primary)
                .lineLimit(2...5)
                .accessibilityIdentifier("voice-transcript")
            HStack(spacing: 10) {
                Button(language == .zh ? "取消" : "Cancel") { voice.discard() }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(Color.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .accessibilityIdentifier("voice-discard")
                Button(language == .zh ? "确定" : "Send") {
                    voice.setTranscript(voice.editorText)
                    if let text = voice.confirm() { onSend(text) }
                }
                .buttonStyle(.borderedProminent)
                .frame(maxWidth: .infinity, minHeight: 44)
                .accessibilityIdentifier("voice-send")
            }
        }
        .padding(.horizontal, 16)
    }

    private func status(_ text: String, _ identifier: String) -> some View {
        VStack(spacing: 12) {
            Text(text)
                .font(.headline)
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
            Button(language == .zh ? "关闭" : "Close") { voice.discard() }
                .foregroundStyle(.white)
                .padding(.horizontal, 20)
                .frame(minWidth: 44, minHeight: 44)
                .background(Color.white.opacity(0.18), in: Capsule())
                .accessibilityIdentifier(identifier)
        }
        .padding(.horizontal, 16)
    }

    private var caption: String {
        if voice.machine.cancelArmed {
            return language == .zh ? "松开撤回" : "Release to discard"
        }
        return language == .zh ? "松手编辑 · 上滑撤回" : "Release to edit · Swipe up to discard"
    }
}

private struct VoiceLevelDots: View {
    @ObservedObject var meter: VoiceLevelMeter
    let isRecording: Bool
    let cancelArmed: Bool
    let caption: String
    let language: ResolvedLanguage

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 6) {
                ForEach(0..<12, id: \.self) { index in
                    Circle()
                        .fill(cancelArmed ? Color.red : Color.white)
                        .frame(width: dot(index), height: dot(index))
                        .opacity(isRecording ? 1 : 0.35)
                }
            }
            .accessibilityHidden(true)
            .accessibilityIdentifier("voice-level")
            Text(caption)
                .font(.headline)
                .foregroundStyle(.white)
            if isRecording, meter.level < 0.04 {
                Text(language == .zh ? "没有收到声音" : "No sound yet")
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.85))
            }
        }
    }

    private func dot(_ index: Int) -> CGFloat {
        guard isRecording else { return 6 }
        let wave = abs(sin(Double(index) * 0.7))
        return 6 + CGFloat(meter.level) * 16 * CGFloat(wave)
    }
}
