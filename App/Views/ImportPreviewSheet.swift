import SwiftUI
import CoreData
import BabyLogKit

struct ImportRequest: Identifiable {
    let id = UUID()
    let file: ImportFile
    let source: Data
}

/// Preview for a schema-1 file. Nothing is written until the person confirms.
struct ImportPreviewSheet: View {
    @State private var file: ImportFile
    let source: Data
    var allowsModel: Bool
    var onCommitted: (UUID) -> Void

    init(file: ImportFile, source: Data, allowsModel: Bool = false, onCommitted: @escaping (UUID) -> Void) {
        _file = State(initialValue: file)
        self.source = source
        self.allowsModel = allowsModel
        self.onCommitted = onCommitted
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.managedObjectContext) private var context
    @FetchRequest(fetchRequest: Baby.lblAllByCreation()) private var babies: FetchedResults<Baby>
    @AppStorage(AppLanguage.storageKey) private var languageRaw = AppLanguage.storedDefault.rawValue
    @State private var assign: [String: UUID] = [:]
    @State private var errorText: String?
    @State private var showMappingChat = false
    @State private var mappingText = ""
    @State private var includeCandidates: Set<Int> = []
    @State private var plan: [PlannedImport] = []
    @State private var eventSnapshot: [KnownEvent] = []
    @State private var summary: ImportMergePreview?

    private var language: ResolvedLanguage {
        (AppLanguage(rawValue: languageRaw) ?? .zhHans).resolved()
    }

    private var knownBabies: [KnownBaby] {
        babies.compactMap { baby in
            guard let id = baby.uuid else { return nil }
            return KnownBaby(id: id, name: baby.displayName)
        }
    }

    private func loadKnownEvents() throws -> [KnownEvent] {
        let possible = StandardImporter.plan(file: file, babies: knownBabies, events: [], assign: assign)
        return try ImportCommit.knownEvents(for: Set(possible.compactMap(\.babyID)), in: context)
    }

    private func rebuildPlan() {
        plan = StandardImporter.plan(file: file, babies: knownBabies, events: eventSnapshot,
                                     assign: assign, includeCandidates: includeCandidates)
        summary = ImportMergePreview(file: file, plan: plan)
    }

    private func refreshSnapshot() {
        do {
            eventSnapshot = try loadKnownEvents()
            errorText = nil
            rebuildPlan()
        } catch {
            plan = []
            summary = nil
            errorText = error.localizedDescription
        }
    }

