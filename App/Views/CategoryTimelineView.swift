import SwiftUI
import CoreData
import BabyLogKit

/// One category's records. Filters use the phone's calendar, so a late-night entry stays on that local day.
struct CategoryTimelineView: View {
    @ObservedObject var baby: Baby
    let card: HomeCard

    @Environment(\.managedObjectContext) private var context
    @Environment(\.persistence) private var persistence
    @Environment(\.appTheme) private var theme
    @AppStorage(AppLanguage.storageKey) private var languageRaw = AppLanguage.storedDefault.rawValue
    @AppStorage(Prefs.volumeUnit) private var volumeUnit: VolumeUnit = Prefs.defaultVolumeUnit
    @AppStorage(Prefs.unitSystem) private var unitSystem: UnitSystem = Prefs.defaultUnitSystem
    @FetchRequest private var events: FetchedResults<LogEvent>

    @State private var range: TimelineChoice = .today
    @State private var pickedDay = Date()
    @State private var editor: EditorTarget?
    @State private var nursing: NursingSheetItem?
    @AppStorage(AIPreferences.enabledKey) private var aiEnabled = false
    @State private var showSummary = false
    @State private var summaryOpenID: String?
    @State private var deleteFailed = false

    init(baby: Baby, card: HomeCard) {
        _baby = ObservedObject(wrappedValue: baby)
        self.card = card
        _events = FetchRequest(fetchRequest: LogEvent.requestAll(baby: baby))
    }

    private var language: ResolvedLanguage {
        (AppLanguage(rawValue: languageRaw) ?? .zhHans).resolved()
    }

    private var window: TimelineRange {
        switch range {
        case .today: return .today
        case .yesterday: return .yesterday
        case .last7: return .last7Days
        case .all: return .all
        case .pick: return .day(pickedDay)
        }
    }

    private var rows: [LogEvent] {
        let calendar = Calendar.current
        let now = Date()
        return events.filter { event in
            guard HomeCardMatch.matches(event, card: card), let start = event.startDate else { return false }
            return window.contains(start, now: now, calendar: calendar)
        }
    }

