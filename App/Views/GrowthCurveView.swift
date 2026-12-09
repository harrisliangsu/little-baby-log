import BabyLogKit
import Charts
import CoreData
import SwiftUI

struct GrowthCurveView: View {
    @ObservedObject var baby: Baby
    @FetchRequest private var events: FetchedResults<LogEvent>
    @Environment(\.appTheme) private var theme
    @Environment(\.uiLanguage) private var language
    @ScaledMetric(relativeTo: .body) private var chartHeight: CGFloat = 270
    @AppStorage(Prefs.unitSystem) private var units: UnitSystem = Prefs.defaultUnitSystem

    @State private var metric: GrowthMetric = .length
    @State private var standard: GrowthReferenceStandard = .china
    @State private var editor: EditorTarget?
    @State private var refresh = 0

    init(baby: Baby) {
        _baby = ObservedObject(wrappedValue: baby)
        _events = FetchRequest(fetchRequest: LogEvent.requestAll(baby: baby, kinds: [.growth], ascending: true))
    }

    private var title: String { language == .zh ? "生长曲线" : "Growth chart" }
    private var unit: String {
        metric == .weight ? (units == .metric ? "kg" : "lb") : units.lengthSymbol
    }

    private struct Measurement: Identifiable {
        let event: LogEvent
        let date: Date
        let value: Double
        let ageMonths: Double?
        var id: NSManagedObjectID { event.objectID }
    }

    private struct ReferenceLine: Identifiable {
        let id: String
        let points: [GrowthReferencePoint]
    }

    private func measurements() -> [Measurement] {
        events.compactMap { event in
            guard let date = event.startDate, let value = metric.value(lengthCM: event.lengthCm,
                                                                       weightKG: event.weightKg,
                                                                       headCM: event.headCm)
            else { return nil }
            return Measurement(event: event, date: date, value: value,
                               ageMonths: baby.birthDate.flatMap {
                                   GrowthAge.months(birthDate: $0, measurementDate: date,
                                                    meanMonth: standard == .who)
                               })
        }
    }

