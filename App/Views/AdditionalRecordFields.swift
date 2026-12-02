import SwiftUI
import CoreData
import BabyLogKit

/// The supplementary record composer. The parent owns Save, Cancel and deletion.
struct AdditionalRecordFields: View {
    @Binding var draft: EventDraft
    let baby: Baby
    let editEnd: () -> Void
    let editNote: () -> Void
    let editVaccine: () -> Void

    @Environment(\.managedObjectContext) private var context
    @Environment(\.uiLanguage) private var language
    @AppStorage(Prefs.volumeUnit) private var volumeUnit: VolumeUnit = Prefs.defaultVolumeUnit
    @AppStorage("recordTemperatureUnit") private var temperatureUnit: TemperatureUnit = .celsius
    @State private var recentNames: [String] = []

    private enum TemperatureUnit: String {
        case celsius, fahrenheit

        func display(_ celsius: Double) -> Double {
            guard celsius != 0 else { return 0 }
            return self == .celsius ? celsius : celsius * 9 / 5 + 32
        }

        func storedCelsius(_ displayed: Double) -> Double {
            guard displayed != 0 else { return 0 }
            return self == .celsius ? displayed : (displayed - 32) * 5 / 9
        }
    }

    private enum ActivityMode: String {
        case manual, timer
    }