    var body: some View {
        List {
            Section {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        rangePill(.today, Copy.today(language))
                        rangePill(.yesterday, Copy.yesterday(language))
                        rangePill(.last7, Copy.last7(language))
                        rangePill(.all, Copy.all(language))
                        rangePill(.pick, Copy.pickDate(language))
                    }
                    .padding(.vertical, 2)
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                if range == .pick {
                    DatePicker(Copy.pickDate(language), selection: $pickedDay, displayedComponents: .date)
                }
                Text(totalLine)
                    .font(.headline)
                    .accessibilityIdentifier("timeline-total")
                if aiEnabled, AIRuntime.access().maySend, !rows.isEmpty {
                    Button(language == .zh ? "总结" : "Summarize") {
                        guard AIRuntime.access().maySend else { return }
                        showSummary = true
                    }
                }
            }
            .themedSection()

            if rows.isEmpty {
                Section {
                    Text(Copy.noRecords(language))
                        .foregroundStyle(theme.secondary)
                        .accessibilityIdentifier("timeline-empty")
                }
                .themedSection()
            } else {
                Section {
                    ForEach(rows, id: \.objectID) { event in
                        Button {
                            open(event)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(timeLine(event))
                                if !detail(event).isEmpty {
                                    Text(detail(event))
                                        .font(.subheadline)
                                        .foregroundStyle(theme.secondary)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    .onDelete(perform: persistence.canEdit(baby) ? delete : nil)
                }
                .themedSection()
            }
        }
        .themedList()
        .navigationTitle(Copy.card(card, language))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editor) { target in
            EventEditorView(baby: baby, target: target)
                .adoptedAppearance()
        }
        .sheet(item: $nursing) { item in
            BreastTimerView(event: item.event, suggestedSide: item.suggestedSide)
                .adoptedAppearance()
        }
        .sheet(isPresented: $showSummary, onDismiss: openSummaryEvent) {
            RangeSummarySheet(total: totalLine, facts: facts, names: [baby.displayName], onOpen: { id in
                summaryOpenID = id
                showSummary = false
            })
            .adoptedAppearance()
        }
        .alert(language == .zh ? "未能删除记录" : "Couldn’t delete the record", isPresented: $deleteFailed) {
            Button(UICopy.t(.done, language), role: .cancel) {}
        }
    }

    private func rangePill(_ choice: TimelineChoice, _ title: String) -> some View {
        let selected = range == choice
        return Button {
            range = choice
        } label: {
            Text(title)
                .font(.subheadline.weight(selected ? .semibold : .regular))
                .foregroundStyle(selected ? theme.onColor : theme.primaryText)
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .background(selected ? theme.accent : theme.surface, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func open(_ event: LogEvent) {
        if event.kind == .breastfeed, event.isRunning {
            nursing = NursingSheetItem(event: event, suggestedSide: nil)
        } else {
            editor = .edit(event)
        }
    }

    private func openSummaryEvent() {
        guard let id = summaryOpenID else { return }
        summaryOpenID = nil
        if let event = rows.first(where: { $0.uuid?.uuidString == id }) {
            open(event)
        }
    }

    private var facts: [SummaryFact] {
        rows.compactMap { event in
            guard let id = event.uuid?.uuidString else { return nil }
            return SummaryFact(id: id, line: "\(timeLine(event)) \(detail(event))")
        }
    }

    private var totalLine: String {
        let count = rows.count
        switch card {
        case .formula, .breastBottle, .water:
            let ml = rows.reduce(0) { $0 + $1.amountML }
            return "\(Copy.count(count, language)) · \(volume(ml))"
        case .breast:
            let seconds = rows.reduce(0) { $0 + $1.totalBreastSeconds(at: $1.endDate ?? .now) }
            return "\(Copy.count(count, language)) · \(Copy.duration(seconds, language))"
        default:
            return Copy.count(count, language)
        }
    }

    private func timeLine(_ event: LogEvent) -> String {
        let start = event.startDate ?? .now
        let clock = start.formatted(date: .abbreviated, time: .shortened)
        if let end = event.endDate, event.kind.hasDuration, end > start {
            return "\(clock) – \(end.formatted(date: .omitted, time: .shortened))"
        }
        return clock
    }

    private func detail(_ event: LogEvent) -> String {
        switch card {
        case .formula, .breastBottle, .water:
            return volume(event.amountML)
        case .breast:
            return Copy.duration(event.totalBreastSeconds(at: event.endDate ?? .now), language)
        case .wet, .dirty, .diaperChange:
            guard let kind = event.diaperKind else { return "" }
            let label = UICopy.diaper(kind, language)
            return [label, event.stoolDetail.localizedSummary(language)].compactMap { $0 }.joined(separator: " · ")
        case .sleep:
            guard let start = event.startDate, let end = event.endDate else { return Copy.sleeping(language) }
            return Copy.duration(end.timeIntervalSince(start), language)
        case .memo:
            return event.notes ?? ""
        default:
            return EventDescriber(volumeUnit: volumeUnit, unitSystem: unitSystem)
                .summary(for: event, language: language)
        }
    }

    private func volume(_ milliliters: Double) -> String {
        volumeUnit.format(milliliters: milliliters, locale: Locale(identifier: language == .zh ? "zh_CN" : "en_US"))
    }

    private func delete(_ offsets: IndexSet) {
        guard persistence.canEdit(baby) else { return }
        let visible = rows
        do {
            try WetDiaperLink.deleteRecords(offsets.map { visible[$0].objectID }, in: context)
        } catch {
            deleteFailed = true
        }
    }
}

private enum TimelineChoice: Hashable {
    case today, yesterday, last7, all, pick
}
