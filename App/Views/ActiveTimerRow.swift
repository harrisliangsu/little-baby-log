import SwiftUI
import BabyLogKit

/// A running care timer with a live clock.
struct ActiveTimerRow: View {
    @ObservedObject var event: LogEvent
    @Environment(\.appTheme) private var theme
    @Environment(\.uiLanguage) private var language
    @Environment(\.dynamicTypeSize) private var typeSize
    let onWake: () -> Void
    let onOpen: () -> Void

    private var isNursing: Bool { event.kind == .breastfeed }
    private var isSleep: Bool { event.kind == .sleep }
    private var timerTitle: String {
        isSleep ? (language == .zh ? "睡眠中" : "Sleeping") : UICopy.kind(event.kind, language)
    }
    private var actionTitle: String {
        if isNursing { return language == .zh ? "打开" : "Open" }
        if isSleep { return language == .zh ? "醒来" : "Wake up" }
        return language == .zh ? "结束" : "Stop"
    }

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(spacing: 14))
        layout {
            HStack(spacing: 14) {
                KindIcon(kind: event.kind, size: 52)

                VStack(alignment: .leading, spacing: 2) {
                    Text(timerTitle)
                        .font(.subheadline)
                        .foregroundStyle(theme.secondary)
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Text(DurationFormat.clock(elapsed(at: context.date)))
                            .font(.system(size: 34, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.65)
                    }
                    Text(subtitle)
                        .font(.footnote)
                        .foregroundStyle(theme.secondary)
                }
            }

            if !typeSize.isAccessibilitySize {
                Spacer(minLength: 8)
            }

            Button {
                if isNursing { onOpen() } else { onWake() }
            } label: {
                Text(actionTitle)
                    .font(.headline)
                    .lineLimit(1)
                    .fixedSize()
                    .frame(minWidth: 72)
                    .frame(maxWidth: typeSize.isAccessibilitySize ? .infinity : nil)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .themedOnColor()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .tint(theme.color(for: event.kind))
            .accessibilityIdentifier("active-timer-\(event.kind.rawValue)")
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .onTapGesture {
            if isNursing { onOpen() }
        }
    }

    private func elapsed(at now: Date) -> TimeInterval {
        if isNursing {
            return event.totalBreastSeconds(at: now)
        }
        return event.duration(at: now)
    }

    private var subtitle: String {
        if isNursing {
            if let side = event.activeSide {
                return language == .zh ? "\(UICopy.side(side, .zh))侧进行中" : "\(UICopy.side(side, .en)) side running"
            }
            return language == .zh ? "已暂停" : "Paused"
        }
        if let start = event.startDate {
            let clock = start.formatted(
                Date.FormatStyle(date: .omitted, time: .shortened)
                    .locale(Locale(identifier: language == .zh ? "zh-Hans" : "en"))
            )
            return language == .zh ? "从 \(clock)" : "Since \(clock)"
        }
        return ""
    }
}
