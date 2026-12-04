import SwiftUI
import CoreData
import BabyLogKit

struct ChatDestinationSheet: Identifiable {
    let id = UUID()
    let destination: ChatWriteDestination
}

/// A proposed operation never bypasses the views that own editing, deletion, and data confirmation.
struct ChatOperationSheet: View {
    let destination: ChatWriteDestination
    let baby: Baby
    let language: ResolvedLanguage

    @Environment(\.dismiss) private var dismiss
    @State private var editor: EditorTarget?

    var body: some View {
        NavigationStack {
            Group {
                switch destination {
                case .editRecord, .deleteRecord:
                    ChatExistingRecordPicker(baby: baby, language: language) { event in
                        editor = .edit(event)
                    }
                case .clearRecords:
                    Form { DataClearRecordsEntry(baby: baby, language: language) }
                        .themedList()
                case .importRecords:
                    SettingsView(chatDataMode: .importFile)
                case .exportRecords:
                    SettingsView(chatDataMode: .exportFile(baby))
                case .reminders:
                    RemindersSettingsView()
                case .profile:
                    BabyFormView(baby: baby, embedsNavigation: false) { _ in dismiss() }
                case .homeCards:
                    HomeCardsSettingsView()
                case .settings:
                    SettingsView()
                case .recordCatalog:
                    List(HomeCard.allCases) { card in
                        Button(Copy.card(card, language)) { editor = .card(card) }
                    }
                    .themedList()
                }
            }
            .navigationTitle(Self.title(for: destination, language: language))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(language == .zh ? "关闭" : "Close") { dismiss() }
                }
            }
            .sheet(item: $editor) { target in
                EventEditorView(baby: baby, target: target)
                    .adoptedAppearance()
            }
        }
    }

    static func title(for destination: ChatWriteDestination, language: ResolvedLanguage) -> String {
        let labels: (String, String)
        switch destination {
        case .editRecord: labels = ("选择要修改的记录", "Choose a record to edit")
        case .deleteRecord: labels = ("选择要删除的记录", "Choose a record to delete")
        case .clearRecords: labels = ("选择要清空的数据", "Choose data to clear")
        case .importRecords: labels = ("导入记录", "Import records")
        case .exportRecords: labels = ("导出记录", "Export records")
        case .reminders: labels = ("提醒", "Reminders")
        case .profile: labels = ("宝宝资料", "Baby profile")
        case .homeCards: labels = ("首页记录卡片", "Home record cards")
        case .settings: labels = ("设置", "Settings")
        case .recordCatalog: labels = ("选择记录类型", "Choose a record type")
        }
        return language == .zh ? labels.0 : labels.1
    }
}

private struct ChatExistingRecordPicker: View {
    let language: ResolvedLanguage
    let select: (LogEvent) -> Void
    @FetchRequest private var events: FetchedResults<LogEvent>
    @State private var category: EventKind?

    init(baby: Baby, language: ResolvedLanguage, select: @escaping (LogEvent) -> Void) {
        self.language = language
        self.select = select
        let request = LogEvent.requestAll(baby: baby)
        request.fetchBatchSize = 80
        _events = FetchRequest(fetchRequest: request)
    }

    var body: some View {
        List {
            Picker(language == .zh ? "类型" : "Type", selection: $category) {
                Text(language == .zh ? "全部记录" : "All records").tag(nil as EventKind?)
                ForEach(EventKind.allCases) { kind in
                    Text(UICopy.kind(kind, language)).tag(Optional(kind))
                }
            }
            let selected = events.filter { category == nil || $0.kind == category }
            if selected.isEmpty {
                Text(language == .zh ? "没有记录" : "No records").foregroundStyle(.secondary)
            }
            ForEach(selected, id: \.objectID) { event in
                Button { select(event) } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(UICopy.kind(event.kind, language))
                        if let date = event.startDate {
                            Text(date.formatted(date: .abbreviated, time: .shortened))
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .themedList()
    }
}
