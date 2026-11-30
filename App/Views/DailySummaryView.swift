import SwiftUI
import CoreData
import BabyLogKit

/// The History tab's date index. The details sheet reuses the interactive, hour-by-hour recap.
struct DailySummaryView: View {
    let baby: Baby
    @FetchRequest private var events: FetchedResults<LogEvent>
    @Environment(\.appTheme) private var theme
    @Environment(\.uiLanguage) private var language
    @State private var selectedDay: DaySelection?

    init(baby: Baby) {
        self.baby = baby
        _events = FetchRequest(fetchRequest: LogEvent.requestAll(baby: baby))
    }

    var body: some View {
        let now = Date.now
        let days = HistoryDay.group(events, now: now)
        Group {
            if days.isEmpty {
                ContentUnavailableView {
                    Label(language == .zh ? "还没有每日汇总" : "No daily summaries yet", systemImage: "calendar")
                } description: {
                    Text(language == .zh ? "在「今天」添加一条记录，这里就会按日期汇总。" : "Add a record from Today to see it here by date.")
                }
                .accessibilityIdentifier("daily-summary-empty")
            } else {
                ScrollView {
                    LazyVStack(spacing: 14) {
                        ForEach(days) { day in
                            if Calendar.current.isDate(day.id, inSameDayAs: now) {
                                TimelineView(.everyMinute) { timeline in
                                    card(day, now: timeline.date)
                                }
                            } else {
                                card(day, now: now)
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                }
                .accessibilityIdentifier("daily-summary-list")
            }
        }
        .themedScreen()
        .sheet(item: $selectedDay) { selection in
            NavigationStack {
                DayRecapView(baby: baby, day: selection.id, embedded: true, showsDateNavigation: false)
                    .navigationTitle(dateTitle(selection.id))
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button(language == .zh ? "关闭" : "Close") { selectedDay = nil }
                                .accessibilityIdentifier("daily-summary-close")
                        }
                    }
            }
            .adoptedAppearance()
        }
    }

    private func card(_ day: HistoryDay, now: Date) -> some View {
        DailySummaryCard(day: day, now: now, title: dateTitle(day.id)) {
            selectedDay = DaySelection(id: day.id)
        }
    }

    private func dateTitle(_ day: Date) -> String {
        let locale = Locale(identifier: language == .zh ? "zh-Hans" : "en")
        return day.formatted(.dateTime.year().month(.abbreviated).day().weekday(.abbreviated).locale(locale))
    }
}

private struct DaySelection: Identifiable {
    var id: Date
}

private struct DailySummaryCard: View {
    let day: HistoryDay
    let now: Date
    let title: String
    let open: () -> Void
    @Environment(\.appTheme) private var theme
    @Environment(\.uiLanguage) private var language
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @AppStorage(Prefs.volumeUnit) private var volumeUnit: VolumeUnit = Prefs.defaultVolumeUnit