    var body: some View {
        NavigationStack {
            List {
                let counts = summary?.actions ?? [:]
                if !file.fileProblems.isEmpty {
                    Section {
                        ForEach(file.fileProblems.indices, id: \.self) { index in
                            Text(label(file.fileProblems[index]))
                        }
                    } header: {
                        Text(language == .zh ? "文件不能导入" : "This file cannot be imported")
                    }
                    .themedSection()
                }
                if let summary {
                    Section {
                        LabeledContent(language == .zh ? "新增记录" : "New records", value: "\(counts[.insert, default: 0])")
                            .font(.headline).accessibilityIdentifier("import-preview-new")
                        statusRow(.skipIdempotent, zh: "已存在", en: "Already present", counts: counts)
                        statusRow(.skipCandidate, zh: "疑似重复", en: "Possible duplicates", counts: counts)
                        statusRow(.unmappedBaby, zh: "未匹配宝宝", en: "Unmatched baby", counts: counts)
                        statusRow(.blocked, zh: "无效记录", en: "Invalid records", counts: counts)
                        statusRow(.hold, zh: "不支持导入", en: "Unsupported", counts: counts)
                    } header: {
                        Text(language == .zh ? "增量合并" : "Add new records")
                    } footer: {
                        Text(language == .zh ? "只添加新记录，不覆盖或删除已有记录。" : "Existing records will not be replaced or deleted.")
                    }
                    .themedSection()
                    ForEach(babies, id: \.objectID) { baby in
                        if let id = baby.uuid, let target = summary.targets[id] {
                            targetSection(baby, target: target)
                        }
                    }
                }
                let missing = Set(plan.filter { $0.action == .unmappedBaby }.map(\.line))
                if !missing.isEmpty || !assign.isEmpty {
                    Section {
                        ForEach(assignmentRows(missing)) { row in
                            Picker(sourceName(row.field), selection: assignment(StandardImporter.assignmentKey(row.field))) {
                                Text(language == .zh ? "先不导入" : "Skip for now").tag(Optional<UUID>.none)
                                ForEach(babies, id: \.objectID) { baby in
                                    if let id = baby.uuid {
                                        let birthday = baby.birthDate?.formatted(date: .abbreviated, time: .omitted)
                                        let title = birthday.map { "\(baby.displayName) · \($0)" } ?? baby.displayName
                                        Text(title).tag(Optional(id))
                                    }
                                }
                            }
                        }
                    } header: {
                        Text(language == .zh ? "对应宝宝" : "Baby")
                    }
                    .themedSection()
                }
                let candidates = Set(plan.filter { $0.action == .skipCandidate }.map(\.line)).union(includeCandidates)
                if !candidates.isEmpty {
                    Section {
                        ForEach(file.rows.filter { candidates.contains($0.line) }) { row in
                            Toggle(isOn: Binding(
                                get: { includeCandidates.contains(row.line) },
                                set: { include in
                                    if include { includeCandidates.insert(row.line) }
                                    else { includeCandidates.remove(row.line) }
                                }
                            )) {
                                VStack(alignment: .leading) {
                                    Text(language == .zh ? "仍导入第 \(row.line) 行" : "Import line \(row.line) anyway")
                                    Text([row.field.babyName, row.field.kind.map { UICopy.kind($0, language) } ?? "",
                                          row.field.start?.formatted(date: .abbreviated, time: .shortened) ?? ""]
                                        .filter { !$0.isEmpty }.joined(separator: " · "))
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    } header: {
                        Text(language == .zh ? "复核可能重复的记录" : "Review possible duplicates")
                    }
                    .themedSection()
                }
                let noticedRows = file.rows.filter { !$0.notices.isEmpty }
                if !noticedRows.isEmpty {
                    Section {
                        ForEach(noticedRows) { row in
                            Text(row.notices.joined(separator: " "))
                                .font(.footnote)
                        }
                    }
                    .themedSection()
                }
                let blockedItems = plan.filter { $0.action == .blocked }
                if !blockedItems.isEmpty {
                    Section {
                        ForEach(blockedItems, id: \.line) { item in
                            Text(language == .zh ? "第 \(item.line) 行" : "Line \(item.line)")
                            ForEach(item.problems.indices, id: \.self) { index in
                                Text(label(item.problems[index]))
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .themedSection()
                }
                if allowsModel, AIRuntime.access().maySend {
                    Section {
                        Button(language == .zh ? "看列名" : "Columns") {
                            guard AIRuntime.access().maySend else { return }
                            showMappingChat = true
                        }
                        if !mappingText.isEmpty {
                            Text(mappingText).font(.footnote)
                        }
                    }
                    .themedSection()
                }
                if let errorText {
                    Section {
                        Text(errorText).foregroundStyle(.red)
                    }
                    .themedSection()
                }
            }
            .themedList()
            .onAppear { refreshSnapshot() }
            .onChange(of: assign) { _, _ in
                includeCandidates = []
                refreshSnapshot()
            }
            .onChange(of: includeCandidates) { _, _ in rebuildPlan() }
            .onChange(of: file) { _, _ in
                includeCandidates = []
                refreshSnapshot()
            }
            .navigationTitle(language == .zh ? "导入预览" : "Import preview")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $showMappingChat) {
                if let baby = babies.first {
                    AIChatView(baby: baby, mapping: mappingPreview, onMapping: { columns in
                        mappingText = columns.map { "\($0.source) → \($0.target ?? "—")" }.joined(separator: "\n")
                        if let table = StandardImporter.rawTable(data: source) {
                            let rebuilt = StandardImporter.schemaCSV(headers: table.headers, rows: table.rows, mappings: columns)
                            file = StandardImporter.parse(data: rebuilt)
                        }
                    })
                    .adoptedAppearance()
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(language == .zh ? "取消" : "Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(language == .zh ? "确认合并" : "Merge") { commit() }
                        .accessibilityIdentifier("import-confirm-merge")
                        .disabled(plan.allSatisfy { $0.action != .insert } || !file.fileProblems.isEmpty)
                }
            }
        }
    }

    @ViewBuilder private func statusRow(_ action: ImportAction, zh: String, en: String, counts: [ImportAction: Int]) -> some View {
        if let count = counts[action], count > 0 {
            LabeledContent(language == .zh ? zh : en, value: "\(count)")
        }
    }

    private func targetSection(_ baby: Baby, target: ImportMergePreview.Target) -> some View {
        Section {
            if let range = target.dateRange {
                let first = range.lowerBound.formatted(date: .abbreviated, time: .omitted)
                let last = range.upperBound.formatted(date: .abbreviated, time: .omitted)
                LabeledContent(language == .zh ? "记录日期" : "Dates", value: first == last ? first : "\(first) – \(last)")
            }
            ForEach(EventKind.allCases) { kind in
                if let count = target.byKind[kind] {
                    LabeledContent(UICopy.kind(kind, language), value: "\(count)")
                }
            }
        } header: {
            Text("\(baby.displayName) · \(target.count)")
        }
        .themedSection()
    }

    private func assignmentRows(_ missing: Set<Int>) -> [ImportRow] {
        var seen = Set<String>()
        return file.rows.filter { row in
            let key = StandardImporter.assignmentKey(row.field)
            return (missing.contains(row.line) || assign[key] != nil) && seen.insert(key).inserted
        }
    }

    private func sourceName(_ field: ImportField) -> String {
        let name = field.babyName.isEmpty ? (language == .zh ? "未命名" : "Unnamed") : field.babyName
        return field.babyId.map { "\(name) · \($0.uuidString.prefix(8))" } ?? name
    }

    private func assignment(_ key: String) -> Binding<UUID?> {
        Binding(
            get: { assign[key] },
            set: { assign[key] = $0 }
        )
    }

    private var mappingPreview: AISendPreview {
        let names = file.rows.map(\.field.babyName)
        let rows = file.rows.prefix(8).map { row in
            [row.field.kind?.rawValue ?? "", row.field.notes.isEmpty ? "" : "[text]"]
        }
        let sample = AIRedactor.mappingSample(headers: ["kind", "notes"], rows: rows, babyNames: names)
        let text = "Return json. columns is an array of {source, target}. target is a standard column or null.\n" + sample.text
        return AISendPreview(provider: AIPreferences.provider, task: .columnMapping, userText: text, removedBabyNames: sample.removedNames)
    }

    private func commit() {
        var map: [UUID: Baby] = [:]
        for baby in babies {
            if let id = baby.uuid { map[id] = baby }
        }
        do {
            let result = try ImportCommit.apply(file: file, plan: plan, babies: map, in: context,
                                                assign: assign, includeCandidates: includeCandidates)
            onCommitted(result.batchID)
            dismiss()
        } catch ImportMergeError.previewChanged {
            refreshSnapshot()
            errorText = language == .zh ? "已有记录发生变化，请重新核对预览。" : "Records changed. Review the updated preview."
        } catch {
            errorText = error.localizedDescription
        }
    }

    private func label(_ problem: ImportProblem) -> String {
        switch problem {
        case .badEncoding: return language == .zh ? "不是 UTF-8" : "Not UTF-8"
        case .unsupportedVersion: return language == .zh ? "不是 littlebabylog.import 版本 1" : "Not littlebabylog.import version 1"
        case .missingHeader: return language == .zh ? "表头对不上标准列" : "The header is not the standard columns"
        case .badDate: return language == .zh ? "日期缺少时区偏移" : "A date is missing its time-zone offset"
        case .missingStart: return language == .zh ? "没有开始时间" : "Missing start"
        case .endBeforeStart: return language == .zh ? "结束早于开始" : "End is before start"
        case .unknownKind(let value): return language == .zh ? "不认识的类型 \(value)" : "Unknown type \(value)"
        case .unknownUnit(let value): return language == .zh ? "不认识的单位 \(value)" : "Unknown unit \(value)"
        case .unknownValue(let value): return language == .zh ? "不认识的取值 \(value)" : "Unknown value \(value)"
        case .missingDiaper: return language == .zh ? "没有尿布类型" : "Missing diaper type"
        case .missingAmount: return language == .zh ? "没有奶量" : "Missing amount"
        case .amountNeedsReview: return language == .zh ? "奶量需要再看一眼" : "Amount needs a look"
        case .unmappedBaby: return language == .zh ? "还没有对应宝宝" : "No matching baby"
        }
    }
}
