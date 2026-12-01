import SwiftUI
import CoreData
import BabyLogKit

/// Daily overview first, with the hour-by-hour recap and complete list on demand.
enum HistoryMode: String, CaseIterable, Identifiable {
    case dailySummary, recap, list

    var id: String { rawValue }

    func title(_ language: ResolvedLanguage) -> String {
        switch self {
        case .dailySummary: return language == .zh ? "每日汇总" : "Daily summary"
        case .recap: return language == .zh ? "时间线" : "Timeline"
        case .list: return language == .zh ? "全部记录" : "All records"
        }
    }
}

/// History modes are remembered, with daily summary as the default.
struct HistoryView: View {
    let baby: Baby

    @AppStorage(Prefs.historyMode) private var mode: HistoryMode = .dailySummary
    @Environment(\.uiLanguage) private var language
    @State private var addEntry: EditorTarget?

    var body: some View {
        Group {
            switch mode {
            case .dailySummary:
                DailySummaryView(baby: baby)
            case .recap:
                DayRecapView(baby: baby, embedded: true)
            case .list:
                HistoryListView(baby: baby)
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            Picker(UICopy.t(.filter, language), selection: $mode) {
                ForEach(HistoryMode.allCases) { mode in
                    Text(mode.title(language)).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .controlChrome()
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .navigationTitle(UICopy.t(.history, language))
        .systemBarChrome()
        .navigationBarTitleDisplayMode(mode == .recap ? .inline : .large)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    ForEach(EventKind.allCases) { kind in
                        Button {
                            addEntry = .new(kind)
                        } label: {
                            Label(UICopy.kind(kind, language), systemImage: kind.symbolName)
                        }
                    }
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel(language == .zh ? "补记一条" : "Log a past entry")
                .accessibilityIdentifier("history-add-record")
            }
        }
        .sheet(item: $addEntry) { target in
            EventEditorView(baby: baby, target: target)
                .adoptedAppearance()
        }
    }
}

/// Every entry, grouped by day, newest first.
private struct HistoryListView: View {
    let baby: Baby

    @FetchRequest private var events: FetchedResults<LogEvent>
    @Environment(\.managedObjectContext) private var context
    @Environment(\.appTheme) private var theme
    @State private var filter: EventKind?
    @State private var query = ""
    @State private var editor: EditorTarget?
    @State private var nursing: NursingSheetItem?
    @State private var deleteFailed = false

    init(baby: Baby) {
        self.baby = baby
        _events = FetchRequest(fetchRequest: LogEvent.requestAll(baby: baby))
    }

    private struct DayGroup: Identifiable {
        let day: Date
        /// Events shown under this day (after the kind filter).
        let rows: [LogEvent]
        var id: Date { day }
    }

    private func makeGroups() -> [DayGroup] {
        let calendar = Calendar.current
        let terms = query.split(whereSeparator: \.isWhitespace).map(String.init)
        let rows = events.filter { event in
            (filter == nil || event.kind == filter) && (terms.isEmpty || matches(event, terms: terms))
        }
        let byDay = Dictionary(grouping: rows) { event in
            calendar.startOfDay(for: event.startDate ?? .distantPast)
        }
        return byDay.keys.sorted(by: >).compactMap { day in
            byDay[day].map { DayGroup(day: day, rows: $0) }
        }
    }

    private func matches(_ event: LogEvent, terms: [String]) -> Bool {
        var fields = [UICopy.kind(event.kind, language), event.notes ?? ""]
        switch event.kind {
        case .bottle:
            if let content = event.bottleContent { fields.append(UICopy.bottle(content, language)) }
        case .diaper:
            if let kind = event.diaperKind { fields.append(UICopy.diaper(kind, language)) }
            if let detail = event.stoolDetail.localizedSummary(language) { fields.append(detail) }
        case .solids:
            fields.append(event.foodName ?? "")
        case .medicine:
            fields.append(event.medicineName ?? "")
            fields.append(event.dose ?? "")
        case .supplement, .vaccine, .bath, .outing, .custom:
            fields.append(event.activityName)
        default:
            break
        }
        return terms.allSatisfy { term in fields.contains { $0.localizedStandardContains(term) } }
    }

    var body: some View {
        let groups = makeGroups()
        List {
            if groups.isEmpty {
                ContentUnavailableView {
                    Label(emptyTitle, systemImage: "clock")
                } description: {
                    Text(emptyMessage)
                }
                .listRowBackground(Color.clear)
                .foregroundStyle(theme.secondary)
            }
            ForEach(groups) { group in
                Section {
                    ForEach(group.rows, id: \.objectID) { event in
                        Button {
                            open(event)
                        } label: {
                            EventRow(event: event)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("history-entry")
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button(role: .destructive) {
                                delete(event)
                            } label: {
                                Label(UICopy.t(.delete, language), systemImage: "trash")
                            }
                        }
                    }
                } header: {
                    Text(dateTitle(group.day))
                        .font(.headline)
                        .foregroundStyle(theme.primary)
                        .textCase(nil)
                }
                .themedSection()
            }
        }
        .themedList()
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: Text(language == .zh ? "搜索类型、名称或备注" : "Search types, names, or notes"))
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                filterMenu
            }
        }
        .sheet(item: $editor) { target in
            EventEditorView(baby: baby, target: target)
                .adoptedAppearance()
        }
        .sheet(item: $nursing) { item in
            BreastTimerView(event: item.event, suggestedSide: item.suggestedSide)
                .adoptedAppearance()
        }
        .alert(language == .zh ? "未能删除记录" : "Couldn’t delete the record", isPresented: $deleteFailed) {
            Button(UICopy.t(.done, language), role: .cancel) {}
        }
    }

    @Environment(\.uiLanguage) private var language

    private var emptyTitle: String {
        if filter != nil || !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return language == .zh ? "没有匹配的记录" : "No matching records"
        }
        return UICopy.t(.noEntries, language)
    }

    private var emptyMessage: String {
        if let filter {
            return UICopy.kind(filter, language)
        }
        return ""
    }

    private var filterMenu: some View {
        Menu {
            Picker(UICopy.t(.filter, language), selection: $filter) {
                Text(UICopy.t(.everything, language)).tag(EventKind?.none)
                ForEach(EventKind.allCases) { kind in
                    Text(UICopy.kind(kind, language)).tag(Optional(kind))
                }
            }
        } label: {
            Image(systemName: filter == nil
                ? "line.3.horizontal.decrease.circle"
                : "line.3.horizontal.decrease.circle.fill")
        }
        .accessibilityLabel(UICopy.t(.filter, language))
    }

    private func dateTitle(_ day: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(day) { return Copy.today(language) }
        if calendar.isDateInYesterday(day) { return Copy.yesterday(language) }
        return day.formatted(.dateTime.year().month(.abbreviated).day().weekday(.abbreviated)
            .locale(Locale(identifier: language == .zh ? "zh-Hans" : "en")))
    }

    private func open(_ event: LogEvent) {
        if event.kind == .breastfeed && event.isRunning {
            nursing = NursingSheetItem(event: event, suggestedSide: nil)
        } else {
            editor = .edit(event)
        }
    }

    private func delete(_ event: LogEvent) {
        do {
            try WetDiaperLink.deleteRecords([event.objectID], in: context)
        } catch {
            deleteFailed = true
        }
    }
}

#Preview {
    NavigationStack {
        HistoryView(baby: PreviewData.baby)
    }
    .previewEnvironment()
}
