import SwiftUI
import WidgetKit
import ActivityKit
import AppIntents
import BabyLogKit

/// Lock Screen banner and Dynamic Island for a running sleep or nursing timer.
struct TimerLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: TimerActivityAttributes.self) { context in
            TimerBanner(attributes: context.attributes, state: context.state)
                .padding(16)
                .activityBackgroundTint(nil)
                .widgetURL(link(context.attributes))
        } dynamicIsland: { context in
            let attributes = context.attributes
            let state = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    let language = resolvedLanguage(for: state)
                    HStack(spacing: 8) {
                        WidgetKindIcon(kind: attributes.kind, size: 30)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(subtitle(attributes, state, language: language))
                                .font(.system(size: 16, weight: .semibold, design: .rounded))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            if !attributes.babyName.isEmpty {
                                Text(attributes.babyName)
                                    .font(.system(size: 12, weight: .medium, design: .rounded))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    TimerClock(attributes: attributes, state: state)
                        .font(.system(size: 26, weight: .bold, design: .rounded))
                        .frame(maxWidth: 110, alignment: .trailing)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    TimerButtons(attributes: attributes, state: state, language: resolvedLanguage(for: state))
                        .frame(height: 42)
                }
            } compactLeading: {
                RecordGlyph(name: RecordIcons.name(kind: attributes.kind), color: attributes.kind.color)
                    .frame(width: 16, height: 16)
            } compactTrailing: {
                TimerClock(attributes: attributes, state: state)
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .frame(maxWidth: 52, alignment: .trailing)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            } minimal: {
                RecordGlyph(name: RecordIcons.name(kind: attributes.kind), color: attributes.kind.color)
                    .frame(width: 12, height: 12)
            }
            .widgetURL(link(attributes))
            .keylineTint(attributes.kind.color)
        }
    }

    private func link(_ attributes: TimerActivityAttributes) -> URL {
        let babyID = UUID(uuidString: attributes.babyID)
        return attributes.kind == .breastfeed ? DeepLink.nursing(babyID: babyID).url : DeepLink.today(babyID: babyID).url
    }

    private func subtitle(_ attributes: TimerActivityAttributes, _ state: TimerActivityAttributes.ContentState, language: ResolvedLanguage) -> String {
        guard attributes.kind == .breastfeed else { return language == .zh ? "睡眠中" : "Sleeping" }
        let values = NursingValues(state)
        if let side = values.activeSide {
            return language == .zh ? "亲喂 · \(UICopy.side(side, .zh))" : "Nursing · \(side.title)"
        }
        return language == .zh ? "亲喂暂停" : "Nursing paused"
    }
}

fileprivate func resolvedLanguage(for state: TimerActivityAttributes.ContentState) -> ResolvedLanguage {
    if state.languageCode == ResolvedLanguage.en.rawValue { return .en }
    if state.languageCode == ResolvedLanguage.zh.rawValue { return .zh }
    guard let url = AppGroup.snapshotURL, let snapshot = WidgetSnapshot.read(from: url) else { return .zh }
    return snapshot.resolvedLanguage
}

/// The live total: ticking while running, frozen when a nursing timer is paused.
private struct TimerClock: View {
    let attributes: TimerActivityAttributes
    let state: TimerActivityAttributes.ContentState

    var body: some View {
        if attributes.kind == .breastfeed {
            NursingTotalClock(values: NursingValues(state))
        } else {
            LiveClock(reference: state.startedAt)
        }
    }
}

private struct TimerBanner: View {
    let attributes: TimerActivityAttributes
    let state: TimerActivityAttributes.ContentState

    private var values: NursingValues { NursingValues(state) }

    var body: some View {
        let language = resolvedLanguage(for: state)
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                WidgetKindIcon(kind: attributes.kind, size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    if !attributes.babyName.isEmpty {
                        Text(attributes.babyName)
                            .font(.system(size: 13, weight: .medium, design: .rounded))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Text(headline(language: language))
                        .font(.system(size: 20, weight: .semibold, design: .rounded))
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                }
                Spacer(minLength: 8)
                TimerClock(attributes: attributes, state: state)
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .frame(maxWidth: 150, alignment: .trailing)
            }
            if attributes.kind == .breastfeed {
                HStack(spacing: 8) {
                    ForEach(BreastSide.allCases) { side in
                        HStack(spacing: 6) {
                            Text(language == .zh ? UICopy.side(side, .zh) : side.title)
                                .font(.system(size: 13, weight: .semibold, design: .rounded))
                            NursingSideClock(values: values, side: side)
                                .font(.system(size: 15, weight: .bold, design: .rounded))
                        }
                        .foregroundStyle(values.activeSide == side ? Color.primary : Color.secondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                    }
                }
            }
            TimerButtons(attributes: attributes, state: state, language: language)
                .frame(height: 44)
        }
    }

    private func headline(language: ResolvedLanguage) -> String {
        guard attributes.kind == .breastfeed else { return language == .zh ? "睡眠中" : "Sleeping" }
        if let side = values.activeSide {
            return language == .zh ? "亲喂 · \(UICopy.side(side, .zh))" : "Nursing · \(side.title)"
        }
        return language == .zh ? "亲喂暂停" : "Nursing paused"
    }
}

/// Nursing: Left / Right (switch or pause) + Done. Sleep: Wake up.
private struct TimerButtons: View {
    let attributes: TimerActivityAttributes
    let state: TimerActivityAttributes.ContentState
    let language: ResolvedLanguage

    private var babyID: UUID? { UUID(uuidString: attributes.babyID) }
    private var eventID: UUID? { attributes.eventID.flatMap(UUID.init(uuidString:)) }

    var body: some View {
        if let babyID {
            if attributes.kind == .breastfeed {
                let values = NursingValues(state)
                HStack(spacing: 8) {
                    ForEach(BreastSide.allCases) { side in
                        Button(intent: NursingSideIntent(babyID: babyID, side: side)) {
                            TileLabel(
                                title: language == .zh ? UICopy.side(side, .zh) : side.title,
                                systemImage: "pause.fill",
                                recordIcon: values.activeSide == side ? nil : RecordIcons.name(kind: .breastfeed),
                                tint: side.color,
                                filled: values.activeSide == side
                            )
                        }
                        .buttonStyle(.plain)
                    }
                    Button(intent: FinishNursingIntent(babyID: babyID, eventID: eventID)) {
                        TileLabel(title: language == .zh ? "完成" : "Done", systemImage: "checkmark", tint: .green, filled: true)
                    }
                    .buttonStyle(.plain)
                }
            } else {
                Button(intent: SetSleepIntent(babyID: babyID, startsSleep: false, eventID: eventID)) {
                    TileLabel(title: language == .zh ? "醒来" : "Wake up", systemImage: "sun.max.fill", tint: .orange, filled: true)
                }
                .buttonStyle(.plain)
            }
        }
    }
}
