import SwiftUI
import UIKit
import OSLog
import CloudKit
import CoreData
import UniformTypeIdentifiers
import BabyLogKit

enum BabySheet: Identifiable {
    case add
    case edit(Baby)

    var id: String {
        switch self {
        case .add:
            return "add"
        case .edit(let baby):
            return "edit-" + baby.objectID.uriRepresentation().absoluteString
        }
    }
}

private struct BabyEditPage: View {
    let id: UUID
    @FetchRequest(fetchRequest: Baby.lblAllByCreation()) private var babies: FetchedResults<Baby>

    var body: some View {
        if let baby = babies.first(where: { $0.uuid == id }) {
            BabyFormView(baby: baby, embedsNavigation: false) { _ in }
        }
    }
}

struct BabyFormSheet: View {
    let sheet: BabySheet
    @AppStorage(Prefs.selectedBabyID) private var selectedBabyID = ""
    @EnvironmentObject private var voice: VoiceSession
    @EnvironmentObject private var activity: BabyActivity

    var body: some View {
        switch sheet {
        case .add:
            BabyFormView(baby: nil) { saved in
                // Save the new baby, but do not take an unfinished draft along to it.
                guard !voice.isPresented, activity.work()?.hasWork != true else { return }
                selectedBabyID = saved.uuid?.uuidString ?? selectedBabyID
            }
        case .edit(let baby):
            BabyFormView(baby: baby) { _ in }
        }
    }
}

enum SettingsChatDataMode { case importFile, exportFile(Baby) }

struct SettingsView: View {
    var chatDataMode: SettingsChatDataMode? = nil
    @Environment(\.persistence) private var persistence
    @Environment(\.managedObjectContext) private var context
    @FetchRequest(fetchRequest: Baby.lblAllByCreation()) private var babies: FetchedResults<Baby>

    @AppStorage(Prefs.selectedBabyID) private var selectedBabyID: String = ""
    @AppStorage(Prefs.volumeUnit) private var volumeUnit: VolumeUnit = Prefs.defaultVolumeUnit
    @AppStorage(Prefs.unitSystem) private var unitSystem: UnitSystem = Prefs.defaultUnitSystem
    @AppStorage(Prefs.nightStartMinutes) private var nightStartMinutes = NightSchedule.defaultStartMinutes
    @AppStorage(Prefs.nightEndMinutes) private var nightEndMinutes = NightSchedule.defaultEndMinutes
    @AppStorage(Prefs.dimScreenAtNight) private var dimScreenAtNight = false
    @AppStorage(Prefs.keepScreenOnWhileNursing) private var keepScreenOnWhileNursing = false
    @Environment(\.appTheme) private var theme
    @EnvironmentObject private var activity: BabyActivity
    @EnvironmentObject private var voice: VoiceSession

    @State private var babySheet: BabySheet?
    @State private var editingBabyID: UUID?
    @State private var pendingSwitch: UUID?
    @State private var shareItem: ShareItem?
    @State private var exportedTempURL: URL?
    @State private var dataAlert: DataAlert?
    @State private var confirmUndoImport = false
    @State private var showImporter = false
    @State private var importDoorIsAssisted = false
    @State private var importRequest: ImportRequest?
    @State private var pendingImportPreview: ImportRequest?
    @State private var manualTable: ManualImport?
    @State private var assistExcerpt: AssistExcerpt?
    @AppStorage("lastImportBatchID") private var lastImportBatch = ""
    @State private var remindersOn = false
    @State private var showWidgetPreview = false
    @AppStorage(AppLanguage.storageKey) private var languageRaw = AppLanguage.storedDefault.rawValue
    @Environment(PersistenceGate.self) private var gate

    private struct DataAlert {
        let title: String
        let message: String
    }

    private var language: ResolvedLanguage {
        (AppLanguage(rawValue: languageRaw) ?? .zhHans).resolved()
    }

    private var selectedBaby: Baby? {
        babies.first { $0.uuid?.uuidString == selectedBabyID } ?? babies.first
    }

