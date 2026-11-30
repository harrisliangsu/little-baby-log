import SwiftUI
import Charts
import UIKit
import BabyLogKit

struct TrendsView: View {
    let baby: Baby

    @Environment(\.appTheme) private var theme
    @Environment(\.uiLanguage) private var language
    @Environment(\.scenePhase) private var scenePhase
    @State private var days = 7
    @State private var metric: TrendMetric = .sleep
    @State private var now = Date()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                NavigationLink {
                    GrowthCurveView(baby: baby)
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "chart.xyaxis.line")
                            .font(.title3)
                            .foregroundStyle(theme.color(for: .growth))
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(language == .zh ? "生长曲线" : "Growth charts")
                                .font(.headline)
                            Text(language == .zh ? "查看身高、体重和头围" : "Length, weight, and head measurements")
                                .font(.subheadline)
                                .foregroundStyle(theme.secondary)
                        }
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(theme.secondary)
                            .accessibilityHidden(true)
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
                    .background(theme.surface, in: RoundedRectangle(cornerRadius: 16))
                    .accessibilityElement(children: .combine)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("growth-curve-link")

                NavigationLink {
                    VaccinePanelDestination(baby: baby)
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "syringe")
                            .font(.title3)
                            .foregroundStyle(theme.accent)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(language == .zh ? "疫苗面板" : "Vaccinations").font(.headline)
                            Text(language == .zh ? "接种记录与当地免疫参考" : "Recorded doses and local guidance")
                                .font(.subheadline).foregroundStyle(theme.secondary)
                        }
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                            .foregroundStyle(theme.secondary).accessibilityHidden(true)
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
                    .background(theme.surface, in: RoundedRectangle(cornerRadius: 16))
                    .accessibilityElement(children: .combine)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("vaccine-panel-link")


                VStack(alignment: .leading, spacing: 4) {
                    Text(language == .zh ? "每日照护对比" : "Daily care comparison")
                        .font(.title2.bold())
                        .accessibilityAddTraits(.isHeader)
                    Text(language == .zh ? "按自然日看照护记录，不把漏记当作没发生。" : "Compare calendar days without treating missing logs as zero activity.")
                        .font(.subheadline)
                        .foregroundStyle(theme.secondary)
                }

                Picker(language == .zh ? "日期范围" : "Date range", selection: $days) {
                    Text(UICopy.t(.days7, language)).tag(7)
                    Text(UICopy.t(.days14, language)).tag(14)
                    Text(UICopy.t(.days30, language)).tag(30)
                }
                .pickerStyle(.segmented)
                .controlChrome()
                .accessibilityIdentifier("trends-day-range")

                TrendsContent(baby: baby, days: days, now: now, metric: $metric)
                    .id("\(days)-\(Calendar.current.startOfDay(for: now).timeIntervalSinceReferenceDate)")
            }
            .padding(16)
        }
        .background(theme.background)
        .themedForeground()
        .navigationTitle(UICopy.t(.trends, language))
        .systemBarChrome()
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { now = Date() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            now = Date()
        }
    }
}

private struct VaccinePanelDestination: View {
    let baby: Baby
    @Environment(\.uiLanguage) private var language
    @State private var editor: EditorRoute?

    private struct EditorRoute: Identifiable {
        let id = UUID()
        let target: EditorTarget
        var linkedDoseID: String? = nil
    }

    var body: some View {
        VaccinePanelView(baby: baby, onAdd: { dose in
            if let dose {
                var draft = EventDraft(kind: .vaccine)
                draft.activityName = dose.entry.name(in: Locale(identifier: language == .zh ? "zh-Hans" : "en"))
                draft.vaccineDoseID = dose.id
                editor = EditorRoute(target: .seeded(draft))
            } else {
                editor = EditorRoute(target: .new(.vaccine))
            }
        }, onEdit: { event in
            editor = EditorRoute(target: .edit(event))
        }, onLink: { event, dose in
            editor = EditorRoute(target: .edit(event), linkedDoseID: dose.id)
        })
        .sheet(item: $editor) { route in
            EventEditorView(baby: baby, target: route.target, vaccineDoseID: route.linkedDoseID)
                .adoptedAppearance()
        }
    }
}

private enum TrendMetric: String, CaseIterable, Identifiable {
    case sleep, feeds, bottle, wet, dirty, change
    var id: String { rawValue }

    func title(_ language: ResolvedLanguage) -> String {
        switch (self, language) {
        case (.sleep, .zh): return "睡眠"
        case (.sleep, .en): return "Sleep"
        case (.feeds, .zh): return "喂奶次数"
        case (.feeds, .en): return "Milk feeds"
        case (.bottle, .zh): return "奶瓶奶量"
        case (.bottle, .en): return "Bottle volume"
        case (.wet, .zh): return "小便"
        case (.wet, .en): return "Pee"
        case (.dirty, .zh): return "大便"
        case (.dirty, .en): return "Stool"
        case (.change, .zh): return "换尿布"
        case (.change, .en): return "Diaper changes"
        }
    }