    var body: some View {
        let _ = refresh
        let rows = measurements()
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Picker(title, selection: $metric) {
                    ForEach(GrowthMetric.allCases) { item in
                        Text(item.label(language)).tag(item)
                            .accessibilityIdentifier("growth-metric-\(item.rawValue)")
                    }
                }
                .pickerStyle(.segmented)
                .controlChrome()
                .accessibilityIdentifier("growth-metric")

                curveCard(rows)
                records(rows)
            }
            .padding(16)
        }
        .background(theme.background)
        .themedForeground()
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .systemBarChrome()
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { editor = .new(.growth) } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel(language == .zh ? "新增生长记录" : "Add growth measurement")
                .accessibilityIdentifier("growth-add")
            }
        }
        .sheet(item: $editor) { target in
            EventEditorView(baby: baby, target: target) { _ in refresh += 1 }
                .adoptedAppearance()
        }
    }

    private func curveCard(_ rows: [Measurement]) -> some View {
        let sex = baby.genderRaw.flatMap { GrowthReferenceSex(rawValue: $0) }
        let chartRows = rows.filter { $0.ageMonths != nil }
        let xmax = axisEnd(for: chartRows.compactMap(\.ageMonths).max() ?? 0)
        let allReference = sex.map { standard.reference(for: metric, sex: $0) } ?? []
        let visible = allReference.filter { $0.ageMonths <= xmax + 0.05 }
        let bySeries = Dictionary(grouping: visible) { point in
            // Supine length and standing height are different measurements; do not join the series.
            point.series + (metric == .length && point.ageMonths >= 24 ? "-height" : "")
        }
        let lines = bySeries.keys.sorted().compactMap { key -> ReferenceLine? in
            guard let pts = bySeries[key], pts.count >= 2 else { return nil }
            return ReferenceLine(id: key, points: pts)
        }

        return VStack(alignment: .leading, spacing: 12) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    curveHeading
                    Spacer(minLength: 0)
                    standardPicker
                }
                .fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading, spacing: 4) {
                    curveHeading
                    standardPicker
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if !chartRows.isEmpty {
                chart(chartRows, lines: lines, maxAge: xmax)
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Image(systemName: "circle.fill")
                            .font(.system(size: 8))
                            .foregroundStyle(theme.accent)
                            .accessibilityHidden(true)
                        Text(baby.displayName)
                            .foregroundStyle(theme.primary)
                    }
                    if !visible.isEmpty {
                        Text(language == .zh ? "参考线：P3、P25、P50、P75、P97" : "Reference: P3, P25, P50, P75, P97")
                        if metric == .length {
                            Text(language == .zh ? "2 岁前为卧位身长，2 岁起为站立身高。" : "Recumbent length before age 2; standing height from age 2.")
                        }
                    }
                    if let lastReference = allReference.last?.ageMonths,
                       (chartRows.compactMap(\.ageMonths).max() ?? 0) > lastReference {
                        Text(language == .zh ? "超出官方表格年龄范围的记录只显示实测值。" : "Only measurements are shown beyond the published age range.")
                    }
                }
                .font(.caption)
                .foregroundStyle(theme.secondary)
            } else {
                ContentUnavailableView {
                    Label(language == .zh ? "暂无可绘制的记录" : "No measurements to plot", systemImage: "chart.xyaxis.line")
                } description: {
                    Text(emptyChartDescription(hasRows: !rows.isEmpty))
                }
                .frame(minHeight: 220)
            }

            if sex == nil {
                Text(language == .zh ? "设置宝宝性别后可显示对应参考曲线。" : "Set the baby's sex to show the matching reference curves.")
                    .font(.caption)
                    .foregroundStyle(theme.secondary)
            }
            Link(language == .zh ? "官方生长标准 · 仅供参考" : "Official growth standard · for reference only",
                 destination: standard.source(for: metric))
                .font(.caption)
        }
        .padding(14)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 16))
    }

    private func emptyChartDescription(hasRows: Bool) -> String {
        guard let birthDate = baby.birthDate else {
            return language == .zh ? "请先填写宝宝生日，才能按月龄绘图。" : "Add a birthday to plot measurements by age."
        }
        if hasRows {
            return language == .zh
                ? "已有记录的日期早于宝宝生日，请核对生日或测量日期。"
                : "Existing measurements are dated before the baby's birth date."
        }
        if Calendar.current.startOfDay(for: birthDate) > Calendar.current.startOfDay(for: .now) {
            return language == .zh ? "宝宝出生日期在未来，暂不绘制月龄曲线。" : "The birth date is in the future."
        }
        return language == .zh ? "点右上角 + 添加记录。" : "Use + to add a measurement."
    }

    private var curveHeading: some View {
        Text("\(metric.label(language)) · \(unit)")
            .font(.headline)
            .foregroundStyle(theme.primary)
            .accessibilityAddTraits(.isHeader)
    }

    private var standardPicker: some View {
        Picker(language == .zh ? "生长标准" : "Growth standard", selection: $standard) {
            ForEach(GrowthReferenceStandard.allCases) { item in
                Text(item.label(language)).tag(item)
            }
        }
        .pickerStyle(.menu)
        .frame(minHeight: 44)
        .accessibilityIdentifier("growth-standard")
    }

    private func chart(_ rows: [Measurement], lines: [ReferenceLine], maxAge: Double) -> some View {
        let lastReferenceAge = lines.flatMap(\.points).map(\.ageMonths).max()
        let values = rows.map { plotted($0.value) } + lines.flatMap { $0.points.map { plotted($0.metricValue) } }
        let bottom = values.min() ?? 0
        let top = values.max() ?? 1
        let margin = max(0.2, (top - bottom) * 0.09)
        return Chart {
            ForEach(lines) { line in
                ForEach(line.points, id: \.ageMonths) { point in
                    referenceMark(point, series: line.id)
                }
                if let last = line.points.last, last.ageMonths == lastReferenceAge,
                   let anchor = labelAnchor(for: line) {
                    referenceLabel(anchor, maxAge: maxAge)
                }
            }
            ForEach(rows) { row in
                if let age = row.ageMonths {
                    measurementLine(row, age: age)
                    measurementDot(row, age: age)
                }
            }
        }
        .chartXScale(domain: 0...maxAge)
        .chartYScale(domain: max(0, bottom - margin)...(top + margin))
        .chartXAxisLabel(language == .zh ? "月龄（月）" : "Age (months)")
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 6)) { _ in
                AxisGridLine()
                AxisTick()
                AxisValueLabel()
            }
        }
        .frame(height: chartHeight)
        .accessibilityIdentifier("growth-chart")
    }

    /// Staggers P25/P75 inward along the curve so all five percentile labels stay legible even on tight head-circumference ranges.
    private func labelAnchor(for line: ReferenceLine) -> GrowthReferencePoint? {
        guard let last = line.points.last else { return nil }
        if (last.percentile == 25 || last.percentile == 75), line.points.count >= 4 {
            let index = max(1, Int(Double(line.points.count - 1) * 0.72))
            return line.points[index]
        }
        return last
    }

    private func referenceMark(_ point: GrowthReferencePoint, series: String) -> some ChartContent {
        let x = PlottableValue<Double>.value("Age", point.ageMonths)
        let y = PlottableValue<Double>.value(unit, plotted(point.metricValue))
        let group = PlottableValue<String>.value("Reference", series)
        let median = point.percentile == 50
        let dash: [CGFloat] = median ? [] : [4, 3]
        return LineMark(x: x, y: y, series: group)
            .foregroundStyle(Color.secondary.opacity(median ? 0.75 : 0.5))
            .lineStyle(StrokeStyle(lineWidth: 1, dash: dash))
            .interpolationMethod(.linear)
    }

    private func referenceLabel(_ point: GrowthReferencePoint, maxAge: Double) -> some ChartContent {
        let x = PlottableValue<Double>.value("Age", min(point.ageMonths, maxAge))
        let y = PlottableValue<Double>.value(unit, plotted(point.metricValue))
        return PointMark(x: x, y: y)
            .foregroundStyle(Color.clear)
            .symbolSize(0.0)
            .annotation(position: .leading, alignment: .center, spacing: 2) {
                Text(point.series)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(theme.primary)
                    .padding(.horizontal, 2)
                    .background(theme.surface.opacity(0.9))
            }
    }

    private func measurementLine(_ row: Measurement, age: Double) -> some ChartContent {
        let x = PlottableValue<Double>.value("Age", age)
        let y = PlottableValue<Double>.value(unit, plotted(row.value))
        let group = PlottableValue<String>.value("Measurements", "child")
        return LineMark(x: x, y: y, series: group)
            .foregroundStyle(theme.accent)
            .lineStyle(StrokeStyle(lineWidth: 2.5))
            .interpolationMethod(.linear)
    }

    private func measurementDot(_ row: Measurement, age: Double) -> some ChartContent {
        let x = PlottableValue<Double>.value("Age", age)
        let y = PlottableValue<Double>.value(unit, plotted(row.value))
        return PointMark(x: x, y: y)
            .foregroundStyle(theme.accent)
            .symbolSize(38.0)
            .accessibilityLabel(Text(row.date.formatted(date: .abbreviated, time: .omitted)))
            .accessibilityValue(Text(display(row.value)))
    }

    private func records(_ rows: [Measurement]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(language == .zh ? "生长记录" : "Measurements")
                .font(.headline)
                .foregroundStyle(theme.primary)
                .accessibilityAddTraits(.isHeader)
            if rows.isEmpty {
                Text(language == .zh ? "没有这项测量。" : "No entries for this measurement.")
                    .font(.subheadline)
                    .foregroundStyle(theme.secondary)
            } else {
                ForEach(Array(rows.reversed())) { item in
                    Button {
                        editor = .edit(item.event)
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.date.formatted(date: .abbreviated, time: .omitted))
                                    .font(.subheadline)
                                if let age = item.ageMonths {
                                    let formatted = age.formatted(.number.precision(.fractionLength(0...1)))
                                    Text(language == .zh ? "\(formatted) 月龄" : "\(formatted) months")
                                        .font(.caption)
                                        .foregroundStyle(theme.secondary)
                                }
                            }
                            Spacer()
                            Text(display(item.value))
                                .font(.headline.monospacedDigit())
                            Image(systemName: "chevron.right").font(.caption)
                                .foregroundStyle(theme.secondary)
                                .accessibilityHidden(true)
                        }
                        .foregroundStyle(theme.primary)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("growth-record")
                    if item.id != rows.first?.id { Divider() }
                }
            }
        }
        .padding(14)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 16))
    }

    private func display(_ value: Double) -> String {
        metric == .weight ? units.formatWeight(kilograms: value) : units.formatLength(centimeters: value)
    }

    private func plotted(_ value: Double) -> Double {
        switch metric {
        case .weight: units == .metric ? value : value / 0.45359237
        case .length, .head: units.lengthValue(fromCentimeters: value)
        }
    }

    private func axisEnd(for latest: Double) -> Double {
        guard latest > 6 else { return 6 }
        let step: Double = latest <= 24 ? 3 : (latest <= 60 ? 6 : 12)
        return (latest / step).rounded(.up) * step
    }
}