    var body: some View {
        Form {
            if let chatDataMode {
                chatDataSection(chatDataMode)
            } else {
                settingsSections
            }
        }
        .themedList()
        .navigationTitle(chatDataTitle)
        .systemBarChrome()
        .sheet(isPresented: $showWidgetPreview) {
            WidgetPreviewSheet()
                .adoptedAppearance()
        }
        .sheet(item: $shareItem, onDismiss: cleanupExportedFile) { item in
            ActivityView(items: [item.url])
                .presentationDetents([.medium, .large])
                .adoptedAppearance()
        }
        .alert(
            dataAlert?.title ?? (language == .zh ? "操作未能完成" : "Couldn't finish"),
            isPresented: Binding(
                get: { dataAlert != nil },
                set: { if !$0 { dataAlert = nil } }
            )
        ) {
            Button(language == .zh ? "好" : "OK", role: .cancel) {}
        } message: {
            Text(dataAlert?.message ?? "")
        }
        .confirmationDialog(
            language == .zh ? "撤销上一批导入？" : "Undo last import?",
            isPresented: $confirmUndoImport,
            titleVisibility: .visible
        ) {
            Button(language == .zh ? "撤销导入" : "Undo import", role: .destructive) {
                undoLastImport()
            }
            Button(UICopy.t(.cancel, language), role: .cancel) {}
        } message: {
            Text(language == .zh
                 ? "将删除上一批导入中未被手动修改过的记录，已编辑的记录会保留。"
                 : "Unedited records from the last import will be deleted. Records you edited will be kept.")
        }
        .confirmationDialog(
            language == .zh ? "这条还没保存" : "This is not saved",
            isPresented: Binding(get: { pendingSwitch != nil }, set: { if !$0 { pendingSwitch = nil } }),
            titleVisibility: .visible
        ) {
            Button(language == .zh ? "放弃并切换" : "Discard and switch", role: .destructive) {
                AITasks.shared.cancelAll()
                voice.discard()
                activity.clear()
                if let id = pendingSwitch { selectedBabyID = id.uuidString }
                pendingSwitch = nil
            }
            Button(language == .zh ? "留下" : "Stay", role: .cancel) { pendingSwitch = nil }
        } message: {
            Text(language == .zh ? "未保存的表单、录音或还在生成的回复会停在原来的宝宝，不会写到下一个宝宝。" : "The open form, recording, or reply stays with the current baby and is not written to the next one.")
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.item]) { result in
            switch result {
            case .success(let url):
                loadImportedFile(from: url, assisted: importDoorIsAssisted)
            case .failure(let error):
                let nsError = error as NSError
                guard nsError.domain != NSCocoaErrorDomain || nsError.code != NSUserCancelledError else { return }
                dataAlert = DataAlert(
                    title: language == .zh ? "无法读取文件" : "Couldn't open file",
                    message: error.localizedDescription
                )
            }
        }
        .sheet(item: $importRequest) { request in
            ImportPreviewSheet(file: request.file, source: request.source, allowsModel: false) { batch in
                lastImportBatch = batch.uuidString
            }
            .adoptedAppearance()
        }
        .sheet(item: $manualTable, onDismiss: presentPendingImportPreview) { table in
            ImportManualMapSheet(table: table.table) { file, source in
                pendingImportPreview = ImportRequest(file: file, source: source)
            }
            .adoptedAppearance()
        }
        .sheet(item: $assistExcerpt, onDismiss: presentPendingImportPreview) { excerpt in
            ImportAssistSheet(excerpt: excerpt.text) { file in
                pendingImportPreview = ImportRequest(file: file, source: Data(excerpt.text.utf8))
            }
            .adoptedAppearance()
        }
    }

    private var chatDataTitle: String {
        switch chatDataMode {
        case .importFile: return language == .zh ? "导入记录" : "Import records"
        case .exportFile: return language == .zh ? "导出记录" : "Export records"
        case nil: return Copy.settings(language)
        }
    }

    @ViewBuilder
    private var settingsSections: some View {
        Section {
            settingsLink(language == .zh ? "宝宝" : "Baby", "figure.and.child.holdinghands", "settings-module-baby") {
                Form { babiesSection }
                    .themedList()
                    .navigationTitle(language == .zh ? "宝宝" : "Baby")
                    .navigationDestination(item: $editingBabyID) { id in
                        BabyEditPage(id: id)
                    }
                    .sheet(item: $babySheet) { sheet in
                        BabyFormSheet(sheet: sheet)
                            .adoptedAppearance()
                    }
            }
            settingsLink(language == .zh ? "记录" : "Records", "list.bullet.rectangle", "settings-module-records") {
                Form {
                    NavigationLink {
                        HomeCardsSettingsView()
                    } label: {
                        Label(Copy.homeCards(language), systemImage: "square.grid.2x2.fill")
                    }
                    .accessibilityIdentifier("settings-home-cards")
                    unitsSection
                    nursingTimerSection
                }
                .themedList()
                .navigationTitle(language == .zh ? "记录" : "Records")
            }
            settingsLink(Copy.reminders(language), "bell", "settings-reminders") {
                RemindersSettingsView()
            }
        } header: {
            Text(language == .zh ? "日常照护" : "Daily care")
        }
        .themedSection()

        Section {
            settingsLink(language == .zh ? "外观" : "Appearance", "circle.lefthalf.filled", "settings-module-appearance") {
                AppearanceSettingsView()
            }
            settingsLink(language == .zh ? "AI 与语音" : "Assistant", "sparkles", "settings-assistant") {
                AISettingsView()
            }
            settingsLink(language == .zh ? "小组件" : "Widgets", "rectangle.3.group", "settings-module-widgets") {
                Form { widgetsSection }
                    .themedList()
                    .navigationTitle(language == .zh ? "小组件" : "Widgets")
            }
            settingsLink(language == .zh ? "语言" : "Language", "globe", "settings-module-language") {
                Form { languageSection }
                    .themedList()
                    .navigationTitle(Copy.languageSection(language))
            }
        } header: {
            Text(language == .zh ? "使用偏好" : "Preferences")
        }
        .themedSection()

        Section {
            settingsLink(language == .zh ? "数据与同步" : "Data and sync", "arrow.triangle.2.circlepath", "settings-module-data") {
                Form {
                    syncSection
                    caregiversSection
                    dataSection
                }
                .themedList()
                .navigationTitle(language == .zh ? "数据与同步" : "Data and sync")
            }
            settingsLink(language == .zh ? "关于" : "About", "info.circle", "settings-module-about") {
                Form { aboutSection }
                    .themedList()
                    .navigationTitle(language == .zh ? "关于" : "About")
            }
        } header: {
            Text(language == .zh ? "管理与支持" : "Management and support")
        }
        .themedSection()
    }

    private func chatDataSection(_ mode: SettingsChatDataMode) -> some View {
        Section {
            switch mode {
            case .importFile:
                Button {
                    importDoorIsAssisted = false
                    showImporter = true
                } label: {
                    Label(language == .zh ? "选取文件" : "Choose a file", systemImage: "square.and.arrow.down")
                }
                .accessibilityIdentifier("import-ordinary")
                Text(ImportIntake.ordinaryFormats).font(.footnote).foregroundStyle(.secondary)
            case .exportFile(let baby):
                Button { exportCSV(for: baby) } label: {
                    let name = baby.displayName
                    Label(language == .zh ? "导出\(name)的记录 (CSV)" : "Export records for \(name) (CSV)",
                          systemImage: "square.and.arrow.up")
                }
            }
        }
        .themedSection()
    }

    private func settingsLink<Destination: View>(_ title: String, _ symbol: String, _ identifier: String, @ViewBuilder destination: () -> Destination) -> some View {
        NavigationLink {
            destination()
        } label: {
            Label(title, systemImage: symbol)
        }
        .accessibilityIdentifier(identifier)
    }

    // MARK: Sections

    @ViewBuilder
    private var babiesSection: some View {
        ForEach(babies, id: \.objectID) { baby in
            Section {
                let isSelected = baby.objectID == selectedBaby?.objectID
                HStack(spacing: 12) {
                    Button {
                        switchBaby(baby)
                    } label: {
                        HStack(spacing: 8) {
                            BabyRow(baby: baby, language: language)
                            Spacer(minLength: 0)
                            if isSelected {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.footnote)
                                    .foregroundStyle(theme.accent)
                                    .accessibilityHidden(true)
                            }
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                        .accessibilityElement(children: .combine)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                    .accessibilityIdentifier("settings-baby-switch")
                    Button {
                        editingBabyID = baby.uuid
                    } label: {
                        Image(systemName: "pencil")
                            .font(.body.weight(.medium))
                            .foregroundStyle(theme.accent)
                            .frame(width: 44, height: 44)
                            .background {
                                Circle().fill(theme.accent.opacity(0.12)).padding(6)
                            }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(baby.uuid == nil)
                    .accessibilityLabel(language == .zh ? "编辑\(baby.displayName)" : "Edit \(baby.displayName)")
                    .accessibilityIdentifier("settings-baby")
                }
            }
            .themedSection()
        }
        Section {
            Button {
                babySheet = .add
            } label: {
                Label(UICopy.t(.addBaby, language), systemImage: "plus.circle.fill")
            }
            .accessibilityIdentifier("add-baby")
        }
        .themedSection()
    }

    private var languageSection: some View {
        Section {
            Picker(Copy.languageSection(language), selection: $languageRaw) {
                ForEach(AppLanguage.allCases) { item in
                    Text(Copy.languageName(item, language)).tag(item.rawValue)
                }
            }
            .accessibilityIdentifier("app-language")
        } header: {
            Text(Copy.languageSection(language))
        }
        .themedSection()
    }

    private var remindersSection: some View {
        Section {
            NavigationLink {
                RemindersSettingsView()
            } label: {
                HStack {
                    Label(Copy.reminders(language), systemImage: "bell.badge.fill")
                    Spacer()
                    Text(remindersOn ? Copy.on(language) : Copy.off(language))
                        .foregroundStyle(theme.secondary)
                }
            }
            .accessibilityIdentifier("settings-reminders")
            NavigationLink {
                HomeCardsSettingsView()
            } label: {
                Label(Copy.homeCards(language), systemImage: "square.grid.2x2.fill")
            }
            .accessibilityIdentifier("settings-home-cards")
            NavigationLink {
                AISettingsView()
            } label: {
                Label(language == .zh ? "AI 助手" : "Assistant", systemImage: "sparkles")
            }
            .accessibilityIdentifier("settings-assistant")
        } footer: {
            Text(Copy.deviceReminders(language))
        }
        .themedSection()
        .onAppear { remindersOn = ReminderSettingsStore().hasAnythingEnabled }
    }

    private var syncSection: some View {
        Section {
            ICloudSyncRow()
        } header: {
            Text(Copy.iCloud(language))
        }
        .themedSection()
    }

    private var caregiversSection: some View {
        Section {
            ForEach(babies, id: \.objectID) { baby in
                CaregiverRow(baby: baby)
            }
        } header: {
            Text(UICopy.t(.caregivers, language))
        }
        .themedSection()
    }

    private var unitsSection: some View {
        Section {
            Picker(language == .zh ? "液体" : "Liquids", selection: $volumeUnit) {
                ForEach(VolumeUnit.allCases) { unit in
                    Text(unit.label(language)).tag(unit)
                }
            }
            Picker(language == .zh ? "体重和身长" : "Weight and length", selection: $unitSystem) {
                ForEach(UnitSystem.allCases) { system in
                    Text(system.label(language)).tag(system)
                }
            }
        } header: {
            Text(language == .zh ? "单位" : "Units")
        }
        .themedSection()
    }

    private var nursingTimerSection: some View {
        Section {
            Toggle(language == .zh ? "计时中保持屏幕常亮" : "Keep screen on during nursing timer", isOn: $keepScreenOnWhileNursing)
        } header: {
            Text(UICopy.t(.nursingTimer, language))
        }
        .themedSection()
    }

    private var widgetsSection: some View {
        Section {
            Button {
                showWidgetPreview = true
            } label: {
                Label(language == .zh ? "预览" : "Preview", systemImage: "rectangle.3.group")
            }
            .accessibilityIdentifier("show-widget-preview")
        } header: {
            Text(language == .zh ? "小组件" : "Widgets")
        }
        .themedSection()
    }

    private var dataSection: some View {
        Section {
            Button {
                exportCSV()
            } label: {
                Label(language == .zh ? "导出记录 (CSV)" : "Export records (CSV)", systemImage: "square.and.arrow.up")
            }
            Button {
                importDoorIsAssisted = false
                showImporter = true
            } label: {
                Label(language == .zh ? "普通导入" : "Import a file", systemImage: "square.and.arrow.down")
            }
            .accessibilityIdentifier("import-ordinary")
            Text(ImportIntake.ordinaryFormats)
                .font(.footnote)
                .foregroundStyle(.secondary)
            Button {
                guard AIRuntime.access().maySend else {
                    dataAlert = DataAlert(
                        title: language == .zh ? "AI 尚未开启" : "Assistant is off",
                        message: language == .zh ? "AI 已关闭或还没有可用的 Key。请用普通导入。文件不会上传。" : "The assistant is off. Use ordinary import. The file is not uploaded."
                    )
                    return
                }
                importDoorIsAssisted = true
                showImporter = true
            } label: {
                Label(language == .zh ? "用 AI 读取文件" : "Read a file with AI", systemImage: "sparkles")
            }
            .accessibilityIdentifier("import-assisted")
            Text(ImportIntake.assistedFormats)
                .font(.footnote)
                .foregroundStyle(.secondary)
            if !lastImportBatch.isEmpty {
                Button(language == .zh ? "撤销上一批导入" : "Undo last import", role: .destructive) {
                    confirmUndoImport = true
                }
            }
            DataClearRecordsEntry(baby: selectedBaby, language: language)
        } header: {
            Text(language == .zh ? "你的数据" : "Your data")
        }
        .themedSection()
    }

    private var aboutSection: some View {
        Section {
            LabeledContent(language == .zh ? "版本" : "Version", value: AppConfig.versionString)
            Link(destination: AppConfig.sourceCodeURL) {
                Label(language == .zh ? "GitHub 源代码" : "GitHub source", systemImage: "chevron.left.forwardslash.chevron.right")
            }
            Link(destination: AppConfig.upstreamSourceCodeURL) {
                Label("上游 Little Baby Log", systemImage: "arrow.turn.up.right")
            }
        } header: {
            Text(UICopy.t(.about, language))
        } footer: {
            Text(UICopy.t(.aboutBody, language))
        }
        .themedSection()
    }

    // MARK: Times

    /// A time-of-day picker value for a stored "minutes since midnight".
    private func minutesBinding(_ minutes: Binding<Int>) -> Binding<Date> {
        Binding(
            get: {
                Calendar.current.date(bySettingHour: minutes.wrappedValue / 60, minute: minutes.wrappedValue % 60, second: 0, of: .now) ?? .now
            },
            set: { date in
                let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
                minutes.wrappedValue = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
            }
        )
    }

    private static func timeString(_ minutes: Int) -> String {
        let date = Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: .now) ?? .now
        return date.formatted(date: .omitted, time: .shortened)
    }

    // MARK: Export

    private func presentPendingImportPreview() {
        guard let request = pendingImportPreview else { return }
        pendingImportPreview = nil
        importRequest = request
    }

    private enum LoadedImport: Sendable {
        case ordinary(Data, ImportOrdinaryResult)
        case assisted(Data, ImportAssistResult)
        case tooLarge
        case unreadable
    }

    private func loadImportedFile(from url: URL, assisted: Bool) {
        let filename = url.lastPathComponent
        let maxBytes = ImportIntake.maxBytes
        Task.detached(priority: .userInitiated) {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            if let values = try? url.resourceValues(forKeys: [.fileSizeKey]),
               let size = values.fileSize, size > maxBytes {
                await MainActor.run {
                    self.presentLoadedImport(.tooLarge)
                }
                return
            }
            let outcome: LoadedImport
            do {
                let handle = try FileHandle(forReadingFrom: url)
                defer { try? handle.close() }
                let chunk = try handle.read(upToCount: maxBytes + 1) ?? Data()
                if chunk.count > maxBytes {
                    outcome = .tooLarge
                } else if assisted {
                    outcome = .assisted(chunk, ImportIntake.openAssisted(data: chunk, filename: filename))
                } else {
                    outcome = .ordinary(chunk, ImportIntake.openOrdinary(data: chunk, filename: filename))
                }
            } catch {
                outcome = .unreadable
            }
            await MainActor.run {
                self.presentLoadedImport(outcome)
            }
        }
    }

    private func presentLoadedImport(_ outcome: LoadedImport) {
        let title = language == .zh ? "无法导入" : "Couldn't import"
        switch outcome {
        case .tooLarge:
            dataAlert = DataAlert(
                title: title,
                message: language == .zh
                    ? "文件超过 8MB，没有读取，也没有上传。"
                    : "The file is larger than 8 MB and was neither read nor uploaded."
            )
        case .unreadable:
            dataAlert = DataAlert(
                title: language == .zh ? "无法读取文件" : "Couldn't open file",
                message: language == .zh
                    ? "未能读取所选文件，请确认文件可用后重试。"
                    : "Couldn't read the selected file. Make sure it's available and try again."
            )
        case .assisted(let data, let result):
            switch result {
            case .schema(let file):
                importRequest = ImportRequest(file: file, source: data)
            case .text(let text):
                assistExcerpt = AssistExcerpt(text: text)
            case .unsupported(let message):
                dataAlert = DataAlert(title: title, message: message)
            }
        case .ordinary(let data, let result):
            switch result {
            case .schema(let file):
                importRequest = ImportRequest(file: file, source: data)
            case .manual(let table):
                manualTable = ManualImport(table: table)
            case .rejected(let message):
                dataAlert = DataAlert(title: title, message: message)
            }
        }
    }

    private func switchBaby(_ baby: Baby) {
        guard let id = baby.uuid else { return }
        let known = Set(babies.compactMap(\.uuid))
        let current = UUID(uuidString: selectedBabyID).flatMap { known.contains($0) ? $0 : nil }
            ?? babies.first?.uuid
        if id == current {
            if selectedBabyID != id.uuidString {
                selectedBabyID = id.uuidString
            }
            return
        }
        if voice.isPresented {
            pendingSwitch = id
            return
        }
        switch BabySwitch.decide(stored: current?.uuidString, target: id, known: known, work: activity.work()) {
        case .select(let chosen):
            selectedBabyID = chosen.uuidString
        case .confirmDiscard(_, let to):
            pendingSwitch = to
        case nil:
            return
        }
    }

    private func undoLastImport() {
        guard let id = UUID(uuidString: lastImportBatch) else { return }
        do {
            _ = try ImportCommit.undo(batchID: id, in: context)
            lastImportBatch = ""
        } catch {
            dataAlert = DataAlert(
                title: language == .zh ? "撤销失败" : "Couldn't undo import",
                message: error.localizedDescription
            )
        }
    }

    private func exportCSV(for baby: Baby? = nil) {
        let request: NSFetchRequest<LogEvent> = baby.map { LogEvent.requestAll(baby: $0, ascending: true) }
            ?? LogEvent.fetchRequest()
        request.sortDescriptors = [NSSortDescriptor(key: "startDate", ascending: true)]
        do {
            let events = try context.fetch(request)
            let csv = CSVExporter.csv(for: events)

            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy-MM-dd-HHmmss"
            let rawScope = baby?.displayName.trimmingCharacters(in: .whitespacesAndNewlines) ?? "All"
            let safeScope = rawScope
                .replacingOccurrences(of: #"[^\p{L}\p{N}_-]+"#, with: "-", options: .regularExpression)
                .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
            let scope = safeScope.isEmpty ? "Baby" : String(safeScope.prefix(24))
            let filename = "LittleBabyLog-\(scope)-\(formatter.string(from: .now)).csv"

            cleanupExportedFile()
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(filename)
            try csv.write(to: url, atomically: true, encoding: .utf8)
            exportedTempURL = url
            shareItem = ShareItem(url: url)
        } catch {
            dataAlert = DataAlert(
                title: language == .zh ? "导出失败" : "Couldn't export",
                message: error.localizedDescription
            )
        }
    }

    private func cleanupExportedFile() {
        guard let url = exportedTempURL else { return }
        exportedTempURL = nil
        try? FileManager.default.removeItem(at: url)
    }
}

/// A baby's name and age. Observes the baby so renames show up immediately.
private struct BabyRow: View {
    @ObservedObject var baby: Baby
    let language: ResolvedLanguage
    @Environment(\.appTheme) private var theme

    private var details: String {
        var parts: [String] = []
        if let birthDate = baby.birthDate {
            let locale = Locale(identifier: language == .zh ? "zh-Hans" : "en")
            parts.append(birthDate.formatted(.dateTime.year().month(.abbreviated).locale(locale)))
            parts.append(BabyProfileAge.description(birthDate: birthDate, language: language))
        }
        switch baby.genderRaw {
        case "female": parts.append(language == .zh ? "女" : "Female")
        case "male": parts.append(language == .zh ? "男" : "Male")
        default: break
        }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        HStack(spacing: 10) {
            SavedBabyAvatar(id: baby.uuid, size: 44)
            VStack(alignment: .leading, spacing: 3) {
                Text(baby.displayName)
                    .font(.headline)
                    .foregroundStyle(theme.primary)
                if !details.isEmpty {
                    Text(details)
                        .font(.subheadline)
                        .foregroundStyle(theme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

/// One baby's sharing status plus an Invite / Manage button.
struct CaregiverRow: View {
    @ObservedObject var baby: Baby

    @Environment(\.persistence) private var persistence
    @AppStorage(AppLanguage.storageKey) private var languageRaw = AppLanguage.storedDefault.rawValue

    private var language: ResolvedLanguage {
        (AppLanguage(rawValue: languageRaw) ?? .zhHans).resolved()
    }
    @State private var coordinator: CloudSharingCoordinator?
    @State private var isWorking = false
    @State private var refreshTick = 0
    @State private var problem: CloudSyncProblem?

    var body: some View {
        let _ = refreshTick
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(baby.displayName)
                        .font(.headline)
                    Text(statusText)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                if isWorking {
                    ProgressView()
                } else {
                    Button(shareButtonTitle) {
                        startSharing()
                    }
                    .buttonStyle(.bordered)
                    .disabled(!persistence.isCloudSyncEnabled)
                }
            }
            if let problem {
                SyncProblemView(problem: problem) { self.problem = nil }
            }
        }
    }

    private var shareButtonTitle: String {
        if persistence.isShared(baby) {
            return language == .zh ? "管理" : "Manage"
        }
        return language == .zh ? "邀请" : "Invite"
    }

    private var statusText: String {
        guard persistence.isCloudSyncEnabled else {
            return language == .zh ? "同步已暂停，记录仍在这台手机" : "Sync is paused. Records stay on this phone"
        }

        if persistence.isInSharedStore(baby) {
            if let share = persistence.existingShare(for: baby),
               let components = share.owner.userIdentity.nameComponents {
                let name = PersonNameComponentsFormatter().string(from: components)
                if !name.isEmpty {
                    return language == .zh ? "由 \(name) 分享给你" : "Shared with you by \(name)"
                }
            }
            return language == .zh ? "分享给你的" : "Shared with you"
        }

        if let share = persistence.existingShare(for: baby) {
            let others = share.participants.filter { $0.role != .owner }.count
            switch others {
            case 0: return language == .zh ? "未分享" : "Not shared"
            case 1: return language == .zh ? "已分享给 1 人" : "Shared with 1 person"
            default: return language == .zh ? "已分享给 \(others) 人" : "Shared with \(others) people"
            }
        }
        return language == .zh ? "未分享" : "Not shared"
    }

    private func startSharing() {
        problem = nil
        // No point waiting for CloudKit to fail when we already know there's no iCloud account.
        if CloudSyncStatus.shared.state == .notSignedIn {
            problem = CloudSyncProblem(
                kind: .notSignedIn,
                message: CloudSyncProblem.message(for: .notSignedIn),
                technicalDetails: "iCloud account status: no account (CKAccountStatus.noAccount)"
            )
            return
        }
        isWorking = true
        let newCoordinator = CloudSharingCoordinator(
            persistence: persistence,
            baby: baby,
            onChange: { refreshTick += 1 },
            onError: { error in problem = CloudSyncProblem.classify(error) }
        )
        coordinator = newCoordinator
        Task {
            do {
                try await newCoordinator.present()
            } catch {
                problem = CloudSyncProblem.classify(error)
            }
            isWorking = false
        }
    }
}

/// The "iCloud sync" status line: Syncing / Up to date / Not signed in / Error, with the plain-language reason and a
/// Details disclosure on errors.
private struct ICloudSyncRow: View {
    @State private var status = CloudSyncStatus.shared
    @Environment(\.appTheme) private var theme
    @Environment(PersistenceGate.self) private var gate
    @AppStorage(AppLanguage.storageKey) private var languageRaw = AppLanguage.storedDefault.rawValue

    private var language: ResolvedLanguage {
        (AppLanguage(rawValue: languageRaw) ?? .zhHans).resolved()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: Binding(
                get: { gate.cloudSyncEnabled },
                set: { gate.setCloudSync($0) }
            )) {
                Label {
                    Text(Copy.iCloud(language))
                } icon: {
                    Image(systemName: symbol)
                        .foregroundStyle(tint)
                }
            }
            .disabled(!gate.canToggle)
            HStack {
                if status.state == .syncing {
                    ProgressView()
                }
                Text(title)
                    .foregroundStyle(theme.secondary)
                Spacer()
                if case .error = status.state {
                    Button(language == .zh ? "检查 iCloud 账户" : "Check iCloud account") { status.refreshAccount() }
                        .buttonStyle(.borderless)
                }
            }
            if case .error(let problem) = status.state {
                SyncProblemView(problem: problem, onDismiss: nil)
            }
        }
        .padding(.vertical, 2)
        .onAppear { status.refreshAccount() }
    }

    private var title: String {
        switch status.state {
        case .off: return language == .zh ? "已暂停" : "Paused"
        case .checking: return language == .zh ? "正在检查" : "Checking"
        case .notSignedIn: return language == .zh ? "未登录 iCloud" : "Not signed in"
        case .unavailable: return language == .zh ? "暂不可用" : "Unavailable"
        case .syncing: return language == .zh ? "同步中" : "Syncing"
        case .upToDate: return language == .zh ? "本机上次同步成功" : "Last sync on this device succeeded"
        case .error: return language == .zh ? "出错" : "Error"
        }
    }

    private var symbol: String {
        switch status.state {
        case .off, .checking: return "icloud.slash"
        case .notSignedIn, .unavailable: return "icloud.slash"
        case .syncing: return "arrow.triangle.2.circlepath.icloud"
        case .upToDate: return "checkmark.icloud"
        case .error: return "exclamationmark.icloud"
        }
    }

    private var tint: Color {
        switch status.state {
        case .upToDate: return theme.isNight ? theme.accent : .green
        case .error: return theme.destructive
        case .notSignedIn, .unavailable: return theme.isNight ? theme.accent : .orange
        default: return theme.isNight ? theme.accent : .accentColor
        }
    }
}

/// A sync or sharing problem in plain language, with the technical text behind a "Details" disclosure so testers
/// can still copy it into a bug report.
private struct SyncProblemView: View {
    let problem: CloudSyncProblem
    var onDismiss: (() -> Void)?

    @Environment(\.appTheme) private var theme
    @Environment(\.uiLanguage) private var language

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(CloudSyncProblem.message(for: problem.kind, language: language))
                .font(.footnote)
                .foregroundStyle(theme.destructive)
                .fixedSize(horizontal: false, vertical: true)
            if !problem.technicalDetails.isEmpty {
                DisclosureGroup(language == .zh ? "详情" : "Details") {
                    Text(problem.technicalDetails)
                        .font(.caption.monospaced())
                        .foregroundStyle(theme.secondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .font(.footnote)
            }
            if let onDismiss {
                Button(language == .zh ? "关闭" : "Dismiss", action: onDismiss)
                    .font(.footnote)
                    .buttonStyle(.borderless)
            }
        }
    }
}

/// Reads the saved relation for one baby and refreshes as soon as the sheet writes it.
struct BabyRelationLink: View {
    let babyID: UUID
    let babyName: String

    @AppStorage(AppLanguage.storageKey) private var languageRaw = AppLanguage.storedDefault.rawValue
    @State private var showSheet = false
    @State private var revision = 0

    private var language: ResolvedLanguage {
        (AppLanguage(rawValue: languageRaw) ?? .zhHans).resolved()
    }

    private var title: String {
        let _ = revision
        let store = CaregiverRelationStore()
        return store.relation(managerID: store.managerID(), babyID: babyID)?
            .title(chinese: language == .zh) ?? (language == .zh ? "未设置" : "Not set")
    }

    var body: some View {
        Button {
            showSheet = true
        } label: {
            HStack {
                Text(language == .zh ? "与宝宝的关系" : "Relation to this baby")
                Spacer()
                Text(title)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("caregiver-relation-value")
            }
        }
        .accessibilityIdentifier("caregiver-relation")
        .sheet(isPresented: $showSheet, onDismiss: { revision += 1 }) {
            CaregiverRelationSheet(babyID: babyID, babyName: babyName)
                .adoptedAppearance()
        }
        .onReceive(NotificationCenter.default.publisher(for: CaregiverRelationStore.didChange)) { _ in
            revision += 1
        }
    }
}

/// Observe the selection in the mounted destination, not in the parent NavigationLink.
private struct AppearanceSettingsView: View {
    @ObservedObject private var chrome = ChromeBox.shared
    @Environment(\.appTheme) private var theme
    @Environment(\.uiLanguage) private var language

    @ScaledMetric(relativeTo: .body) private var appearanceButtonHeight = 48.0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                appearanceGroup(UICopy.t(.appearance, language)) {
                    ForEach(AppearanceMode.allCases) { mode in
                        if mode != AppearanceMode.allCases.first { Divider() }
                        AppearanceModeButton(
                            title: appearanceTitle(mode),
                            identifier: "appearance-\(mode.rawValue)",
                            selected: chrome.mode == mode,
                            foreground: UIColor(theme.primaryText),
                            accent: UIColor(theme.accent),
                            action: { chrome.setMode(mode) }
                        )
                        .frame(maxWidth: .infinity, minHeight: appearanceButtonHeight)
                    }
                }

                appearanceGroup(language == .zh ? "风格" : "Style") {
                    ForEach(InterfaceStyle.allCases) { style in
                        if style != InterfaceStyle.allCases.first { Divider() }
                        appearanceRow(
                            style == .classic ? (language == .zh ? "经典" : "Classic") : (language == .zh ? "液态玻璃" : "Liquid Glass"),
                            identifier: "style-\(style.rawValue)", selected: chrome.style == style
                        ) {
                            chrome.setStyle(style)
                        }
                    }
                }
            }
            .padding(16)
        }
        .background(theme.background)
        .navigationTitle(language == .zh ? "外观" : "Appearance")
        .navigationBarTitleDisplayMode(.inline)
        .systemBarChrome()
    }

    private func appearanceGroup<Rows: View>(_ title: String, @ViewBuilder rows: () -> Rows) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.subheadline)
                .foregroundStyle(theme.primaryText)
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 0, content: rows)
                .background(theme.surface, in: RoundedRectangle(cornerRadius: 14))
        }
    }

    /// Keep each full-width tap target independent of any Form cell recycling
    /// while a style or the window's interface appearance is changing.
    private func appearanceRow(_ title: String, identifier: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title)
                    .foregroundStyle(theme.primaryText)
                Spacer()
                if selected {
                    Image(systemName: "checkmark")
                        .foregroundStyle(theme.accent)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
        .accessibilityValue(selected ? "selected" : "unselected")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func appearanceTitle(_ mode: AppearanceMode) -> String {
        switch mode {
        case .system: return language == .zh ? "跟随系统" : "System"
        case .light: return language == .zh ? "浅色" : "Light"
        case .dark: return language == .zh ? "深色" : "Dark"
        }
    }
}

