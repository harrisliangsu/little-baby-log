import SwiftUI
import Charts
import UIKit
import BabyLogKit

struct TrendsView: View {
    @ObservedObject var baby: Baby

    @Environment(\.appTheme) private var theme
    @Environment(\.uiLanguage) private var language
    @Environment(\.scenePhase) private var scenePhase
    @State private var days = 7
    @State private var metric: TrendMetric = .sleep
    @State private var now = Date()
    @State private var showingDefinition = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .center, spacing: 8) {
                        metricPicker
                        Spacer(minLength: 0)
                        Button { showingDefinition = true } label: {
                            Image(systemName: "info.circle")
                                .font(.body)
                                .foregroundStyle(theme.secondary)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(definitionTitle)
                        .accessibilityIdentifier("trends-info")
                    }
                    rangePicker
                    TrendsContent(baby: baby, days: days, now: now, metric: metric)
                        .id("\(days)-\(Calendar.current.startOfDay(for: now).timeIntervalSinceReferenceDate)")
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(theme.surface, in: RoundedRectangle(cornerRadius: 16))

                VStack(alignment: .leading, spacing: 6) {
                    Text(language == .zh ? "健康档案" : "Health records")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(theme.secondary)
                        .accessibilityAddTraits(.isHeader)
                    VStack(spacing: 0) {
                        NavigationLink {
                            GrowthCurveView(baby: baby)
                        } label: {
                            destinationRow(language == .zh ? "生长曲线" : "Growth chart", symbol: "chart.xyaxis.line")
                        }
                        .accessibilityIdentifier("growth-curve-link")
                        Divider().padding(.leading, 30)
                        NavigationLink {
                            VaccinePanelDestination(baby: baby)
                        } label: {
                            destinationRow(language == .zh ? "疫苗面板" : "Vaccinations", symbol: "syringe")
                        }
                        .accessibilityIdentifier("vaccine-panel-link")
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 14)
                    .background(theme.surface, in: RoundedRectangle(cornerRadius: 16))
                }
            }
            .padding(16)
        }
        .background(theme.background)
        .themedForeground()
        .navigationTitle(UICopy.t(.trends, language))
        .systemBarChrome()
        .sheet(isPresented: $showingDefinition) {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(metric.title(language)).font(.headline)
                        Text(metric.definition(language))
                        Text(language == .zh
                             ? "空白表示未记录该项。日均只计算有该项记录的往日。"
                             : "Blank days have no entries for this metric. The average uses previous days with entries.")
                            .foregroundStyle(theme.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
                }
                .themedScreen()
                .navigationTitle(definitionTitle)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(UICopy.t(.done, language)) { showingDefinition = false }
                            .accessibilityIdentifier("trends-info-done")
                    }
                }
            }
            .adoptedAppearance()
            .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.medium, .large])
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { now = Date() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            now = Date()
        }
    }

    private var definitionTitle: String {
        language == .zh ? "统计说明" : "How this is counted"
    }

    private var metricPicker: some View {
        Menu {
            ForEach(TrendMetric.allCases) { option in
                Button { metric = option } label: {
                    if metric == option {
                        Label(option.title(language), systemImage: "checkmark")
                    } else {
                        Text(option.title(language))
                    }
                }
                .accessibilityAddTraits(metric == option ? .isSelected : [])
                .accessibilityIdentifier("trends-metric-\(option.rawValue)")
            }
        } label: {
            HStack(spacing: 6) {
                Text(metric.title(language))
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(theme.primary)
                    .fixedSize(horizontal: false, vertical: true)
                Image(systemName: "chevron.down")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(theme.secondary)
                    .accessibilityHidden(true)
            }
            .padding(.trailing, 6)
            .frame(minWidth: 44, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(language == .zh ? "趋势指标" : "Trend metric")
        .accessibilityValue(metric.title(language))
        .accessibilityIdentifier("trends-metric-picker")
    }

    @ViewBuilder
    private var rangePicker: some View {
        let picker = Picker(language == .zh ? "日期范围" : "Date range", selection: $days) {
            Text(UICopy.t(.days7, language)).tag(7)
            Text(UICopy.t(.days14, language)).tag(14)
            Text(UICopy.t(.days30, language)).tag(30)
        }
        .accessibilityIdentifier("trends-day-range")
        if typeSize.isAccessibilitySize {
            picker.pickerStyle(.menu)
                .frame(minHeight: 44, alignment: .leading)
        } else {
            picker.pickerStyle(.segmented)
        }
    }

    private func destinationRow(_ title: String, symbol: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.subheadline)
                .foregroundStyle(theme.secondary)
                .frame(width: 20)
                .accessibilityHidden(true)
            Text(title)
                .font(.body)
                .foregroundStyle(theme.primary)
            Spacer(minLength: 4)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(theme.secondary)
                .accessibilityHidden(true)
        }
        .padding(.vertical, 6)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

}

