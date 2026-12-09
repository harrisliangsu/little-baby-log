import SwiftUI
import CoreData
import BabyLogKit

/// "Up next" on Today: the next nap window or bedtime, and the next feed, with how sure we are and why.
///
/// Free and on-device: the numbers come from `SleepPredictor` / `FeedPredictor` in BabyLogKit, run on the baby's
/// last two weeks of logs. Nothing is stored; it is recomputed from the fetched events. The "in 25m" text is
/// kept current by a minute-granularity `TimelineView`, which only ticks while this screen is in the foreground.
/// There is no polling and no background work.
struct UpNextView: View {
    @ObservedObject var baby: Baby
    var now: Date
    var onShowInfo: ((Forecast) -> Void)?

    @Environment(\.appTheme) private var theme
    @Environment(\.uiLanguage) private var language
    @FetchRequest private var events: FetchedResults<LogEvent>
    @State private var fallbackInfo: Forecast?

    init(baby: Baby, now: Date, onShowInfo: ((Forecast) -> Void)? = nil) {
        _baby = ObservedObject(wrappedValue: baby)
        self.now = now
        self.onShowInfo = onShowInfo
        let calendar = Calendar.current
        // A start-of-day bound keeps the request equal all day, so SwiftUI doesn't refetch on every update.
        let from = calendar.date(byAdding: .day, value: -PredictionInputs.lookbackDays, to: calendar.startOfDay(for: .now))
            ?? .now.addingTimeInterval(-TimeInterval(PredictionInputs.lookbackDays) * 86_400)
        _events = FetchRequest(fetchRequest: PredictionInputs.fetchRequest(for: baby, from: from))
    }

    // MARK: Forecast

    struct Forecast: Equatable, Identifiable {
        let id = UUID()
        var ageDays: Int
        var sleep: SleepPrediction?
        var feed: FeedPrediction?
        var lastFeedStart: Date?

        var isEmpty: Bool { sleep == nil && feed == nil }

        static func == (lhs: Forecast, rhs: Forecast) -> Bool {
            lhs.ageDays == rhs.ageDays
                && lhs.sleep == rhs.sleep
                && lhs.feed == rhs.feed
                && lhs.lastFeedStart == rhs.lastFeedStart
        }
    }

    private func forecast(at now: Date) -> Forecast? {
        guard let birthDate = baby.birthDate else { return nil }
        let calendar = Calendar.current
        let inputs = PredictionInputs.samples(from: events, now: now)
        return Forecast(
            ageDays: AgeNorms.ageDays(birthDate: birthDate, now: now, calendar: calendar),
            sleep: SleepPredictor.next(birthDate: birthDate, sleeps: inputs.sleeps, now: now, calendar: calendar),
            feed: FeedPredictor.next(birthDate: birthDate, feeds: inputs.feeds, now: now, calendar: calendar),
            lastFeedStart: inputs.feeds.last?.start
        )
    }

    // MARK: Body

    var body: some View {
        if let first = forecast(at: now), !first.isEmpty {
            Section {
                content(first, now: now)
            } header: {
                header(first)
            }
            .themedSection()
        }
    }

    private func header(_ initial: Forecast) -> some View {
        HStack {
            Text(UICopy.t(.upNext, language))
                .textCase(nil)
            Spacer()
            Button {
                let current = forecast(at: now) ?? initial
                if let onShowInfo {
                    onShowInfo(current)
                } else {
                    fallbackInfo = current
                }
            } label: {
                Image(systemName: "info.circle")
                    .imageScale(.large)
                    .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(language == .zh ? "详情" : "Details")
        }
        .sheet(item: $fallbackInfo) { current in
            UpNextInfoSheet(name: baby.displayName, forecast: current)
                .adoptedAppearance()
        }
    }

    @ViewBuilder
    private func content(_ forecast: Forecast, now: Date) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if let sleep = forecast.sleep {
                UpNextRow(
                    kind: .sleep,
                    title: sleep.kind == .nap ? UICopy.t(.napWindow, language) : UICopy.t(.bedtimeAround, language),
                    value: sleep.kind == .nap ? Self.interval(sleep.window) : Self.time(sleep.centre),
                    timing: PredictionText.timing(of: sleep.window, at: now).labeled(language),
                    caption: PredictionText.caption(basis: sleep.basis, babyName: baby.displayName, ageDays: forecast.ageDays, language: language)
                )
            }
            if let feed = forecast.feed {
                UpNextRow(
                    kind: .breastfeed,
                    title: UICopy.t(.nextFeedAround, language),
                    value: Self.time(feed.centre),
                    timing: PredictionText.timing(of: feed.around, at: now).labeled(language),
                    caption: PredictionText.caption(basis: feed.basis, babyName: baby.displayName, ageDays: forecast.ageDays, language: language)
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 4)
    }

    // MARK: Formatting

    /// "2:10 – 2:40 PM", in the person's own clock style.
    static func interval(_ window: DateInterval) -> String {
        (window.start..<window.end).formatted(.interval.hour().minute())
    }

    /// "7:15 PM".
    static func time(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }
}

private struct UpNextRow: View {
    @Environment(\.appTheme) private var theme