    func definition(_ language: ResolvedLanguage) -> String {
        switch (self, language) {
        case (.sleep, .zh): return "按实际睡眠时段统计，跨午夜会分到两天。"
        case (.sleep, .en): return "Counts recorded time asleep. A sleep that crosses midnight is split between days."
        case (.feeds, .zh): return "亲喂和奶瓶合计，不含辅食；按开始时间归入当天。"
        case (.feeds, .en): return "Nursing and bottles, not solids, grouped by start time."
        case (.bottle, .zh): return "合计奶瓶记录中的奶量，不推算亲喂奶量。"
        case (.bottle, .en): return "Adds amounts entered for bottles. Nursing volume is not estimated."
        case (.wet, .zh): return "小便和「都有」各计一次。"
        case (.wet, .en): return "Pee and mixed wet/dirty entries each count once."
        case (.dirty, .zh): return "大便和「都有」各计一次。"
        case (.dirty, .en): return "Stool and mixed wet/dirty entries each count once."
        case (.change, .zh): return "统计独立换尿布记录，以及记录小便时自动生成的换尿布记录。"
        case (.change, .en): return "Counts separate change entries, including ones created from a pee entry."
        }
    }

    var colorKind: EventKind {
        switch self {
        case .sleep: return .sleep
        case .feeds: return .breastfeed
        case .bottle: return .bottle
        case .wet, .dirty, .change: return .diaper
        }
    }

    func unit(_ language: ResolvedLanguage, volume: VolumeUnit) -> String {
        switch self {
        case .sleep: return language == .zh ? "小时" : "h"
        case .bottle: return volume.symbol
        default: return language == .zh ? "次" : ""
        }
    }

    func value(_ summary: DaySummary, volume: VolumeUnit) -> Double {
        switch self {
        case .sleep: return summary.sleep / 3600
        case .feeds: return Double(summary.feedCount)
        case .bottle:
            return volume == .ounces ? summary.bottleML / VolumeUnit.millilitersPerOunce : summary.bottleML
        case .wet: return Double(summary.wetCount)
        case .dirty: return Double(summary.dirtyCount)
        case .change: return Double(summary.diaperChangeCount)
        }
    }
}

private struct TrendsContent: View {
    let days: Int
    let dayAnchor: Date
    @Binding var metric: TrendMetric

    @FetchRequest private var events: FetchedResults<LogEvent>
    @Environment(\.appTheme) private var theme
    @Environment(\.uiLanguage) private var language
    @AppStorage(Prefs.volumeUnit) private var volumeUnit = Prefs.defaultVolumeUnit

    init(baby: Baby, days: Int, now: Date, metric: Binding<TrendMetric>) {
        self.days = days
        self.dayAnchor = now
        _metric = metric
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        let first = calendar.date(byAdding: .day, value: 1 - days, to: today) ?? today
        _events = FetchRequest(fetchRequest: LogEvent.requestOverlapping(baby: baby, from: first))
    }