    var body: some View {
        Group {
            if draft.kind == .bath || draft.kind == .outing {
                activityTiming
            } else if draft.kind == .custom {
                TimeValueRow(title: UICopy.t(.start, language), date: $draft.startDate)
                RecordEndTimeRow(end: draft.endDate, identifier: "extra-add-end", onTap: editEnd)
            } else {
                TimeValueRow(title: UICopy.t(.time, language), date: $draft.startDate)
            }

            switch draft.kind {
            case .temperature:
                temperatureFields
            case .water:
                waterFields
            case .supplement:
                namedFields
            case .vaccine:
                vaccineChoice
            case .custom:
                nameField(copy("名称", "Name"))
            case .bath, .outing:
                nameField(copy("名称（选填）", "Name (optional)"))
            default:
                EmptyView()
            }

            let label = draft.kind == .memo
                ? copy("内容", "Memo")
                : draft.kind == .custom
                    ? copy("内容或数值（选填）", "Details or value (optional)")
                    : copy("备注（选填）", "Notes (optional)")
            if draft.kind == .memo || draft.kind == .custom {
                TextField(label, text: $draft.notes, axis: .vertical)
                    .lineLimit(draft.kind == .memo ? 4...10 : 2...6)
                    .accessibilityIdentifier("extra-notes")
            } else {
                Button(action: editNote) {
                    HStack {
                        Label(draft.notes.isEmpty ? copy("添加备注", "Add note") : copy("备注", "Note"),
                              systemImage: "text.bubble")
                        Spacer()
                        if !draft.notes.isEmpty {
                            Text(draft.notes).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("extra-notes-button")
            }
        }
    }

    @ViewBuilder
    private var temperatureFields: some View {
        Picker(copy("温度单位", "Temperature unit"), selection: $temperatureUnit) {
            Text("°C").tag(TemperatureUnit.celsius)
            Text("°F").tag(TemperatureUnit.fahrenheit)
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("extra-temp-unit")

        RecordQuantityRow(
            title: copy("体温", "Temperature"),
            unit: temperatureUnit == .celsius ? "°C" : "°F",
            value: Binding(
                get: { temperatureUnit.display(draft.temperatureC) },
                set: { draft.temperatureC = temperatureUnit.storedCelsius($0) }
            ),
            digits: 2,
            identifier: "extra-temperature"
        )
        .id(temperatureUnit)
    }

    @ViewBuilder
    private var waterFields: some View {
        RecordQuantityRow(
            title: copy("水量", "Water amount"),
            unit: volumeUnit.symbol,
            value: Binding(
                get: { volumeUnit.value(fromMilliliters: draft.amountML) },
                set: { draft.amountML = volumeUnit.milliliters(from: $0) }
            ),
            digits: volumeUnit == .ounces ? 1 : 0,
            identifier: "extra-water",
            step: volumeUnit == .ounces ? 0.5 : 10,
            decreaseLabel: copy("减少水量", "Decrease water amount"),
            increaseLabel: copy("增加水量", "Increase water amount")
        )
        .id(volumeUnit)
    }

    @ViewBuilder
    private var namedFields: some View {
        nameField(copy("营养品名称", "Supplement name"))
            .task(id: draft.kind) { fetchRecentNames() }

        if !recentNames.isEmpty {
            Menu {
                ForEach(recentNames, id: \.self) { name in
                    Button(name) { draft.activityName = name }
                }
            } label: {
                Label(copy("最近使用的名称", "Recent names"), systemImage: "clock.arrow.circlepath")
            }
            .accessibilityIdentifier("extra-recent-names")
        }
    }

    private var vaccineChoice: some View {
        Button(action: editVaccine) {
            HStack {
                Text(draft.activityName.isEmpty
                     ? copy("选择疫苗和剂次", "Choose vaccine and dose")
                     : VaccineRecordChoices.label(name: draft.activityName, doseID: draft.vaccineDoseID, language: language))
                    .foregroundStyle(.primary)
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("record-vaccine-select")
    }

    private func nameField(_ title: String) -> some View {
        TextField(title, text: $draft.activityName)
            .textInputAutocapitalization(.words)
            .accessibilityIdentifier("extra-activity-name")
    }

    @ViewBuilder
    private var activityTiming: some View {
        Picker(copy("记录方式", "Entry mode"), selection: activityMode) {
            Text(copy("手动记录", "Manual")).tag(ActivityMode.manual)
            Text(copy("计时", "Timer")).tag(ActivityMode.timer)
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("extra-timing-mode")

        TimeValueRow(title: UICopy.t(.start, language), date: activityStart)
        if !draft.isRunning {
            RecordEndTimeRow(end: draft.endDate == draft.startDate ? nil : draft.endDate,
                             identifier: "extra-add-end", onTap: editEnd)
        }
    }

    private var activityMode: Binding<ActivityMode> {
        Binding(
            get: { draft.isRunning ? .timer : .manual },
            set: { mode in
                switch mode {
                case .timer:
                    draft.endDate = nil
                case .manual:
                    if draft.endDate == nil { draft.endDate = draft.startDate }
                }
            }
        )
    }

    private var activityStart: Binding<Date> {
        Binding(
            get: { draft.startDate },
            set: { start in
                let hadNoEnd = draft.endDate == draft.startDate
                draft.startDate = start
                // Equal timestamps represent an untimed manual record.
                if hadNoEnd { draft.endDate = start }
            }
        )
    }

    private func fetchRecentNames() {
        recentNames = []
        guard draft.kind == .supplement || draft.kind == .vaccine else { return }
        let request = LogEvent.requestAll(baby: baby, kinds: [draft.kind])
        request.fetchLimit = 80
        let events = (try? context.fetch(request)) ?? []
        var seen: Set<String> = []
        for event in events {
            let name = EventDraft(event: event).activityName.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            guard !name.isEmpty, seen.insert(key).inserted else { continue }
            recentNames.append(name)
            if recentNames.count == 8 { break }
        }
    }

    private func copy(_ chinese: String, _ english: String) -> String {
        language == .zh ? chinese : english
    }
}

/// Updates the draft as the user types. Tapping +/- while the keyboard is open updates
/// the visible value immediately, and a unit switch never writes a rounded value back.
private struct RecordQuantityRow: View {
    let title: String
    let unit: String
    @Binding var value: Double
    let digits: Int
    let identifier: String
    var step: Double? = nil
    var decreaseLabel = ""
    var increaseLabel = ""

    @State private var text: String?
    @FocusState private var focused: Bool
    @Environment(\.locale) private var locale

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.subheadline)
            HStack(spacing: 8) {
                if let step {
                    stepButton("minus", title: decreaseLabel, delta: -step, suffix: "decrease")
                }
                TextField("0", text: textBinding)
                    .keyboardType(digits == 0 ? .numberPad : .decimalPad)
                    .multilineTextAlignment(.trailing)
                    .font(.title3.weight(.medium))
                    .focused($focused)
                    .accessibilityLabel(title)
                    .accessibilityIdentifier(identifier)
                Text(unit)
                    .foregroundStyle(.secondary)
                if let step {
                    stepButton("plus", title: increaseLabel, delta: step, suffix: "increase")
                }
            }
        }
        .onChange(of: focused) { _, isFocused in
            if !isFocused { text = nil }
        }
    }

    private var textBinding: Binding<String> {
        Binding(
            get: { text ?? display(value) },
            set: { input in
                let input = input.trimmingCharacters(in: .whitespacesAndNewlines)
                if input.isEmpty {
                    text = ""
                    value = 0
                    return
                }
                let separator = locale.decimalSeparator ?? "."
                let normalized = input.replacingOccurrences(of: separator, with: ".")
                guard normalized.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == ".") }),
                      normalized.filter({ $0 == "." }).count <= 1 else { return }
                let parts = normalized.split(separator: ".", omittingEmptySubsequences: false)
                guard parts.count == 1 || (digits > 0 && parts[1].count <= digits) else { return }
                if let parsed = Double(normalized), parsed.isFinite {
                    value = parsed
                } else if normalized != "." {
                    return
                }
                text = input
            }
        )
    }

    private func stepButton(_ symbol: String, title: String, delta: Double, suffix: String) -> some View {
        Button {
            let next = max(0, value + delta)
            value = next
            text = display(next)
        } label: {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(title)
        .accessibilityIdentifier("\(identifier)-\(suffix)")
    }

    private func display(_ value: Double) -> String {
        guard value > 0, value.isFinite else { return "" }
        return value.formatted(.number.grouping(.never).precision(.fractionLength(0...digits)).locale(locale))
    }
}
