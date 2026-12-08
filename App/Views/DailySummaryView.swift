import SwiftUI
import CoreData
import BabyLogKit

/// The History tab's date index. The details sheet reuses the interactive, hour-by-hour recap.
struct DailySummaryView: View {
    @ObservedObject var baby: Baby
    var isTabActive = true
    var todayAnchor = Calendar.current.startOfDay(for: .now)
    @FetchRequest private var events: FetchedResults<LogEvent>
    @Environment(\.appTheme) private var theme
    @Environment(\.uiLanguage) private var language
    @State private var selectedDay: DaySelection?

    init(baby: Baby, isTabActive: Bool = true, todayAnchor: Date = Calendar.current.startOfDay(for: .now)) {
        _baby = ObservedObject(wrappedValue: baby)
        self.isTabActive = isTabActive
        self.todayAnchor = todayAnchor
        _events = FetchRequest(fetchRequest: LogEvent.requestAll(baby: baby))
    }

    var body: some View {
        let _ = todayAnchor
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
                    LazyVStack(spacing: 10) {
                        ForEach(days) { day in
                            if isTabActive, Calendar.current.isDate(day.id, inSameDayAs: now) {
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
        let age = baby.birthDate.flatMap { birthday -> String? in
            let birthdayStart = Calendar.current.startOfDay(for: birthday)
            guard birthdayStart <= day.id else { return nil }
            if birthdayStart == day.id { return language == .zh ? "出生当天" : "Birth day" }
            return BabyProfileAge.description(birthDate: birthday, language: language, now: day.id)
        }
        return DailySummaryCard(day: day, now: now, title: dateTitle(day.id), age: age) {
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
    let age: String?
    let open: () -> Void
    @Environment(\.appTheme) private var theme
    @Environment(\.uiLanguage) private var language
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @AppStorage(Prefs.volumeUnit) private var volumeUnit: VolumeUnit = Prefs.defaultVolumeUnit

    // Reserve a common leading column so the amounts line up across days.
    @ScaledMetric(relativeTo: .body) private var chineseLabelWidth: CGFloat = 85
    @ScaledMetric(relativeTo: .body) private var englishLabelWidth: CGFloat = 135

    private struct Metric: Identifiable {
        let kind: EventKind
        let title: String
        let value: String
        let detail: String?
        let id: String
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Button(action: open) {
                HStack(spacing: 7) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title)
                            .font(.headline)
                            .foregroundStyle(theme.primaryText)
                        if let age, dynamicTypeSize.isAccessibilitySize {
                            Text(age).font(.caption).foregroundStyle(theme.secondary)
                        }
                    }
                    Spacer(minLength: 0)
                    if let age, !dynamicTypeSize.isAccessibilitySize {
                        Text(age)
                            .font(.caption)
                            .foregroundStyle(theme.secondary)
                    }
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(theme.secondary)
                        .accessibilityHidden(true)
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("daily-summary-day")
            .accessibilityHint(language == .zh ? "打开当天记录" : "Open records for this day")

            VStack(alignment: .leading, spacing: 5) {
                ForEach(metrics) { metric in
                    metricRow(metric)
                }
            }
            .padding(.bottom, 10)
        }
        .padding(.horizontal, 12)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func metricRow(_ metric: Metric) -> some View {
        // Category is spelled out. Use the glyph alone, not a bright circular badge.
        let category = HStack(spacing: 5) {
            RecordGlyph(
                name: RecordIcons.name(kind: metric.kind, diaper: diaperIcon(metric.id)),
                color: theme.color(for: metric.kind)
            )
            .frame(width: 11, height: 11)
            .accessibilityHidden(true)
            Text(metric.title)
                .font(.body)
                .foregroundStyle(theme.primaryText)
        }
        let value = Text(metric.value)
            .font(.title3.weight(.semibold))
            .foregroundStyle(theme.primaryText)
            .monospacedDigit()
        let detail = metric.detail.map { text in
            Text(text).font(.subheadline).foregroundStyle(theme.secondary).monospacedDigit()
        }
        let stacked = VStack(alignment: .leading, spacing: 2) {
            category
            value
            if let detail { detail }
        }
        return Group {
            if dynamicTypeSize.isAccessibilitySize {
                stacked
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        category.frame(minWidth: language == .zh ? chineseLabelWidth : englishLabelWidth,
                                       alignment: .leading)
                        value
                        if let detail { detail }
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    stacked
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([metric.title, metric.value, metric.detail].compactMap { $0 }.joined(separator: ", "))
        .accessibilityIdentifier("daily-summary-metric-\(metric.id)")
    }

    private func diaperIcon(_ id: String) -> DiaperKind? {
        switch id {
        case "pee": return .wet
        case "stool": return .dirty
        case "diaper-change": return .dry
        default: return nil
        }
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
        let water = startsHere.compactMap { event -> Double? in
            switch event.kind {
            case .water: return event.amountML
            case .solids: return SolidsDetail.reading(foodName: event.foodName, json: event.solidsDetail).waterML
            default: return nil
            }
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
            add(.water, zh ? "喝水" : "Water", Copy.amount(water.reduce(0, +), unit: volumeUnit, language), Copy.count(water.count, language), id: "water")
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
        for kind in [EventKind.temperature, .supplement, .vaccine, .bath, .outing, .memo, .custom] {
            let count = counts[kind, default: 0]
            if count > 0 { add(kind, UICopy.kind(kind, language), Copy.count(count, language)) }
        }
        if tiles.isEmpty {
            // Preserve access to data even if a legacy row has no recognized detail.
            return [Metric(kind: .diaper, title: zh ? "记录" : "Records", value: Copy.count(startsHere.count, language), detail: nil, id: "records")]
        }
        return tiles
    }
}