    let kind: EventKind
    let title: String
    let value: String
    let timing: String
    let caption: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            KindIcon(kind: kind, size: 38)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.subheadline)
                    .foregroundStyle(theme.secondary)
                Text(value)
                    .font(.system(.title3, design: .rounded).weight(.semibold))
                    .minimumScaleFactor(0.8)
                    .lineLimit(1)
                Text(caption)
                    .font(.footnote)
                    .foregroundStyle(theme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Text(timing)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(theme.secondary)
                .monospacedDigit()
                .padding(.top, 2)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title) \(value), \(timing). \(caption).")
    }
}

/// The "how this works" sheet: the disclaimer, a short explanation, and the numbers behind what is on screen.
struct UpNextInfoSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    @Environment(\.uiLanguage) private var language

    let name: String
    let forecast: UpNextView.Forecast

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text(PredictionText.disclaimer(language))
                        .font(.headline)

                    if !details.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(UICopy.t(.rightNow, language))
                                .font(.headline)
                            ForEach(details, id: \.self) { line in
                                Text(line)
                                    .foregroundStyle(theme.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
            }
            .themedScreen()
            .navigationTitle(language == .zh ? "预测是怎么来的" : "How predictions work")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(language == .zh ? "完成" : "Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private var details: [String] {
        var lines: [String] = []
        let age = PredictionText.ageLabel(ageDays: forecast.ageDays, language: language)
        if let sleep = forecast.sleep {
            let basis = PredictionText.caption(basis: sleep.basis, babyName: name, ageDays: forecast.ageDays, language: language)
            if let wake = sleep.lastWake {
                let gap = DurationFormat.short(sleep.centre.timeIntervalSince(wake))
                if language == .zh {
                    let noun = sleep.kind == .nap ? "小睡" : "入睡"
                    lines.append("睡眠：\(name)上次醒来是 \(UpNextView.time(wake))。大约醒了 \(gap)，\(noun)大约在 \(UpNextView.time(sleep.centre))。\(basis)。")
                } else {
                    let noun = sleep.kind == .nap ? "nap window" : "bedtime"
                    lines.append("Sleep: \(name) last woke at \(UpNextView.time(wake)). About \(gap) of awake time puts the \(noun) around \(UpNextView.time(sleep.centre)). \(basis).")
                }
            } else if language == .zh {
                lines.append("睡眠：记录里没有最近一次醒来，所以从现在按\(age)的常见清醒窗口估算。")
            } else {
                lines.append("Sleep: there is no recent wake-up in the log, so this counts from now using typical wake windows for \(age).")
            }
            if sleep.kind == .bedtime {
                lines.append(language == .zh
                    ? "接下来是入睡，因为今天的小睡已经结束，或者下一次小睡会靠近\(name)平时的入睡时间。"
                    : "Bedtime comes next because today's naps are done, or the next nap would land close to \(name)'s usual bedtime.")
            }
        }
        if let feed = forecast.feed {
            let basis = PredictionText.caption(basis: feed.basis, babyName: name, ageDays: forecast.ageDays, language: language)
            if let last = forecast.lastFeedStart {
                let gap = DurationFormat.short(feed.centre.timeIntervalSince(last))
                lines.append(language == .zh
                    ? "喂奶：上次开始于 \(UpNextView.time(last))，这个时段大约隔 \(gap)。\(basis)。"
                    : "Feeding: the last feed started at \(UpNextView.time(last)), and feeds have been about \(gap) apart at this time of day. \(basis).")
            } else {
                lines.append(language == .zh ? "喂奶：\(basis)。" : "Feeding: \(basis).")
            }
        }
        return lines
    }
}

#Preview {
    List {
        UpNextView(baby: PreviewData.baby, now: .now)
    }
    .previewEnvironment()
}