/// UIKit owns the entire row's hit area, including the space between title and checkmark.
private struct AppearanceModeButton: UIViewRepresentable {
    let title: String
    let identifier: String
    let selected: Bool
    let foreground: UIColor
    let accent: UIColor
    let action: () -> Void

    func makeUIView(context: Context) -> RowButton {
        RowButton()
    }

    func updateUIView(_ button: RowButton, context: Context) {
        button.rowTitle.text = title
        button.rowTitle.textColor = foreground
        button.checkmark.tintColor = accent
        button.checkmark.alpha = selected ? 1 : 0
        button.action = action
        button.accessibilityLabel = title
        button.accessibilityIdentifier = identifier
        button.accessibilityValue = selected ? "selected" : "unselected"
        button.accessibilityTraits = selected ? [.button, .selected] : .button
    }

    final class RowButton: UIButton {
        let rowTitle = UILabel()
        let checkmark = UIImageView(image: UIImage(systemName: "checkmark"))
        var action: (() -> Void)?

        init() {
            super.init(frame: .zero)
            addTarget(self, action: #selector(choose), for: .touchUpInside)
            isAccessibilityElement = true
            rowTitle.font = .preferredFont(forTextStyle: .body)
            rowTitle.adjustsFontForContentSizeCategory = true
            rowTitle.isAccessibilityElement = false
            checkmark.isAccessibilityElement = false
            checkmark.contentMode = .scaleAspectFit
            checkmark.setContentHuggingPriority(.required, for: .horizontal)
            let row = UIStackView(arrangedSubviews: [rowTitle, checkmark])
            row.spacing = 10
            row.alignment = .center
            row.isUserInteractionEnabled = false
            row.translatesAutoresizingMaskIntoConstraints = false
            addSubview(row)
            NSLayoutConstraint.activate([
                row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
                row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
                row.centerYAnchor.constraint(equalTo: centerYAnchor),
                checkmark.widthAnchor.constraint(equalToConstant: 18),
                checkmark.heightAnchor.constraint(equalToConstant: 18),
            ])
        }

        required init?(coder: NSCoder) { nil }

        #if DEBUG && targetEnvironment(simulator)
        private let appearanceLog = Logger(subsystem: "com.harrisliangsu.littlebabylog.appearance", category: "hit-testing")
        private var lastTrace: String?

        override func layoutSubviews() {
            super.layoutSubviews()
            DispatchQueue.main.async { [weak self] in self?.traceCenter() }
        }

        private func traceCenter() {
            guard let window else { return }
            let center = convert(CGPoint(x: bounds.midX, y: bounds.midY), to: window)
            let hit = window.hitTest(center, with: nil)
            let target = hit.map { String(describing: type(of: $0)) } ?? "nil"
            let inside = hit?.isDescendant(of: self) == true
            let trace = "\(accessibilityIdentifier ?? "?") frame=\(bounds) center=\(center) hit=\(target) id=\(hit?.accessibilityIdentifier ?? "-") inside=\(inside)"
            if trace != lastTrace {
                lastTrace = trace
                appearanceLog.notice("\(trace, privacy: .public)")
            }
        }

        override func beginTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
            appearanceLog.notice("touch down \(self.accessibilityIdentifier ?? "?", privacy: .public)")
            return super.beginTracking(touch, with: event)
        }
        #endif

        @objc private func choose() {
            #if DEBUG && targetEnvironment(simulator)
            appearanceLog.notice("activate \(self.accessibilityIdentifier ?? "?", privacy: .public)")
            #endif
            action?()
        }
    }
}

#Preview {
    NavigationStack {
        SettingsView()
    }
    .previewEnvironment()
    .environmentObject(VoiceSession())
}