    var body: some View {
        let points = DailyTrendPoint.series(events: Array(events), days: days, now: max(dayAnchor, Date()))
        let complete = points.filter { !$0.isToday && $0.hasRecords }
        let today = points.last
        let recorded = points.contains(where: \.hasRecords)

        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(language == .zh ? "今日记录" : "Today’s records")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Text(language == .zh ? "点选一项，查看每天的变化。" : "Choose a metric to compare days.")
                    .font(.footnote)
                    .foregroundStyle(theme.secondary)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 126), spacing: 8)], spacing: 8) {
                ForEach(TrendMetric.allCases) { option in
                    metricTile(option, today: today)
                }
            }

            if recorded {
                comparisonCard(points, complete: complete)
            } else {
                ContentUnavailableView(
                    language == .zh ? "这段时间没有照护记录" : "No care records in this range",
                    systemImage: "chart.bar.xaxis",
                    description: Text(language == .zh ? "记一条睡眠、喂奶或尿布，趋势就会显示在这里。" : "Log sleep, a feed, or a diaper to see it here.")
                )
            }
        }
    }

    private func metricTile(_ option: TrendMetric, today: DailyTrendPoint?) -> some View {
        let selected = option == metric
        let recordedToday = today.flatMap { $0.hasRecords ? option.value($0.summary, volume: volumeUnit) : nil }
        return Button {
            metric = option
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    Text(option.title(language))
                        .font(.subheadline.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    if selected {
                        Image(systemName: "checkmark")
                            .font(.caption.weight(.semibold))
                            .accessibilityHidden(true)
                    }
                }
                Text(recordedToday.map { formatted($0, metric: option) } ?? "—")
                    .font(.headline.monospacedDigit())
            }
            .foregroundStyle(theme.primary)
            .padding(10)
            .frame(maxWidth: .infinity, minHeight: 58, alignment: .leading)
            .background(selected ? theme.raised : theme.surface, in: RoundedRectangle(cornerRadius: 12))
            .overlay {
                if selected {
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(theme.accent, lineWidth: 1.5)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(option.title(language))
        .accessibilityValue((language == .zh ? "今日：" : "Today: ") + (recordedToday.map { formatted($0, metric: option) } ?? (language == .zh ? "无记录" : "No records")))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("trends-metric-\(option.rawValue)")
    }

    private func comparisonCard(_ points: [DailyTrendPoint], complete: [DailyTrendPoint]) -> some View {
        let average = complete.isEmpty ? nil : complete.map { value($0) }.reduce(0, +) / Double(complete.count)
        let hasAny = points.contains { value($0) > 0 }
        return VStack(alignment: .leading, spacing: 12) {
            Text(metric.title(language))
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            Text(metric.definition(language))
                .font(.subheadline)
                .foregroundStyle(theme.secondary)
            if let average {
                Text(language == .zh
                     ? "已记录日均 \(formatted(average, metric: metric)) · \(complete.count) 天"
                     : "Logged-day average: \(formatted(average, metric: metric)) · \(complete.count) days")
                    .font(.subheadline.weight(.semibold))
                    .accessibilityIdentifier("trends-average")
            } else {
                Text(language == .zh ? "还没有可比较的历史记录日" : "No previous logged days to compare")
                    .font(.subheadline)
                    .foregroundStyle(theme.secondary)
            }

            if hasAny, let first = points.first, let last = points.last {
                chart(points, domain: first.day...last.end.addingTimeInterval(-1), average: average)
            } else {
                Label(language == .zh ? "这段时间没有此项目的记录" : "No entries for this metric", systemImage: "chart.bar")
                    .font(.subheadline)
                    .foregroundStyle(theme.secondary)
                    .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
            }

            Text(language == .zh
                 ? "空白日期无照护记录。有记录日只统计已记入的项目；今天不计入日均。"
                 : "Blank dates have no care records. Values only count logged events. Today is excluded from the average.")
                .font(.footnote)
                .foregroundStyle(theme.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 16))
        .accessibilityIdentifier("trends-comparison")
    }

    private func chart(_ points: [DailyTrendPoint], domain: ClosedRange<Date>, average: Double?) -> some View {
        let strideDays = days <= 7 ? 1 : (days <= 14 ? 2 : 5)
        let top = max(1, (points.map { value($0) }.max() ?? 0) * 1.15)
        let ink = theme.color(for: metric.colorKind)
        return Chart {
            ForEach(points.filter(\.hasRecords)) { point in
                BarMark(
                    x: .value("Date", point.day, unit: .day),
                    y: .value(metric.title(language), value(point))
                )
                .foregroundStyle(ink.opacity(point.isToday ? 0.55 : 1))
                .accessibilityLabel(Text(point.day, format: .dateTime.month().day()))
                .accessibilityValue(Text(formatted(value(point), metric: metric)))
            }
            if let average, average > 0 {
                RuleMark(y: .value(language == .zh ? "日均" : "Average", average))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    .foregroundStyle(theme.isNight ? AppTheme.nightSecondaryText : Color.secondary)
            }
        }
        .chartXScale(domain: domain)
        .chartYScale(domain: 0...top)
        .chartXAxis {
            AxisMarks(values: .stride(by: .day, count: strideDays)) { _ in
                AxisGridLine().foregroundStyle(theme.gridLine)
                AxisValueLabel(format: .dateTime.month(.defaultDigits).day())
            }
        }
        .chartYAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                AxisGridLine().foregroundStyle(theme.gridLine)
                AxisValueLabel()
            }
        }
        .environment(\.locale, Locale(identifier: language == .zh ? "zh-Hans" : "en"))
        .frame(height: 178)
    }

    private func value(_ point: DailyTrendPoint) -> Double {
        metric.value(point.summary, volume: volumeUnit)
    }

    private func formatted(_ number: Double, metric: TrendMetric) -> String {
        let shown = number.formatted(.number.precision(.fractionLength(0...1)))
        let unit = metric.unit(language, volume: volumeUnit)
        return unit.isEmpty ? shown : "\(shown) \(unit)"
    }
}

#Preview {
    NavigationStack {
        TrendsView(baby: PreviewData.baby)
    }
    .previewEnvironment()
}
