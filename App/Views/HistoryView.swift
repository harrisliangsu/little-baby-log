import SwiftUI
import UIKit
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
    @ObservedObject var baby: Baby
    var isTabActive = true

    @AppStorage(Prefs.historyMode) private var mode: HistoryMode = .dailySummary
    @Environment(\.persistence) private var persistence
    @Environment(\.uiLanguage) private var language
    @Environment(\.scenePhase) private var scenePhase
    @State private var addEntry: EditorTarget?
    @State private var todayAnchor = Calendar.current.startOfDay(for: .now)
    // nil means “today”, not the date on which this tab happened to be created.
    @State private var historicalTimelineDay: Date?
    private var timelineSelection: Binding<Date> {
        Binding(
            get: { historicalTimelineDay ?? todayAnchor },
            set: { historicalTimelineDay = Calendar.current.isDateInToday($0) ? nil : $0 }
        )
    }
    @State private var listQuery = ""
    @State private var listFilter: EventKind?
    @Environment(\.appTheme) private var theme
    @Environment(\.interfaceStyle) private var style
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        // Only the content is replaced: the navigation bar, selector and backdrop stay put.
        VStack(spacing: 0) {
            Picker(UICopy.t(.history, language), selection: $mode) {
                ForEach(HistoryMode.allCases) { section in
                    Text(section.title(language)).tag(section)
                }
            }
            .pickerStyle(.segmented)
            .controlChrome()
            .padding(.horizontal, 16)
            .padding(.vertical, 8)

            Group {
                switch mode {
                case .dailySummary:
                    DailySummaryView(baby: baby, isTabActive: isTabActive && scenePhase == .active, todayAnchor: todayAnchor)
                case .recap:
                    DayRecapView(baby: baby, embedded: true, isTabActive: isTabActive && scenePhase == .active, historyDay: timelineSelection)
                case .list:
                    HistoryListView(baby: baby, filter: $listFilter, query: $listQuery, todayAnchor: todayAnchor)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .background {
            ZStack {
                theme.background
                if style == .liquidGlass, !theme.isNight, !reduceTransparency {
                    LinearGradient(colors: [Color.accentColor.opacity(0.35), Color.purple.opacity(0.25)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                }
            }
            .ignoresSafeArea()
        }
        .navigationTitle(UICopy.t(.history, language))
        .systemBarChrome()
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if persistence.canEdit(baby) {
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
        }
        .sheet(item: $addEntry) { target in
            EventEditorView(baby: baby, target: target)
                .adoptedAppearance()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { refreshTodayAnchor() }
        }
        .onChange(of: isTabActive) { _, active in
            if active { refreshTodayAnchor() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            refreshTodayAnchor()
        }
    }

    private func refreshTodayAnchor() {
        let today = Calendar.current.startOfDay(for: .now)
        if today != todayAnchor { todayAnchor = today }
    }
}

/// Every entry, grouped by day, newest first.
private struct HistoryListView: View {
    @ObservedObject var baby: Baby

    @FetchRequest private var events: FetchedResults<LogEvent>
    @Environment(\.persistence) private var persistence
    @Environment(\.managedObjectContext) private var context
    @Environment(\.appTheme) private var theme
    @Binding var filter: EventKind?
    @Binding var query: String
    let todayAnchor: Date
    @State private var editor: EditorTarget?
    @State private var nursing: NursingSheetItem?
    @State private var deleteFailed = false

    private var canEditBaby: Bool { persistence.canEdit(baby) }

    init(baby: Baby, filter: Binding<EventKind?>, query: Binding<String>, todayAnchor: Date) {
        _baby = ObservedObject(wrappedValue: baby)
        _filter = filter
        _query = query
        self.todayAnchor = todayAnchor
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
        VStack(spacing: 0) {
            searchControls
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            recordsList(groups)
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

    private func recordsList(_ groups: [DayGroup]) -> some View {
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
                            if canEditBaby {
                                Button(role: .destructive) {
                                    delete(event)
                                } label: {
                                    Label(UICopy.t(.delete, language), systemImage: "trash")
                                }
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
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .contentMargins(.top, 0, for: .scrollContent)
    }

    private var searchControls: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(theme.secondary)
                    .accessibilityHidden(true)
                TextField(language == .zh ? "搜索类型、名称或备注" : "Search types, names, or notes", text: $query)
                    .accessibilityIdentifier("history-search")
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(theme.secondary)
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel(language == .zh ? "清除搜索" : "Clear search")
                }
            }
            .padding(.leading, 12)
            .frame(minHeight: 44)
            .background(theme.surface, in: RoundedRectangle(cornerRadius: 12))
            filterMenu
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
                .font(.title3)
                .frame(width: 44, height: 44)
                .background(theme.surface, in: RoundedRectangle(cornerRadius: 12))
        }
        .accessibilityLabel(UICopy.t(.filter, language))
        .accessibilityValue(filter.map { UICopy.kind($0, language) } ?? UICopy.t(.everything, language))
        .accessibilityIdentifier("history-filter")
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
        guard canEditBaby else { return }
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