    private struct Metric: Identifiable {
        let kind: EventKind
        let title: String
        let value: String
        let detail: String?
        let id: String
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(action: open) {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 4) {
                        if Calendar.current.isDate(day.id, inSameDayAs: now) {
                            Text(Copy.today(language))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(theme.accent)
                        }
                        Text(title)
                            .font(.headline)
                            .foregroundStyle(theme.primaryText)
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(theme.accent)
                        .accessibilityHidden(true)
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("daily-summary-day")
            .accessibilityHint(language == .zh ? "打开当天记录" : "Open records for this day")

            Divider()
            LazyVGrid(columns: [GridItem(.adaptive(minimum: dynamicTypeSize.isAccessibilitySize ? 260 : 138), spacing: 12)], alignment: .leading, spacing: 12) {
                ForEach(metrics) { metric in
                    metricTile(metric)
                }
            }
            .padding(.vertical, 4)
        }
        .padding(14)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func metricTile(_ metric: Metric) -> some View {
        HStack(alignment: .top, spacing: 8) {
            KindIcon(kind: metric.kind, size: 30)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(metric.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color(uiColor: .label).opacity(0.76))
                Text(metric.value)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(theme.primaryText)
                    .monospacedDigit()
                if let detail = metric.detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(Color(uiColor: .label).opacity(0.76))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("daily-summary-metric-\(metric.id)")
    }

    private var metrics: [Metric] {
        let zh = language == .zh
        let summary = day.summary(now: now)
        let startsHere = day.events.filter { event in
            guard let start = event.startDate else { return false }
            return start >= day.interval.start && start < day.interval.end
        }
        let counts = startsHere.reduce(into: [EventKind: Int]()) { $0[$1.kind, default: 0] += 1 }
        let nursingCount = counts[.breastfeed, default: 0]
        let bottles = startsHere.filter { $0.kind == .bottle }
        let formula = bottles.filter { ($0.bottleContent ?? .formula) == .formula }
        let nonFormula = bottles.filter { ($0.bottleContent ?? .formula) != .formula }
        let water = startsHere.filter { $0.kind == .solids }.compactMap {
            SolidsDetail.reading(foodName: $0.foodName, json: $0.solidsDetail).waterML
        }.filter { $0.isFinite && $0 > 0 }
        let pumpCount = counts[.pump, default: 0]
        let growthCount = counts[.growth, default: 0]
        var tiles: [Metric] = []
        func add(_ kind: EventKind, _ title: String, _ value: String, _ detail: String? = nil, id: String? = nil) {
            tiles.append(Metric(kind: kind, title: title, value: value, detail: detail, id: id ?? kind.rawValue))
        }
        if summary.sleep > 0 || startsHere.contains(where: { $0.kind == .sleep }) {
            add(.sleep, zh ? "睡眠" : "Sleep", Copy.duration(summary.sleep, language))
        }
        if nursingCount > 0 {
            add(.breastfeed, zh ? "亲喂" : "Nursing", Copy.duration(summary.nursing, language), Copy.count(nursingCount, language))
        }
        if !formula.isEmpty {
            add(.bottle, zh ? "配方奶" : "Formula", Copy.amount(formula.reduce(0) { $0 + $1.amountML }, unit: volumeUnit, language), Copy.count(formula.count, language))
        }
        if !nonFormula.isEmpty {
            add(.bottle, zh ? "其他瓶喂" : "Other bottles", Copy.amount(nonFormula.reduce(0) { $0 + $1.amountML }, unit: volumeUnit, language), Copy.count(nonFormula.count, language), id: "bottle-other")
        }
        if summary.wetCount > 0 {
            add(.diaper, zh ? "小便" : "Pee", Copy.count(summary.wetCount, language), id: "pee")
        }
        if summary.dirtyCount > 0 {
            add(.diaper, zh ? "大便" : "Stool", Copy.count(summary.dirtyCount, language), id: "stool")
        }
        if summary.diaperChangeCount > 0 {
            add(.diaper, zh ? "换尿布" : "Diaper changes", Copy.count(summary.diaperChangeCount, language), id: "diaper-change")
        }
        if !water.isEmpty {
            add(.solids, zh ? "辅食记录中的水量" : "Water logged with solids", Copy.amount(water.reduce(0, +), unit: volumeUnit, language), Copy.count(water.count, language), id: "water")
        }
        if summary.solidsCount > 0 {
            add(.solids, zh ? "辅食" : "Solids", Copy.count(summary.solidsCount, language))
        }
        if pumpCount > 0 {
            add(.pump, zh ? "吸奶" : "Pumping", Copy.amount(summary.pumpML, unit: volumeUnit, language), Copy.count(pumpCount, language))
        }
        if summary.medicineCount > 0 {
            add(.medicine, zh ? "用药" : "Medicine", Copy.count(summary.medicineCount, language))
        }
        if growthCount > 0 {
            add(.growth, zh ? "生长" : "Growth", Copy.count(growthCount, language))
        }
        if tiles.isEmpty {
            // Preserve access to data even if a legacy row has no recognized detail.
            return [Metric(kind: .diaper, title: zh ? "记录" : "Records", value: Copy.count(startsHere.count, language), detail: nil, id: "records")]
        }
        return tiles
    }
}