private struct VaccinePanelDestination: View {
    @ObservedObject var baby: Baby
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

    var isIntegerCount: Bool {
        switch self {
        case .feeds, .wet, .dirty, .change: return true
        case .sleep, .bottle: return false
        }
    }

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
    @ObservedObject var baby: Baby
    let days: Int
    let dayAnchor: Date
    let metric: TrendMetric
    @State private var rawSelectedDate: Date?
    @State private var pinnedDate: Date?

    @FetchRequest private var events: FetchedResults<LogEvent>
    @Environment(\.appTheme) private var theme
    @Environment(\.uiLanguage) private var language
    @ScaledMetric(relativeTo: .body) private var chartHeight: CGFloat = 182
    @AppStorage(Prefs.volumeUnit) private var volumeUnit = Prefs.defaultVolumeUnit

    init(baby: Baby, days: Int, now: Date, metric: TrendMetric) {
        _baby = ObservedObject(wrappedValue: baby)
        self.days = days
        self.dayAnchor = now
        self.metric = metric
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        let first = calendar.date(byAdding: .day, value: 1 - days, to: today) ?? today
        _events = FetchRequest(fetchRequest: LogEvent.requestOverlapping(baby: baby, from: first))
    }

    var body: some View {
        let points = DailyTrendPoint.series(events: Array(events), days: days, now: max(dayAnchor, Date()))
        let recorded = points.filter {
            let amount = value($0)
            return amount.isFinite && amount > 0
        }
        let complete = recorded.filter { !$0.isToday }

        comparisonCard(points, recorded: recorded, complete: complete)
            .onChange(of: rawSelectedDate) { _, newValue in
                if let newValue { pinnedDate = newValue }
            }
            .onChange(of: metric) { _, _ in
                rawSelectedDate = nil
                pinnedDate = nil
            }
            .onChange(of: days) { _, _ in
                rawSelectedDate = nil
                pinnedDate = nil
            }
    }

    private func comparisonCard(_ points: [DailyTrendPoint], recorded: [DailyTrendPoint], complete: [DailyTrendPoint]) -> some View {
        let average = complete.isEmpty ? nil : complete.map { value($0) }.reduce(0, +) / Double(complete.count)
        let activeDate = rawSelectedDate ?? pinnedDate
        let selected = activeDate.flatMap { day in
            points.first { Calendar.current.isDate($0.day, inSameDayAs: day) }
        }
        return VStack(alignment: .leading, spacing: 12) {
            if let average {
                VStack(alignment: .leading, spacing: 2) {
                    Text(formatted(average, metric: metric))
                        .font(.title2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(theme.primary)
                    Text(language == .zh ? "已记录日均 · \(complete.count) 天" : "Logged-day average · \(complete.count) days")
                        .font(.caption)
                        .foregroundStyle(theme.secondary)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("trends-average")
            } else if !recorded.isEmpty {
                Text(language == .zh ? "今天不计入日均" : "Today is excluded from the average")
                    .font(.caption)
                    .foregroundStyle(theme.secondary)
            }

            if !recorded.isEmpty, let first = points.first, let last = points.last {
                chart(recorded, domain: first.day...last.end.addingTimeInterval(-1), average: average, highlight: selected?.day)
                if let day = selected ?? recorded.last {
                    historyLink(day)
                }
            } else {
                Label(language == .zh ? "这段时间没有此项目的记录" : "No entries for this metric", systemImage: "chart.bar")
                    .font(.subheadline)
                    .foregroundStyle(theme.secondary)
                    .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func historyLink(_ point: DailyTrendPoint) -> some View {
        let date = point.day.formatted(.dateTime.month(.abbreviated).day()
            .locale(Locale(identifier: language == .zh ? "zh-Hans" : "en")))
        let amount = value(point)
        let summary = amount.isFinite && amount > 0 ? formatted(amount, metric: metric) : (language == .zh ? "未记录" : "No entry")
        return NavigationLink {
            DayRecapView(baby: baby, day: point.day)
        } label: {
            HStack {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(date)
                        Text(summary).font(.caption.monospacedDigit())
                    }
                } icon: {
                    Image(systemName: "calendar")
                }
                .foregroundStyle(theme.secondary)
                Spacer()
                Text(language == .zh ? "查看当天记录" : "View day’s records")
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .accessibilityHidden(true)
            }
            .font(.subheadline.weight(.semibold))
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityIdentifier("trends-open-history-day")
    }

    private func chart(_ points: [DailyTrendPoint], domain: ClosedRange<Date>, average: Double?, highlight: Date?) -> some View {
        let strideDays = days <= 7 ? 1 : (days <= 14 ? 2 : 5)
        let rawMax = points.map { value($0) }.max() ?? 0
        let yStep: Int?
        let top: Double
        if metric.isIntegerCount {
            let padded = max(1, Int(ceil(rawMax * 1.15)))
            let step = max(1, Int(ceil(Double(padded) / 4.0)))
            let ceiling = ((padded + step - 1) / step) * step
            yStep = step
            top = Double(max(step, ceiling))
        } else {
            yStep = nil
            top = max(1, rawMax * 1.15)
        }
        let ink = theme.color(for: metric.colorKind)
        return Chart {
            ForEach(points) { point in
                BarMark(
                    x: .value("Date", point.day, unit: .day),
                    y: .value(metric.title(language), value(point))
                )
                .foregroundStyle(ink.opacity(point.isToday ? 0.55 : 1))
                .accessibilityLabel(Text(point.day, format: .dateTime.month().day()))
                .accessibilityValue(Text(formatted(value(point), metric: metric)))
            }
            if let highlight {
                RuleMark(x: .value("Selected date", Calendar.current.startOfDay(for: highlight), unit: .day))
                    .foregroundStyle(theme.accent)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .accessibilityHidden(true)
            }
            if let average, average > 0 {
                RuleMark(y: .value(language == .zh ? "日均" : "Average", average))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    .foregroundStyle(theme.isNight ? AppTheme.nightSecondaryText : Color.secondary)
            }
        }
        .chartXScale(domain: domain)
        .chartYScale(domain: 0...top)
        .chartXSelection(value: $rawSelectedDate)
        .accessibilityHint(language == .zh ? "选择日期后可以打开当天记录" : "Select a date to open its records")
        .chartXAxis {
            AxisMarks(values: .stride(by: .day, count: strideDays)) { value in
                AxisGridLine().foregroundStyle(theme.gridLine)
                if let date = value.as(Date.self) {
                    AxisValueLabel {
                        Text(compactDayLabel(date))
                    }
                }
            }
        }
        .chartYAxis {
            if let step = yStep {
                AxisMarks(values: .stride(by: Double(step))) { value in
                    AxisGridLine().foregroundStyle(theme.gridLine)
                    if let number = value.as(Double.self) {
                        AxisValueLabel {
                            Text("\(Int(number.rounded()))")
                        }
                    }
                }
            } else {
                AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                    AxisGridLine().foregroundStyle(theme.gridLine)
                    AxisValueLabel()
                }
            }
        }
        .environment(\.locale, Locale(identifier: language == .zh ? "zh-Hans" : "en"))
        .frame(height: chartHeight)
    }

    private func compactDayLabel(_ date: Date) -> String {
        let components = Calendar.current.dateComponents([.month, .day], from: date)
        return "\(components.month ?? 0)/\(components.day ?? 0)"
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
